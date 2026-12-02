import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'book_import_limits.dart';
import 'local_book_archive.dart';
import 'local_document_input.dart';

/// Upper bound for a single illustration read from an imported EPUB archive.
/// Raised from 8 MiB to 24 MiB to accommodate high-resolution spreads in
/// GB-scale EPUBs while still bounding per-image memory allocation.
const int maxLocalEpubImageBytes = 24 * 1024 * 1024;

/// A damaged/missing image does not discard the other images read under the
/// same original-file lease. Failures remain retryable by the caller.
class LocalBookImageResult {
  const LocalBookImageResult.success(this.bytes) : error = null;
  const LocalBookImageResult.failure(this.error) : bytes = null;

  final Uint8List? bytes;
  final String? error;
}

class LocalMediaCancelledException implements Exception {
  const LocalMediaCancelledException();

  @override
  String toString() => '本地插图读取已取消';
}

/// Lightweight cancellation token allowing disposed/scrolled-away reader pages
/// to abort queued worker reads before disk decompression runs.
class LocalMediaCancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  void onCancel(void Function() listener) {
    if (_cancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final callbacks = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final callback in callbacks) {
      callback();
    }
  }
}

/// Persistent background worker isolate that keeps an LRU pool of open
/// [RandomAccessFile] handles and parsed ZIP central-directory indices so
/// GB-scale EPUBs with thousands of images do not reopen and re-scan the
/// entire archive on every cold batch.
class LocalEpubMediaWorker {
  LocalEpubMediaWorker._();

  static final LocalEpubMediaWorker shared = LocalEpubMediaWorker._();

  static const int _maxOpenBooks = 2;
  static const Duration _idleCloseTimeout = Duration(seconds: 30);

  Isolate? _isolate;
  SendPort? _sendPort;
  ReceivePort? _receivePort;
  Future<SendPort>? _starting;
  int _nextRequestId = 0;
  final Map<int, Completer<Map<String, LocalBookImageResult>>> _inflight = {};
  final Map<int, Completer<Map<String, ({int width, int height})>>> _sizeInflight = {};
  final Map<int, Completer<void>> _warmInflight = {};
  Future<SendPort> _ensureStarted() {
    if (_sendPort case final port?) return Future.value(port);
    return _starting ??= _start();
  }

  Future<SendPort> _start() async {
    final ready = Completer<SendPort>();
    final receivePort = ReceivePort();
    _receivePort = receivePort;

    receivePort.listen((dynamic message) {
      if (message is SendPort) {
        _sendPort = message;
        if (!ready.isCompleted) ready.complete(message);
        return;
      }
      if (message is Map) {
        final id = message['id'] as int?;
        if (id == null) return;
        if (message['kind'] == 'warm') {
          final warmCompleter = _warmInflight.remove(id);
          if (warmCompleter != null && !warmCompleter.isCompleted) {
            warmCompleter.complete();
          }
          return;
        }
        if (message['kind'] == 'sizes') {
          final sizeCompleter = _sizeInflight.remove(id);
          if (sizeCompleter == null || sizeCompleter.isCompleted) return;
          final rawSizes = message['sizes'] as Map? ?? const {};
          final parsed = <String, ({int width, int height})>{};
          for (final entry in rawSizes.entries) {
            final name = entry.key as String;
            final pair = entry.value;
            if (pair is List && pair.length == 2) {
              parsed[name] = (width: pair[0] as int, height: pair[1] as int);
            }
          }
          sizeCompleter.complete(parsed);
          return;
        }
        final completer = _inflight.remove(id);
        if (completer == null || completer.isCompleted) return;
        if (message['cancelled'] == true) {
          completer.completeError(const LocalMediaCancelledException());
          return;
        }
        final fatal = message['fatal'] as String?;
        if (fatal != null) {
          completer.completeError(FormatException(fatal));
          return;
        }
        final rawItems = message['items'] as Map? ?? const {};
        final decoded = <String, LocalBookImageResult>{};
        for (final entry in rawItems.entries) {
          final name = entry.key as String;
          final payload = entry.value;
          if (payload is TransferableTypedData) {
            decoded[name] = LocalBookImageResult.success(
              payload.materialize().asUint8List(),
            );
          } else if (payload is Uint8List) {
            decoded[name] = LocalBookImageResult.success(payload);
          } else if (payload is String) {
            decoded[name] = LocalBookImageResult.failure(payload);
          } else {
            decoded[name] = const LocalBookImageResult.failure('原书插图无法读取');
          }
        }
        completer.complete(decoded);
      }
    });

    try {
      _isolate = await Isolate.spawn(
        _workerEntryPoint,
        receivePort.sendPort,
        debugName: 'LocalEpubMediaWorker',
      );
      return await ready.future;
    } catch (error) {
      receivePort.close();
      _receivePort = null;
      _starting = null;
      rethrow;
    }
  }

  /// Reads up to four cold images for [directory] using the persistent worker,
  /// returning zero-copy [TransferableTypedData]-materialized bytes.
  Future<Map<String, LocalBookImageResult>> readImages(
    String directory,
    List<String> names, {
    bool urgent = true,
    LocalMediaCancelToken? cancelToken,
  }) async {
    if (names.isEmpty) return {};
    if (cancelToken?.isCancelled == true) {
      throw const LocalMediaCancelledException();
    }
    final port = await _ensureStarted();
    if (cancelToken?.isCancelled == true) {
      throw const LocalMediaCancelledException();
    }
    final id = ++_nextRequestId;
    final completer = Completer<Map<String, LocalBookImageResult>>();
    _inflight[id] = completer;
    cancelToken?.onCancel(() {
      if (_inflight.containsKey(id)) {
        port.send(<String, Object?>{'op': 'cancel', 'id': id});
      }
    });
    port.send(<String, Object?>{
      'op': 'read',
      'id': id,
      'directory': directory,
      'names': names,
      'urgent': urgent,
    });
    return completer.future;
  }

  /// Reads up to four cold images from a linked [LocalDocumentInput] using the
  /// persistent worker (avoiding per-batch Isolate spawn and central-directory
  /// re-scans via disk/RAM-cached ZIP entry offsets).
  Future<Map<String, LocalBookImageResult>> readImagesFromInput(
    String directory,
    List<String> names,
    LocalDocumentInput original, {
    bool urgent = true,
    LocalMediaCancelToken? cancelToken,
  }) async {
    if (names.isEmpty) return {};
    if (cancelToken?.isCancelled == true) {
      throw const LocalMediaCancelledException();
    }
    final port = await _ensureStarted();
    if (cancelToken?.isCancelled == true) {
      throw const LocalMediaCancelledException();
    }
    final id = ++_nextRequestId;
    final completer = Completer<Map<String, LocalBookImageResult>>();
    _inflight[id] = completer;
    cancelToken?.onCancel(() {
      if (_inflight.containsKey(id)) {
        port.send(<String, Object?>{'op': 'cancel', 'id': id});
      }
    });
    port.send(<String, Object?>{
      'op': 'read_input',
      'id': id,
      'directory': directory,
      'names': names,
      'original': original,
      'urgent': urgent,
    });
    return completer.future;
  }

  /// Reads a single cold image for [directory] via the persistent worker.
  Future<Uint8List> readImage(String directory, String name) async {
    final batch = await readImages(directory, [name]);
    final result = batch[name];
    if (result?.bytes case final bytes?) return bytes;
    throw FormatException(result?.error ?? '原书插图无法读取');
  }

  /// Reads a single cold image from a linked [LocalDocumentInput] via the
  /// persistent worker.
  Future<Uint8List> readImageFromInput(
    String directory,
    String name,
    LocalDocumentInput original,
  ) async {
    final batch = await readImagesFromInput(directory, [name], original);
    final result = batch[name];
    if (result?.bytes case final bytes?) return bytes;
    throw FormatException(result?.error ?? '原书插图无法读取');
  }

  /// Probes width/height for a batch of local images in a single worker round
  /// trip using header-only reads, avoiding full-image I/O during pagination.
  Future<Map<String, ({int width, int height})>> probeImageSizes(
    String directory,
    List<String> names,
  ) async {
    if (names.isEmpty) return {};
    final port = await _ensureStarted();
    final id = ++_nextRequestId;
    final completer = Completer<Map<String, ({int width, int height})>>();
    _sizeInflight[id] = completer;
    port.send(<String, Object?>{
      'op': 'probe_sizes',
      'id': id,
      'directory': directory,
      'names': names,
    });
    return completer.future;
  }

  /// Probes width/height for a linked [LocalDocumentInput] using the persistent
  /// worker and cached ZIP offsets + `media_sizes.json`.
  Future<Map<String, ({int width, int height})>> probeImageSizesFromInput(
    String directory,
    List<String> names,
    LocalDocumentInput original,
  ) async {
    if (names.isEmpty) return {};
    final port = await _ensureStarted();
    final id = ++_nextRequestId;
    final completer = Completer<Map<String, ({int width, int height})>>();
    _sizeInflight[id] = completer;
    port.send(<String, Object?>{
      'op': 'probe_sizes_input',
      'id': id,
      'directory': directory,
      'names': names,
      'original': original,
    });
    return completer.future;
  }

  /// Low-priority sequential background sweep that populates `media_sizes.json`
  /// and resolved `dataOffset`s for an entire EPUB, yielding between small
  /// chunks so urgent page-turn reads always preempt it.
  Future<void> warmBookSizes(String directory) async {
    final port = await _ensureStarted();
    final id = ++_nextRequestId;
    final completer = Completer<void>();
    _warmInflight[id] = completer;
    port.send(<String, Object?>{
      'op': 'warm_sizes',
      'id': id,
      'directory': directory,
    });
    return completer.future;
  }

  /// Low-priority sequential background sweep for a linked [LocalDocumentInput].
  Future<void> warmBookSizesFromInput(
    String directory,
    LocalDocumentInput original,
  ) async {
    final port = await _ensureStarted();
    final id = ++_nextRequestId;
    final completer = Completer<void>();
    _warmInflight[id] = completer;
    port.send(<String, Object?>{
      'op': 'warm_sizes_input',
      'id': id,
      'directory': directory,
      'original': original,
    });
    return completer.future;
  }

  /// Closes the cached [RandomAccessFile] and index for [directory] immediately.
  void evictDirectory(String directory) {
    _sendPort?.send(<String, Object?>{
      'op': 'evict',
      'directory': directory,
    });
  }

  /// Closes all cached book handles inside the worker (e.g. on library reload).
  void evictAll() {
    _sendPort?.send(const <String, Object?>{'op': 'evict_all'});
  }

  /// Shuts down the background worker isolate and releases its ports.
  void dispose() {
    evictAll();
    _receivePort?.close();
    _receivePort = null;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _sendPort = null;
    _starting = null;
    for (final completer in _inflight.values) {
      if (!completer.isCompleted) {
        completer.completeError(const FormatException('本地插图读取已中止'));
      }
    }
    _inflight.clear();
    for (final completer in _sizeInflight.values) {
      if (!completer.isCompleted) {
        completer.complete(const {});
      }
    }
    _sizeInflight.clear();
    for (final completer in _warmInflight.values) {
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
    _warmInflight.clear();
  }

  static void _workerEntryPoint(SendPort mainPort) {
    final inbox = ReceivePort();
    mainPort.send(inbox.sendPort);

    final sessions = <String, _WorkerBookSession>{};
    final linkedCaches = <String, _LinkedBookIndexCache>{};
    // Priority tiers:
    // P0: urgentReadQueue (current/immediate page reads, newest-first)
    // P1: interactiveProbeQueue / activeInteractiveProbe (chapter pagination probes)
    // P2: prefetchReadQueue (speculative upcoming page reads, newest-first)
    // P3: warmQueue / activeWarmJob (whole-book background size sweep, preemptable)
    final urgentReadQueue = <Map>[];
    final interactiveProbeQueue = <Map>[];
    final prefetchReadQueue = <Map>[];
    final warmQueue = <Map>[];
    final cancelledIds = <int>{};
    _ChunkedWorkerProbeJob? activeInteractiveProbe;
    _ChunkedWorkerProbeJob? activeWarmJob;
    var pumpScheduled = false;
    Timer? idleTimer;
    Timer? linkedFlushTimer;

    void flushAllDirtyLinkedCaches() {
      linkedFlushTimer?.cancel();
      linkedFlushTimer = null;
      for (final entry in linkedCaches.values) {
        entry.flushZipIndexIfDirty();
      }
    }

    void rescheduleLinkedFlush() {
      linkedFlushTimer?.cancel();
      linkedFlushTimer = Timer(const Duration(seconds: 5), flushAllDirtyLinkedCaches);
    }

    void cancelProbeJobsForDirectory(String? directory) {
      if (activeInteractiveProbe != null &&
          (directory == null ||
              activeInteractiveProbe!.directory == directory)) {
        activeInteractiveProbe!.abort(mainPort);
        activeInteractiveProbe = null;
      }
      if (activeWarmJob != null &&
          (directory == null || activeWarmJob!.directory == directory)) {
        activeWarmJob!.abort(mainPort);
        activeWarmJob = null;
      }
      void drainQueue(List<Map> queue) {
        if (directory == null) {
          for (final msg in queue) {
            _replyAbortedBg(mainPort, msg);
          }
          queue.clear();
        } else {
          queue.removeWhere((msg) {
            if (msg['directory'] == directory) {
              _replyAbortedBg(mainPort, msg);
              return true;
            }
            return false;
          });
        }
      }

      drainQueue(interactiveProbeQueue);
      drainQueue(warmQueue);
    }

    void closeSession(String directory) {
      cancelProbeJobsForDirectory(directory);
      sessions.remove(directory)?.close();
      linkedCaches.remove(directory)?.flushZipIndexIfDirty();
    }

    void touchSession(String directory, _WorkerBookSession session) {
      sessions.remove(directory);
      sessions[directory] = session;
      while (sessions.length > _maxOpenBooks) {
        final oldest = sessions.keys.first;
        sessions.remove(oldest)?.close();
      }
    }

    void rescheduleIdleSweep() {
      idleTimer?.cancel();
      if (sessions.isEmpty) return;
      idleTimer = Timer(_idleCloseTimeout, () {
        final now = DateTime.now();
        final stale = sessions.entries
            .where((e) => now.difference(e.value.lastUsed) >= _idleCloseTimeout)
            .map((e) => e.key)
            .toList();
        for (final key in stale) {
          closeSession(key);
        }
        if (sessions.isEmpty) {
          LocalDocumentReadBuffer.releaseScratchPool();
        } else {
          rescheduleIdleSweep();
        }
      });
    }

    void handleRead(Map message) {
      final id = message['id'] as int;
      if (cancelledIds.remove(id)) {
        mainPort.send(<String, Object?>{'id': id, 'cancelled': true});
        return;
      }
      final op = message['op'] as String?;
      if (op == 'read_input') {
        final directory = message['directory'] as String;
        final names = (message['names'] as List).cast<String>();
        final original = message['original'] as LocalDocumentInput;
        try {
          final results = _readLocalEpubImagesFromInputCached(
            directory: directory,
            names: names,
            original: original,
            cache: linkedCaches,
          );
          final items = <String, Object>{
            for (final entry in results.entries)
              entry.key: entry.value.bytes != null
                  ? TransferableTypedData.fromList([entry.value.bytes!])
                  : (entry.value.error ?? '原书插图无法读取'),
          };
          mainPort.send(<String, Object?>{'id': id, 'items': items});
          if (linkedCaches[directory]?.zipIndexDirty == true) {
            rescheduleLinkedFlush();
          }
        } on FormatException catch (error) {
          linkedCaches.remove(directory);
          mainPort.send(<String, Object?>{'id': id, 'fatal': error.message});
        } catch (_) {
          linkedCaches.remove(directory);
          mainPort.send(<String, Object?>{
            'id': id,
            'fatal': '原书插图无法读取，请重新导入完整原书',
          });
        }
        return;
      }
      if (op != 'read') return;

      final directory = message['directory'] as String;
      final names = (message['names'] as List).cast<String>();

      try {
        final session = _openOrReuseSession(sessions, directory);
        touchSession(directory, session);
        session.lastUsed = DateTime.now();
        rescheduleIdleSweep();

        final items = session.readBatch(names);
        mainPort.send(<String, Object?>{'id': id, 'items': items});
      } on FormatException catch (error) {
        closeSession(directory);
        mainPort.send(<String, Object?>{'id': id, 'fatal': error.message});
      } catch (_) {
        closeSession(directory);
        mainPort.send(<String, Object?>{
          'id': id,
          'fatal': '原书插图无法读取，请重新导入完整原书',
        });
      }
    }

    _ChunkedWorkerProbeJob? startBackground(Map message) {
      final op = message['op'] as String?;
      final id = message['id'] as int;
      final directory = message['directory'] as String;
      if (op == 'probe_sizes' || op == 'warm_sizes') {
        final warm = op == 'warm_sizes';
        final requested = warm
            ? null
            : (message['names'] as List).cast<String>();
        final sizes = <String, List<int>>{};
        final archived = <String>[];
        if (requested != null) {
          for (final name in requested) {
            final file = File('$directory/$name');
            if (file.existsSync()) {
              final dims = _probeLocalFileHeader(file);
              if (dims != null) {
                sizes[name] = [dims.width, dims.height];
              }
            } else {
              archived.add(name);
            }
          }
          if (archived.isEmpty) {
            mainPort.send(<String, Object?>{
              'id': id,
              'kind': 'sizes',
              'sizes': sizes,
            });
            return null;
          }
        }
        try {
          final session = _openOrReuseSession(sessions, directory);
          touchSession(directory, session);
          session.lastUsed = DateTime.now();
          rescheduleIdleSweep();
          final targets = warm ? session.mediaEntries.keys.toList() : archived;
          final prepared = session.prepareProbeJob(
            id: id,
            names: targets,
            initialSizes: sizes,
            warmOnly: warm,
          );
          if (prepared == null) {
            mainPort.send(<String, Object?>{
              'id': id,
              'kind': warm ? 'warm' : 'sizes',
              if (!warm) 'sizes': sizes,
            });
          }
          return prepared;
        } catch (_) {
          closeSession(directory);
          mainPort.send(<String, Object?>{
            'id': id,
            'kind': warm ? 'warm' : 'sizes',
            if (!warm) 'sizes': sizes,
          });
          return null;
        }
      }
      if (op == 'probe_sizes_input' || op == 'warm_sizes_input') {
        final warm = op == 'warm_sizes_input';
        final original = message['original'] as LocalDocumentInput;
        final requested = warm
            ? null
            : (message['names'] as List).cast<String>();
        final job = _prepareLinkedProbeJob(
          id: id,
          directory: directory,
          names: requested,
          original: original,
          cache: linkedCaches,
          warmOnly: warm,
          mainPort: mainPort,
        );
        return job;
      }
      return null;
    }

    late void Function() schedulePump;
    void pump() {
      pumpScheduled = false;
      if (urgentReadQueue.isNotEmpty) {
        // Serve newest urgent page-turn reads first so rapid flipping lands
        // immediately instead of waiting behind scrolled-away pages.
        handleRead(urgentReadQueue.removeLast());
      } else if (activeInteractiveProbe != null ||
          interactiveProbeQueue.isNotEmpty) {
        // Chapter pagination probes preempt whole-book background warming.
        activeInteractiveProbe ??= startBackground(
          interactiveProbeQueue.removeAt(0),
        );
        if (activeInteractiveProbe != null) {
          final done = activeInteractiveProbe!.step(48);
          if (done) {
            activeInteractiveProbe!.finish(mainPort);
            activeInteractiveProbe = null;
          }
        }
      } else if (prefetchReadQueue.isNotEmpty) {
        handleRead(prefetchReadQueue.removeLast());
      } else {
        if (activeWarmJob == null && warmQueue.isNotEmpty) {
          activeWarmJob = startBackground(warmQueue.removeAt(0));
        }
        if (activeWarmJob != null) {
          final done = activeWarmJob!.step(24);
          if (done) {
            activeWarmJob!.finish(mainPort);
            activeWarmJob = null;
          }
        }
      }
      if (urgentReadQueue.isNotEmpty ||
          activeInteractiveProbe != null ||
          interactiveProbeQueue.isNotEmpty ||
          prefetchReadQueue.isNotEmpty ||
          activeWarmJob != null ||
          warmQueue.isNotEmpty) {
        schedulePump();
      }
    }

    schedulePump = () {
      if (pumpScheduled) return;
      pumpScheduled = true;
      Timer.run(pump);
    };

    bool removeCancelledFrom(List<Map> queue, int id) {
      for (var i = queue.length - 1; i >= 0; i--) {
        if (queue[i]['id'] == id) {
          queue.removeAt(i);
          return true;
        }
      }
      return false;
    }

    inbox.listen((dynamic message) {
      if (message is! Map) return;
      final op = message['op'] as String?;
      if (op == 'cancel') {
        final id = message['id'] as int?;
        if (id == null) return;
        if (removeCancelledFrom(urgentReadQueue, id) ||
            removeCancelledFrom(prefetchReadQueue, id)) {
          mainPort.send(<String, Object?>{'id': id, 'cancelled': true});
        } else {
          cancelledIds.add(id);
          if (cancelledIds.length > 256) {
            cancelledIds.remove(cancelledIds.first);
          }
        }
        return;
      }
      if (op == 'evict') {
        final directory = message['directory'] as String?;
        if (directory != null) closeSession(directory);
        return;
      }
      if (op == 'evict_all') {
        cancelProbeJobsForDirectory(null);
        for (final session in sessions.values) {
          session.close();
        }
        sessions.clear();
        flushAllDirtyLinkedCaches();
        linkedCaches.clear();
        LocalDocumentReadBuffer.releaseScratchPool();
        idleTimer?.cancel();
        return;
      }
      if (op == 'read' || op == 'read_input') {
        if (message['urgent'] == false) {
          prefetchReadQueue.add(message);
        } else {
          urgentReadQueue.add(message);
        }
        schedulePump();
        return;
      }
      if (op == 'probe_sizes' || op == 'probe_sizes_input') {
        interactiveProbeQueue.add(message);
        schedulePump();
        return;
      }
      if (op == 'warm_sizes' || op == 'warm_sizes_input') {
        warmQueue.add(message);
        schedulePump();
      }
    });
  }

  static _WorkerBookSession _openOrReuseSession(
    Map<String, _WorkerBookSession> sessions,
    String directory,
  ) {
    final existing = sessions[directory];
    if (existing != null && existing.isFresh()) {
      return existing;
    }
    existing?.close();
    sessions.remove(directory);
    return _WorkerBookSession.open(directory);
  }
}

class _WorkerBookSession {
  _WorkerBookSession._({
    required this.directory,
    required this.indexModifiedMs,
    required this.originalModifiedMs,
    required this.originalLength,
    required this.recoverDamagedEpub,
    required this.mediaEntries,
    required this.raf,
    required this.zipIndex,
    required this.cachedSizes,
  }) : lastUsed = DateTime.now();

  final String directory;
  final int indexModifiedMs;
  final int originalModifiedMs;
  final int originalLength;
  final bool recoverDamagedEpub;
  final Map<String, String> mediaEntries;
  final RandomAccessFile? raf;
  final Map<String, LocalBookZipEntryIndex>? zipIndex;
  final Map<String, List<int>> cachedSizes;
  bool zipIndexDirty = false;
  DateTime lastUsed;

  static _WorkerBookSession open(String directory) {
    final indexFile = File('$directory/media.json');
    final indexStat = indexFile.statSync();
    if (indexStat.type == FileSystemEntityType.notFound) {
      throw const FormatException('本地插图索引无效');
    }
    if (indexStat.size > 4 * 1024 * 1024) {
      throw const FormatException('本地插图索引过大');
    }
    final decoded = jsonDecode(indexFile.readAsStringSync());
    if (decoded is! Map ||
        decoded['version'] != 1 ||
        decoded['entries'] is! Map) {
      throw const FormatException('本地插图索引无效');
    }
    final rawEntries = decoded['entries'] as Map;
    final mediaEntries = <String, String>{};
    for (final entry in rawEntries.entries) {
      if (entry.key is String && entry.value is String) {
        mediaEntries[entry.key as String] = entry.value as String;
      }
    }
    final recover = decoded['recoverDamagedEpub'] == true;
    final originalFile = File('$directory/original');
    final originalStat = originalFile.statSync();
    if (originalStat.type == FileSystemEntityType.notFound) {
      throw const FormatException('原书插图无法读取，请重新导入完整原书');
    }

    RandomAccessFile? raf;
    Map<String, LocalBookZipEntryIndex>? zipIndex;
    if (!recover) {
      raf = originalFile.openSync(mode: FileMode.read);
      try {
        zipIndex = _readCachedZipIndex(
          directory,
          indexModifiedMs: indexStat.modified.millisecondsSinceEpoch,
          originalLength: originalStat.size,
          originalModifiedMs: originalStat.modified.millisecondsSinceEpoch,
        );
        if (zipIndex == null) {
          final full = indexLocalBookArchiveEntries(raf);
          zipIndex = {
            for (final path in mediaEntries.values.toSet()) path: ?full[path],
          };
          _writeCachedZipIndex(
            directory,
            indexModifiedMs: indexStat.modified.millisecondsSinceEpoch,
            originalLength: originalStat.size,
            originalModifiedMs: originalStat.modified.millisecondsSinceEpoch,
            entries: zipIndex,
          );
        }
      } catch (_) {
        raf.closeSync();
        rethrow;
      }
    }

    return _WorkerBookSession._(
      directory: directory,
      indexModifiedMs: indexStat.modified.millisecondsSinceEpoch,
      originalModifiedMs: originalStat.modified.millisecondsSinceEpoch,
      originalLength: originalStat.size,
      recoverDamagedEpub: recover,
      mediaEntries: mediaEntries,
      raf: raf,
      zipIndex: zipIndex,
      cachedSizes: _readCachedMediaSizes(
        directory,
        indexStat.modified.millisecondsSinceEpoch,
      ),
    );
  }

  bool isFresh() {
    final indexStat = File('$directory/media.json').statSync();
    final originalStat = File('$directory/original').statSync();
    return indexStat.modified.millisecondsSinceEpoch == indexModifiedMs &&
        originalStat.modified.millisecondsSinceEpoch == originalModifiedMs &&
        originalStat.size == originalLength;
  }

  Map<String, Object> readBatch(List<String> names) {
    if (recoverDamagedEpub || raf == null || zipIndex == null) {
      final fallback = readLocalEpubImagesFromInput((
        directory: directory,
        names: names,
        original: LocalDocumentInput.file('$directory/original'),
      ));
      return {
        for (final entry in fallback.entries)
          entry.key: entry.value.bytes != null
              ? TransferableTypedData.fromList([entry.value.bytes!])
              : (entry.value.error ?? '原书插图无法读取'),
      };
    }

    final items = <String, Object>{};
    final fallbackNames = <String>[];
    final ordered = <({String name, LocalBookZipEntryIndex entry})>[];
    for (final name in names) {
      final path = mediaEntries[name];
      if (path == null) {
        items[name] = '原书中没有这张插图';
        continue;
      }
      final zipEntry = zipIndex![path];
      if (zipEntry == null ||
          zipEntry.isDirectory ||
          zipEntry.uncompressedSize > maxLocalEpubImageBytes) {
        items[name] = '原书插图无效或超过 ${maxLocalEpubImageBytes ~/ (1024 * 1024)} MiB';
        continue;
      }
      ordered.add((name: name, entry: zipEntry));
    }
    if (ordered.length > 1) {
      ordered.sort(
        (a, b) =>
            a.entry.localHeaderOffset.compareTo(b.entry.localHeaderOffset),
      );
    }
    for (final target in ordered) {
      final name = target.name;
      final zipEntry = target.entry;
      final hadOffset = zipEntry.dataOffset != null;
      try {
        final bytes = readIndexedLocalBookEntry(
          raf!,
          zipEntry,
          verifyCrc: false,
          maxEntryBytes: maxLocalEpubImageBytes,
        );
        if (!hadOffset && zipEntry.dataOffset != null) zipIndexDirty = true;
        items[name] = TransferableTypedData.fromList([bytes]);
      } on UnsupportedError {
        fallbackNames.add(name);
      } on FormatException {
        items[name] = '原书插图无法读取，请重新导入完整原书';
      } on FileSystemException {
        items[name] = '原书插图无法读取，请重新导入完整原书';
      }
    }

    if (fallbackNames.isNotEmpty) {
      final fallback = readLocalEpubImagesFromInput((
        directory: directory,
        names: fallbackNames,
        original: LocalDocumentInput.file('$directory/original'),
      ));
      for (final entry in fallback.entries) {
        items[entry.key] = entry.value.bytes != null
            ? TransferableTypedData.fromList([entry.value.bytes!])
            : (entry.value.error ?? '原书插图无法读取');
      }
    }
    return items;
  }

  _ChunkedWorkerProbeJob? prepareProbeJob({
    required int id,
    required List<String> names,
    required Map<String, List<int>> initialSizes,
    required bool warmOnly,
  }) {
    final missing = <({String name, LocalBookZipEntryIndex entry})>[];
    for (final name in names) {
      final hit = cachedSizes[name];
      if (hit != null) {
        if (!warmOnly) initialSizes[name] = hit;
      } else if (!recoverDamagedEpub && raf != null && zipIndex != null) {
        final path = mediaEntries[name];
        final zipEntry = path == null ? null : zipIndex![path];
        if (zipEntry != null) {
          missing.add((name: name, entry: zipEntry));
        }
      }
    }
    if (missing.isEmpty || recoverDamagedEpub || raf == null || zipIndex == null) {
      return null;
    }
    missing.sort(
      (a, b) => a.entry.localHeaderOffset.compareTo(b.entry.localHeaderOffset),
    );
    return _SessionProbeJob(
      id: id,
      session: this,
      items: missing,
      result: initialSizes,
      warmOnly: warmOnly,
    );
  }

  void flushZipIndexIfDirty() {
    if (!zipIndexDirty || zipIndex == null) return;
    zipIndexDirty = false;
    _writeCachedZipIndex(
      directory,
      indexModifiedMs: indexModifiedMs,
      originalLength: originalLength,
      originalModifiedMs: originalModifiedMs,
      entries: zipIndex!,
    );
  }

  void close() {
    flushZipIndexIfDirty();
    try {
      raf?.closeSync();
    } catch (_) {
      // Ignore close errors during session eviction.
    }
  }
}

void _replyAbortedBg(SendPort mainPort, Map message) {
  final op = message['op'] as String?;
  final id = message['id'] as int?;
  if (id == null) return;
  final warm = op == 'warm_sizes' || op == 'warm_sizes_input';
  mainPort.send(<String, Object?>{
    'id': id,
    'kind': warm ? 'warm' : 'sizes',
    if (!warm) 'sizes': const <String, List<int>>{},
  });
}

abstract class _ChunkedWorkerProbeJob {
  _ChunkedWorkerProbeJob({
    required this.id,
    required this.directory,
    required this.warmOnly,
  });

  final int id;
  final String directory;
  final bool warmOnly;

  bool step(int maxItems);
  void finish(SendPort mainPort);
  void abort(SendPort mainPort);
}

class _SessionProbeJob extends _ChunkedWorkerProbeJob {
  _SessionProbeJob({
    required super.id,
    required this.session,
    required this.items,
    required this.result,
    required super.warmOnly,
  }) : super(directory: session.directory);

  final _WorkerBookSession session;
  final List<({String name, LocalBookZipEntryIndex entry})> items;
  final Map<String, List<int>> result;
  int _cursor = 0;
  bool _dirtySizes = false;

  @override
  bool step(int maxItems) {
    final end = (_cursor + maxItems) < items.length
        ? (_cursor + maxItems)
        : items.length;
    final raf = session.raf;
    if (raf == null) return true;
    session.lastUsed = DateTime.now();
    for (; _cursor < end; _cursor++) {
      final item = items[_cursor];
      final hadOffset = item.entry.dataOffset != null;
      try {
        final dims = probeIndexedLocalBookImageSize(
          raf,
          item.entry,
          maxEntryBytes: maxLocalEpubImageBytes,
        );
        if (!hadOffset && item.entry.dataOffset != null) {
          session.zipIndexDirty = true;
        }
        if (dims != null) {
          final pair = [dims.width, dims.height];
          session.cachedSizes[item.name] = pair;
          if (!warmOnly) result[item.name] = pair;
          _dirtySizes = true;
        }
      } catch (_) {
        // Leave unprobed so caller can fall back if needed.
      }
    }
    return _cursor >= items.length;
  }

  void _persist() {
    if (_dirtySizes) {
      _dirtySizes = false;
      _writeCachedMediaSizes(
        session.directory,
        session.indexModifiedMs,
        session.cachedSizes,
      );
    }
    session.flushZipIndexIfDirty();
  }

  @override
  void finish(SendPort mainPort) {
    _persist();
    mainPort.send(<String, Object?>{
      'id': id,
      'kind': warmOnly ? 'warm' : 'sizes',
      if (!warmOnly) 'sizes': result,
    });
  }

  @override
  void abort(SendPort mainPort) {
    _persist();
    mainPort.send(<String, Object?>{
      'id': id,
      'kind': warmOnly ? 'warm' : 'sizes',
      if (!warmOnly) 'sizes': result,
    });
  }
}

class _LinkedProbeJob extends _ChunkedWorkerProbeJob {
  _LinkedProbeJob({
    required super.id,
    required super.directory,
    required this.indexModifiedMs,
    required this.streamLength,
    required this.cachedBook,
    required this.zipIndex,
    required this.buffer,
    required this.items,
    required this.result,
    required super.warmOnly,
  });

  final int indexModifiedMs;
  final int streamLength;
  final _LinkedBookIndexCache cachedBook;
  final Map<String, LocalBookZipEntryIndex> zipIndex;
  final LocalDocumentBuffer buffer;
  final List<({String name, LocalBookZipEntryIndex entry})> items;
  final Map<String, List<int>> result;
  int _cursor = 0;
  bool _dirtySizes = false;
  bool _dirtyOffsets = false;
  bool _closed = false;

  @override
  bool step(int maxItems) {
    if (_closed) return true;
    final end = (_cursor + maxItems) < items.length
        ? (_cursor + maxItems)
        : items.length;
    for (; _cursor < end; _cursor++) {
      final item = items[_cursor];
      final hadOffset = item.entry.dataOffset != null;
      try {
        final dims = probeIndexedLocalBookImageSizeFromStream(
          buffer.stream,
          item.entry,
          maxEntryBytes: maxLocalEpubImageBytes,
        );
        if (!hadOffset && item.entry.dataOffset != null) {
          _dirtyOffsets = true;
        }
        if (dims != null) {
          final pair = [dims.width, dims.height];
          cachedBook.cachedSizes[item.name] = pair;
          if (!warmOnly) result[item.name] = pair;
          _dirtySizes = true;
        }
      } catch (_) {
        // Leave unprobed for caller fallback.
      }
    }
    return _cursor >= items.length;
  }

  void _closeAndPersist() {
    if (!_closed) {
      _closed = true;
      buffer.close();
    }
    if (_dirtySizes) {
      _dirtySizes = false;
      _writeCachedMediaSizes(
        directory,
        indexModifiedMs,
        cachedBook.cachedSizes,
      );
    }
    if (_dirtyOffsets) {
      _dirtyOffsets = false;
      _writeCachedZipIndex(
        directory,
        indexModifiedMs: indexModifiedMs,
        originalLength: streamLength,
        entries: zipIndex,
      );
    }
  }

  @override
  void finish(SendPort mainPort) {
    _closeAndPersist();
    mainPort.send(<String, Object?>{
      'id': id,
      'kind': warmOnly ? 'warm' : 'sizes',
      if (!warmOnly) 'sizes': result,
    });
  }

  @override
  void abort(SendPort mainPort) {
    _closeAndPersist();
    mainPort.send(<String, Object?>{
      'id': id,
      'kind': warmOnly ? 'warm' : 'sizes',
      if (!warmOnly) 'sizes': result,
    });
  }
}

_ChunkedWorkerProbeJob? _prepareLinkedProbeJob({
  required int id,
  required String directory,
  required List<String>? names,
  required LocalDocumentInput original,
  required Map<String, _LinkedBookIndexCache> cache,
  required bool warmOnly,
  required SendPort mainPort,
}) {
  final result = <String, List<int>>{};
  try {
    final indexFile = File('$directory/media.json');
    final indexStat = indexFile.statSync();
    if (indexStat.type == FileSystemEntityType.notFound ||
        indexStat.size > 4 * 1024 * 1024) {
      mainPort.send(<String, Object?>{
        'id': id,
        'kind': warmOnly ? 'warm' : 'sizes',
        if (!warmOnly) 'sizes': result,
      });
      return null;
    }
    final indexModifiedMs = indexStat.modified.millisecondsSinceEpoch;
    final cachedBook = _loadLinkedBookMeta(
      directory: directory,
      indexFile: indexFile,
      indexModifiedMs: indexModifiedMs,
      cache: cache,
    );
    final targets = names ?? cachedBook.mediaEntries.keys.toList();
    final missingNames = <String>[];
    for (final name in targets) {
      final hit = cachedBook.cachedSizes[name];
      if (hit != null) {
        if (!warmOnly) result[name] = hit;
      } else {
        missingNames.add(name);
      }
    }
    if (missingNames.isEmpty || cachedBook.recoverDamagedEpub) {
      mainPort.send(<String, Object?>{
        'id': id,
        'kind': warmOnly ? 'warm' : 'sizes',
        if (!warmOnly) 'sizes': result,
      });
      return null;
    }
    final buffer = original.open();
    try {
      final streamLength = buffer.stream.totalLength;
      var zipIndex =
          cachedBook.zipIndexFor(streamLength) ??
          _readCachedZipIndex(
            directory,
            indexModifiedMs: indexModifiedMs,
            originalLength: streamLength,
          );
      if (zipIndex != null) {
        cachedBook.rememberZipIndex(streamLength, zipIndex);
      } else {
        final full = indexLocalBookArchiveFromStream(buffer.stream);
        zipIndex = {
          for (final p in cachedBook.mediaEntries.values.toSet()) p: ?full[p],
        };
        cachedBook.rememberZipIndex(streamLength, zipIndex);
        _writeCachedZipIndex(
          directory,
          indexModifiedMs: indexModifiedMs,
          originalLength: streamLength,
          entries: zipIndex,
        );
      }
      final items = <({String name, LocalBookZipEntryIndex entry})>[];
      for (final name in missingNames) {
        final path = cachedBook.mediaEntries[name];
        final zipEntry = path == null ? null : zipIndex[path];
        if (zipEntry != null) {
          items.add((name: name, entry: zipEntry));
        }
      }
      if (items.isEmpty) {
        buffer.close();
        mainPort.send(<String, Object?>{
          'id': id,
          'kind': warmOnly ? 'warm' : 'sizes',
          if (!warmOnly) 'sizes': result,
        });
        return null;
      }
      items.sort(
        (a, b) =>
            a.entry.localHeaderOffset.compareTo(b.entry.localHeaderOffset),
      );
      return _LinkedProbeJob(
        id: id,
        directory: directory,
        indexModifiedMs: indexModifiedMs,
        streamLength: streamLength,
        cachedBook: cachedBook,
        zipIndex: zipIndex,
        buffer: buffer,
        items: items,
        result: result,
        warmOnly: warmOnly,
      );
    } catch (_) {
      buffer.close();
      rethrow;
    }
  } catch (_) {
    mainPort.send(<String, Object?>{
      'id': id,
      'kind': warmOnly ? 'warm' : 'sizes',
      if (!warmOnly) 'sizes': result,
    });
    return null;
  }
}

/// Runs off the UI isolate. The index points only into this book's retained
/// original, never to external paths or remote resources.
Uint8List readLocalEpubImage(({String directory, String name}) request) {
  return readLocalEpubImageFromFile((
    directory: request.directory,
    name: request.name,
    original: '${request.directory}/original',
  ));
}

Uint8List readLocalEpubImageFromFile(
  ({String directory, String name, String original}) request,
) => readLocalEpubImageFromInput((
  directory: request.directory,
  name: request.name,
  original: LocalDocumentInput.file(request.original),
));

Uint8List readLocalEpubImageFromInput(
  ({String directory, String name, LocalDocumentInput original}) request,
) {
  final result = readLocalEpubImagesFromInput((
    directory: request.directory,
    names: [request.name],
    original: request.original,
  ))[request.name]!;
  if (result.bytes case final bytes?) return bytes;
  throw FormatException(result.error ?? '原书插图无法读取');
}

/// Reads at most four cold images with one index read and archive open. Owned
/// encoded bytes leave the worker before the input mapping/lease is released.
Map<String, LocalBookImageResult> readLocalEpubImagesFromInput(
  ({String directory, List<String> names, LocalDocumentInput original}) request,
) => _readLocalEpubImagesFromInputCached(
  directory: request.directory,
  names: request.names,
  original: request.original,
);

Map<String, LocalBookImageResult> _readLocalEpubImagesFromInputCached({
  required String directory,
  required List<String> names,
  required LocalDocumentInput original,
  Map<String, _LinkedBookIndexCache>? cache,
}) {
  if (names.isEmpty) return {};
  if (names.length > 4) {
    throw const FormatException('本地插图批次过大');
  }
  final indexFile = File('$directory/media.json');
  final indexStat = indexFile.statSync();
  if (indexStat.type == FileSystemEntityType.notFound ||
      indexStat.size > 4 * 1024 * 1024) {
    throw const FormatException('本地插图索引无效');
  }
  final indexModifiedMs = indexStat.modified.millisecondsSinceEpoch;
  final cachedBook = _loadLinkedBookMeta(
    directory: directory,
    indexFile: indexFile,
    indexModifiedMs: indexModifiedMs,
    cache: cache,
  );
  final entries = cachedBook.mediaEntries;
  final results = <String, LocalBookImageResult>{};
  final paths = <String, String>{};
  for (final name in names) {
    final path = entries[name];
    if (path != null) {
      paths[name] = path;
    } else {
      results[name] = const LocalBookImageResult.failure('原书中没有这张插图');
    }
  }
  if (paths.isEmpty) return results;
  final buffer = original.open();
  try {
    final recover = cachedBook.recoverDamagedEpub;
    final fallbackPaths = <String, String>{};
    if (!recover) {
      final streamLength = buffer.stream.totalLength;
      var fromCache = false;
      var zipIndex = cachedBook.zipIndexFor(streamLength);
      if (zipIndex != null) {
        fromCache = true;
      } else {
        zipIndex = _readCachedZipIndex(
          directory,
          indexModifiedMs: indexModifiedMs,
          originalLength: streamLength,
        );
        if (zipIndex != null) {
          fromCache = true;
          cachedBook.rememberZipIndex(streamLength, zipIndex);
        } else {
          final full = indexLocalBookArchiveFromStream(buffer.stream);
          zipIndex = {
            for (final p in entries.values.toSet()) p: ?full[p],
          };
          cachedBook.rememberZipIndex(streamLength, zipIndex);
          _writeCachedZipIndex(
            directory,
            indexModifiedMs: indexModifiedMs,
            originalLength: streamLength,
            entries: zipIndex,
          );
        }
      }
      var rescanNeeded = false;
      var zipIndexDirty = false;
      final ordered = <({String name, String path, LocalBookZipEntryIndex entry})>[];
      for (final entry in paths.entries) {
        final name = entry.key, path = entry.value;
        final zipEntry = zipIndex[path];
        if (zipEntry == null ||
            zipEntry.isDirectory ||
            zipEntry.uncompressedSize > maxLocalEpubImageBytes) {
          if (fromCache && zipEntry == null) {
            rescanNeeded = true;
            break;
          }
          results[name] = LocalBookImageResult.failure(
            '原书插图无效或超过 ${maxLocalEpubImageBytes ~/ (1024 * 1024)} MiB',
          );
          continue;
        }
        ordered.add((name: name, path: path, entry: zipEntry));
      }
      if (!rescanNeeded && ordered.length > 1) {
        ordered.sort(
          (a, b) =>
              a.entry.localHeaderOffset.compareTo(b.entry.localHeaderOffset),
        );
      }
      if (!rescanNeeded) {
        for (final target in ordered) {
          final name = target.name, path = target.path, zipEntry = target.entry;
          final hadOffset = zipEntry.dataOffset != null;
          try {
            final bytes = readIndexedLocalBookEntryFromStream(
              buffer.stream,
              zipEntry,
              verifyCrc: false,
              maxEntryBytes: maxLocalEpubImageBytes,
            );
            if (!hadOffset && zipEntry.dataOffset != null) {
              zipIndexDirty = true;
            }
            results[name] = LocalBookImageResult.success(bytes);
          } on UnsupportedError {
            fallbackPaths[name] = path;
          } on LocalBookArchiveCorruption {
            if (fromCache) {
              rescanNeeded = true;
              break;
            }
            results[name] = const LocalBookImageResult.failure(
              '原书插图无法读取，请重新导入完整原书',
            );
          } on FormatException {
            results[name] = const LocalBookImageResult.failure(
              '原书插图无法读取，请重新导入完整原书',
            );
          }
        }
      }
      if (rescanNeeded) {
        _deleteCachedZipIndex(directory);
        final full = indexLocalBookArchiveFromStream(buffer.stream);
        zipIndex = {
          for (final p in entries.values.toSet()) p: ?full[p],
        };
        cachedBook.rememberZipIndex(streamLength, zipIndex);
        zipIndexDirty = true;
        fallbackPaths.clear();
        final rescanned =
            <({String name, String path, LocalBookZipEntryIndex entry})>[];
        for (final entry in paths.entries) {
          final name = entry.key, path = entry.value;
          final zipEntry = zipIndex[path];
          if (zipEntry == null ||
              zipEntry.isDirectory ||
              zipEntry.uncompressedSize > maxLocalEpubImageBytes) {
            results[name] = LocalBookImageResult.failure(
              '原书插图无效或超过 ${maxLocalEpubImageBytes ~/ (1024 * 1024)} MiB',
            );
            continue;
          }
          rescanned.add((name: name, path: path, entry: zipEntry));
        }
        if (rescanned.length > 1) {
          rescanned.sort(
            (a, b) =>
                a.entry.localHeaderOffset.compareTo(b.entry.localHeaderOffset),
          );
        }
        for (final target in rescanned) {
          final name = target.name, path = target.path, zipEntry = target.entry;
          try {
            final bytes = readIndexedLocalBookEntryFromStream(
              buffer.stream,
              zipEntry,
              verifyCrc: false,
              maxEntryBytes: maxLocalEpubImageBytes,
            );
            results[name] = LocalBookImageResult.success(bytes);
          } on UnsupportedError {
            fallbackPaths[name] = path;
          } on FormatException {
            results[name] = const LocalBookImageResult.failure(
              '原书插图无法读取，请重新导入完整原书',
            );
          }
        }
      }
      if (zipIndexDirty) {
        if (cache != null && !rescanNeeded) {
          // Keep hot page-turn reads zero-write; worker flushes lazily on idle/close.
          cachedBook.zipIndexDirty = true;
        } else {
          _writeCachedZipIndex(
            directory,
            indexModifiedMs: indexModifiedMs,
            originalLength: streamLength,
            entries: zipIndex,
          );
          cachedBook.zipIndexDirty = false;
        }
      }
    } else {
      fallbackPaths.addAll(paths);
    }
    if (fallbackPaths.isNotEmpty) {
      buffer.stream.setPosition(0);
      final archive = recover
          ? readLocalBookArchiveForRecovery(
              buffer.stream,
              maxSize: maxExpandedLocalEpubBytes,
              allowLargeMedia: true,
            ).archive
          : readLocalBookArchive(
              buffer.stream,
              maxSize: maxExpandedLocalEpubBytes,
              allowLargeMedia: true,
            );
      for (final entry in fallbackPaths.entries) {
        final name = entry.key, path = entry.value;
        try {
          final image = archive.findFile(path);
          if (image == null ||
              !image.isFile ||
              image.size > maxLocalEpubImageBytes) {
            results[name] = LocalBookImageResult.failure(
              '原书插图无效或超过 ${maxLocalEpubImageBytes ~/ (1024 * 1024)} MiB',
            );
            continue;
          }
          final bytes = readLocalBookArchiveEntry(image, verifyCrc: false);
          results[name] = LocalBookImageResult.success(
            Uint8List.fromList(bytes),
          );
        } on ArchiveException {
          results[name] = const LocalBookImageResult.failure(
            '原书插图无法读取，请重新导入完整原书',
          );
        } on FormatException {
          results[name] = const LocalBookImageResult.failure(
            '原书插图无法读取，请重新导入完整原书',
          );
        }
      }
    }
    return results;
  } on ArchiveException {
    throw const FormatException('原书插图无法读取，请重新导入完整原书');
  } finally {
    buffer.close();
  }
}

({int width, int height})? _probeLocalFileHeader(File file) {
  RandomAccessFile? raf;
  try {
    final length = file.lengthSync();
    if (length <= 0 || length > maxLocalEpubImageBytes) return null;
    raf = file.openSync(mode: FileMode.read);
    for (final cap in const [16384, 65536]) {
      final toRead = length < cap ? length : cap;
      raf.setPositionSync(0);
      final slice = raf.readSync(toRead);
      final dims = probeImageDimensionsFromHeader(slice);
      if (dims != null || toRead == length) return dims;
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    try {
      raf?.closeSync();
    } catch (_) {}
  }
}
/// Probes dimensions for an entire chapter's local images from a direct/SAF
/// [LocalDocumentInput] in a single central-directory open, with persistent
/// disk caching in `media_sizes.json`.
Map<String, ({int width, int height})> probeLocalEpubImageSizesFromInput(
  ({String directory, List<String> names, LocalDocumentInput original}) request,
) => _probeLocalEpubImageSizesFromInputCached(
  directory: request.directory,
  names: request.names,
  original: request.original,
);

Map<String, ({int width, int height})> _probeLocalEpubImageSizesFromInputCached({
  required String directory,
  required List<String> names,
  required LocalDocumentInput original,
  Map<String, _LinkedBookIndexCache>? cache,
}) {
  if (names.isEmpty) return {};
  final indexFile = File('$directory/media.json');
  final indexStat = indexFile.statSync();
  if (indexStat.type == FileSystemEntityType.notFound ||
      indexStat.size > 4 * 1024 * 1024) {
    return {};
  }
  final indexModifiedMs = indexStat.modified.millisecondsSinceEpoch;
  final cached = _readCachedMediaSizes(directory, indexModifiedMs);
  final result = <String, ({int width, int height})>{};
  final missing = <String>[];
  for (final name in names) {
    final hit = cached[name];
    if (hit != null) {
      result[name] = (width: hit[0], height: hit[1]);
    } else {
      missing.add(name);
    }
  }
  if (missing.isEmpty) return result;

  final cachedBook = _loadLinkedBookMeta(
    directory: directory,
    indexFile: indexFile,
    indexModifiedMs: indexModifiedMs,
    cache: cache,
  );
  if (cachedBook.recoverDamagedEpub) return result;
  final entries = cachedBook.mediaEntries;
  final paths = <String, String>{};
  for (final name in missing) {
    final path = entries[name];
    if (path != null) paths[name] = path;
  }
  if (paths.isEmpty) return result;

  final buffer = original.open();
  var dirty = false;
  try {
    final streamLength = buffer.stream.totalLength;
    var zipIndex =
        cachedBook.zipIndexFor(streamLength) ??
        _readCachedZipIndex(
          directory,
          indexModifiedMs: indexModifiedMs,
          originalLength: streamLength,
        );
    if (zipIndex != null) {
      cachedBook.rememberZipIndex(streamLength, zipIndex);
    } else {
      final full = indexLocalBookArchiveFromStream(buffer.stream);
      zipIndex = {
        for (final p in entries.values.toSet()) p: ?full[p],
      };
      cachedBook.rememberZipIndex(streamLength, zipIndex);
      _writeCachedZipIndex(
        directory,
        indexModifiedMs: indexModifiedMs,
        originalLength: streamLength,
        entries: zipIndex,
      );
    }
    var dirtyOffsets = false;
    final ordered = <({String name, LocalBookZipEntryIndex entry})>[];
    for (final entry in paths.entries) {
      final zipEntry = zipIndex[entry.value];
      if (zipEntry != null) {
        ordered.add((name: entry.key, entry: zipEntry));
      }
    }
    if (ordered.length > 1) {
      ordered.sort(
        (a, b) =>
            a.entry.localHeaderOffset.compareTo(b.entry.localHeaderOffset),
      );
    }
    for (final item in ordered) {
      final hadOffset = item.entry.dataOffset != null;
      try {
        final dims = probeIndexedLocalBookImageSizeFromStream(
          buffer.stream,
          item.entry,
          maxEntryBytes: maxLocalEpubImageBytes,
        );
        if (!hadOffset && item.entry.dataOffset != null) {
          dirtyOffsets = true;
        }
        if (dims != null) {
          result[item.name] = dims;
          cached[item.name] = [dims.width, dims.height];
          dirty = true;
        }
      } catch (_) {
        // Leave unprobed for caller fallback.
      }
    }
    if (dirtyOffsets) {
      _writeCachedZipIndex(
        directory,
        indexModifiedMs: indexModifiedMs,
        originalLength: streamLength,
        entries: zipIndex,
      );
    }
  } catch (_) {
    // Return partial probed results; caller falls back for the rest.
  } finally {
    buffer.close();
  }
  if (dirty) {
    _writeCachedMediaSizes(directory, indexModifiedMs, cached);
  }
  return result;
}

class _LinkedBookIndexCache {
  _LinkedBookIndexCache({
    required this.directory,
    required this.indexModifiedMs,
    required this.recoverDamagedEpub,
    required this.mediaEntries,
    required this.cachedSizes,
  });

  final String directory;
  final int indexModifiedMs;
  final bool recoverDamagedEpub;
  final Map<String, String> mediaEntries;
  final Map<String, List<int>> cachedSizes;
  int? _streamLength;
  Map<String, LocalBookZipEntryIndex>? _zipIndex;
  bool zipIndexDirty = false;

  Map<String, LocalBookZipEntryIndex>? zipIndexFor(int streamLength) =>
      _streamLength == streamLength ? _zipIndex : null;

  void rememberZipIndex(
    int streamLength,
    Map<String, LocalBookZipEntryIndex> index,
  ) {
    _streamLength = streamLength;
    _zipIndex = index;
  }

  void flushZipIndexIfDirty() {
    if (!zipIndexDirty || _zipIndex == null || _streamLength == null) return;
    zipIndexDirty = false;
    _writeCachedZipIndex(
      directory,
      indexModifiedMs: indexModifiedMs,
      originalLength: _streamLength!,
      entries: _zipIndex!,
    );
  }
}

_LinkedBookIndexCache _loadLinkedBookMeta({
  required String directory,
  required File indexFile,
  required int indexModifiedMs,
  Map<String, _LinkedBookIndexCache>? cache,
}) {
  final existing = cache?[directory];
  if (existing != null && existing.indexModifiedMs == indexModifiedMs) {
    cache!.remove(directory);
    cache[directory] = existing;
    return existing;
  }
  final decoded = jsonDecode(indexFile.readAsStringSync());
  if (decoded is! Map ||
      decoded['version'] != 1 ||
      decoded['entries'] is! Map) {
    throw const FormatException('本地插图索引无效');
  }
  final rawEntries = decoded['entries'] as Map;
  final mediaEntries = <String, String>{};
  for (final entry in rawEntries.entries) {
    if (entry.key is String && entry.value is String) {
      mediaEntries[entry.key as String] = entry.value as String;
    }
  }
  final next = _LinkedBookIndexCache(
    directory: directory,
    indexModifiedMs: indexModifiedMs,
    recoverDamagedEpub: decoded['recoverDamagedEpub'] == true,
    mediaEntries: mediaEntries,
    cachedSizes: _readCachedMediaSizes(directory, indexModifiedMs),
  );
  if (cache != null) {
    cache.remove(directory);
    cache[directory] = next;
    while (cache.length > 4) {
      cache.remove(cache.keys.first)?.flushZipIndexIfDirty();
    }
  }
  return next;
}

Map<String, LocalBookZipEntryIndex>? _readCachedZipIndex(
  String directory, {
  required int indexModifiedMs,
  required int originalLength,
  int? originalModifiedMs,
}) {
  try {
    final file = File('$directory/media_zip_index.json');
    if (!file.existsSync() || file.lengthSync() > 8 * 1024 * 1024) return null;
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is! Map ||
        decoded['v'] != 1 ||
        decoded['im'] != indexModifiedMs ||
        decoded['ol'] != originalLength ||
        (originalModifiedMs != null && decoded['om'] != originalModifiedMs) ||
        decoded['e'] is! Map) {
      return null;
    }
    final result = <String, LocalBookZipEntryIndex>{};
    for (final entry in (decoded['e'] as Map).entries) {
      final path = entry.key;
      final raw = entry.value;
      if (path is! String || raw is! List || raw.length < 6) continue;
      final offset = raw[0];
      final comp = raw[1];
      final uncomp = raw[2];
      final method = raw[3];
      final crc = raw[4];
      final flags = raw[5];
      if (offset is! int ||
          comp is! int ||
          uncomp is! int ||
          method is! int ||
          crc is! int ||
          flags is! int ||
          offset < 0 ||
          comp < 0 ||
          uncomp < 0) {
        continue;
      }
      final rawDataOffset = raw.length >= 7 ? raw[6] : null;
      final dataOffset =
          rawDataOffset is int && rawDataOffset >= offset + 30
              ? rawDataOffset
              : null;
      result[path] = LocalBookZipEntryIndex(
        filename: path,
        localHeaderOffset: offset,
        compressedSize: comp,
        uncompressedSize: uncomp,
        compressionMethod: method,
        crc32: crc,
        generalPurposeBitFlag: flags,
        isSymbolicLink: false,
        dataOffset: dataOffset,
      );
    }
    return result.isEmpty ? null : result;
  } catch (_) {
    return null;
  }
}

void _writeCachedZipIndex(
  String directory, {
  required int indexModifiedMs,
  required int originalLength,
  int? originalModifiedMs,
  required Map<String, LocalBookZipEntryIndex> entries,
}) {
  if (entries.isEmpty) return;
  try {
    final encoded = <String, List<int>>{
      for (final e in entries.entries)
        if (!e.value.isDirectory && !e.value.isSymbolicLink)
          e.key: [
            e.value.localHeaderOffset,
            e.value.compressedSize,
            e.value.uncompressedSize,
            e.value.compressionMethod,
            e.value.crc32,
            e.value.generalPurposeBitFlag,
            if (e.value.dataOffset != null) e.value.dataOffset!,
          ],
    };
    if (encoded.isEmpty) return;
    final tmp = File('$directory/media_zip_index.json.tmp');
    final target = File('$directory/media_zip_index.json');
    tmp.writeAsStringSync(
      jsonEncode(<String, Object?>{
        'v': 1,
        'im': indexModifiedMs,
        'ol': originalLength,
        'om': ?originalModifiedMs,
        'e': encoded,
      }),
    );
    tmp.renameSync(target.path);
  } catch (_) {
    // Disk cache write failures are non-fatal.
  }
}

void _deleteCachedZipIndex(String directory) {
  try {
    final file = File('$directory/media_zip_index.json');
    if (file.existsSync()) file.deleteSync();
  } catch (_) {}
}

Map<String, List<int>> _readCachedMediaSizes(
  String directory,
  int indexModifiedMs,
) {
  final result = <String, List<int>>{};
  try {
    final file = File('$directory/media_sizes.json');
    if (!file.existsSync() || file.lengthSync() > 4 * 1024 * 1024) {
      return result;
    }
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is! Map ||
        decoded['version'] != 1 ||
        decoded['indexModifiedMs'] != indexModifiedMs ||
        decoded['sizes'] is! Map) {
      return result;
    }
    for (final entry in (decoded['sizes'] as Map).entries) {
      final key = entry.key;
      final val = entry.value;
      if (key is String && val is List && val.length == 2) {
        final w = val[0], h = val[1];
        if (w is int && h is int && w > 0 && h > 0) {
          result[key] = [w, h];
        }
      }
    }
  } catch (_) {
    // Corrupted cache is ignored and regenerated lazily.
  }
  return result;
}

void _writeCachedMediaSizes(
  String directory,
  int indexModifiedMs,
  Map<String, List<int>> sizes,
) {
  try {
    final tmp = File('$directory/media_sizes.json.tmp');
    final target = File('$directory/media_sizes.json');
    tmp.writeAsStringSync(
      jsonEncode(<String, Object?>{
        'version': 1,
        'indexModifiedMs': indexModifiedMs,
        'sizes': sizes,
      }),
    );
    tmp.renameSync(target.path);
  } catch (_) {
    // Disk cache write failures are non-fatal.
  }
}

/// Writes pre-probed image dimensions during EPUB import so first open resolves
/// chapter pagination from `media_sizes.json` in < 1 ms without cold probing.
void writeCachedMediaSizesForImport({
  required String directory,
  required int indexModifiedMs,
  required Map<String, ({int width, int height})> sizes,
}) {
  if (sizes.isEmpty) return;
  _writeCachedMediaSizes(directory, indexModifiedMs, {
    for (final e in sizes.entries) e.key: [e.value.width, e.value.height],
  });
}

/// Writes ZIP central-directory entry offsets during EPUB import so first cold
/// image read skips central-directory scanning.
void writeCachedZipIndexForImport({
  required String directory,
  required int indexModifiedMs,
  required int originalLength,
  int? originalModifiedMs,
  required Map<String, LocalBookZipEntryIndex> entries,
}) {
  _writeCachedZipIndex(
    directory,
    indexModifiedMs: indexModifiedMs,
    originalLength: originalLength,
    originalModifiedMs: originalModifiedMs,
    entries: entries,
  );
}
