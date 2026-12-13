import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

/// Default hardcover aspect ratio (`30:41`) used for typographic covers and
/// covers whose natural dimensions have not yet been observed.
const defaultCoverAspectRatio = 30 / 41;

/// Bounds displayed cover aspect ratios (`width / height`) so extremely tall
/// strips or panoramic banners stay clean across Cover Flow, grids, and detail.
const minCoverAspectRatio = 0.55;
const maxCoverAspectRatio = 1.60;

/// Normalizes a raw cover `width / height` ratio into the displayable range.
double clampCoverAspectRatio(double? ratio) {
  if (ratio == null || !ratio.isFinite || ratio <= 0) {
    return defaultCoverAspectRatio;
  }
  return ratio.clamp(minCoverAspectRatio, maxCoverAspectRatio).toDouble();
}

/// Computes the proportional height for a fixed [width] and cover [aspectRatio].
double coverHeightFor(double width, double? aspectRatio) =>
    width / clampCoverAspectRatio(aspectRatio);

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
  static const _maxAspectRatioEntries = 2000;
  static const _maxThumbEntries = 1000;
  static const _maxPendingThumbJobs = 128;
  static const _maxPendingThumbBytes = 12 * 1024 * 1024;
  static const _maxInlineThumbSourceBytes = 4 * 1024 * 1024;
  static const _rootDirBackoffs = <Duration>[
    Duration(seconds: 2),
    Duration(seconds: 8),
    Duration(seconds: 30),
  ];
  static const thumbMaxWidth = 384;
  static const _thumbQuality = 85;
  static const typoCoverWidth = 420;
  static const typoCoverHeight = 574;
  static const _typoQuality = 88;
  static const _idleEncodeDelay = Duration(milliseconds: 1200);
  static const _nextEncodeDelay = Duration(milliseconds: 80);

  static Future<Directory>? _rootDirFuture;
  static String? _thumbDirPath;
  static Future<void>? _warmFuture;
  static int _rootDirFailures = 0;

  // Persistent native-rendered typographic hardcover WebP store (no JSON
  // index needed: filenames are deterministic hashes scanned once at startup).
  static String? _typoDirPath;
  static Future<void>? _typoWarmFuture;
  static bool _nativeTypoUnavailable = false;
  static final _typoFiles = <String>{};
  static final _typoInFlight = <String, Future<String?>>{};

  static bool get nativeTypographicAvailable => !_nativeTypoUnavailable;

  // Glow color index (retained for Coverflow aura).
  static final _glowColors = <String, int>{};
  static bool _glowDirty = false;
  static bool _glowWriting = false;
  static Timer? _glowTimer;

  // Persistent cover aspect ratio index: key -> width / height.
  static final _aspectRatios = <String, double>{};
  static bool _aspectRatioDirty = false;
  static bool _aspectRatioWriting = false;
  static Timer? _aspectRatioTimer;
  static Timer? _aspectRatioNotifyTimer;
  static bool _aspectRatioNotifyPending = false;
  static final aspectRatioChanges = ValueNotifier<int>(0);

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
        final root = await getTemporaryDirectory();
        final dir = await Directory(
          '${root.path}/grid-covers-v2',
        ).create(recursive: true);
        final thumbs = Directory('${dir.path}/thumbs_v2');
        await thumbs.create(recursive: true);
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

  /// Loads persisted thumbnail, typographic cover, and glow-color indexes into
  /// memory once at startup so scroll-time lookups hit synchronously on frame 0.
  static Future<void> warmGlowColors() {
    final existing = _warmFuture;
    if (existing != null) return existing;
    late final Future<void> future;
    future = () async {
      final typoWarm = warmTypographicCovers().catchError((Object _) {});
      final Directory dir;
      try {
        dir = await _rootDir();
      } catch (_) {
        await typoWarm;
        if (identical(_warmFuture, future)) {
          _warmFuture = null;
        }
        return;
      }
      try {
        await _loadThumbIndex(File('${dir.path}/thumbs_index_v2.json'));
      } catch (_) {
        // Disposable cache; ignore corrupt or unavailable thumbnail index.
      }
      try {
        await _loadGlowIndex(File('${dir.path}/glow_colors.json'));
      } catch (_) {
        // Disposable cache; ignore corrupt or unavailable glow color index.
      }
      try {
        await _loadAspectRatioIndex(File('${dir.path}/cover_ratios.json'));
      } catch (_) {
        // Disposable cache; ignore corrupt or unavailable aspect ratio index.
      }
      unawaited(_purgeLegacyV1Thumbs(dir));
      await typoWarm;
    }();
    _warmFuture = future;
    return future;
  }

  // ---- Persistent native typographic hardcover cache ----

  static String _typoFilename(
    String displayTitle,
    String displayAuthor,
    String localeTag,
  ) => _thumbFilename(
    'typo_native_v2|${displayTitle.length}:$displayTitle|'
    '${displayAuthor.length}:$displayAuthor|$localeTag',
  );

  /// Scans the persistent `typo-covers-v2` directory once at startup so
  /// scroll-time typographic cover lookups hit synchronously in O(1).
  static Future<void> warmTypographicCovers() {
    final existing = _typoWarmFuture;
    if (existing != null) return existing;
    late final Future<void> future;
    future = () async {
      try {
        final support = await getApplicationSupportDirectory();
        final dir = await Directory(
          '${support.path}/typo-covers-v2',
        ).create(recursive: true);
        _typoDirPath = dir.path;
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = entity.uri.pathSegments.last;
          if (name.endsWith('.webp')) {
            _typoFiles.add(name);
          }
        }
        final legacyDir = Directory('${support.path}/typo-covers-v1');
        unawaited(
          legacyDir
              .exists()
              .then<void>((exists) async {
                if (exists) await legacyDir.delete(recursive: true);
              })
              .catchError((Object _) {}),
        );
      } catch (_) {
        if (identical(_typoWarmFuture, future)) {
          _typoWarmFuture = null;
        }
      }
    }();
    _typoWarmFuture = future;
    return future;
  }

  /// O(1) synchronous path lookup for an already-rendered typographic WebP.
  static String? peekTypographicCoverPath(
    String displayTitle,
    String displayAuthor,
    String localeTag,
  ) {
    final dir = _typoDirPath;
    if (dir == null) return null;
    final name = _typoFilename(displayTitle, displayAuthor, localeTag);
    if (!_typoFiles.contains(name)) return null;
    return '$dir/$name';
  }

  /// Removes a missing/corrupt typographic cover filename from the in-memory set.
  static void forgetTypographicCover(
    String displayTitle,
    String displayAuthor,
    String localeTag,
  ) {
    _typoFiles.remove(_typoFilename(displayTitle, displayAuthor, localeTag));
  }

  /// Ensures a persistent `420x574` vertical Songti hardcover WebP exists on
  /// disk by rendering it on Android's native background thread pool (zero
  /// Flutter UI or raster thread work). Returns `null` when native rendering is
  /// unavailable (non-Android platforms), letting callers fall back cleanly.
  static Future<String?> ensureTypographicCover({
    required String displayTitle,
    required String displayAuthor,
    required String localeTag,
  }) async {
    if (_nativeTypoUnavailable) return null;
    final hit = peekTypographicCoverPath(displayTitle, displayAuthor, localeTag);
    if (hit != null) return hit;
    await warmTypographicCovers();
    final afterWarm = peekTypographicCoverPath(
      displayTitle,
      displayAuthor,
      localeTag,
    );
    if (afterWarm != null) return afterWarm;
    final dir = _typoDirPath;
    if (dir == null) return null;
    final filename = _typoFilename(displayTitle, displayAuthor, localeTag);
    final inflight = _typoInFlight[filename];
    if (inflight != null) return inflight;
    final targetPath = '$dir/$filename';
    final task = () async {
      try {
        final ok =
            await _channel.invokeMethod<bool>('renderTypographicCover', {
              'title': displayTitle,
              'author': displayAuthor,
              'targetPath': targetPath,
              'width': typoCoverWidth,
              'height': typoCoverHeight,
              'quality': _typoQuality,
              'locale': localeTag,
            }) ??
            false;
        if (ok) {
          _typoFiles.add(filename);
          return targetPath;
        }
        return null;
      } on MissingPluginException {
        _nativeTypoUnavailable = true;
        return null;
      } catch (_) {
        return null;
      } finally {
        _typoInFlight.remove(filename);
      }
    }();
    _typoInFlight[filename] = task;
    return task;
  }

  static Future<void> _purgeLegacyV1Thumbs(Directory dir) async {
    try {
      final legacyIndex = File('${dir.path}/thumbs_index.json');
      if (await legacyIndex.exists()) await legacyIndex.delete();
      final legacyDir = Directory('${dir.path}/thumbs');
      if (await legacyDir.exists()) await legacyDir.delete(recursive: true);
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

  static Future<void> _loadAspectRatioIndex(File file) async {
    if (!await file.exists()) return;
    final raw = jsonDecode(await file.readAsString());
    if (raw is! Map) return;
    var added = false;
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is String &&
          value is num &&
          value.isFinite &&
          value > 0 &&
          !_aspectRatios.containsKey(key)) {
        _aspectRatios[key] = value.toDouble();
        added = true;
      }
    }
    while (_aspectRatios.length > _maxAspectRatioEntries) {
      _aspectRatios.remove(_aspectRatios.keys.first);
    }
    if (added) {
      _notifyAspectRatioChange(immediate: true);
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

  // ---- Cover aspect ratio cache ----

  /// O(1) synchronous memory lookup for a cover's natural `width / height`.
  static double? peekAspectRatio(int bookId, String url, int revision) =>
      _aspectRatios[_entryKey(bookId, url, revision)];

  static void recordAspectRatio(
    int bookId,
    String url,
    int revision,
    double ratio, {
    bool immediate = false,
    bool overwrite = false,
  }) {
    if (!ratio.isFinite || ratio <= 0) return;
    final key = _entryKey(bookId, url, revision);
    final quantized = (ratio.clamp(0.1, 10.0) * 10000).round() / 10000.0;
    final previous = _aspectRatios[key];
    // Downscaled grid/shelf decodes can differ from the exact header ratio by
    // ~1-2% due to integer pixel rounding. Never overwrite an existing cached
    // ratio from a downscaled decode unless there is a major orientation shift.
    if (previous != null && !overwrite && (previous - quantized).abs() < 0.08) {
      return;
    }
    if (previous != null && (previous - quantized).abs() < 0.0005) {
      return;
    }
    final prevClamped = clampCoverAspectRatio(previous);
    final nextClamped = clampCoverAspectRatio(quantized);
    final visuallyChanged = (nextClamped - prevClamped).abs() >= 0.01;
    _aspectRatios.remove(key);
    while (_aspectRatios.length >= _maxAspectRatioEntries) {
      _aspectRatios.remove(_aspectRatios.keys.first);
    }
    _aspectRatios[key] = quantized;
    _aspectRatioDirty = true;
    _scheduleAspectRatioFlush();
    if (visuallyChanged) {
      _notifyAspectRatioChange(immediate: immediate);
    }
  }

  static void recordAspectRatiosBatch(
    Iterable<({int bookId, String url, int revision, double ratio})> entries,
  ) {
    var wrote = false;
    var visuallyChanged = false;
    for (final entry in entries) {
      if (!entry.ratio.isFinite || entry.ratio <= 0) continue;
      final key = _entryKey(entry.bookId, entry.url, entry.revision);
      final quantized =
          (entry.ratio.clamp(0.1, 10.0) * 10000).round() / 10000.0;
      final previous = _aspectRatios[key];
      if (previous != null && (previous - quantized).abs() < 0.0005) continue;
      if ((clampCoverAspectRatio(quantized) - clampCoverAspectRatio(previous))
              .abs() >=
          0.01) {
        visuallyChanged = true;
      }
      _aspectRatios.remove(key);
      while (_aspectRatios.length >= _maxAspectRatioEntries) {
        _aspectRatios.remove(_aspectRatios.keys.first);
      }
      _aspectRatios[key] = quantized;
      wrote = true;
    }
    if (!wrote) return;
    _aspectRatioDirty = true;
    _scheduleAspectRatioFlush();
    if (visuallyChanged) {
      _notifyAspectRatioChange(immediate: false);
    }
  }

  static void _notifyAspectRatioChange({required bool immediate}) {
    if (immediate) {
      _aspectRatioNotifyTimer?.cancel();
      _aspectRatioNotifyTimer = null;
      _aspectRatioNotifyPending = false;
      aspectRatioChanges.value++;
      return;
    }
    _aspectRatioNotifyPending = true;
    if (scrolling) return;
    if (_aspectRatioNotifyTimer?.isActive == true) return;
    _aspectRatioNotifyTimer = Timer(const Duration(milliseconds: 140), () {
      _aspectRatioNotifyTimer = null;
      if (!_aspectRatioNotifyPending || scrolling) return;
      _aspectRatioNotifyPending = false;
      aspectRatioChanges.value++;
    });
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
      _aspectRatioTimer?.cancel();
      _aspectRatioNotifyTimer?.cancel();
      _aspectRatioNotifyTimer = null;
      _thumbFlushTimer?.cancel();
      _thumbEncodeTimer?.cancel();
      _thumbEncodeTimer = null;
    } else {
      if (!_scrollOwners.remove(owner)) return;
      if (!scrolling) {
        _thumbReadyAt = DateTime.now().add(_idleEncodeDelay);
        if (_glowDirty) _scheduleGlowFlush();
        if (_aspectRatioDirty) _scheduleAspectRatioFlush();
        if (_aspectRatioNotifyPending) {
          _notifyAspectRatioChange(immediate: false);
        }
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
      final ok = await _channel.invokeMethod<bool>('encodeThumbnail', {
        'sourcePath': sourcePath,
        'sourceBytes': sourceBytes,
        'targetPath': targetPath,
        'maxWidth': thumbMaxWidth,
        'quality': _thumbQuality,
      });
      if (ok == true) {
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

  static void _scheduleGlowFlush() {
    _glowTimer?.cancel();
    if (!scrolling && _glowDirty) {
      _glowTimer = Timer(const Duration(milliseconds: 1200), _flushGlow);
    }
  }

  static Future<void> _flushGlow() async {
    if (_glowWriting || !_glowDirty || scrolling) return;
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

  static void _scheduleAspectRatioFlush() {
    _aspectRatioTimer?.cancel();
    if (!scrolling && _aspectRatioDirty) {
      _aspectRatioTimer = Timer(
        const Duration(milliseconds: 1200),
        _flushAspectRatios,
      );
    }
  }

  static Future<void> _flushAspectRatios() async {
    if (_aspectRatioWriting || !_aspectRatioDirty || scrolling) return;
    _aspectRatioWriting = true;
    _aspectRatioDirty = false;
    final snapshot = Map<String, double>.of(_aspectRatios);
    try {
      final dir = await _rootDir();
      final target = File('${dir.path}/cover_ratios.json');
      final stage = File('${target.path}.tmp');
      await stage.writeAsString(jsonEncode(snapshot));
      await stage.rename(target.path);
    } catch (_) {
      // Disposable cache; ignore write failures.
    } finally {
      _aspectRatioWriting = false;
      if (_aspectRatioDirty && !scrolling) _scheduleAspectRatioFlush();
    }
  }

  static void _scheduleThumbFlush() {
    _thumbFlushTimer?.cancel();
    if (!scrolling && (_thumbDirty || _staleThumbFiles.isNotEmpty)) {
      _thumbFlushTimer = Timer(const Duration(milliseconds: 1400), _flushThumbs);
    }
  }

  static Future<void> _flushThumbs() async {
    if (_thumbWriting || scrolling) return;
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
        final target = File('${dir.path}/thumbs_index_v2.json');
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
