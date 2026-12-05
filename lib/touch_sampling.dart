import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// One display interval plus a small delivery margin, not Flutter's fixed
/// -38ms default. This is input alignment, not an FPS limiter or extrapolator.
Duration touchSamplingOffset(double refreshHz) {
  final rate = refreshHz.isFinite && refreshHz >= 30 ? refreshHz : 60.0;
  final microseconds = (1000000 / rate + 2000).round().clamp(6000, 20000);
  return Duration(microseconds: -microseconds);
}

/// Flutter's Dart pointer resampler (`GestureBinding._Resampler`) hardcodes a
/// 60 Hz (16.667 ms) sampling interval when waking from idle. On 90–120+ Hz
/// Android displays (where native `InputEventReceiver` already aligns touch
/// packets to VSYNC), enabling the 60 Hz Dart resampler stalls the first drag
/// frame after idle. Keep it only on ~60 Hz panels.
bool shouldEnableFlutterTouchResampling(double refreshHz) =>
    !refreshHz.isFinite || refreshHz < 75.0;

/// Android touch packets can arrive in bursts between render frames. Resample
/// their positions at the frame clock on 60 Hz panels; high-refresh-rate panels
/// rely on native VSYNC-aligned delivery so idle-to-drag wake never quantizes
/// to Flutter's hardcoded 16.667 ms timer.
class TouchSamplingPolicy with WidgetsBindingObserver {
  TouchSamplingPolicy(
    this.binding, {
    TargetPlatform? platform,
    bool enabled = true,
  }) : _enabled =
           enabled &&
           !kIsWeb &&
           (platform ?? defaultTargetPlatform) == TargetPlatform.android,
       _previousEnabled = binding.resamplingEnabled,
       _previousOffset = binding.samplingOffset {
    if (!_enabled) return;
    _refresh();
    binding.addObserver(this);
    binding.pointerRouter.addGlobalRoute(_pointer);
  }

  final WidgetsBinding binding;
  final bool _enabled;
  final bool _previousEnabled;
  final Duration _previousOffset;
  final Set<int> _touches = {};
  bool? _pendingResampling;
  Duration? _pendingOffset;
  bool _disposed = false;

  void _refresh() {
    final view = binding.platformDispatcher.implicitView;
    final refreshHz = view?.display.refreshRate ?? 60.0;
    final useResampling = shouldEnableFlutterTouchResampling(refreshHz);
    final offset = touchSamplingOffset(refreshHz);
    // A refresh-mode change during contact must not shift the sampling time
    // underneath a finger. Apply it once all touch contacts have ended.
    if (_touches.isEmpty) {
      binding.resamplingEnabled = useResampling;
      binding.samplingOffset = offset;
      _pendingResampling = null;
      _pendingOffset = null;
    } else {
      _pendingResampling = useResampling;
      _pendingOffset = offset;
    }
  }

  void _pointer(PointerEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    if (event is PointerDownEvent) {
      _touches.add(event.pointer);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _touches.remove(event.pointer);
      if (_touches.isEmpty) {
        if (_pendingResampling != null) {
          binding.resamplingEnabled = _pendingResampling!;
          _pendingResampling = null;
        }
        if (_pendingOffset != null) {
          binding.samplingOffset = _pendingOffset!;
          _pendingOffset = null;
        }
      }
    }
  }

  @override
  void didChangeMetrics() => _refresh();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
    } else {
      // Some devices terminate contact while the activity is suspended. Do
      // not let an undelivered up event pin an old display cadence forever.
      _touches.clear();
      _pendingResampling = null;
      _pendingOffset = null;
    }
  }

  void dispose() {
    if (!_enabled || _disposed) return;
    _disposed = true;
    binding.removeObserver(this);
    binding.pointerRouter.removeGlobalRoute(_pointer);
    binding.resamplingEnabled = _previousEnabled;
    binding.samplingOffset = _previousOffset;
  }
}
