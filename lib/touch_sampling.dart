import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// 1.5 display intervals of lookback (e.g. -12.5 ms at 120 Hz, -16.7 ms at
/// 90 Hz) instead of Flutter's fixed -38 ms default: wide enough to bracket
/// Android touch-IC/driver jitter for true linear interpolation on every frame
/// while remaining imperceptible to the finger.
Duration touchSamplingOffset(double refreshHz) {
  final rate = refreshHz.isFinite && refreshHz >= 30 ? refreshHz : 60.0;
  final microseconds = (1500000 / rate).round().clamp(9000, 22000);
  return Duration(microseconds: -microseconds);
}

/// Enable Flutter's timestamp-based touch resampler across all Android refresh
/// rates. Because [TouchSamplingPolicy] actively wakes VSYNC on raw touch
/// packets, `GestureBinding._Resampler` runs its `addPostFrameCallback` at the
/// true display refresh rate (90/120+ Hz) rather than its hardcoded 60 Hz idle
/// fallback timer, smoothing phase-beat micro-judder during continuous drags.
bool shouldEnableFlutterTouchResampling(double refreshHz) => true;

/// Android touch packets can arrive with slight phase jitter relative to
/// display VSYNC (e.g. 180/240 Hz or jittery 120 Hz digitizers on 90/120 Hz
/// panels). Resample touch coordinates onto exact VSYNC timestamps using a
/// tight per-rate lookback while actively waking VSYNC on raw touch packets so
/// high-refresh panels never slip onto Flutter's 16.667 ms idle fallback timer.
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
    _previousPacketCallback = binding.platformDispatcher.onPointerDataPacket;
    binding.platformDispatcher.onPointerDataPacket = _packetHandler;
  }

  final WidgetsBinding binding;
  final bool _enabled;
  final bool _previousEnabled;
  final Duration _previousOffset;
  final Set<int> _touches = {};
  final Set<int> _rawTouchDevices = {};
  ui.PointerDataPacketCallback? _previousPacketCallback;
  late final ui.PointerDataPacketCallback _packetHandler = _onPointerDataPacket;
  int? _followUpFrame;
  bool _highRefresh = false;
  bool? _pendingResampling;
  Duration? _pendingOffset;
  bool _disposed = false;

  void _cancelFollowUp() {
    final pending = _followUpFrame;
    if (pending != null) {
      binding.cancelFrameCallbackWithId(pending);
      _followUpFrame = null;
    }
  }

  void _scheduleFollowUp() {
    _followUpFrame ??= binding.scheduleFrameCallback((_) {
      _followUpFrame = null;
      if (!_disposed && _highRefresh && _rawTouchDevices.isNotEmpty) {
        binding.scheduleFrame();
      }
    });
  }

  void _onPointerDataPacket(ui.PointerDataPacket packet) {
    if (_disposed) {
      _previousPacketCallback?.call(packet);
      return;
    }
    var wake = false;
    var activeMotion = false;
    for (final data in packet.data) {
      if (data.kind != ui.PointerDeviceKind.touch) continue;
      switch (data.change) {
        case ui.PointerChange.down:
          _rawTouchDevices.add(data.device);
          wake = true;
          activeMotion = true;
        case ui.PointerChange.move:
          if (data.physicalDeltaX != 0 || data.physicalDeltaY != 0) {
            _rawTouchDevices.add(data.device);
            wake = true;
            activeMotion = true;
          }
        case ui.PointerChange.up:
        case ui.PointerChange.cancel:
        case ui.PointerChange.remove:
          _rawTouchDevices.remove(data.device);
          wake = true;
        case ui.PointerChange.add:
        case ui.PointerChange.hover:
        case ui.PointerChange.panZoomStart:
        case ui.PointerChange.panZoomUpdate:
        case ui.PointerChange.panZoomEnd:
          break;
      }
    }
    if (_rawTouchDevices.isEmpty) {
      _cancelFollowUp();
    }
    if (_highRefresh) {
      if (wake) {
        // Wake VSYNC immediately before GestureBinding._Resampler queues the
        // packet so addPostFrameCallback samples at 90/120+ Hz instead of
        // waiting on Flutter's 16.667 ms idle fallback timer.
        binding.scheduleFrame();
      }
      if (activeMotion && _rawTouchDevices.isNotEmpty) {
        // Reserve one follow-up frame while finger motion is arriving so a
        // late hardware touch packet never stalls _Resampler or lets an LTPO
        // panel dip mid-drag. Expires after a single frame once motion stops.
        _scheduleFollowUp();
      }
    }
    _previousPacketCallback?.call(packet);
  }

  void _refresh() {
    final view = binding.platformDispatcher.implicitView;
    final refreshHz = view?.display.refreshRate ?? 60.0;
    final useResampling = shouldEnableFlutterTouchResampling(refreshHz);
    final offset = touchSamplingOffset(refreshHz);
    _highRefresh = refreshHz.isFinite && refreshHz >= 75.0;
    if (!_highRefresh) _cancelFollowUp();
    // A refresh-mode change during contact must not shift the sampling time
    // underneath a finger. Apply it once all touch contacts have ended.
    if (_touches.isEmpty && _rawTouchDevices.isEmpty) {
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
        binding.scheduleFrame();
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _touches.remove(event.pointer);
      if (_touches.isEmpty && _rawTouchDevices.isEmpty) {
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
      _rawTouchDevices.clear();
      _cancelFollowUp();
      _pendingResampling = null;
      _pendingOffset = null;
    }
  }

  void dispose() {
    if (!_enabled || _disposed) return;
    _disposed = true;
    _cancelFollowUp();
    if (identical(
      binding.platformDispatcher.onPointerDataPacket,
      _packetHandler,
    )) {
      binding.platformDispatcher.onPointerDataPacket = _previousPacketCallback;
    }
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
  const HighRefreshDragPacer({super.key, this.axis, required this.child});
  final Axis? axis;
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
    if (widget.axis != null && event.metrics.axis != widget.axis) {
      return false;
    }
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
