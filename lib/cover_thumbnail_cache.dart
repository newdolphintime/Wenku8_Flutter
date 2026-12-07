import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

class _PendingThumbJob {
  _PendingThumbJob({
    required this.key,
    this.sourcePath,
    this.sourceBytes,
    this.resolveSourcePath,
  });

  final String key;
  final String? sourcePath;
  final Uint8List? sourceBytes;
  final Future<String?> Function()? resolveSourcePath;
}

/// Manages startup-warmed cover metadata and idle-only compact WebP disk
/// thumbnails so scroll hot paths perform O(1) synchronous lookups with zero
/// per-tile stat/hash/encode overhead.
abstract final class CoverThumbnailCache {
  static const _channel = MethodChannel('org.mewx.wenku8/cover_thumbnail');
  static const _maxGlowEntries = 512;
  static const _maxThumbEntries = 1000;
  static const _maxPendingThumbJobs = 128;
  static const _maxPendingThumbBytes = 12 * 1024 * 1024;
  static const _maxInlineThumbSourceBytes = 4 * 1024 * 1024;
  static const _rootDirBackoffs = <Duration>[
    Duration(seconds: 2),
    Duration(seconds: 8),
    Duration(seconds: 30),
  ];
  // 272px covers 3-column grids (~243px) and list rows (~171px) at full
  // sharpness while halving WebP decode & GPU texture upload area vs 384px.
  static const thumbMaxWidth = 272;
  static const _thumbQuality = 85;
  static const _idleEncodeDelay = Duration(milliseconds: 1200);
  static const _nextEncodeDelay = Duration(milliseconds: 90);

  static Future<Directory>? _rootDirFuture;
  static String? _thumbDirPath;
  static Future<void>? _warmFuture;
  static int _rootDirFailures = 0;

  // Glow color index (retained for Coverflow aura).
  static final _glowColors = <String, int>{};
  static bool _glowDirty = false;
  static bool _glowWriting = false;
  static Timer? _glowTimer;

  // Compact disk thumbnail index: key -> relative filename ("<hash>.webp").
  static final _thumbs = <String, String>{};
  static final _pendingThumbs = <String, _PendingThumbJob>{};
  static int _pendingThumbBytes = 0;
  static final _staleThumbFiles = <String>[];
  static bool _thumbDirty = false;
  static bool _thumbWriting = false;
  static bool _thumbEncoding = false;
  static bool _encoderUnavailable = false;
  static Timer? _thumbFlushTimer;
  static Timer? _thumbEncodeTimer;
  static DateTime? _thumbReadyAt;

  static final _scrollOwners = <Object>{};
  static final scrollingListenable = ValueNotifier<bool>(false);

  static bool get scrolling => _scrollOwners.isNotEmpty;

  static String _entryKey(int bookId, String url, int revision) =>
      '$bookId|$url|$revision';

  /// Fast deterministic 64-bit FNV-1a hex filename (no crypto/sha256).
  static String _thumbFilename(String key) {
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    for (var i = 0; i < key.length; i++) {
      final c = key.codeUnitAt(i);
      h1 = ((h1 ^ c) * 0x01000193) & 0xFFFFFFFF;
      h2 = ((h2 ^ (c + i)) * 0x01000193) & 0xFFFFFFFF;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}'
        '${h2.toRadixString(16).padLeft(8, '0')}.webp';
  }

  static Future<Directory> _rootDir() {
    final existing = _rootDirFuture;
    if (existing != null) return existing;
    late final Future<Directory> future;
    future = () async {
      try {
        final support = await getApplicationSupportDirectory();
        final dir = await Directory(
          '${support.path}/grid-covers-v3',
        ).create(recursive: true);
        final thumbs = Directory('${dir.path}/thumbs_v3');
        await thumbs.create(recursive: true);
        await _migrateTempCacheIfNeeded(dir, thumbs);
        _thumbDirPath = thumbs.path;
        return dir;
      } catch (_) {
        if (identical(_rootDirFuture, future)) {
          _rootDirFuture = null;
        }
        rethrow;
      }
    }();
    _rootDirFuture = future;
    return future;
  }

  /// One-time migration from the old temp cache (`cache/grid-covers-v2`) to
  /// persistent app support storage so OS/OEM cache cleaners do not wipe
  /// baked cover thumbnails between launches.
  static Future<void> _migrateTempCacheIfNeeded(
    Directory targetDir,
    Directory targetThumbs,
  ) async {
    try {
      final temp = await getTemporaryDirectory();
      final legacyRoot = Directory('${temp.path}/grid-covers-v2');
      if (!await legacyRoot.exists()) return;
      final targetIndex = File('${targetDir.path}/thumbs_index_v3.json');
      final legacyIndex = File('${legacyRoot.path}/thumbs_index_v3.json');
      if (!await targetIndex.exists() && await legacyIndex.exists()) {
        final legacyThumbs = Directory('${legacyRoot.path}/thumbs_v3');
        if (await legacyThumbs.exists()) {
          var movedDir = false;
          try {
            if (await targetThumbs.exists() &&
                await targetThumbs.list().isEmpty) {
              await targetThumbs.delete();
              await legacyThumbs.rename(targetThumbs.path);
              movedDir = true;
            }
          } catch (_) {
            if (!await targetThumbs.exists()) {
              await targetThumbs.create(recursive: true);
            }
          }
          if (!movedDir) {
            await for (final entity in legacyThumbs.list()) {
              if (entity is! File) continue;
              final name = entity.uri.pathSegments.last;
              final dest = File('${targetThumbs.path}/$name');
              if (!await dest.exists()) {
                try {
                  await entity.rename(dest.path);
                } catch (_) {
                  await entity.copy(dest.path);
                }
              }
            }
          }
        }
        try {
          await legacyIndex.rename(targetIndex.path);
        } catch (_) {
          await legacyIndex.copy(targetIndex.path);
        }
      }
      final targetGlow = File('${targetDir.path}/glow_colors.json');
      final legacyGlow = File('${legacyRoot.path}/glow_colors.json');
      if (!await targetGlow.exists() && await legacyGlow.exists()) {
        try {
          await legacyGlow.rename(targetGlow.path);
        } catch (_) {
          await legacyGlow.copy(targetGlow.path);
        }
      }
      unawaited(legacyRoot.delete(recursive: true).catchError((Object _) => legacyRoot));
    } catch (_) {
      // Disposable cache; ignore best-effort migration failures.
    }
  }

  /// Loads persisted thumbnail and glow-color indexes into memory once at
  /// startup so scroll-time lookups hit synchronously on frame 0. Each index
  /// handles corruption independently and thumbnails load first.
  static Future<void> warmGlowColors() {
    final existing = _warmFuture;
    if (existing != null) return existing;
    late final Future<void> future;
    future = () async {
      final Directory dir;
      try {
        dir = await _rootDir();
      } catch (_) {
        if (identical(_warmFuture, future)) {
          _warmFuture = null;
        }
        return;
      }
      try {
        await _loadThumbIndex(File('${dir.path}/thumbs_index_v3.json'));
      } catch (_) {
        // Disposable cache; ignore corrupt or unavailable thumbnail index.
      }
      try {
        await _loadGlowIndex(File('${dir.path}/glow_colors.json'));
      } catch (_) {
        // Disposable cache; ignore corrupt or unavailable glow color index.
      }
      unawaited(_purgeLegacyThumbs(dir));
    }();
    _warmFuture = future;
    return future;
  }

  static Future<void> _purgeLegacyThumbs(Directory dir) async {
    try {
      for (final indexName in const [
        'thumbs_index.json',
        'thumbs_index_v2.json',
      ]) {
        final legacyIndex = File('${dir.path}/$indexName');
        if (await legacyIndex.exists()) await legacyIndex.delete();
      }
      for (final dirName in const ['thumbs', 'thumbs_v2']) {
        final legacyDir = Directory('${dir.path}/$dirName');
        if (await legacyDir.exists()) await legacyDir.delete(recursive: true);
      }
    } catch (_) {
      // Best-effort cleanup of disposable temp cache.
    }
  }

  static Future<void> _loadGlowIndex(File file) async {
    if (!await file.exists()) return;
    final raw = jsonDecode(await file.readAsString());
    if (raw is! Map) return;
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is String && value is int && !_glowColors.containsKey(key)) {
        _glowColors[key] = value;
      }
    }
    while (_glowColors.length > _maxGlowEntries) {
      _glowColors.remove(_glowColors.keys.first);
    }
  }

  static Future<void> _loadThumbIndex(File file) async {
    if (!await file.exists()) return;
    final raw = jsonDecode(await file.readAsString());
    if (raw is! Map) return;
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is String && value is String && !_thumbs.containsKey(key)) {
        _thumbs[key] = value;
      }
    }
    while (_thumbs.length > _maxThumbEntries) {
      final oldest = _thumbs.keys.first;
      final file = _thumbs.remove(oldest);
      if (file != null) _staleThumbFiles.add(file);
    }
  }

  // ---- Glow color cache ----

  static int? peekGlowColor(int bookId, String url, int revision) {
    final key = _entryKey(bookId, url, revision);
    final value = _glowColors.remove(key);
    if (value != null) _glowColors[key] = value;
    return value;
  }

  static void recordGlowColor(int bookId, String url, int revision, int argb) {
    final key = _entryKey(bookId, url, revision);
    if (_glowColors[key] == argb) return;
    _glowColors.remove(key);
    while (_glowColors.length >= _maxGlowEntries) {
      _glowColors.remove(_glowColors.keys.first);
    }
    _glowColors[key] = argb;
    _glowDirty = true;
    _scheduleGlowFlush();
  }

  // ---- Disk thumbnail cache ----

  /// O(1) synchronous check for whether a raw thumbnail key is indexed.
  static bool hasRawThumbnail(String rawKey) => _thumbs.containsKey(rawKey);

  /// O(1) synchronous memory lookup for an already-generated WebP thumbnail
  /// stored under an arbitrary cache key (e.g. baked typographic covers).
  static String? peekRawThumbnailPath(String rawKey) {
    final dirPath = _thumbDirPath;
    if (dirPath == null) return null;
    final name = _thumbs.remove(rawKey);
    if (name == null) return null;
    _thumbs[rawKey] = name;
    return '$dirPath/$name';
  }

  /// O(1) synchronous memory lookup for an already-generated WebP thumbnail.
  static String? peekThumbnailPath(int bookId, String url, int revision) =>
      peekRawThumbnailPath(_entryKey(bookId, url, revision));

  /// Drops an evicted or missing raw-key thumbnail file from the index.
  static void forgetRawThumbnail(String rawKey) {
    if (_thumbs.remove(rawKey) != null) {
      _thumbDirty = true;
      _scheduleThumbFlush();
    }
  }

  /// Drops an evicted or missing thumbnail file from the in-memory index.
  static void forgetThumbnail(int bookId, String url, int revision) =>
      forgetRawThumbnail(_entryKey(bookId, url, revision));

  static void _enqueuePendingThumb(String key, _PendingThumbJob job) {
    final bytesLen = job.sourceBytes?.length ?? 0;
    // Refresh recency so recently viewed items encode first when idle.
    final previous = _pendingThumbs.remove(key);
    if (previous != null) _pendingThumbBytes -= previous.sourceBytes?.length ?? 0;
    while (_pendingThumbs.isNotEmpty &&
        (_pendingThumbs.length >= _maxPendingThumbJobs ||
            _pendingThumbBytes + bytesLen > _maxPendingThumbBytes)) {
      final oldest = _pendingThumbs.remove(_pendingThumbs.keys.first);
      if (oldest != null) _pendingThumbBytes -= oldest.sourceBytes?.length ?? 0;
    }
    _pendingThumbs[key] = job;
    _pendingThumbBytes += bytesLen;
    if (!scrolling) _scheduleThumbEncode(_idleEncodeDelay);
  }

  /// Queues pre-rendered inline image bytes (e.g. baked typographic cover PNG)
  /// for idle background WebP persistence under [rawKey].
  static void scheduleRawThumbnail({
    required String rawKey,
    required Uint8List sourceBytes,
  }) {
    if (_encoderUnavailable ||
        sourceBytes.isEmpty ||
        sourceBytes.length > _maxInlineThumbSourceBytes ||
        _thumbs.containsKey(rawKey)) {
      return;
    }
    _enqueuePendingThumb(
      rawKey,
      _PendingThumbJob(key: rawKey, sourceBytes: sourceBytes),
    );
  }

  /// Queues a cover for idle background WebP downscaling. Never executes while
  /// scrolling is active.
  static void scheduleThumbnail({
    required int bookId,
    required String url,
    required int revision,
    String? sourcePath,
    Uint8List? sourceBytes,
    Future<String?> Function()? resolveSourcePath,
  }) {
    if (_encoderUnavailable) return;
    final inlineBytes = sourcePath == null &&
            sourceBytes != null &&
            sourceBytes.length <= _maxInlineThumbSourceBytes
        ? sourceBytes
        : null;
    if (sourcePath == null &&
        inlineBytes == null &&
        resolveSourcePath == null) {
      return;
    }
    final key = _entryKey(bookId, url, revision);
    if (_thumbs.containsKey(key)) return;
    _enqueuePendingThumb(
      key,
      _PendingThumbJob(
        key: key,
        sourcePath: sourcePath,
        sourceBytes: inlineBytes,
        resolveSourcePath: sourcePath == null ? resolveSourcePath : null,
      ),
    );
  }

  static void scrollActivity(Object owner, bool active) {
    final wasScrolling = scrolling;
    if (active) {
      if (!_scrollOwners.add(owner) || wasScrolling) return;
      _thumbReadyAt = null;
      _glowTimer?.cancel();
      _thumbFlushTimer?.cancel();
      _thumbEncodeTimer?.cancel();
      _thumbEncodeTimer = null;
    } else {
      if (!_scrollOwners.remove(owner)) return;
      if (!scrolling) {
        _thumbReadyAt = DateTime.now().add(_idleEncodeDelay);
        if (_glowDirty) _scheduleGlowFlush();
        if (_thumbDirty || _staleThumbFiles.isNotEmpty) _scheduleThumbFlush();
        if (_pendingThumbs.isNotEmpty && !_encoderUnavailable) {
          _scheduleThumbEncode(_idleEncodeDelay, reset: true);
        }
      }
    }
    final isScrolling = scrolling;
    if (isScrolling != wasScrolling) {
      scrollingListenable.value = isScrolling;
    }
  }

  static void _scheduleThumbEncode(Duration delay, {bool reset = false}) {
    if (_thumbEncoding || _encoderUnavailable || scrolling) return;
    if (_pendingThumbs.isEmpty) return;
    var effectiveDelay = delay;
    final readyAt = _thumbReadyAt;
    if (readyAt != null) {
      final remaining = readyAt.difference(DateTime.now());
      if (remaining > Duration.zero) {
        if (remaining > effectiveDelay) effectiveDelay = remaining;
      } else {
        _thumbReadyAt = null;
      }
    }
    if (!reset && _thumbEncodeTimer?.isActive == true) return;
    _thumbEncodeTimer?.cancel();
    _thumbEncodeTimer = Timer(effectiveDelay, () {
      _thumbEncodeTimer = null;
      _pumpThumbEncode();
    });
  }

  static Future<void> _pumpThumbEncode() async {
    if (_thumbEncoding || _encoderUnavailable || scrolling) return;
    if (_pendingThumbs.isEmpty) return;
    final readyAt = _thumbReadyAt;
    if (readyAt != null) {
      final remaining = readyAt.difference(DateTime.now());
      if (remaining > Duration.zero) {
        _scheduleThumbEncode(remaining, reset: true);
        return;
      }
      _thumbReadyAt = null;
    }
    _thumbEncoding = true;
    var nextDelay = _nextEncodeDelay;
    var allowReschedule = true;
    try {
      try {
        await _rootDir();
      } catch (_) {
        _rootDirFailures++;
        if (_rootDirFailures <= _rootDirBackoffs.length) {
          nextDelay = _rootDirBackoffs[_rootDirFailures - 1];
        } else {
          allowReschedule = false;
        }
        return;
      }
      final dirPath = _thumbDirPath;
      if (dirPath == null) {
        _rootDirFuture = null;
        _rootDirFailures++;
        if (_rootDirFailures <= _rootDirBackoffs.length) {
          nextDelay = _rootDirBackoffs[_rootDirFailures - 1];
        } else {
          allowReschedule = false;
        }
        return;
      }
      _rootDirFailures = 0;
      if (scrolling) return;
      final postReadyAt = _thumbReadyAt;
      if (postReadyAt != null && postReadyAt.isAfter(DateTime.now())) {
        return;
      }

      // LIFO: encode the most recently visible cover first.
      final key = _pendingThumbs.keys.last;
      final job = _pendingThumbs.remove(key);
      if (job != null) _pendingThumbBytes -= job.sourceBytes?.length ?? 0;
      if (job == null || _thumbs.containsKey(key)) return;

      var sourcePath = job.sourcePath;
      if (sourcePath == null && job.resolveSourcePath != null) {
        try {
          sourcePath = await job.resolveSourcePath!();
        } catch (_) {
          sourcePath = null;
        }
        if (scrolling ||
            (_thumbReadyAt != null &&
                _thumbReadyAt!.isAfter(DateTime.now()))) {
          if ((sourcePath != null || job.sourceBytes != null) &&
              !_thumbs.containsKey(key) &&
              !_pendingThumbs.containsKey(key)) {
            final requeuedBytes = sourcePath == null ? job.sourceBytes : null;
            final requeuedLen = requeuedBytes?.length ?? 0;
            while (_pendingThumbs.isNotEmpty &&
                (_pendingThumbs.length >= _maxPendingThumbJobs ||
                    _pendingThumbBytes + requeuedLen > _maxPendingThumbBytes)) {
              final oldest = _pendingThumbs.remove(_pendingThumbs.keys.first);
              if (oldest != null) {
                _pendingThumbBytes -= oldest.sourceBytes?.length ?? 0;
              }
            }
            _pendingThumbs[key] = _PendingThumbJob(
              key: key,
              sourcePath: sourcePath,
              sourceBytes: requeuedBytes,
            );
            _pendingThumbBytes += requeuedLen;
          }
          return;
        }
      }
      final sourceBytes = sourcePath == null ? job.sourceBytes : null;
      if (sourcePath == null && sourceBytes == null) return;

      final filename = _thumbFilename(key);
      final targetPath = '$dirPath/$filename';
      final targetFile = File(targetPath);
      final bool ok;
      if (await targetFile.exists() && await targetFile.length() > 0) {
        // Recover already-written WebP files whose index update didn't flush
        // before the previous process exited.
        ok = true;
      } else {
        ok =
            await _channel.invokeMethod<bool>('encodeThumbnail', {
              'sourcePath': sourcePath,
              'sourceBytes': sourceBytes,
              'targetPath': targetPath,
              'maxWidth': thumbMaxWidth,
              'quality': _thumbQuality,
            }) ??
            false;
      }
      if (ok) {
        _thumbs.remove(key);
        while (_thumbs.length >= _maxThumbEntries) {
          final oldestKey = _thumbs.keys.first;
          final oldestFile = _thumbs.remove(oldestKey);
          if (oldestFile != null && oldestFile != filename) {
            _staleThumbFiles.add(oldestFile);
          }
        }
        _thumbs[key] = filename;
        _thumbDirty = true;
        _scheduleThumbFlush();
      }
    } on MissingPluginException {
      _encoderUnavailable = true;
      _pendingThumbs.clear();
      _pendingThumbBytes = 0;
    } catch (_) {
      // Disposable cache; ignore transient encode failures.
    } finally {
      _thumbEncoding = false;
      if (allowReschedule &&
          !scrolling &&
          !_encoderUnavailable &&
          _pendingThumbs.isNotEmpty) {
        _scheduleThumbEncode(nextDelay, reset: true);
      }
    }
  }

  /// Persists any pending thumbnail/glow indexes immediately (e.g. on app
  /// background/lifecycle pause) so encoded WebP files stay indexed across launches.
  static Future<void> flushPendingWrites() async {
    _glowTimer?.cancel();
    _glowTimer = null;
    _thumbFlushTimer?.cancel();
    _thumbFlushTimer = null;
    await Future.wait([
      _flushGlow(force: true),
      _flushThumbs(force: true),
    ]);
  }

  static void _scheduleGlowFlush() {
    _glowTimer?.cancel();
    if (!scrolling && _glowDirty) {
      _glowTimer = Timer(const Duration(milliseconds: 1200), _flushGlow);
    }
  }

  static Future<void> _flushGlow({bool force = false}) async {
    if (_glowWriting || !_glowDirty || (!force && scrolling)) return;
    _glowWriting = true;
    _glowDirty = false;
    final snapshot = Map<String, int>.of(_glowColors);
    try {
      final dir = await _rootDir();
      final target = File('${dir.path}/glow_colors.json');
      final stage = File('${target.path}.tmp');
      await stage.writeAsString(jsonEncode(snapshot));
      await stage.rename(target.path);
    } catch (_) {
      // Disposable cache; ignore write failures.
    } finally {
      _glowWriting = false;
      if (_glowDirty && !scrolling) _scheduleGlowFlush();
    }
  }

  static void _scheduleThumbFlush() {
    _thumbFlushTimer?.cancel();
    if (!scrolling && (_thumbDirty || _staleThumbFiles.isNotEmpty)) {
      _thumbFlushTimer = Timer(const Duration(milliseconds: 1400), _flushThumbs);
    }
  }

  static Future<void> _flushThumbs({bool force = false}) async {
    if (_thumbWriting || (!force && scrolling)) return;
    if (!_thumbDirty && _staleThumbFiles.isEmpty) return;
    _thumbWriting = true;
    final writeIndex = _thumbDirty;
    _thumbDirty = false;
    final snapshot = writeIndex ? Map<String, String>.of(_thumbs) : null;
    final toDelete = List<String>.of(_staleThumbFiles);
    _staleThumbFiles.clear();
    try {
      final dir = await _rootDir();
      if (snapshot != null) {
        final target = File('${dir.path}/thumbs_index_v3.json');
        final stage = File('${target.path}.tmp');
        await stage.writeAsString(jsonEncode(snapshot));
        await stage.rename(target.path);
      }
      final dirPath = _thumbDirPath;
      if (dirPath != null && toDelete.isNotEmpty) {
        for (final name in toDelete) {
          if (_thumbs.values.contains(name)) continue;
          try {
            final file = File('$dirPath/$name');
            if (await file.exists()) await file.delete();
          } catch (_) {}
        }
      }
    } catch (_) {
      // Disposable cache; ignore write failures.
    } finally {
      _thumbWriting = false;
      if (!scrolling && (_thumbDirty || _staleThumbFiles.isNotEmpty)) {
        _scheduleThumbFlush();
      }
    }
  }
}

/// Holds the cover read concurrency slot until the first decoded frame exists,
/// while Flutter's Image widget remains owner of the codec and frame disposal.
class FirstFrameCoverCodec implements ui.Codec {
  FirstFrameCoverCodec(this.codec, this.first);
  final ui.Codec codec;
  ui.FrameInfo? first;

  @override
  int get frameCount => codec.frameCount;

  @override
  int get repetitionCount => codec.repetitionCount;

  @override
  Future<ui.FrameInfo> getNextFrame() {
    final frame = first;
    first = null;
    return frame == null ? codec.getNextFrame() : Future.value(frame);
  }

  @override
  void dispose() {
    first?.image.dispose();
    first = null;
    codec.dispose();
  }
}

/// Tracks drag and ballistic activity so cache flushes wait until scroll ends.
class CoverScrollWorkGuard extends StatefulWidget {
  const CoverScrollWorkGuard({super.key, required this.child});
  final Widget child;

  @override
  State<CoverScrollWorkGuard> createState() => _CoverScrollWorkGuardState();
}

class _CoverScrollWorkGuardState extends State<CoverScrollWorkGuard> {
  @override
  void dispose() {
    CoverThumbnailCache.scrollActivity(this, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: (event) {
          if (event.metrics.axis == Axis.vertical) {
            if (event is ScrollEndNotification) {
              CoverThumbnailCache.scrollActivity(this, false);
            } else if (event is ScrollStartNotification ||
                event is ScrollUpdateNotification ||
                event is OverscrollNotification) {
              CoverThumbnailCache.scrollActivity(this, true);
            }
          }
          return false;
        },
        child: widget.child,
      );
}
