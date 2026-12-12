import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_ui.dart';
import 'app_interactions.dart';
import 'local_book_archive.dart' show probeImageDimensionsFromHeader;
import 'local_platform.dart';
import 'legacy_transport.dart';
import 'local_book_media.dart';
import 'local_epub_media.dart' show maxLocalEpubImageBytes;
import 'local_image_layout.dart';
import 'reader_book_layout.dart';
import 'gallery_save_button.dart';

typedef IllustrationRequest = Future<Uint8List> Function(String url);

/// Stable [ImageCache] key decoupled from [Uint8List] object identity so
/// GPU-resident decoded textures remain reusable even after encoded bytes are
/// evicted from the 128 MiB byte cache.
@immutable
class _ReaderIllustrationKey {
  const _ReaderIllustrationKey(
    this.url,
    this.epoch,
    this.revision,
    this.width,
  );
  final String url;
  final int epoch;
  final int revision;
  final int width;

  @override
  bool operator ==(Object other) =>
      other is _ReaderIllustrationKey &&
      other.url == url &&
      other.epoch == epoch &&
      other.revision == revision &&
      other.width == width;

  @override
  int get hashCode => Object.hash(url, epoch, revision, width);
}

class _ReaderIllustrationProvider
    extends ImageProvider<_ReaderIllustrationKey> {
  const _ReaderIllustrationProvider({
    required this.key,
    required this.bytes,
  });

  final _ReaderIllustrationKey key;
  final Uint8List? bytes;

  int get width => key.width;

  @override
  Future<_ReaderIllustrationKey> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_ReaderIllustrationKey>(key);

  @override
  ImageStreamCompleter loadImage(
    _ReaderIllustrationKey key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _loadAsync(key, decode),
    scale: 1.0,
    debugLabel: 'ReaderIllustration(${key.url}@${key.width})',
  );

  Future<ui.Codec> _loadAsync(
    _ReaderIllustrationKey key,
    ImageDecoderCallback decode,
  ) async {
    final data =
        bytes ??
        ReaderIllustrationCache.shared.peek(key.url) ??
        await ReaderIllustrationCache.shared.load(key.url);
    final buffer = await ui.ImmutableBuffer.fromUint8List(data);
    return decode(
      buffer,
      getTargetSize: (int intrinsicWidth, int intrinsicHeight) {
        final target = key.width;
        if (target <= 0 || target >= intrinsicWidth) {
          return const ui.TargetImageSize();
        }
        return ui.TargetImageSize(width: target);
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is _ReaderIllustrationProvider && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// Bounds concurrent engine bitmap decodes so rapid page-flipping never floods
/// Flutter's IO/Raster threads with obsolete scrolled-away images.
class _DecodeGate {
  static const int _maxConcurrent = 3;
  int _active = 0;
  final List<({Completer<bool> completer, bool Function() alive, bool urgent})>
  _waiters = [];

  Future<bool> acquire({
    required bool Function() alive,
    required bool urgent,
  }) {
    if (!alive()) return SynchronousFuture<bool>(false);
    if (_active < _maxConcurrent) {
      _active++;
      return SynchronousFuture<bool>(true);
    }
    final completer = Completer<bool>();
    final entry = (completer: completer, alive: alive, urgent: urgent);
    if (urgent) {
      // Insert newest urgent page at the front so the landing page decodes first.
      _waiters.insert(0, entry);
    } else {
      _waiters.add(entry);
    }
    return completer.future;
  }

  void release() {
    if (_active > 0) _active--;
    while (_active < _maxConcurrent && _waiters.isNotEmpty) {
      final next = _waiters.removeAt(0);
      if (!next.alive()) {
        if (!next.completer.isCompleted) next.completer.complete(false);
        continue;
      }
      _active++;
      if (!next.completer.isCompleted) next.completer.complete(true);
    }
  }
}

class _IllustrationSource {
  _IllustrationSource(this.epoch, this.revision, {required this.retain});
  final int epoch, revision;
  bool retain, active = true;
}

typedef _IllustrationRead = ({
  Future<Uint8List> future,
  _IllustrationSource source,
});

typedef _IllustrationImage = ({
  Uint8List? bytes,
  Size? size,
  Object? error,
  _IllustrationSource? source,
});

/// Keeps the exact decoded stream live until its leaf leaves the reading window.
class PreparedLeafArt extends ChangeNotifier {
  final _images = <String, _IllustrationImage>{};
  final _providers = <String, _ReaderIllustrationProvider>{};
  final _release = <VoidCallback>[];
  final _cancelToken = LocalMediaCancelToken();
  bool _closed = false;

  LocalMediaCancelToken get cancelToken => _cancelToken;

  Future<void> prepareImages(
    Map<String, Size> images,
    double ratio, {
    Map<String, Future<Uint8List>>? prefetched,
    bool urgent = true,
  }) async {
    final entries = images.entries.toList();
    final cache = ReaderIllustrationCache.shared;
    // Two cold images can share one EPUB open. Bound simultaneous decoders.
    for (var i = 0; i < entries.length && !_closed; i += 2) {
      final batch = entries.skip(i).take(2).toList();
      final missingCold = <String>[];
      for (final entry in batch) {
        final knownSize = cache.sizeOf(entry.key);
        if (knownSize != null) {
          final width = readerIllustrationDecodeWidth(
            imageSize: knownSize,
            available: entry.value,
            devicePixelRatio: ratio,
          );
          if (cache.residentDecodedProvider(entry.key, width) != null) {
            continue;
          }
        }
        if (prefetched?[entry.key] == null &&
            cache.peek(entry.key) == null &&
            cache._pendingFor(entry.key) == null) {
          missingCold.add(entry.key);
        }
      }
      final reads = missingCold.isEmpty
          ? const <String, Future<Uint8List>>{}
          : LocalBookMedia.loadBatch(
              missingCold,
              urgent: urgent,
              cancelToken: _cancelToken,
            );
      await Future.wait([
        for (final entry in batch)
          _prepare(
            entry.key,
            entry.value,
            ratio,
            prefetched?[entry.key] ?? reads[entry.key],
            urgent: urgent,
          ),
      ]);
    }
  }

  Future<void> _prepare(
    String url,
    Size available,
    double ratio,
    Future<Uint8List>? input, {
    bool urgent = true,
  }) async {
    final cache = ReaderIllustrationCache.shared;
    try {
      // Fast path: if a compatible decoded GPU texture is already resident in
      // ImageCache, attach directly with zero ZIP I/O and zero decoding.
      final knownSize = cache.sizeOf(url);
      if (knownSize != null) {
        final targetWidth = readerIllustrationDecodeWidth(
          imageSize: knownSize,
          available: available,
          devicePixelRatio: ratio,
        );
        final resident = cache.residentDecodedProvider(url, targetWidth);
        if (resident != null) {
          final stream = resident.provider.resolve(ImageConfiguration.empty);
          final first = Completer<void>();
          final listener = ImageStreamListener(
            (image, _) {
              image.dispose();
              if (!first.isCompleted) first.complete();
            },
            onError: (Object error, StackTrace? stack) {
              if (!first.isCompleted) first.completeError(error, stack);
            },
          );
          _release.add(() {
            stream.removeListener(listener);
            if (!first.isCompleted) first.complete();
          });
          stream.addListener(listener);
          await first.future;
          if (_closed || !cache._current(url, resident.source)) return;
          _providers[url] = resident.provider;
          _images[url] = (
            bytes: cache.peek(url),
            size: knownSize,
            source: resident.source,
            error: null,
          );
          notifyListeners();
          return;
        }
      }

      final read = cache._requestFor(url, input: input);
      final bytes = await read.future;
      if (_closed) return;
      final size =
          cache.sizeOf(url) ??
          await cache._rememberSize(url, bytes, read.source);
      if (_closed) return;
      final width = readerIllustrationDecodeWidth(
        imageSize: size,
        available: available,
        devicePixelRatio: ratio,
      );
      final provider = cache._decodeProvider(url, bytes, read.source, width);
      final isResident = PaintingBinding.instance.imageCache
          .statusForKey(provider.key)
          .keepAlive;
      var acquired = false;
      if (!isResident) {
        acquired = await cache._decodeGate.acquire(
          alive: () => !_closed && cache._current(url, read.source),
          urgent: urgent,
        );
        if (!acquired) return;
      }
      try {
        final stream = provider.resolve(ImageConfiguration.empty);
        final first = Completer<void>();
        final listener = ImageStreamListener(
          (image, _) {
            image.dispose();
            if (!first.isCompleted) first.complete();
          },
          onError: (Object error, StackTrace? stack) {
            if (!first.isCompleted) first.completeError(error, stack);
          },
        );
        _release.add(() {
          stream.removeListener(listener);
          if (!first.isCompleted) first.complete();
        });
        stream.addListener(listener);
        await first.future;
      } finally {
        if (acquired) cache._decodeGate.release();
      }
      if (_closed || !cache._current(url, read.source)) return;
      cache._decoded(url, bytes, read.source, provider);
      _providers[url] = provider;
      _images[url] = (
        bytes: bytes,
        size: size,
        source: read.source,
        error: null,
      );
      notifyListeners();
    } on LocalMediaCancelledException {
      // Cancelled because this leaf left the reading window; stay silent.
    } catch (error) {
      if (!_closed) {
        _images[url] = (bytes: null, size: null, source: null, error: error);
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _closed = true;
    _cancelToken.cancel();
    for (final release in _release) {
      release();
    }
    _release.clear();
    _images.clear();
    _providers.clear();
    super.dispose();
  }
}

class ReaderLeafArtScope extends InheritedNotifier<PreparedLeafArt> {
  const ReaderLeafArtScope({
    super.key,
    required PreparedLeafArt art,
    required super.child,
  }) : super(notifier: art);
  PreparedLeafArt get art => notifier!;
}

class _IllustrationDecodes {
  _IllustrationDecodes(this.source);
  final _IllustrationSource source;
  final entries = <int, ({_ReaderIllustrationProvider provider, _ReaderIllustrationKey key})>{};
}

/// Decoded images are bounded by Flutter's image cache; encoded images by bytes,
/// not by chapter count. Completed futures are not retained after eviction.
class ReaderIllustrationCache {
  ReaderIllustrationCache({
    IllustrationRequest? request,
    this.offlineReader,
    this.maxBytes = 128 * 1024 * 1024,
  }) : _request = request ?? LegacyTransport.illustration;
  static final shared = ReaderIllustrationCache();
  static int _readerBudgetRefs = 0;
  static int? _savedImageCacheBytes;
  static const int _readerImageCacheBytes = 180 * 1024 * 1024;
  static const int _maxRetainedDecodedIllustrations = 16;

  /// Temporarily raises Flutter's decoded image cache budget while an active
  /// paged reader is open so multi-page photo spreads survive back-and-forth
  /// flipping without re-decoding.
  static void acquireReaderImageCacheBudget() {
    final cache = PaintingBinding.instance.imageCache;
    if (_readerBudgetRefs == 0) {
      _savedImageCacheBytes ??= cache.maximumSizeBytes;
      if (cache.maximumSizeBytes < _readerImageCacheBytes) {
        cache.maximumSizeBytes = _readerImageCacheBytes;
      }
    }
    _readerBudgetRefs++;
  }

  static void releaseReaderImageCacheBudget() {
    if (_readerBudgetRefs <= 0) return;
    _readerBudgetRefs--;
    if (_readerBudgetRefs != 0) return;
    // First evict already non-live reader illustrations immediately.
    shared.evictNonLiveDecodedImages();
    // Child Image widgets inside ReaderPagedView unmount right after the parent
    // State.dispose() finishes. Defer shrinking maximumSizeBytes until after
    // unmount completes so all closed reader bitmaps are evicted BEFORE the
    // budget drops—keeping older bookshelf covers resident in ImageCache.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_readerBudgetRefs != 0) return;
      shared.evictNonLiveDecodedImages();
      if (_savedImageCacheBytes != null) {
        PaintingBinding.instance.imageCache.maximumSizeBytes =
            _savedImageCacheBytes!;
        _savedImageCacheBytes = null;
      }
    });
  }
  final IllustrationRequest _request;

  /// The application binds its explicit book cache once at startup. Viewing
  /// cache eviction never deletes these durable, book-owned illustrations.
  Future<Uint8List?> Function(String url)? offlineReader;
  final int maxBytes;
  final _pending = <String, _IllustrationRead>{};
  final _cache = <String, ({Uint8List bytes, _IllustrationSource source})>{};
  final _dimensions = <String, ({Size size, _IllustrationSource source})>{};
  // Header inspection is shared by the inline view and gallery. Weak byte keys
  // follow the encoded cache, without retaining another copy of an illustration.
  static final _sizes = Expando<Size>('illustration-size');
  static final _sizeRequests = Expando<Future<Size>>('illustration-size-read');
  // URL-indexed decoded texture registry (bounded alongside ImageCache) so
  // GPU-resident bitmaps can be reused with 0 disk I/O even after encoded bytes
  // are evicted from the 128 MiB byte cache.
  final _decodesByUrl = <String, _IllustrationDecodes>{};
  final _decodedKeys = <Object>{};
  final _decodeGate = _DecodeGate();
  int _bytes = 0;
  int _epoch = 0;
  int get encodedBytes => _bytes;
  int _revision(String url) =>
      url.startsWith('wenku-local:') ? LocalBookMedia.revisionOf(url) : 0;
  bool _current(String url, _IllustrationSource source) =>
      source.active &&
      source.epoch == _epoch &&
      source.revision == _revision(url);

  Uint8List? peek(String url) {
    final cached = _cache[url];
    if (cached == null) return null;
    if (_current(url, cached.source)) return cached.bytes;
    _cache.remove(url);
    _bytes -= cached.bytes.length;
    return null;
  }

  Size? sizeOf(String url) {
    if (_dimensions[url] case final entry?) {
      if (_current(url, entry.source)) return entry.size;
      _dimensions.remove(url);
    }
    final bytes = peek(url);
    return bytes == null ? null : _sizes[bytes];
  }

  Future<Size> dimensions(String url) async {
    if (sizeOf(url) case final size?) return size;
    final request = _requestFor(url);
    return _rememberSize(url, await request.future, request.source);
  }

  void _storeDimension(String url, Size size, _IllustrationSource source) {
    if (_current(url, source)) {
      if (_dimensions.length >= 8192 && !_dimensions.containsKey(url)) {
        _dimensions.remove(_dimensions.keys.first);
      }
      _dimensions[url] = (size: size, source: source);
    }
  }

  Future<Size> _rememberSize(
    String url,
    Uint8List bytes,
    _IllustrationSource source,
  ) async {
    final size = await _size(bytes);
    _storeDimension(url, size, source);
    return size;
  }

  /// Pagination needs header dimensions, not decoded pixels. Repeated note
  /// icons share one request; canceled layouts stop scheduling further reads.
  Future<Map<String, Size>> measureLocalImages(
    Iterable<String> urls, {
    required bool Function() current,
    Iterable<String> prioritize = const [],
    bool retainPriority = false,
  }) async {
    final local = urls.where((u) => u.startsWith('wenku-local:')).toSet();
    final preferred = <String>[];
    for (final url in prioritize) {
      if (local.remove(url)) preferred.add(url);
      if (preferred.length == 4) break;
    }
    final ordered = [...preferred, ...local];
    final result = <String, Size>{};
    final toProbe = <String>[];
    final priorityKeep = retainPriority && preferred.isNotEmpty
        ? preferred.first
        : null;
    for (final url in ordered) {
      if (sizeOf(url) case final known?) {
        result[url] = known;
        continue;
      }
      if (url != priorityKeep &&
          peek(url) == null &&
          _pendingFor(url) == null) {
        toProbe.add(url);
      }
    }
    if (toProbe.isNotEmpty && current()) {
      final epoch = _epoch;
      final probed = await LocalBookMedia.probeSizes(toProbe);
      if (current() && _epoch == epoch) {
        for (final entry in probed.entries) {
          final size = Size(
            entry.value.width.toDouble(),
            entry.value.height.toDouble(),
          );
          if (size.isEmpty) continue;
          result[entry.key] = size;
          _storeDimension(
            entry.key,
            size,
            _IllustrationSource(epoch, _revision(entry.key), retain: false),
          );
        }
      }
    }
    final remaining = [
      for (final url in ordered)
        if (!result.containsKey(url)) url,
    ];
    for (var start = 0; start < remaining.length && current(); start += 4) {
      final batch = remaining.skip(start).take(4).toList();
      final reads = LocalBookMedia.loadBatch([
        for (final url in batch)
          if (sizeOf(url) == null &&
              peek(url) == null &&
              _pendingFor(url) == null)
            url,
      ]);
      final measured =
          <
            String,
            ({Uint8List bytes, Size size, _IllustrationSource source})
          >{};
      await Future.wait(
        batch.map((url) async {
          try {
            if (sizeOf(url) case final size?) {
              result[url] = size;
              return;
            }
            final request = _requestFor(url, input: reads[url], retain: false);
            final bytes = await request.future;
            final size = await _rememberSize(url, bytes, request.source);
            measured[url] = (bytes: bytes, size: size, source: request.source);
          } catch (_) {
            /* A broken image retains its reader retry, not a broken chapter. */
          }
        }),
      );
      // Header inspection must not let later art evict the visible image. Commit
      // one bounded batch in reading priority, rather than completion order.
      for (final url in batch) {
        final image = measured[url];
        if (image == null) continue;
        result[url] = image.size;
        if (current()) {
          _rememberBytes(
            url,
            image.bytes,
            image.source,
            allowEviction:
                retainPriority &&
                preferred.isNotEmpty &&
                preferred.first == url,
          );
        }
      }
    }
    return result;
  }

  Future<Size> _size(Uint8List bytes) {
    if (_sizes[bytes] case final known?) {
      return SynchronousFuture<Size>(known);
    }
    final header = probeImageDimensionsFromHeader(bytes);
    if (header != null && header.width > 0 && header.height > 0) {
      final size = Size(header.width.toDouble(), header.height.toDouble());
      _sizes[bytes] = size;
      return SynchronousFuture<Size>(size);
    }
    return _sizeRequests[bytes] ??= () async {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          final size = Size(
            descriptor.width.toDouble(),
            descriptor.height.toDouble(),
          );
          if (size.isEmpty) throw const FormatException('插图尺寸无效');
          _sizes[bytes] = size;
          return size;
        } finally {
          descriptor.dispose();
        }
      } finally {
        buffer.dispose();
      }
    }();
  }

  void evict(String url) {
    _dimensions.remove(url)?.source.active = false;
    final decodes = _decodesByUrl.remove(url);
    if (decodes != null) {
      decodes.source.active = false;
      final cache = PaintingBinding.instance.imageCache;
      for (final entry in decodes.entries.values) {
        cache.evict(entry.key, includeLive: false);
        _decodedKeys.remove(entry.key);
      }
    }
    final cached = _cache.remove(url);
    if (cached != null) {
      cached.source.active = false;
      _bytes -= cached.bytes.length;
    }
    _pending.remove(url)?.source.active = false;
  }

  _IllustrationRead? _pendingFor(String url) {
    final request = _pending[url];
    if (request == null || _current(url, request.source)) return request;
    _pending.remove(url);
    return null;
  }

  Future<Uint8List> load(String url) => _requestFor(url).future;

  _IllustrationRead _requestFor(
    String url, {
    Future<Uint8List>? input,
    bool retain = true,
  }) {
    final bytes = peek(url);
    final cached = bytes == null ? null : _cache.remove(url);
    if (cached != null) {
      _cache[url] = cached;
      return (future: Future.value(cached.bytes), source: cached.source);
    }
    if (_pendingFor(url) case final request?) {
      if (retain) request.source.retain = true;
      return request;
    }
    final source = _IllustrationSource(_epoch, _revision(url), retain: retain);
    Uint8List? received;
    late final Future<Uint8List> future;
    future = _receive(url, input)
        .then((bytes) {
          received = bytes;
          return bytes;
        })
        .whenComplete(() {
          if (identical(_pending[url]?.source, source)) {
            final bytes = received;
            if (source.retain && bytes != null) {
              _rememberBytes(url, bytes, source, allowEviction: true);
            }
            _pending.remove(url);
          }
        });
    final request = (future: future, source: source);
    _pending[url] = request;
    return request;
  }

  /// Warms upcoming local EPUB images into the 128 MiB encoded cache using
  /// low-priority worker reads without evicting already-resident visible images.
  void prefetchLocal(Iterable<String> urls, {int maxCount = 3}) {
    final cold = <String>[];
    for (final url in urls) {
      if (!url.startsWith('wenku-local:')) continue;
      if (peek(url) != null || _pendingFor(url) != null) continue;
      if (hasResidentDecode(url)) continue;
      if (!cold.contains(url)) cold.add(url);
      if (cold.length >= maxCount) break;
    }
    if (cold.isEmpty) return;
    final reads = LocalBookMedia.loadBatch(cold, urgent: false);
    for (final url in cold) {
      final read = _requestFor(url, input: reads[url], retain: false);
      unawaited(
        read.future
            .then((bytes) async {
              if (!_current(url, read.source)) return;
              _rememberBytes(url, bytes, read.source, allowEviction: false);
              if (sizeOf(url) == null) {
                await _rememberSize(url, bytes, read.source);
              }
            })
            .catchError((Object _) {}),
      );
    }
  }

  Future<Uint8List> _receive(String url, Future<Uint8List>? input) async {
    try {
      final bytes = input != null
          ? await input
          : url.startsWith('wenku-local:')
          ? await LocalBookMedia.load(url)
          : await offlineReader?.call(url) ?? await _request(url);
      final limit = url.startsWith('wenku-local:')
          ? maxLocalEpubImageBytes
          : 8 * 1024 * 1024;
      if (bytes.isEmpty || bytes.length > limit) {
        throw const FormatException('插图大小无效');
      }
      return bytes;
    } catch (error) {
      rethrow;
    }
  }

  void _rememberBytes(
    String url,
    Uint8List bytes,
    _IllustrationSource source, {
    required bool allowEviction,
  }) {
    if (!_current(url, source) || bytes.length > maxBytes) return;
    final existing = _cache[url];
    if (existing != null && identical(existing.bytes, bytes)) return;
    if (!allowEviction && _bytes + bytes.length > maxBytes) return;
    final previous = _cache.remove(url);
    if (previous != null) _bytes -= previous.bytes.length;
    while (_bytes + bytes.length > maxBytes && _cache.isNotEmpty) {
      _bytes -= _cache.remove(_cache.keys.first)!.bytes.length;
    }
    _cache[url] = (bytes: bytes, source: source);
    _bytes += bytes.length;
  }

  void clearMemory() {
    _epoch++;
    _decodesByUrl.clear();
    evictNonLiveDecodedImages();
    _cache.clear();
    _pending.clear();
    _dimensions.clear();
    _bytes = 0;
  }

  /// Returns whether any decoded texture for [url] is currently resident in
  /// Flutter's shared [ImageCache].
  bool hasResidentDecode(String url) {
    final known = _decodesByUrl[url];
    if (known == null || !_current(url, known.source)) return false;
    final cache = PaintingBinding.instance.imageCache;
    for (final entry in known.entries.values) {
      final status = cache.statusForKey(entry.key);
      if (!status.pending && (status.live || status.keepAlive)) return true;
    }
    return false;
  }

  /// Returns a resident decoded provider for [url] at width >= [minWidth] if
  /// still live or cached in Flutter's [ImageCache], allowing 0-IO display even
  /// after the encoded bytes were evicted from the 128 MiB byte cache.
  ({_ReaderIllustrationProvider provider, _IllustrationSource source})?
  residentDecodedProvider(String url, int minWidth) {
    final known = _decodesByUrl[url];
    if (known == null) return null;
    if (!_current(url, known.source)) {
      _decodesByUrl.remove(url);
      return null;
    }
    _ReaderIllustrationProvider? reusable;
    final cache = PaintingBinding.instance.imageCache;
    for (final entry in known.entries.entries) {
      if (entry.key < minWidth) continue;
      final status = cache.statusForKey(entry.value.key);
      if (!status.pending && (status.live || status.keepAlive)) {
        if (reusable == null || entry.key > reusable.width) {
          reusable = entry.value.provider;
        }
      }
    }
    if (reusable == null) return null;
    _trackDecodedKey(reusable.key);
    return (provider: reusable, source: known.source);
  }

  void _trackDecodedKey(Object key) {
    _decodedKeys.remove(key);
    _decodedKeys.add(key);
    if (_decodedKeys.length <= _maxRetainedDecodedIllustrations) return;
    final cache = PaintingBinding.instance.imageCache;
    _decodedKeys.removeWhere((k) => !cache.statusForKey(k).tracked);
    for (final candidate in _decodedKeys.toList(growable: false)) {
      if (_decodedKeys.length <= _maxRetainedDecodedIllustrations) break;
      final status = cache.statusForKey(candidate);
      if (status.live || status.pending) continue;
      cache.evict(candidate, includeLive: false);
      _decodedKeys.remove(candidate);
    }
  }

  /// Evicts closed reader illustrations from Flutter's shared [ImageCache]
  /// without touching live widgets or bookshelf cover thumbnails.
  void evictNonLiveDecodedImages() {
    if (_decodedKeys.isEmpty) return;
    final cache = PaintingBinding.instance.imageCache;
    for (final key in _decodedKeys.toList(growable: false)) {
      final status = cache.statusForKey(key);
      if (!status.live) {
        cache.evict(key, includeLive: false);
        _decodedKeys.remove(key);
      }
    }
    _decodesByUrl.removeWhere((url, known) {
      if (!_current(url, known.source)) return true;
      known.entries.removeWhere(
        (_, entry) => !cache.statusForKey(entry.key).tracked,
      );
      return known.entries.isEmpty;
    });
  }

  /// Releases non-live decoded textures and encoded illustration byte buffers
  /// under OS memory pressure or backgrounding without disturbing visible pages.
  void trimForMemoryPressure() {
    evictNonLiveDecodedImages();
    if (_cache.isEmpty) return;
    for (final entry in _cache.values) {
      entry.source.active = false;
    }
    _cache.clear();
    _bytes = 0;
  }

  _ReaderIllustrationProvider _decodeProvider(
    String url,
    Uint8List? bytes,
    _IllustrationSource source,
    int width,
  ) {
    if (_current(url, source)) {
      final resident = residentDecodedProvider(url, width);
      if (resident != null) return resident.provider;
    }
    final key = _ReaderIllustrationKey(url, source.epoch, source.revision, width);
    final provider = _ReaderIllustrationProvider(key: key, bytes: bytes);
    _trackDecodedKey(key);
    return provider;
  }

  void _decoded(
    String url,
    Uint8List? bytes,
    _IllustrationSource source,
    _ReaderIllustrationProvider provider,
  ) {
    if (!_current(url, source)) return;
    final key = provider.key;
    var known = _decodesByUrl[url];
    if (known == null || !_current(url, known.source)) {
      if (_decodesByUrl.length >= 64) {
        _decodesByUrl.remove(_decodesByUrl.keys.first);
      }
      _decodesByUrl[url] = known = _IllustrationDecodes(source);
    }
    final entries = known.entries;
    final width = provider.width;
    entries[width] = (provider: provider, key: key);
    final cache = PaintingBinding.instance.imageCache;
    for (final entry in entries.entries) {
      if (entry.key < width &&
          cache.statusForKey(entry.value.key).keepAlive) {
        // A real higher-resolution frame has reached the tree. Drop only
        // obsolete cache residency; a reader's live image stays reusable.
        cache.evict(entry.value.key, includeLive: false);
      }
    }
    if (entries.length > 8) {
      entries.removeWhere(
        (width, entry) =>
            entry.key != key && !cache.statusForKey(entry.key).tracked,
      );
      while (entries.length > 8) {
        entries.remove(entries.keys.first);
      }
    }
  }
}

/// Decode the pixels that can actually be drawn, then retain the established
/// full-screen detail ceiling when the user magnifies the image.
int readerIllustrationDecodeWidth({
  required Size imageSize,
  required Size available,
  required double devicePixelRatio,
  bool fullScreen = false,
  bool detailResolution = false,
}) {
  final maximum = (fullScreen ? 2400 : 1600).clamp(
    1,
    imageSize.width.round().clamp(1, 2400),
  );
  if (fullScreen && detailResolution) return maximum;
  final width = available.width.isFinite ? available.width : imageSize.width;
  final fittedWidth = available.height.isFinite
      ? math.min(width, available.height * imageSize.aspectRatio)
      : width;
  final raw = (fittedWidth * devicePixelRatio).ceil();
  // Quantize to 32px buckets when downscaling so minor layout/chrome shifts
  // reuse the same GPU-decoded texture instead of re-decoding.
  final bucketed = raw >= maximum ? maximum : ((raw + 31) ~/ 32) * 32;
  return bucketed.clamp(1, maximum);
}

/// Scrolling illustrations use their own aspect ratio and the actual text
/// column width. Page illustrations instead use the whole leaf without cropping.
class ReaderIllustrationFrame extends StatelessWidget {
  const ReaderIllustrationFrame({
    super.key,
    required this.child,
    this.imageSize,
    this.fitPage = false,
    this.preserveSize = false,
    this.localLayout = const LocalImageLayout(),
    this.imageScale = 1.0,
    this.fontSize = 19,
    this.alignment = Alignment.topCenter,
  });

  final Widget child;
  final Size? imageSize;
  final bool fitPage;
  final bool preserveSize;
  final LocalImageLayout localLayout;
  final double imageScale;
  final double fontSize;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final window = MediaQuery.sizeOf(context);
    final tabletMaxHeight = fitPage
        ? null
        : ReaderBookLayout.portraitTabletImageMaxHeight(window);
    if (preserveSize) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final boundedHeight = constraints.hasBoundedHeight
              ? constraints.maxHeight
              : double.infinity;
          final available = Size(
            constraints.hasBoundedWidth ? constraints.maxWidth : window.width,
            tabletMaxHeight == null
                ? boundedHeight
                : math.min(boundedHeight, tabletMaxHeight),
          );
          final target = localLayout.resolve(
            natural: imageSize ?? const Size(32, 32),
            available: available,
            fontSize: fontSize,
            scale: imageScale,
          );
          final borderRadius = localLayout.resolveBorderRadius(
            size: target,
            fontSize: fontSize,
            scale: imageScale,
          );
          return AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
            alignment: alignment,
            child: Align(
              alignment: Alignment(alignment.x, fitPage ? 0 : -1),
              heightFactor: fitPage ? null : 1,
              child: SizedBox(
                width: target.width,
                height: target.height,
                child: borderRadius == null
                    ? child
                    : ClipRRect(borderRadius: borderRadius, child: child),
              ),
            ),
          );
        },
      );
    }
    if (fitPage) return SizedBox.expand(child: child);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : window.width;
        final ratio = imageSize?.aspectRatio ?? .75;
        var width = maxWidth;
        var height = width / ratio;
        if (tabletMaxHeight != null && height > tabletMaxHeight) {
          height = tabletMaxHeight;
          width = math.min(maxWidth, height * ratio);
        }
        final borderRadius =
            localLayout.resolveBorderRadius(
              size: Size(width, height),
              fontSize: fontSize,
            ) ??
            BorderRadius.circular(ArchiveDesign.panelRadius);
        return AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          alignment: alignment,
          child: Align(
            alignment: Alignment(alignment.x, -1),
            heightFactor: 1,
            child: SizedBox(
              width: width,
              height: height,
              child: ClipRRect(borderRadius: borderRadius, child: child),
            ),
          ),
        );
      },
    );
  }
}

class ReaderIllustration extends StatefulWidget {
  const ReaderIllustration({
    super.key,
    required this.url,
    this.onOpen,
    this.cache,
    this.fullScreen = false,
    this.detailResolution = false,
    this.fitPage = false,
    this.localLayout = const LocalImageLayout(),
    this.imageScale = 1.0,
    this.fontSize = 19,
    this.sizedFrame = false,
    this.alignment = Alignment.topCenter,
  });
  final String url;
  final VoidCallback? onOpen;
  final ReaderIllustrationCache? cache;
  final bool fullScreen;
  final bool detailResolution;
  final bool fitPage;
  final LocalImageLayout localLayout;
  final double imageScale;
  final double fontSize;

  /// Pagination has already resolved percentages against the whole leaf.
  final bool sizedFrame;
  final Alignment alignment;
  @override
  State<ReaderIllustration> createState() => _ReaderIllustrationState();
}

class _ReaderIllustrationState extends State<ReaderIllustration> {
  ReaderIllustrationCache get _cache =>
      widget.cache ?? ReaderIllustrationCache.shared;
  int _sourceRevision = 0;
  late Future<_IllustrationImage> _future = _load();
  Future<_IllustrationImage> _load() async {
    try {
      final cache = _cache, url = widget.url;
      _sourceRevision = cache._revision(url);
      final request = cache._requestFor(url);
      final bytes = await request.future;
      final size = await cache._rememberSize(url, bytes, request.source);
      return (bytes: bytes, size: size, error: null, source: request.source);
    } catch (error) {
      return (bytes: null, size: null, error: error, source: null);
    }
  }

  @override
  void didUpdateWidget(ReaderIllustration old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url ||
        old.cache != widget.cache ||
        _sourceRevision != _cache._revision(widget.url)) {
      _future = _load();
    }
  }

  String _failureLabel(Object? error) {
    final status = error is PlatformException && error.details is Map
        ? (error.details as Map)['httpStatus']
        : null;
    return switch (status) {
      401 || 403 => '图片服务暂未提供这张插图',
      404 || 410 => '原始插图已失效',
      429 => '图片请求较多，请稍后重试',
      _ => '插图加载失败',
    };
  }

  @override
  Widget build(BuildContext context) {
    final art = context
        .dependOnInheritedWidgetOfExactType<ReaderLeafArtScope>()
        ?.art;
    final candidate = art?._images[widget.url];
    final source = candidate?.source;
    final prepared = source != null
        ? (_cache._current(widget.url, source) ? candidate : null)
        : candidate;
    final preparedProvider =
        prepared != null ? art?._providers[widget.url] : null;
    final cached = _cache.peek(widget.url), size = _cache.sizeOf(widget.url);
    // In paged mode (sizedFrame == true), ReaderPagedView already wraps each
    // leaf in a RepaintBoundary; skip the redundant inner offscreen layer.
    final content = FutureBuilder<_IllustrationImage>(
        key: ValueKey((
          widget.url,
          prepared == null ? _future : prepared.source,
        )),
        future: prepared == null ? _future : null,
        initialData:
            prepared ??
            (cached != null && size != null
                ? (
                    bytes: cached,
                    size: size,
                    error: null,
                    source: _cache._cache[widget.url]!.source,
                  )
                : null),
        builder: (context, snapshot) {
          final bytes = snapshot.data?.bytes;
          final resolvedSize = snapshot.data?.size ?? size;
          Widget frame(Widget child) {
            if (widget.sizedFrame) {
              if (!widget.localLayout.hasBorderRadius) {
                return SizedBox.expand(child: child);
              }
              return LayoutBuilder(
                builder: (context, constraints) {
                  final borderRadius = widget.localLayout.resolveBorderRadius(
                    size: constraints.biggest,
                    fontSize: widget.fontSize,
                    scale: widget.imageScale,
                  );
                  return SizedBox.expand(
                    child: borderRadius == null
                        ? child
                        : ClipRRect(borderRadius: borderRadius, child: child),
                  );
                },
              );
            }
            return ReaderIllustrationFrame(
              imageSize: resolvedSize,
              fitPage: widget.fullScreen || widget.fitPage,
              preserveSize:
                  !widget.fullScreen && widget.url.startsWith('wenku-local:'),
              localLayout: widget.localLayout,
              imageScale: widget.imageScale,
              fontSize: widget.fontSize,
              alignment: widget.alignment,
              child: child,
            );
          }
          Widget localRetry() => Semantics(
            button: true,
            label: '图片加载失败，点按重试',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                AppHaptics.play(context, HapticCue.action);
                art?._images.remove(widget.url);
                _cache.evict(widget.url);
                setState(() {
                  _future = _load();
                });
              },
              child: const FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: EdgeInsets.all(2),
                  child: ArchiveIcon(
                    CupertinoIcons.arrow_clockwise,
                    size: 24,
                    ambient: true,
                  ),
                ),
              ),
            ),
          );
          if (snapshot.data?.error != null) {
            if (widget.url.startsWith('wenku-local:')) {
              return frame(localRetry());
            }
            final failure = Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ArchiveIcon(
                    CupertinoIcons.photo,
                    size: 28,
                    ambient: true,
                  ),
                  const SizedBox(height: 12),
                  AppText(_failureLabel(snapshot.data?.error)),
                  GlassTextButton(
                    onPressed: () {
                      art?._images.remove(widget.url);
                      _cache.evict(widget.url);
                      setState(() {
                        _future = _load();
                      });
                    },
                    child: const AppText('重试插图'),
                  ),
                ],
              ),
            );
            // A missing remote file must not leave a page-sized blank hole in
            // scrolling prose. Paged leaves keep their established geometry.
            return widget.fullScreen || widget.fitPage || widget.sizedFrame
                ? frame(failure)
                : Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: failure,
                  );
          }
          if ((bytes == null && preparedProvider == null) ||
              resolvedSize == null ||
              snapshot.data?.source == null) {
            return frame(
              const LoadingSkeleton(
                layout: SkeletonLayout.cover,
                label: '正在载入插图',
              ),
            );
          }
          return frame(
            LayoutBuilder(
              builder: (context, constraints) => GestureDetector(
                onTap: widget.onOpen == null
                    ? null
                    : () {
                        AppHaptics.play(context, HapticCue.action);
                        widget.onOpen!();
                      },
                child: Semantics(
                  label: widget.onOpen == null ? '章节插图' : '章节插图，点击查看大图',
                  image: true,
                  child: _IllustrationPixels(
                    prepared: identical(prepared?.source, snapshot.data!.source)
                        ? preparedProvider
                        : null,
                    cache: _cache,
                    url: widget.url,
                    bytes: bytes,
                    source: snapshot.data!.source!,
                    width: constraints.maxWidth,
                    height: constraints.maxHeight,
                    cacheWidth: readerIllustrationDecodeWidth(
                      imageSize: resolvedSize,
                      available: Size(
                        constraints.maxWidth,
                        constraints.maxHeight,
                      ),
                      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
                      fullScreen: widget.fullScreen,
                      detailResolution: widget.detailResolution,
                    ),
                    errorBuilder: (context, error, stack) =>
                        widget.url.startsWith('wenku-local:')
                        ? localRetry()
                        : Center(
                            child: GlassTextButton(
                              onPressed: () {
                                art?._images.remove(widget.url);
                                _cache.evict(widget.url);
                                setState(() {
                                  _future = _load();
                                });
                              },
                              child: const AppText('重新读取插图'),
                            ),
                          ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    return widget.sizedFrame ? content : RepaintBoundary(child: content);
  }
}

/// Retain the presented frame while a zoom requests a higher-resolution codec.
/// Replacing the source bytes still starts its own normal arrival.
class _IllustrationPixels extends StatefulWidget {
  const _IllustrationPixels({
    required this.cache,
    required this.url,
    required this.bytes,
    required this.source,
    required this.width,
    required this.height,
    this.prepared,
    required this.cacheWidth,
    required this.errorBuilder,
  });
  final ReaderIllustrationCache cache;
  final String url;
  final Uint8List? bytes;
  final _IllustrationSource source;
  final double width, height;
  final _ReaderIllustrationProvider? prepared;
  final int cacheWidth;
  final ImageErrorWidgetBuilder errorBuilder;

  @override
  State<_IllustrationPixels> createState() => _IllustrationPixelsState();
}

class _IllustrationPixelsState extends State<_IllustrationPixels> {
  bool _decoded = false;
  _ReaderIllustrationProvider? _recorded;

  @override
  void didUpdateWidget(_IllustrationPixels oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        !identical(oldWidget.source, widget.source) ||
        oldWidget.cache != widget.cache) {
      _decoded = false;
      _recorded = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider =
        (widget.prepared != null && widget.prepared!.width >= widget.cacheWidth
            ? widget.prepared
            : null) ??
        widget.cache._decodeProvider(
          widget.url,
          widget.bytes,
          widget.source,
          widget.cacheWidth,
        );
    return Image(
      image: provider,
      width: widget.width,
      height: widget.height,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, sync) {
        if (frame != null) {
          _decoded = true;
          if (_recorded != provider) {
            _recorded = provider;
            final image = widget;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                image.cache._decoded(
                  image.url,
                  image.bytes,
                  image.source,
                  provider,
                );
              }
            });
          }
        }
        // Article art is content, not a shelf-cover entrance. A ready local or
        // cached frame must not wait for the route and another cover reveal.
        // Keep gapless pixels while the same image upgrades its decode size.
        return _decoded
            ? child
            : const LoadingSkeleton(
                layout: SkeletonLayout.cover,
                label: '正在解码插图',
              );
      },
      errorBuilder: widget.errorBuilder,
    );
  }
}

class ReaderIllustrationGallery extends StatefulWidget {
  const ReaderIllustrationGallery({
    super.key,
    required this.urls,
    required this.initialUrl,
    this.cache,
    this.title = '章节插图',
    this.fileNamePrefix = '文库插图',
  }) : assert(urls.length > 0);
  final List<String> urls;
  final String initialUrl;
  final ReaderIllustrationCache? cache;
  final String title, fileNamePrefix;
  @override
  State<ReaderIllustrationGallery> createState() =>
      _ReaderIllustrationGalleryState();
}

class _ReaderIllustrationGalleryState extends State<ReaderIllustrationGallery> {
  late int _page = widget.urls
      .indexOf(widget.initialUrl)
      .clamp(0, widget.urls.length - 1);
  late final _pages = PageController(initialPage: _page);
  bool _saving = false;
  int? _dragPage;
  void _dragStart(ScaleStartDetails details) {
    _dragCancel();
    _dragPage = _pages.page!.round();
    _pages.jumpTo(_pages.offset);
  }

  void _dragUpdate(ScaleUpdateDetails details) {
    if (_dragPage == null) return;
    final position = _pages.position;
    _pages.jumpTo(
      (position.pixels - details.focalPointDelta.dx).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  void _dragEnd(ScaleEndDetails details) {
    final origin = _dragPage;
    _dragPage = null;
    if (origin == null) return;
    final distance = _pages.page! - origin;
    final velocity = -details.velocity.pixelsPerSecond.dx;
    final step = velocity.abs() > 350
        ? velocity.sign.toInt()
        : distance.abs() > .2
        ? distance.sign.toInt()
        : 0;
    final target = (origin + step).clamp(0, widget.urls.length - 1);
    if (target != origin || step != 0) {
      AppHaptics.play(
        context,
        target != origin ? HapticCue.pageTurn : HapticCue.boundary,
      );
    }
    _pages.animateToPage(
      target,
      duration: NovelMotion.contact,
      curve: NovelMotion.ease,
    );
  }

  void _dragCancel() {
    final origin = _dragPage;
    _dragPage = null;
    if (origin != null) _pages.jumpToPage(origin);
  }

  void _closeFromCanvas() {
    AppHaptics.play(context, HapticCue.action);
    Navigator.maybePop(context);
  }

  Future<void> _save(String? authorizationToken) async {
    if (_saving) return;
    final page = _page;
    setState(() => _saving = true);
    try {
      final bytes = await (widget.cache ?? ReaderIllustrationCache.shared).load(
        widget.urls[page],
      );
      final saved = await LocalPlatform.saveBookImage(
        bytes,
        '${widget.fileNamePrefix}-${page + 1}',
        authorizationToken: authorizationToken,
      );
      if (mounted && saved) showNovelFeedback(context, '已保存到相册');
    } catch (error) {
      if (mounted) {
        showNovelFeedback(context, gallerySaveFailureMessage(error));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _saveButton(BuildContext context) => GallerySaveButton(
    key: const ValueKey('book-image-save'),
    enabled: !_saving,
    foreground: Theme.of(context).colorScheme.onSurface,
    background: Theme.of(context).colorScheme.surface,
    onSave: _save,
    onError: (error) {
      if (mounted) {
        showNovelFeedback(context, gallerySaveFailureMessage(error));
      }
    },
    builder: (onPressed) => GlassIconButton(
      icon: CupertinoIcons.arrow_down_to_line,
      label: _saving ? '正在保存图片' : '保存图片',
      onPressed: onPressed,
    ),
  );

  @override
  void dispose() {
    _dragPage = null;
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    bottomNavigationBar: LocalPlatform.harmony
        ? ColoredBox(
            color: Theme.of(context).colorScheme.surface,
            child: SafeArea(
              top: false,
              minimum: const EdgeInsets.all(12),
              child: Center(
                heightFactor: 1,
                child: SizedBox(width: 160, child: _saveButton(context)),
              ),
            ),
          )
        : null,
    body: Atmosphere(
      child: GlassHeaderLayout(
        header: ArchiveHeaderBar(
          leading: GlassIconButton(
            icon: CupertinoIcons.back,
            label: '返回',
            onPressed: () => Navigator.pop(context),
          ),
          title: ArchiveRouteTitle(
            title: widget.title,
            code: 'IMAGE / ${_page + 1} OF ${widget.urls.length}',
          ),
          actions: [if (!LocalPlatform.harmony) _saveButton(context)],
        ),
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _closeFromCanvas,
          child: PageView.builder(
            key: const ValueKey('book-image-canvas'),
            controller: _pages,
            // InteractiveViewer owns both contacts from the first finger.
            // Its one-finger callbacks drive this PageView, so a small drift
            // before the second finger arrives cannot steal the pinch arena.
            physics: const NeverScrollableScrollPhysics(),
            // A drag activity ignores new pointers in its child subtree. Keep
            // paging under the image's recognizer so a second finger can land.
            pageSnapping: false,
            itemCount: widget.urls.length,
            onPageChanged: (page) => setState(() {
              _page = page;
            }),
            itemBuilder: (context, index) => _ZoomableBookImage(
              key: ValueKey((widget.urls[index], index)),
              onDragStart: _dragStart,
              onDragUpdate: _dragUpdate,
              onDragEnd: _dragEnd,
              onDragCancel: _dragCancel,
              onClose: _closeFromCanvas,
              builder: (detailResolution) => SizedBox.expand(
                child: ReaderIllustration(
                  url: widget.urls[index],
                  cache: widget.cache,
                  fullScreen: true,
                  detailResolution: detailResolution,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _ZoomableBookImage extends StatefulWidget {
  const _ZoomableBookImage({
    super.key,
    required this.builder,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
    required this.onClose,
  });
  final Widget Function(bool detailResolution) builder;
  final ValueChanged<ScaleStartDetails> onDragStart;
  final ValueChanged<ScaleUpdateDetails> onDragUpdate;
  final ValueChanged<ScaleEndDetails> onDragEnd;
  final VoidCallback onDragCancel;
  final VoidCallback onClose;
  @override
  State<_ZoomableBookImage> createState() => _ZoomableBookImageState();
}

class _ZoomableBookImageState extends State<_ZoomableBookImage>
    with SingleTickerProviderStateMixin {
  static const _initialScale = .9;
  final _transform = TransformationController();
  Size? _viewport;
  late final AnimationController _settle;
  void _applySettle() {
    if (_target != null) {
      _transform.value = _target!.lerp(
        NovelMotion.ease.transform(_settle.value),
      );
    }
  }

  Matrix4Tween? _target;
  // Keep the unused Z scale in step as InteractiveViewer uses the maximum
  // axis scale internally, including when the image is smaller than its fit.
  double get _scale => _transform.value.entry(0, 0).abs();
  Offset _tap = Offset.zero;
  final _contacts = <int>{};
  bool _multiple = false, _paging = false, _zoomed = false;
  bool _detailResolution = false;
  bool _interactionFeedback = false;
  double _startScale = _initialScale;
  Offset _startTranslation = Offset.zero;
  @override
  void initState() {
    super.initState();
    _settle = AnimationController(vsync: this, duration: NovelMotion.contact)
      ..addListener(_applySettle);
    _transform.addListener(_changed);
  }

  void _changed() {
    final zoomed = (_scale - _initialScale).abs() > .01;
    final detail = _detailResolution || _scale > _initialScale + .01;
    if (mounted && (zoomed != _zoomed || detail != _detailResolution)) {
      setState(() {
        _zoomed = zoomed;
        _detailResolution = detail;
      });
    }
  }

  void _animateTo(Matrix4 target) {
    _settle.stop();
    if (MediaQuery.disableAnimationsOf(context)) {
      _transform.value = target;
    } else {
      _target = Matrix4Tween(begin: _transform.value.clone(), end: target);
      _settle.forward(from: 0);
    }
  }

  Matrix4 _bounded(Size size, double scale, double x, double y) =>
      Matrix4.identity()
        ..translateByDouble(
          scale < 1
              ? size.width * (1 - scale) / 2
              : x.clamp(size.width * (1 - scale), 0),
          scale < 1
              ? size.height * (1 - scale) / 2
              : y.clamp(size.height * (1 - scale), 0),
          0,
          1,
        )
        ..scaleByDouble(scale, scale, scale, 1);
  @override
  void dispose() {
    _settle.dispose();
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      if (_viewport != size) {
        final scale = _viewport == null ? _initialScale : _scale;
        final translation = _transform.value.getTranslation();
        _viewport = size;
        _transform.value = _bounded(size, scale, translation.x, translation.y);
      }
      return Listener(
        onPointerDown: (event) {
          _contacts.add(event.pointer);
          if (_contacts.length > 1) {
            _multiple = true;
            _paging = false;
            widget.onDragCancel();
          }
        },
        onPointerUp: (event) => _contacts.remove(event.pointer),
        onPointerCancel: (event) {
          _contacts.remove(event.pointer);
          // ScaleRecognizer still ends a cancelled drag. Restore its source
          // page now, before that end callback can commit a turn or feedback.
          _paging = false;
          widget.onDragCancel();
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onClose,
          onDoubleTapDown: (details) => _tap = details.localPosition,
          onDoubleTap: () {
            AppHaptics.play(context, HapticCue.action);
            _animateTo(
              (_scale - _initialScale).abs() > .01
                  ? _bounded(size, _initialScale, 0, 0)
                  : _bounded(size, 2, -_tap.dx, -_tap.dy),
            );
          },
          child: InteractiveViewer(
            transformationController: _transform,
            panEnabled: _zoomed,
            minScale: .25,
            maxScale: 5,
            boundaryMargin: const EdgeInsets.all(double.infinity),
            onInteractionStart: (details) {
              _settle.stop();
              _interactionFeedback = false;
              _startScale = _scale;
              final translation = _transform.value.getTranslation();
              _startTranslation = Offset(translation.x, translation.y);
              _multiple = _contacts.length > 1 || details.pointerCount > 1;
              _paging = !_multiple && !_zoomed;
              if (_paging) widget.onDragStart(details);
            },
            onInteractionUpdate: (details) {
              if (details.pointerCount > 1) {
                _multiple = true;
                _paging = false;
                widget.onDragCancel();
              } else if (_paging && !_multiple) {
                widget.onDragUpdate(details);
              }
              if (!_paging && !_interactionFeedback) {
                final translation = _transform.value.getTranslation();
                final moved =
                    (Offset(translation.x, translation.y) - _startTranslation)
                        .distance;
                if ((_scale - _startScale).abs() > .01 || moved > .5) {
                  _interactionFeedback = true;
                  AppHaptics.play(context, HapticCue.action);
                }
              }
            },
            onInteractionEnd: (details) {
              if (_paging && !_multiple) widget.onDragEnd(details);
              _paging = false;
              final scale = _scale.clamp(.25, 5.0);
              final translation = _transform.value.getTranslation();
              _animateTo(_bounded(size, scale, translation.x, translation.y));
            },
            child: widget.builder(_detailResolution),
          ),
        ),
      );
    },
  );
}
