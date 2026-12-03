import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import 'app_haptics.dart';
import 'app_language.dart';

/// App adapters add controlled values, disabled states and accessibility to the
/// package's own glass controls; the package still owns touch and lens motion.
class AppGlassSwitch extends StatefulWidget {
  const AppGlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    required this.activeColor,
    required this.inactiveColor,
    required this.thumbColor,
    required this.style,
    required this.reduceMotion,
    this.haptics = true,
  });
  final bool value, reduceMotion, haptics;
  final FutureOr<void> Function(bool)? onChanged;
  final Color activeColor, inactiveColor, thumbColor;
  final easy.LiquidGlassStyle style;
  @override
  State<AppGlassSwitch> createState() => _AppGlassSwitchState();
}

class _AppGlassSwitchState extends State<AppGlassSwitch> {
  bool? _pending;
  int _request = 0;
  bool get _value => _pending ?? widget.value;
  Future<void> _change(bool value) async {
    final action = widget.onChanged;
    if (action == null || value == _value) return;
    if (widget.haptics) AppHaptics.play(context, HapticCue.selection);
    final request = ++_request;
    setState(() => _pending = value);
    try {
      await action(value);
    } finally {
      if (mounted && request == _request) setState(() => _pending = null);
    }
  }

  void _released(PointerEvent _) {
    // A cancelled save can finish while the package still lets the finger own
    // the thumb. Reconcile the controlled value after it releases that ownership.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    return Semantics(
      toggled: _value,
      enabled: enabled,
      onTap: enabled ? () => _change(!_value) : null,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.space): () {
            if (enabled) _change(!_value);
          },
          const SingleActivator(LogicalKeyboardKey.enter): () {
            if (enabled) _change(!_value);
          },
        },
        child: Focus(
          canRequestFocus: enabled,
          child: IgnorePointer(
            ignoring: !enabled,
            child: ExcludeSemantics(
              child: Listener(
                onPointerUp: _released,
                onPointerCancel: _released,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Center(
                    widthFactor: 1,
                    child: lgw.GlassSwitch(
                      value: _value,
                      useOwnLayer: true,
                      enableHaptics: false,
                      onChanged: enabled ? _change : null,
                      activeColor: widget.activeColor,
                      inactiveColor: widget.inactiveColor,
                      thumbColor: widget.thumbColor,
                      width: 56,
                      height: 28,
                      quality: widget.style.liteGlass
                          ? lgw.GlassQuality.minimal
                          : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AppGlassSlider extends StatefulWidget {
  const AppGlassSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.haptics = true,
    this.compact = false,
    required this.activeColor,
    required this.inactiveColor,
    required this.thumbColor,
    required this.style,
    required this.reduceMotion,
  });
  final double value, min, max;
  final int? divisions;
  final bool haptics;
  final bool compact;
  final ValueChanged<double>? onChanged, onChangeStart, onChangeEnd;
  final Color activeColor, inactiveColor, thumbColor;
  final easy.LiquidGlassStyle style;
  final bool reduceMotion;
  @override
  State<AppGlassSlider> createState() => _AppGlassSliderState();
}

class _AppGlassSliderState extends State<AppGlassSlider> {
  late double _draft = widget.value;
  bool _dragging = false;
  bool _changedInGesture = false;
  double _quantize(double value) {
    final span = widget.max - widget.min;
    final steps = widget.divisions;
    if (steps != null && steps > 0 && span > 0) {
      value =
          widget.min +
          ((value - widget.min) / span * steps).round() / steps * span;
    }
    return value.clamp(widget.min, widget.max);
  }

  void _change(double value) {
    final next = _quantize(value);
    if (next == _draft) return;
    final span = widget.max - widget.min;
    final steps = widget.divisions ?? 20;
    if (widget.haptics && span > 0) {
      final previousTick = ((_draft - widget.min) / span * steps).round();
      final nextTick = ((next - widget.min) / span * steps).round();
      if (next == widget.min || next == widget.max) {
        AppHaptics.play(context, HapticCue.boundary);
      } else if (!_changedInGesture || nextTick != previousTick) {
        AppHaptics.play(context, HapticCue.detent);
      }
    }
    _changedInGesture = true;
    setState(() => _draft = next);
    widget.onChanged?.call(next);
  }

  void _start(double _) {
    _dragging = true;
    _changedInGesture = false;
    widget.onChangeStart?.call(_draft);
  }

  void _end(double value) {
    final next = _quantize(value);
    _change(next);
    setState(() => _dragging = false);
    widget.onChangeEnd?.call(next);
  }

  void _adjust(double direction) {
    if (widget.onChanged == null) return;
    _start(_draft);
    _change(_adjusted(direction));
    _end(_draft);
  }

  double _adjusted(double direction) => _quantize(
    _draft + (widget.max - widget.min) / (widget.divisions ?? 20) * direction,
  );

  @override
  void didUpdateWidget(AppGlassSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dragging) _draft = _quantize(widget.value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    final span = widget.max - widget.min;
    String percent(double value) =>
        '${(span > 0 ? (value - widget.min) / span * 100 : 0).round()}%';
    return Semantics(
      slider: true,
      enabled: enabled,
      value: percent(_draft),
      increasedValue: enabled && _draft < widget.max
          ? percent(_adjusted(1))
          : null,
      decreasedValue: enabled && _draft > widget.min
          ? percent(_adjusted(-1))
          : null,
      onIncrease: enabled && _draft < widget.max ? () => _adjust(1) : null,
      onDecrease: enabled && _draft > widget.min ? () => _adjust(-1) : null,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _adjust(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _adjust(1),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _adjust(-1),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
              _adjust(-1),
        },
        child: Focus(
          canRequestFocus: enabled,
          child: IgnorePointer(
            ignoring: !enabled,
            child: ExcludeSemantics(
              child: SizedBox(
                height: widget.compact ? 44 : 48,
                child: Center(
                  child: lgw.GlassSlider(
                    value: _draft,
                    min: widget.min,
                    max: widget.max,
                    divisions: widget.divisions,
                    useOwnLayer: true,
                    onChanged: enabled ? _change : null,
                    onChangeStart: enabled ? _start : null,
                    onChangeEnd: enabled ? _end : null,
                    activeColor: enabled
                        ? widget.activeColor
                        : widget.activeColor.withValues(alpha: .4),
                    inactiveColor: widget.inactiveColor,
                    thumbColor: enabled
                        ? widget.thumbColor
                        : widget.thumbColor.withValues(alpha: .55),
                    trackHeight: widget.compact ? 5.0 : 6.0,
                    thumbRadius: widget.compact ? 12.0 : 14.0,
                    quality: widget.style.liteGlass
                        ? lgw.GlassQuality.minimal
                        : null,
                    interactionBehavior: widget.reduceMotion
                        ? lgw.GlassInteractionBehavior.none
                        : lgw.GlassInteractionBehavior.full,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AppGlassSegments<T extends Object> extends StatelessWidget {
  const AppGlassSegments({
    super.key,
    required this.groupValue,
    required this.children,
    required this.onValueChanged,
    required this.style,
    required this.pillStyle,
    required this.foregroundColor,
    this.disabledChildren = const {},
    this.haptics = true,
  });
  final T? groupValue;
  final bool haptics;
  final Map<T, Widget> children;
  final ValueChanged<T?> onValueChanged;
  final Set<T> disabledChildren;
  final easy.LiquidGlassStyle style;
  final easy.LiquidGlassSegmentedPillStyle pillStyle;
  final Color foregroundColor;
  @override
  Widget build(BuildContext context) {
    final keys = children.keys.toList();
    if (keys.length < 2) {
      return children.values.firstOrNull ?? const SizedBox.shrink();
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final selectedIndex = math.max(
      0,
      keys.indexWhere((key) => key == groupValue),
    );
    final segments = <lgw.GlassSegment>[
      for (final key in keys)
        () {
          final child = children[key]!;
          final enabled = !disabledChildren.contains(key);
          if (child is Text) {
            return lgw.GlassSegment(label: child.data ?? '', enabled: enabled);
          }
          if (child is AppText) {
            return lgw.GlassSegment(
              label: appText(context, child.data),
              enabled: enabled,
            );
          }
          return lgw.GlassSegment(
            icon: IconTheme(
              data: IconThemeData(color: dark ? Colors.white : Colors.black),
              child: child,
            ),
            enabled: enabled,
          );
        }(),
    ];
    final selectedTextStyle = TextStyle(
      fontSize: 13.5,
      height: 1.3,
      fontWeight: FontWeight.w500,
      color: dark ? Colors.white : Colors.black,
    );
    final unselectedTextStyle = TextStyle(
      fontSize: 13.5,
      height: 1.3,
      fontWeight: FontWeight.w400,
      color: (dark ? Colors.white : Colors.black).withValues(alpha: .72),
    );
    final trackColor = dark
        ? const Color(0x18FFFFFF)
        : const Color(0x10000000);
    final quality = !pillStyle.glass || style.liteGlass
        ? lgw.GlassQuality.minimal
        : null;
    void handleSelect(int index) {
      final key = keys[index];
      if (disabledChildren.contains(key)) return;
      if (haptics && key != groupValue) {
        AppHaptics.play(context, HapticCue.selection);
      }
      onValueChanged(key);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: segments.length > 6
          ? lgw.GlassSegmentedControl.scrollable(
              segments: segments,
              selectedIndex: selectedIndex,
              onSegmentSelected: handleSelect,
              height: 40,
              useOwnLayer: true,
              backgroundColor: trackColor,
              selectedTextStyle: selectedTextStyle,
              unselectedTextStyle: unselectedTextStyle,
              quality: quality,
              indicatorLens: lgw.IndicatorLensOptics.native,
            )
          : lgw.GlassSegmentedControl(
              segments: segments,
              selectedIndex: selectedIndex,
              onSegmentSelected: handleSelect,
              height: 40,
              useOwnLayer: true,
              backgroundColor: trackColor,
              selectedTextStyle: selectedTextStyle,
              unselectedTextStyle: unselectedTextStyle,
              quality: quality,
              indicatorLens: lgw.IndicatorLensOptics.native,
              indicatorJelly: lgw.IndicatorJellyPhysics.native,
            ),
    );
  }
}
