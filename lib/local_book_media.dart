import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'local_epub_media.dart';
import 'local_book_import_issues.dart';

export 'local_epub_media.dart'
    show
        LocalBookImageResult,
        LocalMediaCancelToken,
        LocalMediaCancelledException;

/// Portable, narrowly scoped references; imported books never access arbitrary
/// file:// paths or send their illustration paths to the remote API.
class LocalBookMedia {
  static Directory? _root;
  static int _revisionClock = 0, _rootRevision = 0;
  static final _revisions = <int, int>{};

  static Directory? get root => _root;

  /// A library reload starts a new source generation. Bind its batch resolver
  /// after this assignment, so a previous store cannot read a new library.
  static set root(Directory? value) {
    _root = value;
    _rootRevision = ++_revisionClock;
    _revisions.clear();
    _covers.clear();
    _coverPending.clear();
    _coverFilePaths.clear();
    final droppedCovers = List<_QueuedCoverRead>.of(_coverQueue);
    _coverQueue.clear();
    for (final job in droppedCovers) {
      if (!job.completer.isCompleted) {
        job.completer.completeError(const FormatException('书库已重载'));
      }
    }
    final droppedSlots = List<_QueuedCoverSlot>.of(_coverSlotQueue);
    _coverSlotQueue.clear();
    for (final slot in droppedSlots) {
      if (!slot.granted.isCompleted) {
        slot.granted.completeError(const FormatException('书库已重载'));
      }
    }
    final droppedFastSlots = List<_QueuedCoverSlot>.of(_fastCoverSlotQueue);
    _fastCoverSlotQueue.clear();
    for (final slot in droppedFastSlots) {
      if (!slot.granted.isCompleted) {
        slot.granted.completeError(const FormatException('书库已重载'));
      }
    }
    final dropped = Map<String, Completer<Uint8List>>.of(_coalesceQueue);
    _coalesceQueue.clear();
    _coalesceScheduled = false;
    for (final completer in dropped.values) {
      if (!completer.isCompleted) {
        completer.completeError(const FormatException('书库已重载'));
      }
    }
    _pending.clear();
    _promotedPending.clear();
    _sizePending.clear();
    _warmedBooks.clear();
    _archiveOnlyMedia.clear();
    _coverBytes = 0;
    externalImages = null;
    externalImagesPriority = null;
    externalImageSizes = null;
    externalWarmSizes = null;
    importWarnings = null;
    LocalEpubMediaWorker.shared.evictAll();
  }

  /// Bound to the active store, like the existing operation-scoped media reader.
  static LocalBookImportWarningAccess? importWarnings;

  static Future<Uint8List>? Function(int id, String name)? externalImage;

  /// A store can read up to four names under one operation-scoped original
  /// lease. Null retains the managed-file and legacy single-reader paths.
  static Future<Map<String, LocalBookImageResult>>? Function(
    int id,
    List<String> names,
  )?
  externalImages;

  /// Priority-aware & cancellable variant of [externalImages] used by the store
  /// to let urgent visible-page reads preempt background prefetching.
  static Future<Map<String, LocalBookImageResult>>? Function(
    int id,
    List<String> names, {
    required bool urgent,
    LocalMediaCancelToken? cancelToken,
  })?
  externalImagesPriority;
  /// Optional batch header-only dimension probe for direct/external original
  /// inputs. Returning null for a book falls through to [LocalEpubMediaWorker].
  static Future<Map<String, ({int width, int height})>>? Function(
    int id,
    List<String> names,
  )?
  externalImageSizes;
  static Future<void>? Function(int id)? externalWarmSizes;
  static final _pending = <String, Future<Uint8List>>{};
  static final _promotedPending = <String>{};
  static final _sizePending =
      <String, Future<({int width, int height})?>>{};
  static final _warmedBooks = <int, int>{};
  static final _archiveOnlyMedia = <int, bool>{};
  static final _coalesceQueue = <String, Completer<Uint8List>>{};
  static bool _coalesceScheduled = false;
  static const _maxCoverBytes = 32 * 1024 * 1024;
  static const _maxCoverEntries = 320;
  static const _maxCoverPathEntries = 512;
  // Separate lanes so multi-MB uncached original/EPUB reads never block
  // already-generated compact WebP thumbnails.
  static const _maxConcurrentFastCoverReads = 4;
  static const _maxConcurrentCoverReads = 3;
  static final _covers = <String, _LocalCoverEntry>{};
  static final _coverFilePaths = <String, String?>{};
  static final _coverPending = <String, Future<Uint8List>>{};
  static final _coverQueue = <_QueuedCoverRead>[];
  static final _coverSlotQueue = <_QueuedCoverSlot>[];
  static final _fastCoverSlotQueue = <_QueuedCoverSlot>[];
  static int _activeCoverReads = 0;
  static int _activeFastCoverReads = 0;
  static int _coverBytes = 0;

  @visibleForTesting
  static int get cachedCoverBytes => _coverBytes;
  @visibleForTesting
  static int get cachedCoverEntries => _covers.length;

  static _LocalCoverEntry? _touch(String? url) {
    final entry = _covers.remove(url);
    if (entry != null) _covers[url!] = entry;
    return entry;
  }

  static Uint8List? peek(String? url) => _touch(url)?.bytes;

  /// Releases retained encoded cover byte buffers under OS memory pressure;
  /// decoded textures stay in ImageCache and file paths stay warm.
  static void trimCoversForMemoryPressure() {
    _covers.clear();
    _coverBytes = 0;
  }

  /// Reader caches tag local bytes/headers with this generation. Late work from
  /// an evicted source must not populate a newly relinked book's cache.
  static int revisionOf(String url) =>
      _revisions[int.tryParse(Uri.tryParse(url)?.host ?? '')] ?? _rootRevision;

  static void evict(int bookId) {
    if (_revisions.length >= 2048 && !_revisions.containsKey(bookId)) {
      _rootRevision = ++_revisionClock;
      _revisions.clear();
    }
    _revisions[bookId] = ++_revisionClock;
    bool belongs(String url) => Uri.tryParse(url)?.host == '$bookId';
    for (final url in _covers.keys.where(belongs).toList()) {
      _coverBytes -= _covers.remove(url)!.bytes.length;
    }
    _coverPending.removeWhere((url, _) => belongs(url));
    _coverFilePaths.removeWhere((url, _) => belongs(url));
    for (var i = _coverQueue.length - 1; i >= 0; i--) {
      if (belongs(_coverQueue[i].source)) {
        final dropped = _coverQueue.removeAt(i);
        if (!dropped.completer.isCompleted) {
          dropped.completer.completeError(const LocalMediaCancelledException());
        }
      }
    }
    for (var i = _coverSlotQueue.length - 1; i >= 0; i--) {
      if (belongs(_coverSlotQueue[i].source)) {
        final dropped = _coverSlotQueue.removeAt(i);
        if (!dropped.granted.isCompleted) {
          dropped.granted.completeError(const LocalMediaCancelledException());
        }
      }
    }
    for (var i = _fastCoverSlotQueue.length - 1; i >= 0; i--) {
      if (belongs(_fastCoverSlotQueue[i].source)) {
        final dropped = _fastCoverSlotQueue.removeAt(i);
        if (!dropped.granted.isCompleted) {
          dropped.granted.completeError(const LocalMediaCancelledException());
        }
      }
    }
    _pending.removeWhere((url, _) => belongs(url));
    _promotedPending.removeWhere(belongs);
    _sizePending.removeWhere((url, _) => belongs(url));
    _warmedBooks.remove(bookId);
    _archiveOnlyMedia.remove(bookId);
    if (_root case final dir?) {
      LocalEpubMediaWorker.shared.evictDirectory('${dir.path}/$bookId');
    }
  }

  /// Triggers a low-priority background sweep of unprobed image headers for
  /// [bookId] once per book revision, so jumping to any unread chapter in
  /// paged mode resolves image dimensions from `media_sizes.json` in < 1 ms.
  static void warmBookSizes(int bookId) {
    final directory = root;
    if (directory == null) return;
    final rev = _revisions[bookId] ?? _rootRevision;
    if (_warmedBooks[bookId] == rev) return;
    _warmedBooks[bookId] = rev;
    final external = externalWarmSizes?.call(bookId);
    unawaited(
      (external ??
              LocalEpubMediaWorker.shared.warmBookSizes(
                '${directory.path}/$bookId',
              ))
          .catchError((Object _) {
            if (_warmedBooks[bookId] == rev) _warmedBooks.remove(bookId);
          }),
    );
  }

  static bool valid(Uri uri) =>
      uri.scheme == 'wenku-local' &&
      (int.tryParse(uri.host) ?? 0) >= 0x60000000 &&
      (int.tryParse(uri.host) ?? 0) <= 0x7fffffff &&
      uri.userInfo.isEmpty &&
      !uri.hasPort &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      RegExp(
        r'^/(cover|cover-custom-[0-9]+|img-[0-9]+)\.(png|jpg|jpeg|webp|gif)$',
      ).hasMatch(uri.path);

  static Future<Uint8List> load(String source) {
    if (_touch(source) case final entry?) return entry.future;
    if (Uri.tryParse(source)?.path.startsWith('/cover.') == true) {
      return loadCover(source);
    }
    return _loadSource(source);
  }
  /// Fast header-only dimension probe for local EPUB images. Returns only
  /// entries whose headers were parsed cleanly; callers fall back to [loadBatch]
  /// for any missing entries.
    static Future<Map<String, ({int width, int height})>> probeSizes(
      Iterable<String> sources,
  ) async {
    final directory = root;
    if (directory == null) return const {};
    final sizeReader = externalImageSizes;
    final result = <String, ({int width, int height})>{};
    final joinPending = <String, Future<({int width, int height})?>>{};
    final groups = <int, Map<String, String>>{};
    final completers = <String, Completer<({int width, int height})?>>{};
    for (final source in sources.toSet()) {
      final uri = Uri.tryParse(source);
      if (uri == null || !valid(uri)) continue;
      if (_sizePending[source] case final existing?) {
        joinPending[source] = existing;
        continue;
      }
      final completer = Completer<({int width, int height})?>();
      _sizePending[source] = completer.future;
      completers[source] = completer;
      final bookId = int.parse(uri.host);
      (groups[bookId] ??= {})[uri.path.substring(1)] = source;
    }
    await Future.wait([
      ...joinPending.entries.map((entry) async {
        final dims = await entry.value;
        if (dims != null) result[entry.key] = dims;
      }),
      ...groups.entries.map((group) async {
        try {
          final names = group.value.keys.toList();
          final external = sizeReader?.call(group.key, names);
          final probed = external != null
              ? await external
              : await LocalEpubMediaWorker.shared.probeImageSizes(
                  '${directory.path}/${group.key}',
                  names,
                );
          for (final entry in group.value.entries) {
            final url = entry.value;
            final dims = probed[entry.key];
            if (dims != null) result[url] = dims;
            final c = completers[url];
            if (c != null && !c.isCompleted) c.complete(dims);
            if (identical(_sizePending[url], c?.future)) {
              _sizePending.remove(url);
            }
          }
        } catch (_) {
          // Fall back silently to full-image loadBatch when probing fails.
          for (final url in group.value.values) {
            final c = completers[url];
            if (c != null && !c.isCompleted) c.complete(null);
            if (identical(_sizePending[url], c?.future)) {
              _sizePending.remove(url);
            }
          }
        }
      }),
    ]);
    return result;
}
  /// Coalesces single-image and batch readers. At most four same-book archive
  /// misses share one worker/lease; a broken image fails only its own future.
  static Map<String, Future<Uint8List>> loadBatch(
    Iterable<String> sources, {
    bool urgent = true,
    LocalMediaCancelToken? cancelToken,
  }) {
    final result = <String, Future<Uint8List>>{};
    final groups = <int, Map<String, Completer<Uint8List>>>{};
    final directory = root;
    final batchReader = externalImages,
        priorityBatchReader = externalImagesPriority,
        singleReader = externalImage;
    for (final source in sources.toSet()) {
      if (_touch(source) case final cached?) {
        result[source] = cached.future;
        continue;
      }
      if (_pending[source] case final pending?) {
        // Another caller joined this in-flight read; do not cancel it if the
        // original initiator's page scrolls away.
        _promotedPending.add(source);
        result[source] = pending;
        continue;
      }
      final uri = Uri.tryParse(source);
      if (directory == null || uri == null || !valid(uri)) {
        result[source] = Future.error(const FormatException('本地插图地址无效'));
        continue;
      }
      if (uri.path.startsWith('/cover.')) {
        result[source] = loadCover(source);
        continue;
      }
      final completer = Completer<Uint8List>();
      late final Future<Uint8List> future;
      future = completer.future.whenComplete(() {
        if (identical(_pending[source], future)) {
          _pending.remove(source);
          _promotedPending.remove(source);
        }
      });
      _pending[source] = future;
      result[source] = future;
      (groups[int.parse(uri.host)] ??= {})[source] = completer;
    }
    for (final group in groups.entries) {
      unawaited(() async {
        final entries = group.value.entries.toList();
        for (var start = 0; start < entries.length; start += 4) {
          final chunk = entries.skip(start).take(4).toList();
          final chunkSources = chunk.map((entry) => entry.key).toList();
          final chunkToken = cancelToken == null
              ? null
              : LocalMediaCancelToken();
          cancelToken?.onCancel(() {
            if (chunkToken != null &&
                !chunkSources.any(_promotedPending.contains)) {
              chunkToken.cancel();
            }
          });
          if (chunkToken?.isCancelled == true) {
            for (final entry in chunk) {
              if (!entry.value.isCompleted) {
                entry.value.completeError(const LocalMediaCancelledException());
              }
            }
            continue;
          }
          try {
            final values = await _readBatch(
              directory!,
              group.key,
              chunkSources,
              batchReader,
              priorityBatchReader,
              singleReader,
              urgent: urgent,
              cancelToken: chunkToken,
            );
            for (final entry in chunk) {
              if (entry.value.isCompleted) continue;
              final name = Uri.parse(entry.key).path.substring(1);
              final image = values.images[name];
              if (values.failures[name] case final failure?) {
                entry.value.completeError(failure.$1, failure.$2);
              } else if (image?.bytes case final bytes?) {
                entry.value.complete(bytes);
              } else {
                entry.value.completeError(
                  FormatException(image?.error ?? '原书中没有这张插图'),
                );
              }
            }
          } catch (error, stack) {
            for (final entry in chunk) {
              if (!entry.value.isCompleted) {
                entry.value.completeError(error, stack);
              }
            }
          }
        }
      }());
    }
    return result;
  }

  static Future<bool> _isArchiveOnlyMedia(int id, String directory) async {
    if (_archiveOnlyMedia[id] case final cached?) return cached;
    final hasIndex = await File('$directory/media.json').exists();
    _archiveOnlyMedia[id] = hasIndex;
    return hasIndex;
  }

  static Future<_LocalImageBatch> _readBatch(
    Directory root,
    int id,
    List<String> sources,
    Future<Map<String, LocalBookImageResult>>? Function(int, List<String>)?
    batchReader,
    Future<Map<String, LocalBookImageResult>>? Function(
      int,
      List<String>, {
      required bool urgent,
      LocalMediaCancelToken? cancelToken,
    })?
    priorityBatchReader,
    Future<Uint8List>? Function(int, String)? singleReader, {
    bool urgent = true,
    LocalMediaCancelToken? cancelToken,
  }) async {
    final directory = '${root.path}/$id';
    final result = <String, LocalBookImageResult>{};
    final failures = <String, (Object, StackTrace)>{};
    _LocalImageBatch resolved() => _LocalImageBatch(result, failures);
    final names = sources
        .map((source) => Uri.parse(source).path.substring(1))
        .toList();
    final missingNames = <String>{};
    final archiveOnly = await _isArchiveOnlyMedia(id, directory);
    final diskChecks = <String>[];
    for (final name in names) {
      if (archiveOnly && !name.startsWith('cover')) {
        // EPUB non-cover illustrations are never extracted as loose files;
        // skip main-isolate File.exists() syscalls.
        missingNames.add(name);
      } else {
        diskChecks.add(name);
      }
    }
    if (diskChecks.isNotEmpty) {
      await Future.wait(
        diskChecks.map((name) async {
          final file = File('$directory/$name');
          try {
            if (!await file.exists()) {
              missingNames.add(name);
              return;
            }
            if (await file.length() > maxLocalEpubImageBytes) {
              result[name] = const LocalBookImageResult.failure('本地插图过大');
            } else {
              result[name] = LocalBookImageResult.success(
                await file.readAsBytes(),
              );
            }
          } on FileSystemException catch (error, stack) {
            failures[name] = (error, stack);
          }
        }),
      );
    }
    final missing = names.where(missingNames.contains).toList();
    if (missing.isEmpty) return resolved();
    try {
      final batch =
          priorityBatchReader?.call(
            id,
            missing,
            urgent: urgent,
            cancelToken: cancelToken,
          ) ??
          batchReader?.call(id, missing);
      if (batch != null) {
        result.addAll(await batch);
        return resolved();
      }
    } catch (error, stack) {
      for (final name in missing) {
        failures[name] = (error, stack);
      }
      return resolved();
    }
    final archived = <String>[];
    await Future.wait(
      missing.map((name) async {
        try {
          final image = singleReader?.call(id, name);
          if (image == null) {
            archived.add(name);
            return;
          }
          result[name] = LocalBookImageResult.success(await image);
        } catch (error, stack) {
          failures[name] = (error, stack);
        }
      }),
    );
    if (archived.isNotEmpty) {
      try {
        result.addAll(
          await LocalEpubMediaWorker.shared.readImages(
            directory,
            archived,
            urgent: urgent,
            cancelToken: cancelToken,
          ),
        );
      } catch (error, stack) {
        for (final name in archived) {
          failures[name] = (error, stack);
        }
      }
    }
    return resolved();
  }

  static Future<Uint8List> _loadSource(String source) {
    if (_pending[source] case final future?) {
      _promotedPending.add(source);
      return future;
    }
    final uri = Uri.tryParse(source);
    if (root == null || uri == null || !valid(uri)) {
      return Future.error(const FormatException('本地插图地址无效'));
    }
    if (uri.path.startsWith('/cover.')) {
      late final Future<Uint8List> future;
      future = _read(source).whenComplete(() {
        if (identical(_pending[source], future)) _pending.remove(source);
      });
      _pending[source] = future;
      return future;
    }
    final completer = Completer<Uint8List>();
    late final Future<Uint8List> future;
    future = completer.future.whenComplete(() {
      if (identical(_pending[source], future)) _pending.remove(source);
    });
    _pending[source] = future;
    _coalesceQueue[source] = completer;
    if (!_coalesceScheduled) {
      _coalesceScheduled = true;
      scheduleMicrotask(_flushCoalesceQueue);
    }
    return future;
  }

  static void _flushCoalesceQueue() {
    _coalesceScheduled = false;
    if (_coalesceQueue.isEmpty) return;
    final queued = Map<String, Completer<Uint8List>>.of(_coalesceQueue);
    _coalesceQueue.clear();
    final directory = root;
    if (directory == null) {
      for (final completer in queued.values) {
        if (!completer.isCompleted) {
          completer.completeError(const FormatException('本地插图地址无效'));
        }
      }
      return;
    }
    final batchReader = externalImages,
        priorityBatchReader = externalImagesPriority,
        singleReader = externalImage;
    final groups = <int, Map<String, Completer<Uint8List>>>{};
    for (final entry in queued.entries) {
      final uri = Uri.tryParse(entry.key);
      if (uri == null || !valid(uri)) {
        if (!entry.value.isCompleted) {
          entry.value.completeError(const FormatException('本地插图地址无效'));
        }
        continue;
      }
      (groups[int.parse(uri.host)] ??= {})[entry.key] = entry.value;
    }
    for (final group in groups.entries) {
      unawaited(() async {
        final entries = group.value.entries.toList();
        for (var start = 0; start < entries.length; start += 4) {
          final chunk = entries.skip(start).take(4).toList();
          try {
            final values = await _readBatch(
              directory,
              group.key,
              chunk.map((entry) => entry.key).toList(),
              batchReader,
              priorityBatchReader,
              singleReader,
            );
            for (final entry in chunk) {
              if (entry.value.isCompleted) continue;
              final name = Uri.parse(entry.key).path.substring(1);
              final image = values.images[name];
              if (values.failures[name] case final failure?) {
                entry.value.completeError(failure.$1, failure.$2);
              } else if (image?.bytes case final bytes?) {
                entry.value.complete(bytes);
              } else {
                entry.value.completeError(
                  FormatException(image?.error ?? '原书中没有这张插图'),
                );
              }
            }
          } catch (error, stack) {
            for (final entry in chunk) {
              if (!entry.value.isCompleted) {
                entry.value.completeError(error, stack);
              }
            }
          }
        }
      }());
    }
  }

  /// Older EPUBs can use img-N.jpg as their cover. Cache by role, not filename;
  /// otherwise every reader return rereads/redecodes it and restarts arrival.
  /// Uncached misses flow through a concurrency-capped LIFO queue so fast
  /// scrolling does not flood disk/EPUB ZIP handles or spike GC pauses.
  static Future<Uint8List> loadCover(String source, {bool scheduled = true}) {
    if (!scheduled) return _loadSource(source);
    if (_touch(source) case final entry?) return entry.future;
    if (_coverPending[source] case final future?) {
      for (var i = _coverQueue.length - 1; i >= 0; i--) {
        if (_coverQueue[i].source == source) {
          final job = _coverQueue.removeAt(i);
          _coverQueue.add(job);
          break;
        }
      }
      return future;
    }
    final uri = Uri.tryParse(source);
    if (root == null || uri == null || !valid(uri)) {
      return Future.error(const FormatException('本地插图地址无效'));
    }
    final completer = Completer<Uint8List>();
    late final Future<Uint8List> future;
    future = completer.future
        .then((bytes) {
          // An import/relink may evict the source while its old read completes.
          if (identical(_coverPending[source], future)) {
            _rememberCover(source, bytes, future);
          }
          return bytes;
        })
        .whenComplete(() {
          if (identical(_coverPending[source], future)) {
            _coverPending.remove(source);
          }
        });
    _coverPending[source] = future;
    _coverQueue.add(_QueuedCoverRead(source, completer));
    _pumpCoverQueue();
    return future;
  }

  static void forgetCoverFilePath(String source) {
    _coverFilePaths.remove(source);
  }

  /// Resolves an on-disk loose cover file path so Flutter's image decoder can
  /// open it directly via `ImmutableBuffer.fromFilePath` without allocating or
  /// copying multi-MB `Uint8List` buffers on the Dart UI heap.
  static Future<String?> resolveCoverFilePath(String source) async {
    final directory = root;
    final uri = Uri.tryParse(source);
    if (directory == null || uri == null || !valid(uri)) return null;
    if (_coverFilePaths.containsKey(source)) {
      final hit = _coverFilePaths.remove(source);
      _coverFilePaths[source] = hit;
      return hit;
    }
    final generation = revisionOf(source);
    final path = '${directory.path}/${uri.host}${uri.path}';
    final file = File(path);
    String? resolved;
    try {
      if (await file.exists()) {
        final length = await file.length();
        if (length > 0 && length <= maxLocalEpubImageBytes) {
          resolved = path;
        }
      }
    } on FileSystemException {
      return null;
    }
    if (identical(root, directory) && revisionOf(source) == generation) {
      _coverFilePaths.remove(source);
      while (_coverFilePaths.length >= _maxCoverPathEntries) {
        _coverFilePaths.remove(_coverFilePaths.keys.first);
      }
      _coverFilePaths[source] = resolved;
    }
    return resolved;
  }

  /// Runs a cover decode under a LIFO concurrency cap. Set [fast] to true for
  /// compact WebP disk thumbnails so they get a dedicated 4-slot lane that is
  /// never blocked behind slow multi-MB original/EPUB reads (2-slot lane).
  /// If [token] is cancelled while waiting in the queue (e.g., tile scrolled
  /// off-screen), the slot is immediately dequeued without running [task].
  static Future<T> withCoverReadSlot<T>(
    String source,
    Future<T> Function() task, {
    CoverReadToken? token,
    bool fast = false,
  }) async {
    if (token != null && token._cancelled) {
      return Completer<T>().future;
    }
    if (fast) {
      if (_activeFastCoverReads < _maxConcurrentFastCoverReads) {
        _activeFastCoverReads++;
        if (token != null) {
          token._started = true;
          token._onCancel = null;
        }
      } else {
        final slot = _QueuedCoverSlot(source, Completer<void>(), token: token);
        if (token != null) {
          token._onCancel = () {
            _fastCoverSlotQueue.remove(slot);
          };
        }
        _fastCoverSlotQueue.add(slot);
        await slot.granted.future;
      }
      try {
        return await task();
      } finally {
        _activeFastCoverReads--;
        _pumpFastCoverQueue();
      }
    }
    if (_activeCoverReads < _maxConcurrentCoverReads) {
      _activeCoverReads++;
      if (token != null) {
        token._started = true;
        token._onCancel = null;
      }
    } else {
      final slot = _QueuedCoverSlot(source, Completer<void>(), token: token);
      if (token != null) {
        token._onCancel = () {
          _coverSlotQueue.remove(slot);
        };
      }
      _coverSlotQueue.add(slot);
      await slot.granted.future;
    }
    try {
      return await task();
    } finally {
      _activeCoverReads--;
      _pumpCoverQueue();
    }
  }

  static void _pumpFastCoverQueue() {
    while (_activeFastCoverReads < _maxConcurrentFastCoverReads &&
        _fastCoverSlotQueue.isNotEmpty) {
      final slot = _fastCoverSlotQueue.removeLast();
      if (slot.granted.isCompleted || slot.token?._cancelled == true) {
        continue;
      }
      if (slot.token != null) {
        slot.token!._started = true;
        slot.token!._onCancel = null;
      }
      _activeFastCoverReads++;
      slot.granted.complete();
    }
  }

  static void _pumpCoverQueue() {
    while (_activeCoverReads < _maxConcurrentCoverReads) {
      if (_coverSlotQueue.isNotEmpty) {
        final slot = _coverSlotQueue.removeLast();
        if (slot.granted.isCompleted || slot.token?._cancelled == true) {
          continue;
        }
        if (slot.token != null) {
          slot.token!._started = true;
          slot.token!._onCancel = null;
        }
        _activeCoverReads++;
        slot.granted.complete();
        continue;
      }
      if (_coverQueue.isEmpty) break;
      final job = _coverQueue.removeLast();
      if (job.completer.isCompleted) continue;
      if (_touch(job.source) case final cached?) {
        job.completer.complete(cached.bytes);
        continue;
      }
      _activeCoverReads++;
      unawaited(
        _loadSource(job.source)
            .then((bytes) {
              if (!job.completer.isCompleted) job.completer.complete(bytes);
            }, onError: (Object error, StackTrace stack) {
              if (!job.completer.isCompleted) {
                job.completer.completeError(error, stack);
              }
            })
            .whenComplete(() {
              _activeCoverReads--;
              _pumpCoverQueue();
            }),
      );
    }
  }

  static void _rememberCover(
    String source,
    Uint8List bytes,
    Future<Uint8List> future,
  ) {
    final previous = _covers.remove(source);
    if (previous != null) _coverBytes -= previous.bytes.length;
    // Large original images can still be opened, without retaining a completed
    // future that bypasses the encoded-cache budget.
    if (bytes.length > _maxCoverBytes) return;
    while (_covers.isNotEmpty &&
        (_coverBytes + bytes.length > _maxCoverBytes ||
            _covers.length >= _maxCoverEntries)) {
      final key = _covers.keys.first;
      _coverBytes -= _covers.remove(key)!.bytes.length;
    }
    _covers[source] = _LocalCoverEntry(bytes, future);
    _coverBytes += bytes.length;
  }

  static Future<Uint8List> _read(String source) async {
    final uri = Uri.parse(source);
    if (root == null || !valid(uri)) throw const FormatException('本地插图地址无效');
    final directory = '${root!.path}/${uri.host}';
    final reader = externalImage;
    final file = File('$directory${uri.path}');
    final Uint8List bytes;
    if (await file.exists()) {
      if (await file.length() > maxLocalEpubImageBytes) {
        throw const FormatException('本地插图过大');
      }
      bytes = await file.readAsBytes();
    } else {
      bytes =
          await (reader?.call(int.parse(uri.host), uri.path.substring(1)) ??
              LocalEpubMediaWorker.shared.readImage(
                directory,
                uri.path.substring(1),
              ));
    }
    return bytes;
  }
}

class _LocalImageBatch {
  const _LocalImageBatch(this.images, this.failures);
  final Map<String, LocalBookImageResult> images;
  final Map<String, (Object, StackTrace)> failures;
}

class _LocalCoverEntry {
  const _LocalCoverEntry(this.bytes, this.future);
  final Uint8List bytes;
  final Future<Uint8List> future;
}

class _QueuedCoverRead {
  const _QueuedCoverRead(this.source, this.completer);
  final String source;
  final Completer<Uint8List> completer;
}

/// Cancellation token for queued cover reads that leave the viewport before
/// acquiring a decode slot.
class CoverReadToken {
  bool _started = false;
  bool _cancelled = false;
  void Function()? _onCancel;

  bool get started => _started;
  bool get cancelled => _cancelled;

  bool cancelPending() {
    if (_cancelled) return false;
    _cancelled = true;
    // A running thumbnail read can finish, but must not start an original
    // decode for a tile that has already left the viewport.
    if (_started) return false;
    final cancel = _onCancel;
    _onCancel = null;
    cancel?.call();
    return true;
  }

  /// Revives a cancelled token when a previously off-screen card becomes
  /// visible again and re-attaches to the same in-flight image stream.
  void revive() {
    if (_started) _cancelled = false;
  }

  /// Rearms the token for a fallback decode slot (e.g., thumbnail miss ->
  /// original read) while preserving off-screen cancellation.
  bool rearmForFallback() {
    if (_cancelled) return false;
    _started = false;
    _onCancel = null;
    return true;
  }
}

class _QueuedCoverSlot {
  const _QueuedCoverSlot(this.source, this.granted, {this.token});
  final String source;
  final Completer<void> granted;
  final CoverReadToken? token;
}
