import 'package:flutter/material.dart';

import 'archive_motion.dart';

/// Wait for a decoded frame, then replace the static skeleton with one shallow
/// diagonal cut. Recycled rows and Hero destinations reuse the presented frame.
class CoverArrival extends StatefulWidget {
  const CoverArrival({
    super.key,
    required this.identity,
    required this.ready,
    required this.placeholder,
    required this.child,
    this.recordArrival = true,
    this.fade = false,
  });

  final Object identity;
  final bool ready;
  final Widget placeholder;
  final Widget child;
  final bool recordArrival;
  final bool fade;

  static const int _maxPresentedEntries = 2048;
  static final _presented = <Object>{};
  static bool wasPresented(Object identity) => _presented.contains(identity);
  static void markPresented(Object identity) => _markPresented(identity);
  static void _markPresented(Object identity) {
    _presented.remove(identity);
    _presented.add(identity);
    while (_presented.length > _maxPresentedEntries) {
      _presented.remove(_presented.first);
    }
  }

  @override
  State<CoverArrival> createState() => _CoverArrivalState();
}

class _CoverArrivalState extends State<CoverArrival>
    with SingleTickerProviderStateMixin {
  AnimationController? _clock;
  Animation<double>? _routeAnimation;
  ValueNotifier<bool>? _scrollActivity;
  bool _started = false;
  bool _done = false;
  bool _queued = false;
  bool _hasFrame = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final animation = route?.animation;
    if (_routeAnimation != animation) {
      _routeAnimation?.removeStatusListener(_routeChanged);
      _routeAnimation = animation;
      animation?.addStatusListener(_routeChanged);
    }
    // Do not combine an unfinished face reveal with a new paper flight.
    if (_started && route?.isCurrent == false) {
      _finish();
    } else {
      _prepare();
    }
  }

  @override
  void didUpdateWidget(CoverArrival oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.identity != oldWidget.identity) {
      _clock?.stop();
      _clock?.value = 0;
      _stopWatchingScroll();
      _started = false;
      _done = false;
      _hasFrame = false;
    }
    _prepare();
  }

  void _routeChanged(AnimationStatus status) {
    if (mounted && status == AnimationStatus.completed) {
      setState(_prepare);
    }
  }

  ValueNotifier<bool>? get _verticalScrollActivity =>
      Scrollable.maybeOf(context, axis: Axis.vertical)
          ?.position
          .isScrollingNotifier;

  void _scrollStarted() {
    if (_scrollActivity?.value == true && mounted) setState(_finish);
  }

  void _stopWatchingScroll() {
    _scrollActivity?.removeListener(_scrollStarted);
    _scrollActivity = null;
  }

  void _finish() {
    _stopWatchingScroll();
    _clock?.stop();
    _done = true;
    if (widget.recordArrival) CoverArrival._markPresented(widget.identity);
  }

  void _prepare() {
    // Image's gapless replacement retains the old pixels while a new decode
    // size resolves, but frameBuilder temporarily reports frame == null.
    // Those pixels must not be covered by the skeleton again.
    _hasFrame |= widget.ready;
    if (!_hasFrame || _done) return;
    if (!widget.recordArrival) {
      _done = true;
      return;
    }
    if (CoverArrival.wasPresented(widget.identity) ||
        MediaQuery.disableAnimationsOf(context) ||
        _verticalScrollActivity?.value == true ||
        Scrollable.recommendDeferredLoadingForContext(context)) {
      _finish();
      return;
    }
    if (_started || _queued || !_routeReady) return;
    _queued = true;
    // A newly attached Hero route can briefly report completed before its
    // actual push starts. Recheck after that first frame, never during flight.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (mounted && _hasFrame && !_done && !_started && _routeReady) {
        setState(_start);
      }
    });
  }

  bool get _routeReady =>
      TickerMode.valuesOf(context).enabled &&
      ModalRoute.of(context)?.isCurrent != false &&
      (_routeAnimation == null ||
          _routeAnimation!.status == AnimationStatus.completed);

  void _start() {
    final scrolling = _verticalScrollActivity;
    if (scrolling?.value == true) {
      _finish();
      return;
    }
    _scrollActivity = scrolling;
    _scrollActivity?.addListener(_scrollStarted);
    _started = true;
    _clock ??=
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 420),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed && mounted) {
            setState(_finish);
          }
        });
    _clock!.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasFrame || (!_started && !_done)) return widget.placeholder;
    if (_done) return widget.child;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.placeholder,
        if (widget.fade)
          FadeTransition(
            key: const ValueKey('cover-arrival-fade'),
            opacity: _clock!.drive(CurveTween(curve: Curves.easeOutCubic)),
            child: RepaintBoundary(child: widget.child),
          )
        else
          ArchivePlaneTransition(
            key: const ValueKey('cover-arrival-plane'),
            animation: _clock!,
            child: RepaintBoundary(child: widget.child),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _stopWatchingScroll();
    _routeAnimation?.removeStatusListener(_routeChanged);
    _clock?.dispose();
    super.dispose();
  }
}
