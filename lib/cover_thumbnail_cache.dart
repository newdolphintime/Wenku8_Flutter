import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:crypto/crypto.dart';

import 'dart:convert';

import 'package:path_provider/path_provider.dart';

/// Keeps disk writes out of the first visible frame and bounds retained pixels.
abstract final class CoverThumbnailCache {
  static Future<Directory>? _directory;
  static final _pending = <String, ui.Image>{};
  static Timer? _timer;
  static bool _writing = false;
  static final _scrollOwners = <Object>{};
  static bool get scrolling => _scrollOwners.isNotEmpty;
  static Future<void> _presentation = Future.value();

  static void scrollActivity(Object owner, bool active) {
    if (active) {
      _scrollOwners.add(owner);
      _timer?.cancel();
    } else {
      _scrollOwners.remove(owner);
      if (!scrolling && _pending.isNotEmpty) activity();
    }
  }

  static Future<void> presentFrame() {
    // Stagger image notifications so a row of cold covers cannot all replace
    // their placeholders and request texture work in the same frame.
    final next = _presentation.then((_) async {
      if (!scrolling) return;
      SchedulerBinding.instance.ensureVisualUpdate();
      await SchedulerBinding.instance.endOfFrame;
    });
    _presentation = next.catchError((Object _) {});
    return next;
  }

  static Future<Directory> directory() => _directory ??= () async {
    final root = await getTemporaryDirectory();
    return Directory('${root.path}/grid-covers-v1').create(recursive: true);
  }();

  static Future<String> identity(String source, String path) async {
    final stat = await File(path).stat();
    return sha256
        .convert(
          utf8.encode(
            '$source|${stat.size}|${stat.modified.microsecondsSinceEpoch}',
          ),
        )
        .toString();
  }

  static Future<File?> lookup(String key) async {
    try {
      final file = File('${(await directory()).path}/$key.png');
      return await file.exists() ? file : null;
    } catch (_) {
      return null;
    }
  }

  static Future<int?> readColor(String identity) async {
    try {
      final file = File('${(await directory()).path}/$identity.color');
      return int.tryParse(await file.readAsString());
    } catch (_) {
      return null;
    }
  }

  static Future<void> writeColor(String identity, int color) async {
    try {
      await File(
        '${(await directory()).path}/$identity.color',
      ).writeAsString('$color');
    } catch (_) {
      /* Disposable cache. */
    }
  }

  static void activity() {
    _timer?.cancel();
    if (!scrolling) _timer = Timer(const Duration(milliseconds: 1200), _flush);
  }

  static void store(String key, ui.Image image) {
    _pending.remove(key)?.dispose();
    while (_pending.length >= 8) {
      _pending.remove(_pending.keys.first)?.dispose();
    }
    _pending[key] = image.clone();
    activity();
  }

  static Future<void> _flush() async {
    if (_writing || _pending.isEmpty || scrolling) return;
    _writing = true;
    final key = _pending.keys.first;
    final image = _pending.remove(key)!;
    try {
      final dir = await directory();
      final target = File('${dir.path}/$key.png');
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes != null) {
        final stage = File('${target.path}.tmp');
        await stage.writeAsBytes(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
        await stage.rename(target.path);
      }
      // A bounded disposable cache, including old revisions and size variants.
      final files = await dir
          .list()
          .where((f) => f.path.endsWith('.png'))
          .cast<File>()
          .toList();
      if (files.length > 320) {
        final dated = await Future.wait(
          files.map((f) async => (f, await f.lastModified())),
        );
        dated.sort((a, b) => a.$2.compareTo(b.$2));
        for (final old in dated.take(files.length - 320)) {
          await old.$1.delete();
        }
      }
    } catch (_) {
      // Cache storage is optional, the displayed first frame is already ready.
    } finally {
      image.dispose();
      _writing = false;
      if (_pending.isNotEmpty) activity();
    }
  }
}

/// The scheduler releases its slot after pixels exist, while Image still owns
/// the codec and every frame returned from it.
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

/// Tracks drag and ballistic activity, including screens outside the home shell.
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
                event is ScrollUpdateNotification) {
              CoverThumbnailCache.scrollActivity(this, true);
            }
          }
          return false;
        },
        child: widget.child,
      );
}
