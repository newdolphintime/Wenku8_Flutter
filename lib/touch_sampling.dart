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
  bool _highRefresh = false;
  bool? _pendingResampling;
  Duration? _pendingOffset;
  bool _disposed = false;

  void _refresh() {
    final view = binding.platformDispatcher.implicitView;
    final refreshHz = view?.display.refreshRate ?? 60.0;
    final useResampling = shouldEnableFlutterTouchResampling(refreshHz);
    final offset = touchSamplingOffset(refreshHz);
    _highRefresh = !useResampling;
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
      final firstTouch = _touches.isEmpty;
      _touches.add(event.pointer);
      if (firstTouch && _highRefresh) {
        // Wake VSYNC and LTPO refresh ramp on touch-down before the finger
        // crosses kTouchSlop so the first drag frame lands at full rate.
        binding.scheduleFrame();
      }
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

/// Keeps active touch drags across the app aligned to 90–120+ Hz VSYNC cadence
/// on Android by reserving the next vsync while drag deltas are arriving.
/// Expires automatically after a single frame once the finger pauses or lifts.
class HighRefreshDragPacer extends StatefulWidget {
  const HighRefreshDragPacer({super.key, required this.child});
  final Widget child;

  @override
  State<HighRefreshDragPacer> createState() => _HighRefreshDragPacerState();
}

class _HighRefreshDragPacerState extends State<HighRefreshDragPacer> {
  static final _isAndroid =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  int? _nextDragFrame;

  void _cancelPending() {
    final pending = _nextDragFrame;
    if (pending != null) {
      WidgetsBinding.instance.cancelFrameCallbackWithId(pending);
      _nextDragFrame = null;
    }
  }

  bool _handleScroll(ScrollNotification event) {
    if (!_isAndroid) return false;
    final binding = WidgetsBinding.instance;
    final refreshHz =
        binding.platformDispatcher.implicitView?.display.refreshRate ?? 60.0;
    if (refreshHz < 75.0) {
      _cancelPending();
      return false;
    }
    if (event is ScrollUpdateNotification) {
      if (event.dragDetails != null && (event.scrollDelta ?? 0) != 0) {
        _nextDragFrame ??= binding.scheduleFrameCallback((_) {
          _nextDragFrame = null;
          if (mounted) binding.scheduleFrame();
        });
      } else if (event.dragDetails == null) {
        _cancelPending();
      }
    } else if (event is ScrollEndNotification) {
      _cancelPending();
    }
    return false;
  }

  @override
  void dispose() {
    _cancelPending();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
    onNotification: _handleScroll,
    child: widget.child,
  );
}
