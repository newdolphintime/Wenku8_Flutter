import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data' show Float64List, Uint8List;
import 'dart:ui' as ui
    show
        Image,
        Paragraph,
        ParagraphBuilder,
        ParagraphConstraints,
        ParagraphStyle,
        Picture,
        PictureRecorder,
        TextStyle;

import 'library_reflow.dart';

import 'package:flutter/foundation.dart'
    show DiagnosticsProperty, SynchronousFuture, ValueListenable;

import 'dart:ui'
    show
        Codec,
        ImageByteFormat,
        ImageFilter,
        ImageShader,
        ImmutableBuffer,
        TargetImageSize,
        TileMode,
        instantiateImageCodec,
        instantiateImageCodecFromBuffer;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;
import 'package:flutter/rendering.dart'
    show BoxHitTestResult, RenderObjectVisitor, RenderProxyBox;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/services.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;

import 'archive_design.dart';
import 'archive_icons.dart';
import 'app_haptics.dart';
import 'app_window_insets.dart';
import 'catalog.dart';
import 'local_book_media.dart';
import 'local_book_import_warning.dart';
import 'cover_arrival.dart';
import 'cover_thumbnail_cache.dart';
import 'glass_optics.dart';
import 'glass_palette.dart';
import 'app_palette.dart';
import 'glass_controls.dart';
import 'app_language.dart';
export 'app_language.dart';
import 'legacy_cover.dart';
import 'loading_ui.dart';
import 'motion_ui.dart';
import 'native_effects.dart';
import 'performance_preferences.dart';
import 'scroll_edge_blur.dart';
import 'route_identity.dart';
import 'dock_layout.dart';
import 'control_material_scope.dart';

export 'scroll_edge_blur.dart' show ProgressiveBlur, ScrollEdgeProfile;
export 'loading_ui.dart';
export 'motion_ui.dart';
export 'archive_design.dart';
export 'archive_icons.dart';
export 'app_haptics.dart';
export 'glass_controls.dart';
export 'control_material_scope.dart';

const ink = Color(0xFF171717);
const accent = Color(0xFF171717);
const canvas = ArchiveDesign.background;
const hairline = Color(0xFFDAE4F2);

/// Live appearance values are shared by controls, navigation and scroll edges.
class GlassAppearance extends InheritedWidget {
  const GlassAppearance({
    super.key,
    required super.child,
    this.blur = 8,
    this.opacity = .87,
  });

  final double blur;
  final double opacity;

  static GlassAppearance of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassAppearance>() ??
      const GlassAppearance(child: SizedBox.shrink());

  static Color tintOf(BuildContext context, {required double opacity}) =>
      Theme.of(context).extension<GlassPalette>()?.tint ??
      Theme.of(context).extension<AppTonalColors>()?.tint(
        Theme.of(context).brightness,
        opacity,
      ) ??
      ArchiveDesign.glassTint(Theme.of(context).brightness, opacity: opacity);

  @override
  bool updateShouldNotify(GlassAppearance oldWidget) =>
      blur != oldWidget.blur || opacity != oldWidget.opacity;
}

/// System icons follow the app's resolved theme, including a manual theme
/// choice that differs from Android's setting. Page backgrounds paint below
/// transparent bars; SafeArea only insets interactive/readable content.
SystemUiOverlayStyle novelSystemUiStyle(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    statusBarBrightness: brightness,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: dark
        ? Brightness.light
        : Brightness.dark,
    systemNavigationBarContrastEnforced: false,
  );
}

ThemeData novelTheme(
  Brightness brightness, {
  String? fontFamily,
  AppPalettePreferences palette = const AppPalettePreferences(),
  SystemTonalColors? systemColors,
}) {
  final dark = brightness == Brightness.dark;
  final original =
      palette.source == AppPaletteSource.original ||
      palette.source == AppPaletteSource.system && systemColors == null;
  late final baseScheme = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: brightness,
    primary: dark ? Colors.white : Colors.black,
    onPrimary: dark ? Colors.black : Colors.white,
    surface: dark ? ArchiveDesign.darkSurface : ArchiveDesign.surface,
    onSurface: dark ? ArchiveDesign.darkInk : ink,
    onSurfaceVariant: dark ? ArchiveDesign.darkMuted : const Color(0xFF6B7B93),
  );
  late final classicScheme = dark
      ? baseScheme.copyWith(
          surfaceDim: ArchiveDesign.darkBackground,
          surfaceBright: ArchiveDesign.darkRaisedHigh,
          surfaceContainerLowest: ArchiveDesign.darkBackground,
          surfaceContainerLow: ArchiveDesign.darkSurface,
          surfaceContainer: ArchiveDesign.darkRaised,
          surfaceContainerHigh: const Color(0xFF1F2126),
          surfaceContainerHighest: ArchiveDesign.darkRaisedHigh,
          outline: const Color(0xFF3A3D45),
          outlineVariant: ArchiveDesign.darkOutline,
          surfaceTint: Colors.transparent,
        )
      : baseScheme.copyWith(
          surfaceContainerLowest: Colors.white,
          surfaceContainerLow: const Color(0xFFF6F9FF),
          surfaceContainer: const Color(0xFFEEF4FC),
          surfaceContainerHigh: const Color(0xFFE4EEFA),
          surfaceContainerHighest: const Color(0xFFDCE8F8),
          outline: const Color(0xFF9FB0C8),
          outlineVariant: hairline,
          surfaceTint: Colors.transparent,
        );
  final scheme = original
      ? classicScheme
      : palette.source == AppPaletteSource.system
      ? systemColors!.scheme(brightness)
      : ColorScheme.fromSeed(
          seedColor: palette.color,
          brightness: brightness,
          dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
        ).copyWith(surfaceTint: Colors.transparent);
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark
        ? ArchiveDesign.darkBackground
        : (original ? canvas : scheme.surface),
    extensions: [AppTonalColors.forScheme(scheme, original: original)],
    cupertinoOverrideTheme: CupertinoThemeData(
      brightness: brightness,
      primaryColor: scheme.primary,
      primaryContrastingColor: scheme.onPrimary,
      scaffoldBackgroundColor: scheme.surface,
    ),
    splashFactory: InkRipple.splashFactory,
    iconTheme: IconThemeData(color: dark ? Colors.white : Colors.black),
    textTheme: ThemeData(brightness: brightness).textTheme.apply(
      fontFamily: fontFamily,
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    ),
    dividerColor: original
        ? (dark ? ArchiveDesign.darkOutline : hairline)
        : scheme.outlineVariant,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ArchiveDesign.panelRadius),
        borderSide: BorderSide(
          color: original
              ? (dark ? ArchiveDesign.darkOutline : hairline)
              : scheme.outlineVariant,
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: TextStyle(color: scheme.onInverseSurface, height: 1.5),
      actionTextColor: scheme.onInverseSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ArchiveDesign.panelRadius),
      ),
    ),
  );
}

/// The package's controls share the app's milk/stone palette and optics.
abstract final class AppControls {
  static Color _accent(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (MediaQuery.highContrastOf(context)) return const Color(0xFF747474);
    if (Theme.of(context).extension<AppTonalColors>() case final colors?) {
      return colors.active;
    }
    return Color.lerp(
      scheme.onSurface,
      scheme.surface,
      scheme.brightness == Brightness.dark ? .46 : .48,
    )!;
  }

  static Color _track(BuildContext context) {
    if (Theme.of(context).extension<AppTonalColors>() case final colors?) {
      return colors.track;
    }
    final scheme = Theme.of(context).colorScheme;
    return Color.lerp(
      scheme.surface,
      scheme.onSurface,
      scheme.brightness == Brightness.dark ? .22 : .10,
    )!;
  }

  static easy.LiquidGlassStyle _material(
    BuildContext context, {
    bool plate = false,
  }) {
    final appearance = GlassAppearance.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    return easy.LiquidGlassStyle(
      shape: const easy.LiquidGlassShape.continuousRoundedRectangle(
        cornerRadius: 100,
      ),
      specular: const easy.LiquidGlassLight.specular(
        intensity: 0,
        thickness: 0,
      ),
      glow: const easy.LiquidGlassLight.glow(intensity: 0, thickness: 0),
      refractionIndex: 1.03,
      refractionWidth: plate ? 16 : 8,
      dispersion: 0,
      blur: 0,
      color: GlassAppearance.tintOf(context, opacity: appearance.opacity)
          .withValues(
            alpha: highContrast
                ? 1
                : plate
                ? appearance.opacity
                : .10,
          ),
      shadow: plate
          ? null
          : const easy.LiquidGlassShadow(blur: 6, opacity: .12, inset: 3),
      liteGlass: !PerformanceScope.of(context).glass || highContrast,
    );
  }

  static AppGlassSwitch toggle(
    BuildContext context, {
    Key? key,
    required bool value,
    required FutureOr<void> Function(bool)? onChanged,
    bool haptics = true,
  }) {
    return AppGlassSwitch(
      key: key,
      value: value,
      onChanged: onChanged,
      haptics: haptics,
      activeColor: _accent(context),
      inactiveColor: _track(context),
      thumbColor:
          Theme.of(context).extension<GlassPalette>()?.thumb ??
          Theme.of(context).extension<AppTonalColors>()?.thumb ??
          ArchiveDesign.milk,
      style: _material(context),
      reduceMotion: MediaQuery.disableAnimationsOf(context),
    );
  }

  static AppGlassSlider slider(
    BuildContext context, {
    Key? key,
    required double value,
    required ValueChanged<double>? onChanged,
    double min = 0,
    double max = 1,
    int? divisions,
    bool haptics = true,
    bool compact = false,
    ValueChanged<double>? onChangeStart,
    ValueChanged<double>? onChangeEnd,
  }) {
    return AppGlassSlider(
      key: key,
      value: value,
      min: min,
      max: max,
      divisions: divisions,
      haptics: haptics,
      compact: compact,
      onChanged: onChanged,
      onChangeStart: onChangeStart,
      onChangeEnd: onChangeEnd,
      activeColor: _accent(context),
      inactiveColor: _track(context),
      thumbColor:
          Theme.of(context).extension<GlassPalette>()?.thumb ??
          Theme.of(context).extension<AppTonalColors>()?.thumb ??
          ArchiveDesign.milk,
      style: _material(context),
      reduceMotion: MediaQuery.disableAnimationsOf(context),
    );
  }

  static Widget segments<T extends Object>(
    BuildContext context, {
    Key? key,
    required T? groupValue,
    required Map<T, Widget> children,
    required ValueChanged<T?> onValueChanged,
    Set<T> disabledChildren = const {},
    bool haptics = true,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return DefaultTextStyle.merge(
      style: TextStyle(
        color: scheme.onSurface,
        fontSize: 14,
        height: 1.4,
        fontWeight: FontWeight.w500,
      ),
      child: AppGlassSegments<T>(
        key: key,
        groupValue: groupValue,
        children: children,
        disabledChildren: disabledChildren,
        haptics: haptics,
        onValueChanged: onValueChanged,
        foregroundColor: scheme.onSurface,
        style: _material(context, plate: true),
        pillStyle: easy.LiquidGlassSegmentedPillStyle(
          animated: !MediaQuery.disableAnimationsOf(context),
          glass: PerformanceScope.of(context).glass,
          duration: NovelMotion.enter,
          glassStyle: _material(context),
          restStyle: easy.LiquidGlassStyle(
            color: scheme.onSurface.withValues(
              alpha: scheme.brightness == Brightness.dark ? .14 : .065,
            ),
          ),
        ),
      ),
    );
  }
}

class Atmosphere extends StatelessWidget {
  const Atmosphere({
    super.key,
    required this.child,
    this.headerBackground,
    this.shareGlass = false,
    this.archiveBackdrop = true,
  });
  final Widget child;
  final Widget? headerBackground;
  final bool shareGlass;
  final bool archiveBackdrop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tonal = theme.extension<AppTonalColors>();
    final content = headerBackground == null
        ? child
        : Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(child: headerBackground),
                ),
              ),
              child,
            ],
          );
    final background = archiveBackdrop
        ? Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: ArchiveBackdrop(
                  filmColor: tonal?.milk ?? theme.colorScheme.surface,
                ),
              ),
              content,
            ],
          )
        : content;
    final dark = theme.brightness == Brightness.dark;
    final body = NativeScrollEdgeGroup(
      child: shareGlass ? NativeGlassGroup(child: background) : background,
    );
    return DecoratedBox(
      decoration: dark
          ? const BoxDecoration(color: ArchiveDesign.darkBackground)
          : BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: tonal != null
                    ? [tonal.pageStart, tonal.pageEnd]
                    : [
                        theme.scaffoldBackgroundColor,
                        theme.scaffoldBackgroundColor,
                      ],
              ),
            ),
      child: DecoratedBox(
        decoration: dark
            ? const BoxDecoration()
            : const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0.0, -1.05),
                  radius: 1.15,
                  colors: [Color(0x52B8D8FF), Color(0x00F5F8FE)],
                ),
              ),
        child: body,
      ),
    );
  }
}

/// Route titles are centered on the navigation plane, not on the space left
/// over after the back button. Both sides reserve the wider control group.
class ArchiveHeaderBar extends StatelessWidget {
  const ArchiveHeaderBar({
    super.key,
    required this.title,
    required this.leading,
    this.actions = const [],
  });

  final Widget title;
  final Widget leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: CustomMultiChildLayout(
      delegate: _ArchiveHeaderLayout(),
      children: [
        LayoutId(id: 'leading', child: leading),
        LayoutId(id: 'title', child: title),
        LayoutId(
          id: 'actions',
          child: Row(mainAxisSize: MainAxisSize.min, children: actions),
        ),
      ],
    ),
  );
}

class _ArchiveHeaderLayout extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    final sideConstraints = BoxConstraints(
      maxWidth: size.width / 2,
      maxHeight: size.height,
    );
    final leading = layoutChild('leading', sideConstraints);
    final actions = layoutChild('actions', sideConstraints);
    positionChild('leading', Offset(0, (size.height - leading.height) / 2));
    positionChild(
      'actions',
      Offset(size.width - actions.width, (size.height - actions.height) / 2),
    );
    final gutter = math.max(leading.width, actions.width) + 8;
    final title = layoutChild(
      'title',
      BoxConstraints(
        maxWidth: math.max(0, size.width - gutter * 2),
        maxHeight: size.height,
      ),
    );
    positionChild(
      'title',
      Offset((size.width - title.width) / 2, (size.height - title.height) / 2),
    );
  }

  @override
  bool shouldRelayout(_ArchiveHeaderLayout oldDelegate) => false;
}

/// Content may bounce under this header; its controls never join the scroll
/// viewport's transform or stretching overscroll layer.
class FrostedHeader extends StatelessWidget {
  const FrostedHeader({
    super.key,
    required this.child,
    this.blurBackground = false,
    this.extraHeight = 0,
  });

  static const toolbarHeight = 56.0;
  static const featherHeight = 56.0;
  final Widget child;
  final bool blurBackground;
  final double extraHeight;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    // SafeArea can clear MediaQuery.padding, but the physical status bar still
    // needs its top inset.
    final statusHeight = math.max(
      padding.top,
      AppWindowInsets.viewPaddingOf(context).top,
    );
    final highContrast = MediaQuery.highContrastOf(context);
    final showBlur = !highContrast && blurBackground;
    final appearance = showBlur ? GlassAppearance.of(context) : null;
    return SizedBox(
      key: const ValueKey('frosted-navigation-plane'),
      height:
          statusHeight +
          toolbarHeight +
          extraHeight +
          (showBlur ? featherHeight : 0),
      child: Stack(
        children: [
          if (showBlur)
            Positioned.fill(
              child: ProgressiveBlur(
                maxSigma: appearance!.blur,
                plateauHeight: statusHeight,
                shadeOpacity: DockLayout.topEdgeShadeOpacity,
              ),
            ),
          if (highContrast)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(color: Theme.of(context).colorScheme.surface),
              ),
            ),
          Positioned(
            top: statusHeight,
            left: padding.left + 24,
            right: padding.right + 24,
            height: toolbarHeight + extraHeight,
            child: ControlMaterialScope.chrome(
              child: NativeGlassGroup(child: GlassForeground(child: child)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Reusable pinned navigation plane. The blur paints after the scrollable,
/// while its feather is pointer-transparent and never covers a button's hitbox.
class GlassHeaderLayout extends StatelessWidget {
  const GlassHeaderLayout({
    super.key,
    required this.body,
    required this.header,
    this.showHeader = true,
  });

  final Widget body;
  final Widget header;
  final bool showHeader;

  @override
  Widget build(BuildContext context) => !showHeader
      ? body
      : Stack(
          children: [
            Positioned.fill(child: body),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: FrostedHeader(child: header),
            ),
          ],
        );
}

/// Bottom gradient underlay removed per Liquid Glass design so scrolling
/// book covers extend cleanly beneath the clear floating GlassTabBar.
class DockUnderlay extends StatelessWidget {
  const DockUnderlay({super.key, this.contentHeight});
  final double? contentHeight;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class NovelScrollBehavior extends MaterialScrollBehavior {
  const NovelScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => axisDirectionToAxis(details.direction) == Axis.vertical
      ? AppScrollHaptics(child: child)
      : child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      getPlatform(context) == TargetPlatform.android
      ? const NovelAndroidScrollPhysics(
          parent: BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
        )
      : const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
}

/// Keep the accepted edge bounce, but not iOS's extra motion restart dead zone
/// and carried fling acceleration on Android. Gesture-arena touch slop stays
/// unchanged; accepted drag deltas, including tiny restarts, pass through.
class NovelAndroidScrollPhysics extends ScrollPhysics {
  const NovelAndroidScrollPhysics({super.parent});
  @override
  NovelAndroidScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      NovelAndroidScrollPhysics(parent: buildParent(ancestor));
  @override
  double? get dragStartDistanceMotionThreshold => null;
  @override
  double carriedMomentum(double existingVelocity) => 0;

  // Flutter's default compares logical dp/s velocity against physical screen
  // pixels (2400-3200+ on modern Android phones), so fast flings rarely trigger
  // ScrollAwareImageProvider deferral. Compare against logical viewport height.
  @override
  bool recommendDeferredLoading(
    double velocity,
    ScrollMetrics metrics,
    BuildContext context,
  ) {
    final threshold = (metrics.viewportDimension * 2.0).clamp(1200.0, 2200.0);
    return velocity.abs() > threshold;
  }
}

/// Paces deferred cover wake-ups across frames (max 3 per frame while still
/// scrolling, max 6 per frame once settled) so deferred tiles never wake up in
/// a single thundering-herd frame during fling deceleration, while skipping
/// disposed/stale tiles in O(1) without burning frame budget.
abstract final class _DeferredCoverWakeQueue {
  static final _pending = <bool Function()>[];
  static bool _scheduled = false;

  static void enqueue(bool Function() wake) {
    _pending.add(wake);
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback(_drain);
  }

  static void _drain(Duration _) {
    _scheduled = false;
    final budget = CoverThumbnailCache.scrolling ? 3 : 6;
    var ran = 0;
    while (_pending.isNotEmpty && ran < budget) {
      // LIFO: wake the most recently mounted / visible covers first.
      final task = _pending.removeLast();
      if (task()) ran++;
    }
    if (_pending.isNotEmpty) {
      _scheduled = true;
      SchedulerBinding.instance.scheduleFrameCallback(_drain);
    }
  }
}

/// Foreground stays crisp; the glass material itself carries the emission.
class GlassForeground extends StatelessWidget {
  const GlassForeground({super.key, required this.child});
  final Widget child;

  static List<Shadow> shadowsOf(BuildContext context) => const [];

  @override
  Widget build(BuildContext context) => child;
}

/// Navigation typography uses the same crisp foreground as glass controls.
class GlassText extends StatelessWidget {
  const GlassText(
    this.data, {
    super.key,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
  });
  final String data;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  @override
  Widget build(BuildContext context) => AppText(
    data,
    maxLines: maxLines,
    overflow: overflow,
    textAlign: textAlign,
    style: (style ?? const TextStyle()).copyWith(
      shadows: GlassForeground.shadowsOf(context),
    ),
  );
}

class LiquidGlass extends StatefulWidget {
  const LiquidGlass({
    super.key,
    required this.child,
    this.radius = 28,
    this.padding = EdgeInsets.zero,
    this.onTap,
    this.haptic = HapticCue.action,
    this.semanticLabel,
    this.elevated = false,
    this.thickness = 20,
    this.blur,
    this.tintColor,
    this.tintOpacity,
    this.activation = 0,
    this.touchPosition = .5,
    this.shadowStrength = 1,
    this.preserveOptics = false,
    this.morph,
    this.transparent = false,
    this.selected = false,
    this.capsule = false,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final HapticCue? haptic;
  final String? semanticLabel;
  final bool elevated;
  final double thickness;
  final double? blur;
  final Color? tintColor;
  final double? tintOpacity;
  final double activation;
  final double touchPosition;
  final double shadowStrength;
  final bool preserveOptics;
  final NativeGlassMorph? morph;
  final bool transparent;
  final bool selected;
  final bool capsule;

  @override
  State<LiquidGlass> createState() => _LiquidGlassState();
}

class _LiquidGlassState extends State<LiquidGlass> {
  bool _pressed = false;
  bool _cancelledPress = false;
  int _iconActivation = 0;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final opaque = media.highContrast && !widget.transparent;
    final surface = Theme.of(context).colorScheme.surface;
    final appearance = GlassAppearance.of(context);
    final tintOpacity = widget.tintOpacity ?? appearance.opacity;
    final tint =
        widget.tintColor ??
        GlassAppearance.tintOf(context, opacity: tintOpacity);
    final insideSolid =
        lgw.InheritedGlassSurfaceStyle.maybeOf(context) ==
        lgw.GlassSurfaceStyle.solid;
    final useLgwGlass =
        !widget.transparent &&
        !opaque &&
        !insideSolid &&
        PerformanceScope.of(context).glass;

    final interactiveContent = Material(
      color: Colors.transparent,
      child: Semantics(
        button: widget.onTap != null,
        label: widget.semanticLabel,
        child: InkWell(
          enableFeedback: false,
          onTap: widget.onTap == null
              ? null
              : () {
                  AppHaptics.play(context, widget.haptic);
                  setState(() => _iconActivation++);
                  widget.onTap!();
                },
          onTapCancel: widget.onTap == null
              ? null
              : () => _cancelledPress = true,
          onHighlightChanged: widget.onTap == null
              ? null
              : (pressed) => setState(() {
                  _pressed = pressed;
                  if (pressed) _cancelledPress = false;
                }),
          splashFactory: NoSplash.splashFactory,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          child: Padding(
            padding: widget.padding,
            child: ArchiveIconContact(
              pressed: _pressed,
              activation: _iconActivation,
              child: GlassForeground(child: widget.child),
            ),
          ),
        ),
      ),
    );

    final Widget plated;
    if (useLgwGlass) {
      final base = lgw.LiquidGlassSettings.ios27(context);
      final resolvedColor = widget.tintColor != null
          ? widget.tintColor!.withValues(alpha: dark ? 0.14 : 0.18)
          : (dark ? const Color(0x12FFFFFF) : const Color(0x28FFFFFF));
      final resolvedSettings = base.copyWith(
        glassColor: resolvedColor,
        frost: dark ? 4.0 : 4.5,
        frostOpacity: dark ? 0.24 : 0.20,
        bodyShade: dark ? 0.08 : 0.0,
        rimLight: dark ? 0.90 : 1.0,
      );
      final adaptiveQuality =
          lgw.GlassAdaptiveScopeData.maybeOf(context)?.effectiveQuality ??
          lgw.GlassQuality.premium;
      plated = lgw.AdaptiveGlass(
        shape: widget.capsule
            ? const lgw.LiquidRoundedRectangle(
                borderRadius: lgw.GlassDefaults.capsuleRadius,
              )
            : lgw.LiquidRoundedSuperellipse(borderRadius: widget.radius),
        quality: adaptiveQuality,
        useOwnLayer: true,
        isInteractive: widget.onTap != null,
        settings: resolvedSettings,
        child: interactiveContent,
      );
    } else if (insideSolid && !widget.transparent) {
      final isSelected = widget.selected;
      final solidRadius = widget.capsule ? 999.0 : widget.radius;
      final borderRadius = BorderRadius.circular(solidRadius);
      final fillColor = isSelected
          ? (dark ? const Color(0xF2FFFFFF) : const Color(0xEB18181B))
          : null;
      final fillGradient = isSelected
          ? null
          : (dark
                ? const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xDE272930), Color(0xD41B1D22)],
                  )
                : const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xEDFFFFFF), Color(0xDCF1F5FB)],
                  ));
      final hairlineColor = isSelected
          ? Colors.transparent
          : (dark ? const Color(0x22FFFFFF) : const Color(0x160F172A));
      plated = DecoratedBox(
        decoration: BoxDecoration(
          color: fillColor,
          gradient: fillGradient,
          borderRadius: borderRadius,
          border: hairlineColor == Colors.transparent
              ? null
              : Border.all(color: hairlineColor, width: 0.6),
          boxShadow: dark
              ? const [
                  BoxShadow(
                    color: Color(0x28000000),
                    blurRadius: 10,
                    offset: Offset(0, 3),
                  ),
                ]
              : const [
                  BoxShadow(
                    color: Color(0x0F18263E),
                    blurRadius: 10,
                    offset: Offset(0, 2),
                  ),
                ],
        ),
        child: ClipRRect(borderRadius: borderRadius, child: interactiveContent),
      );
    } else {
      plated = NativeBackdrop(
        bypass: widget.transparent,
        effect: NativeEffect.glass,
        radius: widget.capsule ? 999 : widget.radius,
        preserveOptics: widget.preserveOptics,
        morph: widget.morph,
        thickness: opaque || widget.transparent ? 0 : widget.thickness,
        blur: opaque || widget.transparent ? 0 : widget.blur ?? 0,
        refractiveIndex: widget.transparent ? 1 : GlassOptics.refractiveIndex,
        activation: opaque ? 0 : widget.activation,
        touchPosition: widget.touchPosition,
        emission: opaque || widget.transparent
            ? 0
            : (dark ? .024 : .010) *
                  (1 + .12 * math.max(widget.activation, _pressed ? 1 : 0)),
        tint: (opaque ? surface : tint).withValues(
          alpha: widget.transparent
              ? 0
              : opaque
              ? 1
              : tintOpacity,
        ),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            if (opaque) Positioned.fill(child: ColoredBox(color: surface)),
            interactiveContent,
          ],
        ),
      );
    }

    return AnimatedScale(
      scale: _pressed && !media.disableAnimations ? .97 : 1,
      duration: media.disableAnimations || _cancelledPress
          ? Duration.zero
          : _pressed
          ? NovelMotion.contact
          : NovelMotion.enter,
      curve: NovelMotion.settle,
      child: plated,
    );
  }
}

/// A softly refracting meniscus, with no painted selection fill.
class DockSelectionLens extends StatelessWidget {
  const DockSelectionLens({
    super.key,
    this.radius = 29,
    this.thickness = 24,
    this.activation = 0,
  });

  final double radius;
  final double thickness;
  final double activation;

  @override
  Widget build(BuildContext context) => LiquidGlass(
    radius: radius,
    thickness: thickness,
    activation: activation,
    // No duplicate optical blur or tint over the plate's live background.
    tintOpacity: 0,
    elevated: activation > 0,
    shadowStrength: activation * .65,
    child: const SizedBox.expand(),
  );
}

/// A compact icon action with the shared hit area, semantics and app haptic.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.color,
    this.haptic = HapticCue.action,
    this.liveGlass = true,
    this.transparent = false,
    this.pageHeight,
    this.compactMainPage = false,
  }) : child = null;

  /// Shares the standard hit area, glass and press response with icon actions.
  const GlassIconButton.custom({
    super.key,
    required this.child,
    required this.label,
    required this.onPressed,
    this.haptic = HapticCue.action,
    this.liveGlass = true,
    this.transparent = false,
    this.pageHeight,
    this.compactMainPage = false,
  }) : icon = null,
       color = null;

  final IconData? icon;
  final Widget? child;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  final HapticCue? haptic;

  /// Whether to sample and refract the live background.
  ///
  /// False preserves the low-cost painted glass face used by dense book rows.
  final bool liveGlass;
  final bool transparent;
  // Kept for source compatibility; density now has an explicit main-page opt-in.
  final double? pageHeight;
  final bool compactMainPage;

  @override
  Widget build(BuildContext context) {
    final compact = compactMainPage || CompactMainPageControls.of(context);
    final geometry = _compactControlGeometry(context);
    final size = compact ? Size(48, geometry.hit) : const Size.square(46);
    final content = SizedBox(
      width: size.width,
      height: size.height,
      child: _unscaleCompactContent(
        compact: compact,
        scaleX: 40 / 48,
        scaleY: geometry.scale,
        child:
            child ??
            ArchiveIcon(
              icon,
              size: compact ? 20 : 21,
              color:
                  color ??
                  (onPressed == null ? Theme.of(context).disabledColor : null),
            ),
      ),
    );
    final semanticLabel = appText(context, label);
    final action = Semantics(
      button: true,
      enabled: onPressed != null,
      child: Tooltip(
        message: semanticLabel,
        triggerMode: TooltipTriggerMode.manual,
        excludeFromSemantics: true,
        child: _scaleCompactFace(
          compact: compact,
          scaleX: 40 / 48,
          scaleY: geometry.scale,
          child: liveGlass
              ? LiquidGlass(
                  radius: 24,
                  elevated: false,
                  semanticLabel: semanticLabel,
                  onTap: onPressed,
                  haptic: haptic,
                  child: content,
                )
              : _PaintedIconAction(
                  size: size,
                  transparent: transparent,
                  label: semanticLabel,
                  onPressed: onPressed,
                  haptic: haptic,
                  child: content,
                ),
        ),
      ),
    );
    return LibraryReflowPart(
      // The label and Material button action must share one boundary instead
      // of lending the label to the enclosing book-open action.
      child: liveGlass ? action : MergeSemantics(child: action),
    );
  }
}

/// Hides a floating header glass action with a bouncy "duang" anticipation pop
/// while scrolling and springs it back once scrolling settles. While hidden,
/// painting is skipped while keeping layout size intact so the live LiquidGlass
/// layer detaches from the scene tree and pays zero GPU cost during scrolling.
class ScrollHideGlassAction extends StatefulWidget {
  const ScrollHideGlassAction({
    super.key,
    required this.hidden,
    required this.child,
    this.hideDelay = Duration.zero,
    this.showDelay = Duration.zero,
    this.reduceMotion = false,
  });

  final ValueListenable<bool> hidden;
  final Widget child;
  final Duration hideDelay;
  final Duration showDelay;
  final bool reduceMotion;

  @override
  State<ScrollHideGlassAction> createState() => _ScrollHideGlassActionState();
}

class _ScrollHideGlassActionState extends State<ScrollHideGlassAction>
    with SingleTickerProviderStateMixin {
  static const _hideDuration = Duration(milliseconds: 230);
  // Anticipation pop (~+13% swell) before zipping down to 0.
  static const _hideCurve = Cubic(0.52, -0.38, 0.76, 0.08);
  // Underdamped spring (~+16% bounce) for the liquid-glass pop-back.
  static const _showSpring = SpringDescription(
    mass: 0.68,
    stiffness: 360,
    damping: 15.6,
  );

  late final AnimationController _controller = AnimationController.unbounded(
    vsync: this,
    value: widget.hidden.value ? 0.0 : 1.0,
  )..addStatusListener(_onAnimationStatus);
  late bool _targetHidden = widget.hidden.value;
  late bool _offstage = widget.hidden.value;
  late bool _settledVisible = !widget.hidden.value;
  Timer? _staggerTimer;

  @override
  void initState() {
    super.initState();
    widget.hidden.addListener(_onHiddenChanged);
  }

  @override
  void didUpdateWidget(ScrollHideGlassAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hidden != widget.hidden) {
      oldWidget.hidden.removeListener(_onHiddenChanged);
      widget.hidden.addListener(_onHiddenChanged);
      _onHiddenChanged();
    }
  }

  @override
  void dispose() {
    _staggerTimer?.cancel();
    widget.hidden.removeListener(_onHiddenChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (!mounted) return;
    if (status != AnimationStatus.completed &&
        status != AnimationStatus.dismissed) {
      return;
    }
    if (_targetHidden && _controller.value <= 0.02) {
      _controller.value = 0.0;
      if (!_offstage || _settledVisible) {
        setState(() {
          _offstage = true;
          _settledVisible = false;
        });
      }
    } else if (!_targetHidden && (_controller.value - 1.0).abs() <= 0.02) {
      _controller.value = 1.0;
      if (_offstage || !_settledVisible) {
        setState(() {
          _offstage = false;
          _settledVisible = true;
        });
      }
    }
  }

  void _onHiddenChanged() {
    if (!mounted) return;
    final nextHidden = widget.hidden.value;
    if (nextHidden == _targetHidden) return;
    _targetHidden = nextHidden;
    _staggerTimer?.cancel();

    final reduce = widget.reduceMotion || MediaQuery.disableAnimationsOf(context);
    if (reduce) {
      _controller.stop();
      _controller.value = nextHidden ? 0.0 : 1.0;
      setState(() {
        _offstage = nextHidden;
        _settledVisible = !nextHidden;
      });
      return;
    }

    final delay = nextHidden ? widget.hideDelay : widget.showDelay;
    void start() {
      if (!mounted || _targetHidden != nextHidden) return;
      if (nextHidden) {
        if (_offstage) return;
        if (_settledVisible) {
          setState(() => _settledVisible = false);
        }
        _controller.animateTo(
          0.0,
          duration: _hideDuration,
          curve: _hideCurve,
        );
      } else {
        if (_offstage || _settledVisible) {
          setState(() {
            _offstage = false;
            _settledVisible = false;
          });
        }
        _controller.animateWith(
          SpringSimulation(_showSpring, _controller.value, 1.0, 0.9),
        );
      }
    }

    if (delay == Duration.zero) {
      start();
    } else {
      _staggerTimer = Timer(delay, start);
    }
  }

  @override
  Widget build(BuildContext context) => _RetainSizeOffstage(
    offstage: _offstage,
    child: IgnorePointer(
      ignoring: _offstage || _targetHidden,
      child: AnimatedBuilder(
        animation: _controller,
        child: widget.child,
        builder: (context, child) {
          final resting = _offstage || _settledVisible;
          final v = resting ? (_offstage ? 0.0 : 1.0) : _controller.value;
          final Matrix4 matrix;
          final double opacity;
          if (resting) {
            matrix = Matrix4.identity();
            opacity = _offstage ? 0.0 : 1.0;
          } else {
            final scale = (0.14 + 0.86 * v).clamp(0.14, 1.24);
            final overshoot = (v - 1.0).clamp(-0.15, 0.24);
            final scaleX = (scale * (1.0 + overshoot * 0.16)).clamp(0.14, 1.28);
            final scaleY = (scale * (1.0 - overshoot * 0.10)).clamp(0.14, 1.28);
            final offsetY = (1.0 - v) * -14.0;
            opacity = (v * 1.45).clamp(0.0, 1.0);
            matrix = Matrix4.identity()
              ..translateByDouble(0.0, offsetY, 0.0, 1.0)
              ..scaleByDouble(scaleX, scaleY, 1.0, 1.0);
          }
          return Opacity(
            opacity: opacity,
            child: Transform(
              alignment: Alignment.center,
              transform: matrix,
              child: child,
            ),
          );
        },
      ),
    ),
  );
}

class _RetainSizeOffstage extends SingleChildRenderObjectWidget {
  const _RetainSizeOffstage({required this.offstage, super.child});

  final bool offstage;

  @override
  _RenderRetainSizeOffstage createRenderObject(BuildContext context) =>
      _RenderRetainSizeOffstage(offstage: offstage);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderRetainSizeOffstage renderObject,
  ) {
    renderObject.offstage = offstage;
  }
}

class _RenderRetainSizeOffstage extends RenderProxyBox {
  _RenderRetainSizeOffstage({required bool offstage}) : _offstage = offstage;

  bool _offstage;

  set offstage(bool value) {
    if (_offstage == value) return;
    _offstage = value;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      !_offstage && super.hitTest(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_offstage) return;
    super.paint(context, offset);
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (_offstage) return;
    super.visitChildrenForSemantics(visitor);
  }
}

/// Retains standard keyboard, focus and gesture-arena handling without adding a
/// live backdrop pass for every visible content-row action.
class _PaintedIconAction extends StatefulWidget {
  const _PaintedIconAction({
    required this.label,
    required this.onPressed,
    required this.haptic,
    required this.child,
    required this.size,
    this.transparent = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final HapticCue? haptic;
  final Widget child;
  final bool transparent;
  final Size size;

  @override
  State<_PaintedIconAction> createState() => _PaintedIconActionState();
}

class _PaintedIconActionState extends State<_PaintedIconAction> {
  int _iconActivation = 0;

  @override
  Widget build(BuildContext context) {
    final appearance = GlassAppearance.of(context);
    final fill = widget.transparent
        ? Colors.transparent
        : MediaQuery.highContrastOf(context)
        ? Theme.of(context).colorScheme.surface
        : GlassAppearance.tintOf(
            context,
            opacity: appearance.opacity,
          ).withValues(alpha: appearance.opacity);
    return Semantics(
      label: widget.label,
      child: DecoratedBox(
        decoration: ShapeDecoration(color: fill, shape: const CircleBorder()),
        child: Material(
          type: MaterialType.transparency,
          child: IconButton(
            onPressed: widget.onPressed == null
                ? null
                : () {
                    AppHaptics.play(context, widget.haptic);
                    setState(() => _iconActivation++);
                    widget.onPressed!();
                  },
            icon: widget.child,
            iconSize: 21,
            enableFeedback: false,
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tight(widget.size),
            visualDensity: VisualDensity.standard,
            splashColor: Colors.transparent,
            style:
                IconButton.styleFrom(
                  fixedSize: widget.size,
                  shape: const CircleBorder(),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  animationDuration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : NovelMotion.contact,
                  splashFactory: NoSplash.splashFactory,
                ).copyWith(
                  foregroundBuilder: (context, states, child) =>
                      ArchiveIconContact(
                        pressed: states.contains(WidgetState.pressed),
                        activation: _iconActivation,
                        child: child!,
                      ),
                  overlayColor: const WidgetStatePropertyAll(
                    Colors.transparent,
                  ),
                  backgroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.disabled)) {
                      return Colors.transparent;
                    }
                    final alpha =
                        states.contains(WidgetState.pressed) ||
                            states.contains(WidgetState.focused)
                        ? .08
                        : states.contains(WidgetState.hovered)
                        ? .04
                        : 0.0;
                    return Theme.of(
                      context,
                    ).colorScheme.onSurface.withValues(alpha: alpha);
                  }),
                ),
          ),
        ),
      ),
    );
  }
}

/// Shared sizing for the detail and batch-action pair, including large text.
({bool stacked, double height, double extent}) glassActionDockGeometry(
  BuildContext context, {
  required String primary,
  required String secondary,
}) {
  final media = MediaQuery.of(context);
  final width = math.min(
    DockLayout.actionMaxWidth,
    media.size.width -
        media.viewPadding.horizontal -
        DockLayout.actionSideInset * 2,
  );
  final textStyle =
      Theme.of(context).textTheme.bodyMedium ??
      DefaultTextStyle.of(context).style;
  ({double width, double height}) actionSize(String text) {
    final painter = TextPainter(
      text: TextSpan(
        text: appText(context, text),
        style: textStyle.merge(
          const TextStyle(
            fontSize: DockLayout.labelFontSize,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textDirection: Directionality.of(context),
      textScaler: media.textScaler,
    )..layout();
    final result = (
      width: painter.width + DockLayout.iconSize + 37,
      height: painter.height + 24,
    );
    painter.dispose();
    return result;
  }

  final first = actionSize(primary), second = actionSize(secondary);
  final rowWidth = math.max(0.0, width - DockLayout.actionGap);
  final stacked =
      second.width > rowWidth * 5 / 12 || first.width > rowWidth * 7 / 12;
  final actionHeight = math.max(
    DockLayout.heightOf(context),
    math.max(first.height, second.height),
  );
  final height = stacked
      ? actionHeight * 2 + DockLayout.actionGap
      : actionHeight;
  return (
    stacked: stacked,
    height: height,
    extent:
        height + DockLayout.bottomPaddingOf(context, viewPadding: true) + 12,
  );
}

({double face, double hit, double scale}) _compactControlGeometry(
  BuildContext context,
) {
  final face = math.max(
    40.0,
    MediaQuery.textScalerOf(context).scale(14) * 1.4 + 12,
  );
  final hit = math.max(48.0, face + 8);
  return (face: face, hit: hit, scale: face / hit);
}

// Paint only the glass face smaller; its original hit box and gesture handling
// stay intact. Counter-scaling the foreground preserves the label/icon sizes.
Widget _scaleCompactFace({
  required bool compact,
  required double scaleY,
  double scaleX = 1,
  required Widget child,
}) => compact
    ? _CompactControlFace(scaleX: scaleX, scaleY: scaleY, child: child)
    : child;

class _CompactControlFace extends StatelessWidget {
  const _CompactControlFace({
    required this.scaleX,
    required this.scaleY,
    required this.child,
  });
  final double scaleX, scaleY;
  final Widget child;

  @override
  Widget build(BuildContext context) => Transform.scale(
    scaleX: scaleX,
    scaleY: scaleY,
    transformHitTests: false,
    child: child,
  );
}

Widget _unscaleCompactContent({
  required bool compact,
  required double scaleY,
  double scaleX = 1,
  required Widget child,
}) => compact
    ? Transform.scale(scaleX: 1 / scaleX, scaleY: 1 / scaleY, child: child)
    : child;

class GlassPillButton extends StatelessWidget {
  const GlassPillButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.loading = false,
    this.height = 54,
    this.iconSize = 18,
    this.fontSize = 14,
    this.compactMainPage = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final double height, iconSize, fontSize;
  final bool compactMainPage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compact = compactMainPage || CompactMainPageControls.of(context);
    final geometry = _compactControlGeometry(context);
    final scheme = theme.colorScheme;
    final action = loading ? null : onPressed;
    final color =
        (theme.extension<AppTonalColors>()?.action ?? scheme.onSurface)
            .withValues(alpha: action == null ? .45 : 1);
    return Semantics(
      button: true,
      enabled: action != null,
      child: _scaleCompactFace(
        compact: compact,
        scaleY: geometry.scale,
        child: LiquidGlass(
          radius: height / 2,
          capsule: true,
          thickness: 16,
          elevated: false,
          onTap: action,
          semanticLabel: label,
          child: SizedBox(
            width: 196,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: compact ? geometry.hit : height,
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: compact ? 10 : 12,
                ),
                child: _unscaleCompactContent(
                  compact: compact,
                  scaleY: geometry.scale,
                  child: loading
                      ? const SizedBox(
                          width: 128,
                          height: 18,
                          child: ExcludeSemantics(
                            child: LoadingSkeleton(
                              layout: SkeletonLayout.button,
                              label: '正在加载阅读进度',
                            ),
                          ),
                        )
                      : ArchivePart(
                          start: .58,
                          end: 1,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              ArchiveIcon(
                                icon,
                                size: compact ? 20 : iconSize,
                                color: color,
                              ),
                              const SizedBox(width: 9),
                              Flexible(
                                child: AppText(
                                  label,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: color,
                                    fontSize: fontSize,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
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

/// Compact secondary actions use the same material/press model, not a separate
/// stock button theme. Includes retry/reset without turning content cards glass.
class GlassTextButton extends StatelessWidget {
  const GlassTextButton({
    super.key,
    required this.child,
    required this.onPressed,
    this.compact = false,
    this.selected,
    this.capsule,
    this.circle = false,
    this.haptic = HapticCue.action,
    this.pageHeight,
    this.compactMainPage = false,
  });
  final Widget child;
  final VoidCallback? onPressed;
  final bool compact;
  final bool? selected;
  final bool? capsule;
  final bool circle;
  final HapticCue? haptic;
  final double? pageHeight;
  final bool compactMainPage;

  @override
  Widget build(BuildContext context) {
    final smallFace = compactMainPage || CompactMainPageControls.of(context);
    final geometry = _compactControlGeometry(context);
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final insideSolid =
        lgw.InheritedGlassSurfaceStyle.maybeOf(context) ==
        lgw.GlassSurfaceStyle.solid;
    final baseColor = (selected == true && insideSolid)
        ? (dark ? Colors.black : Colors.white)
        : ((selected == true
                  ? theme.extension<AppTonalColors>()?.action
                  : null) ??
              theme.colorScheme.onSurface);
    final isOptionChoice = selected != null;
    final useCapsule = circle || (capsule ?? !isOptionChoice);
    final foreground = baseColor.withValues(alpha: onPressed == null ? .45 : 1);
    final verticalGutter = circle
        ? 0.0
        : (smallFace
              ? (useCapsule ? (geometry.hit - geometry.face) / 2 : 0.0)
              : 3.0);
    final scaleSmall = !circle && smallFace && !useCapsule;
    final styledLabel = IconTheme.merge(
      data: IconThemeData(color: foreground),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          fontSize: circle ? 13 : 14,
          height: circle ? 1.2 : 1.4,
          fontWeight: selected == true ? FontWeight.w600 : FontWeight.w500,
          color: foreground,
        ),
        child: ArchivePart(
          start: .24,
          end: .88,
          travel: const Offset(0, 6),
          child: child,
        ),
      ),
    );
    return Padding(
      // A shared vertical gutter also separates wrapped rows and consecutive
      // actions on secondary settings pages. The optical plates never touch.
      padding: EdgeInsets.symmetric(vertical: verticalGutter),
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        selected: selected,
        child: _scaleCompactFace(
          compact: scaleSmall,
          scaleY: geometry.scale,
          child: LiquidGlass(
            radius: useCapsule ? lgw.GlassDefaults.capsuleRadius : 13,
            capsule: useCapsule,
            elevated: false,
            selected: selected == true,
            tintColor: () {
              final baseTint = GlassAppearance.tintOf(
                context,
                opacity: GlassAppearance.of(context).opacity,
              );
              if (selected == true) {
                return Color.lerp(
                  baseTint,
                  theme.extension<AppTonalColors>()?.action ??
                      theme.colorScheme.onSurface,
                  dark ? .24 : .10,
                );
              }
              return dark
                  ? Color.lerp(baseTint, theme.colorScheme.onSurface, .08)
                  : null;
            }(),
            onTap: onPressed,
            haptic: selected != null && haptic == HapticCue.action
                ? HapticCue.selection
                : haptic,
            child: circle
                ? SizedBox.square(
                    dimension: 46,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: styledLabel,
                        ),
                      ),
                    ),
                  )
                : ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: compact ? 52 : 64,
                      minHeight: smallFace
                          ? (useCapsule ? geometry.face : geometry.hit)
                          : (compact ? 42 : 46),
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 14 : 16,
                        vertical: smallFace && useCapsule
                            ? 8
                            : (compact ? 9 : 11),
                      ),
                      child: Align(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: _unscaleCompactContent(
                          compact: scaleSmall,
                          scaleY: geometry.scale,
                          child: styledLabel,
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

Widget sectionHeader(BuildContext context, String title, String subtitle) =>
    ArchiveSection(
      title: title,
      subtitle: subtitle,
      code: switch (title) {
        '更多书籍' => '02 / ARCHIVE INDEX',
        '简介' => '01 / SYNOPSIS',
        '目录' => '02 / CONTENTS',
        '使用方式' => '00 / READING MODE',
        '阅读偏好' => '01 / READING PROFILE',
        '阅读记录' || '最近阅读' => '02 / READING LOG',
        '离线阅读' => '03 / LOCAL ARCHIVE',
        '玻璃外观' => '04 / OPTICAL SURFACE',
        '本地数据' => '05 / DATA MANAGEMENT',
        '性能诊断' => '06 / DIAGNOSTICS',
        _ => '01 / CATALOG',
      },
    );

class ContentPanel extends StatefulWidget {
  const ContentPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = ArchiveDesign.panelRadius,
    this.backgroundColor,
    this.onTap,
    this.haptic = HapticCue.action,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? backgroundColor;
  final VoidCallback? onTap;
  final HapticCue? haptic;

  @override
  State<ContentPanel> createState() => _ContentPanelState();
}

class _ContentPanelState extends State<ContentPanel> {
  bool _pressed = false;
  int _iconActivation = 0;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedScale(
      scale: _pressed && !reduceMotion ? .975 : 1,
      duration: reduceMotion
          ? Duration.zero
          : _pressed
          ? NovelMotion.contact
          : NovelMotion.enter,
      curve: NovelMotion.settle,
      child: Material(
        color: widget.backgroundColor ?? Theme.of(context).colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(widget.radius),
          side: BorderSide(color: Theme.of(context).dividerColor, width: .7),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          enableFeedback: false,
          onTap: widget.onTap == null
              ? null
              : () {
                  AppHaptics.play(context, widget.haptic);
                  setState(() => _iconActivation++);
                  widget.onTap!();
                },
          onHighlightChanged: widget.onTap == null
              ? null
              : (pressed) => setState(() => _pressed = pressed),
          splashFactory: NoSplash.splashFactory,
          highlightColor: Colors.transparent,
          child: ArchiveIconContact(
            pressed: _pressed,
            activation: _iconActivation,
            child: ArchiveRegistration(
              child: Padding(padding: widget.padding, child: widget.child),
            ),
          ),
        ),
      ),
    );
  }
}

class JellyTapSurface extends StatefulWidget {
  const JellyTapSurface({
    super.key,
    this.tapKey,
    required this.child,
    required this.onTap,
    this.haptic = HapticCue.action,
  });

  final Widget child;
  final Key? tapKey;
  final VoidCallback? onTap;
  final HapticCue? haptic;

  @override
  State<JellyTapSurface> createState() => _JellyTapSurfaceState();
}

class _JellyTapSurfaceState extends State<JellyTapSurface>
    with SingleTickerProviderStateMixin {
  static const _identityScale = AlwaysStoppedAnimation<double>(1.0);
  AnimationController? _scale;
  bool _pressed = false;
  bool _cancelledPress = false;
  int _iconActivation = 0;

  void _updatePress(bool pressed) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (pressed) _cancelledPress = false;
    final needsSetState = _pressed != pressed;
    _pressed = pressed;
    if (reduceMotion || (_cancelledPress && !pressed)) {
      _scale?.value = 1.0;
    } else if (pressed) {
      final controller = _scale ??= AnimationController(
        vsync: this,
        value: 1.0,
        lowerBound: 0.985,
        upperBound: 1.0,
      );
      controller.animateTo(
        0.985,
        duration: NovelMotion.contact,
        curve: NovelMotion.settle,
      );
    } else {
      _scale?.animateTo(
        1.0,
        duration: NovelMotion.enter,
        curve: NovelMotion.settle,
      );
    }
    if (needsSetState) setState(() {});
  }

  @override
  void dispose() {
    _scale?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Keep ScaleTransition permanently in the tree with a no-op constant
    // animation until first press so scrolling mounts zero AnimationControllers
    // while pressing never remounts InkWell.
    return ScaleTransition(
      scale: _scale ?? _identityScale,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: widget.tapKey,
          enableFeedback: false,
          splashFactory: NoSplash.splashFactory,
          highlightColor: Colors.transparent,
          onTapCancel: widget.onTap == null
              ? null
              : () {
                  _cancelledPress = true;
                  _scale?.value = 1.0;
                },
          onHighlightChanged: widget.onTap == null ? null : _updatePress,
          onTap: widget.onTap == null
              ? null
              : () {
                  AppHaptics.play(context, widget.haptic);
                  setState(() => _iconActivation++);
                  widget.onTap!();
                },
          child: ArchiveIconContact(
            pressed: _pressed,
            activation: _iconActivation,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Scope distinguishes discovery, shelf and search copies of the same book.
/// Only the tapped copy shares its identity with the destination cover.
class CoverHeroTag {
  const CoverHeroTag(this.source, this.bookId);
  final Object source;
  final int bookId;

  @override
  bool operator ==(Object other) =>
      other is CoverHeroTag &&
      identical(source, other.source) &&
      bookId == other.bookId;

  @override
  int get hashCode => Object.hash(identityHashCode(source), bookId);
}

double novelCoverEffectivePixelRatio(
  double width,
  double pixelRatio, {
  bool isDetailCover = false,
}) => !isDetailCover && width <= 180 ? math.min(pixelRatio, 2.25) : pixelRatio;

int novelCoverDecodeWidth(double width, double pixelRatio) =>
    (width * pixelRatio).ceil().clamp(1, 1536);

class _CancellableCoverStreamCompleter extends MultiFrameImageStreamCompleter {
  _CancellableCoverStreamCompleter({
    required super.codec,
    required super.scale,
    required this.token,
    required this.cacheKey,
    super.debugLabel,
    super.informationCollector,
  });

  final CoverReadToken token;
  final NovelCoverImage cacheKey;
  int _listenerCount = 0;
  int _peakListeners = 0;
  bool _completed = false;
  bool _evictScheduled = false;

  @override
  void setImage(ImageInfo image) {
    _completed = true;
    super.setImage(image);
  }

  @override
  void addListener(ImageStreamListener listener) {
    _listenerCount++;
    if (_listenerCount > _peakListeners) _peakListeners = _listenerCount;
    if (!_completed && _listenerCount >= 2) {
      token.revive();
    }
    super.addListener(listener);
  }

  @override
  void removeListener(ImageStreamListener listener) {
    _listenerCount--;
    super.removeListener(listener);
    if (!_completed &&
        !_evictScheduled &&
        ((_peakListeners >= 2 && _listenerCount <= 1) || _listenerCount == 0)) {
      _evictScheduled = true;
      scheduleMicrotask(() {
        _evictScheduled = false;
        if (_completed) return;
        if ((_peakListeners >= 2 && _listenerCount <= 1) ||
            _listenerCount == 0) {
          if (token.cancelPending()) {
            PaintingBinding.instance.imageCache.evict(cacheKey);
          }
        }
      });
    }
  }
}

/// Stable-key cover image provider backed by [LocalBookMedia] or [LegacyCover].
/// Keying by `(bookId, coverUrl, revision)` rather than `Uint8List` object
/// identity keeps decoded cover thumbnails resident in Flutter's [ImageCache]
/// even when the raw encoded byte LRU evicts and reloads a cover.
@immutable
class NovelCoverImage extends ImageProvider<NovelCoverImage> {
  const NovelCoverImage({
    required this.bookId,
    required this.coverUrl,
    required this.revision,
    this.scale = 1.0,
    this.decodeWidth = 0,
    this.allowThumbnail = false,
  });

  final int decodeWidth;
  final int bookId;
  final String coverUrl;
  final int revision;
  final double scale;
  final bool allowThumbnail;

  bool get isLocal => coverUrl.startsWith('wenku-local:');

  @override
  Future<NovelCoverImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<NovelCoverImage>(this);

  @override
  ImageStreamCompleter loadImage(
    NovelCoverImage key,
    ImageDecoderCallback decode,
  ) {
    final token = CoverReadToken();
    return _CancellableCoverStreamCompleter(
      codec: _loadAsync(key, decode, token),
      scale: key.scale,
      token: token,
      cacheKey: key,
      debugLabel: 'NovelCoverImage(${key.bookId}, rev=${key.revision})',
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<NovelCoverImage>('Image key', key),
      ],
    );
  }

  Future<Codec> _decodeTarget(
    ImmutableBuffer buffer,
    int targetWidth,
    ImageDecoderCallback decode,
  ) async {
    final codec = await decode(
      buffer,
      getTargetSize: targetWidth > 0
          ? (int intrinsicWidth, int intrinsicHeight) {
              if (intrinsicWidth <= targetWidth) {
                return const TargetImageSize();
              }
              return TargetImageSize(width: targetWidth);
            }
          : null,
    );
    try {
      final first = await codec.getNextFrame();
      return FirstFrameCoverCodec(codec, first);
    } catch (_) {
      codec.dispose();
      rethrow;
    }
  }

  Future<Codec> _loadAsync(
    NovelCoverImage key,
    ImageDecoderCallback decode,
    CoverReadToken token,
  ) async {
    // O(1) memory lookup BEFORE acquiring a read slot so compact WebP disk
    // thumbnails run in their dedicated 4-slot fast lane instead of queuing
    // behind slow multi-MB original/EPUB reads (2-slot lane).
    final thumbPath = key.allowThumbnail
        ? CoverThumbnailCache.peekThumbnailPath(
            key.bookId,
            key.coverUrl,
            key.revision,
          )
        : null;
    if (thumbPath != null) {
      final thumbCodec = await LocalBookMedia.withCoverReadSlot<Codec?>(
        key.coverUrl,
        () async {
          try {
            final thumbBuffer = await ImmutableBuffer.fromFilePath(thumbPath);
            return await _decodeTarget(thumbBuffer, key.decodeWidth, decode);
          } catch (_) {
            CoverThumbnailCache.forgetThumbnail(
              key.bookId,
              key.coverUrl,
              key.revision,
            );
            return null;
          }
        },
        token: token,
        fast: true,
      );
      if (thumbCodec != null) return thumbCodec;
      if (!token.rearmForFallback()) {
        PaintingBinding.instance.imageCache.evict(key);
        return Completer<Codec>().future;
      }
    }

    return LocalBookMedia.withCoverReadSlot(
      key.coverUrl,
      () async {
        final ImmutableBuffer buffer;
        String? thumbSourcePath;
        Uint8List? thumbSourceBytes;
        Future<String?> Function()? thumbResolvePath;
        if (key.isLocal) {
          final cached = LocalBookMedia.peek(key.coverUrl);
          if (cached != null) {
            if (cached.isEmpty) {
              throw StateError('封面图片为空: ${key.coverUrl}');
            }
            thumbSourceBytes = cached;
            // Resolve any loose on-disk cover lazily when idle so large
            // (>4 MiB) memory-cached covers still encode via file path.
            thumbResolvePath = () =>
                LocalBookMedia.resolveCoverFilePath(key.coverUrl);
            buffer = await ImmutableBuffer.fromUint8List(cached);
          } else {
            final path = await LocalBookMedia.resolveCoverFilePath(
              key.coverUrl,
            );
            if (path != null) {
              try {
                thumbSourcePath = path;
                buffer = await ImmutableBuffer.fromFilePath(path);
              } catch (_) {
                LocalBookMedia.forgetCoverFilePath(key.coverUrl);
                rethrow;
              }
            } else {
              final bytes = await LocalBookMedia.loadCover(
                key.coverUrl,
                scheduled: false,
              );
              if (bytes.isEmpty) {
                throw StateError('封面图片为空: ${key.coverUrl}');
              }
              thumbSourceBytes = bytes;
              buffer = await ImmutableBuffer.fromUint8List(bytes);
            }
          }
        } else {
          final bytes =
              LegacyCover.peek(key.bookId) ??
              await LegacyCover.bytes(key.bookId, url: key.coverUrl);
          if (bytes.isEmpty) {
            throw StateError('封面图片为空: ${key.coverUrl}');
          }
          thumbSourceBytes = bytes;
          buffer = await ImmutableBuffer.fromUint8List(bytes);
        }
        final result = await _decodeTarget(buffer, key.decodeWidth, decode);
        if (key.allowThumbnail) {
          CoverThumbnailCache.scheduleThumbnail(
            bookId: key.bookId,
            url: key.coverUrl,
            revision: key.revision,
            sourcePath: thumbSourcePath,
            sourceBytes: thumbSourceBytes,
            resolveSourcePath: thumbResolvePath,
          );
        }
        return result;
      },
      token: token,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NovelCoverImage &&
          other.bookId == bookId &&
          other.coverUrl == coverUrl &&
          other.revision == revision &&
          other.scale == scale &&
          other.decodeWidth == decodeWidth &&
          other.allowThumbnail == allowThumbnail;

  @override
  int get hashCode => Object.hash(
    bookId,
    coverUrl,
    revision,
    scale,
    decodeWidth,
    allowThumbnail,
  );
}

ImageProvider<Object>? novelCoverImageProvider(
  Novel novel, {
  required double width,
  required double pixelRatio,
  bool isDetailCover = false,
  bool? allowThumbnail,
}) {
  final url = novel.coverUrl;
  if (url == null) return null;
  final revision = url.startsWith('wenku-local:')
      ? LocalBookMedia.revisionOf(url)
      : 0;
  final decodeWidth = novelCoverDecodeWidth(width, pixelRatio);
  return NovelCoverImage(
    bookId: novel.id,
    coverUrl: url,
    revision: revision,
    decodeWidth: decodeWidth,
    allowThumbnail: allowThumbnail ?? (!isDetailCover && width <= 180),
  );
}

class _CoverGlowJob {
  _CoverGlowJob(this.key, this.bookId, this.url);
  final (int, String, int) key;
  final int bookId;
  final String url;
  final listeners = <ValueChanged<Color?>>[];
  bool started = false;
  bool cancelled = false;
}

/// Extracts and caches a subtle bottom-weighted accent color from a book's
/// cover image so grid covers can emit a soft zero-flicker under-glow.
///
/// Uses a concurrency-capped LIFO queue so newly visible covers finish first
/// and off-screen widgets can cancel queued work before decoding starts.
abstract final class CoverGlowColor {
  static const _maxEntries = 512;
  static int maxConcurrent = 2;
  static final _cache = <(int, String, int), Color>{};
  static final _entries = <(int, String, int), _CoverGlowJob>{};
  static final _queue = <_CoverGlowJob>[];
  static int _active = 0;

  static int get debugQueuedCount => _queue.length;
  static int get debugActiveCount => _active;

  static (int, String, int)? _keyFor(Novel novel) {
    final url = novel.coverUrl;
    if (url == null) return null;
    final revision = url.startsWith('wenku-local:')
        ? LocalBookMedia.revisionOf(url)
        : 0;
    return (novel.id, url, revision);
  }

  static void _putCache((int, String, int) key, Color color) {
    _cache.remove(key);
    while (_cache.length >= _maxEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = color;
  }

  static bool _hasCachedBytes(_CoverGlowJob job) =>
      job.url.startsWith('wenku-local:')
      ? LocalBookMedia.peek(job.url) != null
      : LegacyCover.peek(job.bookId) != null;

  static Color? peek(Novel novel) {
    final key = _keyFor(novel);
    if (key == null) return null;
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return cached;
    }
    final stored = CoverThumbnailCache.peekGlowColor(key.$1, key.$2, key.$3);
    if (stored != null) {
      final color = Color(stored);
      _putCache(key, color);
      return color;
    }
    return null;
  }

  /// Subscribes to the cover's glow color and returns a cancel handle.
  ///
  /// Cancelling removes the job from the pending queue when no other live
  /// widget still needs the same cover and decoding has not started yet.
  static VoidCallback subscribe(Novel novel, ValueChanged<Color?> onResolved) {
    final key = _keyFor(novel);
    if (key == null) return () {};
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      var active = true;
      scheduleMicrotask(() {
        if (active) onResolved(cached);
      });
      return () => active = false;
    }
    final existing = _entries[key];
    final job = existing ?? _CoverGlowJob(key, novel.id, key.$2);
    job.listeners.add(onResolved);
    if (existing == null) {
      _entries[key] = job;
      _queue.add(job);
      _pump();
    } else if (!job.started) {
      // Refresh recency in the LIFO queue so newly visible duplicates win.
      _queue.remove(job);
      _queue.add(job);
    }
    var subscribed = true;
    return () {
      if (!subscribed) return;
      subscribed = false;
      job.listeners.remove(onResolved);
      if (job.listeners.isEmpty && !job.started) {
        job.cancelled = true;
        _queue.remove(job);
        _entries.remove(key);
      }
    };
  }

  static Future<Color?> resolve(Novel novel) {
    final key = _keyFor(novel);
    if (key == null) return SynchronousFuture<Color?>(null);
    final cached = peek(novel);
    if (cached != null) return SynchronousFuture<Color?>(cached);
    final completer = Completer<Color?>();
    subscribe(novel, (color) {
      if (!completer.isCompleted) completer.complete(color);
    });
    return completer.future;
  }

  static _CoverGlowJob? _takeNextJob() {
    // LIFO order prioritizes the most recently visible covers. Within the most
    // recent window, favor covers whose bytes are already in memory so glow
    // extraction never competes for disk/network IO with main cover loads.
    final scanFloor = math.max(0, _queue.length - 6);
    for (var i = _queue.length - 1; i >= scanFloor; i--) {
      if (_hasCachedBytes(_queue[i])) {
        return _queue.removeAt(i);
      }
    }
    return _queue.isEmpty ? null : _queue.removeLast();
  }

  static void _pump() {
    final limit = math.max(1, maxConcurrent);
    while (_active < limit && _queue.isNotEmpty) {
      final job = _takeNextJob();
      if (job == null) break;
      if (job.cancelled || job.listeners.isEmpty) {
        _entries.remove(job.key);
        continue;
      }
      job.started = true;
      _active++;
      unawaited(_run(job));
    }
  }

  static Future<void> _run(_CoverGlowJob job) async {
    Color? color;
    try {
      color = await _extract(job.key, job.bookId, job.url);
      if (color != null) {
        _putCache(job.key, color);
      }
    } catch (_) {
      color = null;
    } finally {
      _entries.remove(job.key);
      _active--;
      final listeners = List<ValueChanged<Color?>>.of(job.listeners);
      job.listeners.clear();
      for (final listener in listeners) {
        listener(color);
      }
      _pump();
    }
  }

  static Future<Color?> _extract(
    (int, String, int) key,
    int bookId,
    String url,
  ) async {
    final stored = CoverThumbnailCache.peekGlowColor(key.$1, key.$2, key.$3);
    if (stored != null) return Color(stored);
    final color = await _extractSource(bookId, url);
    if (color != null) {
      CoverThumbnailCache.recordGlowColor(
        key.$1,
        key.$2,
        key.$3,
        color.toARGB32(),
      );
    }
    return color;
  }

  static Future<Color?> _extractSource(int bookId, String url) async {
    final isLocal = url.startsWith('wenku-local:');
    ImmutableBuffer? fileBuffer;
    final Codec codec;
    if (isLocal && LocalBookMedia.peek(url) == null) {
      final filePath = await LocalBookMedia.resolveCoverFilePath(url);
      if (filePath != null) {
        try {
          fileBuffer = await ImmutableBuffer.fromFilePath(filePath);
          codec = await instantiateImageCodecFromBuffer(
            fileBuffer,
            targetWidth: 16,
            targetHeight: 22,
          );
        } catch (_) {
          fileBuffer?.dispose();
          LocalBookMedia.forgetCoverFilePath(url);
          rethrow;
        }
      } else {
        final bytes = await LocalBookMedia.loadCover(url);
        if (bytes.isEmpty) return null;
        codec = await instantiateImageCodec(
          bytes,
          targetWidth: 16,
          targetHeight: 22,
        );
      }
    } else {
      final bytes = isLocal
          ? (LocalBookMedia.peek(url) ?? await LocalBookMedia.loadCover(url))
          : (LegacyCover.peek(bookId) ??
                await LegacyCover.bytes(bookId, url: url));
      if (bytes.isEmpty) return null;
      codec = await instantiateImageCodec(
        bytes,
        targetWidth: 16,
        targetHeight: 22,
      );
    }
    try {
      final frame = await codec.getNextFrame();
      final image = frame.image;
      try {
        final data = await image.toByteData(format: ImageByteFormat.rawRgba);
        if (data == null) return null;
        final pixels = data.buffer.asUint8List();
        final w = image.width;
        final h = image.height;
        double sumR = 0, sumG = 0, sumB = 0, sumW = 0;
        double fallbackR = 0, fallbackG = 0, fallbackB = 0, fallbackW = 0;
        for (var y = 0; y < h; y++) {
          final vRatio = h <= 1 ? 1.0 : y / (h - 1);
          // Favor the lower portion of the cover so the glow harmonizes with
          // the bottom edge directly above the halo.
          final verticalWeight = vRatio < 0.35 ? 0.25 : 0.7 + 1.5 * vRatio;
          for (var x = 0; x < w; x++) {
            final offset = (y * w + x) * 4;
            final a = pixels[offset + 3];
            if (a < 128) continue;
            final r = pixels[offset];
            final g = pixels[offset + 1];
            final b = pixels[offset + 2];
            final hsl = HSLColor.fromColor(Color.fromARGB(255, r, g, b));
            fallbackR += r * verticalWeight;
            fallbackG += g * verticalWeight;
            fallbackB += b * verticalWeight;
            fallbackW += verticalWeight;
            final lightOk = hsl.lightness >= 0.12 && hsl.lightness <= 0.88;
            if (!lightOk) continue;
            final weight = verticalWeight * (0.18 + hsl.saturation * 2.6);
            sumR += r * weight;
            sumG += g * weight;
            sumB += b * weight;
            sumW += weight;
          }
        }
        final useFallback = sumW <= 0;
        final totalW = useFallback ? fallbackW : sumW;
        if (totalW <= 0) return null;
        final avgColor = Color.fromARGB(
          255,
          ((useFallback ? fallbackR : sumR) / totalW).round().clamp(0, 255),
          ((useFallback ? fallbackG : sumG) / totalW).round().clamp(0, 255),
          ((useFallback ? fallbackB : sumB) / totalW).round().clamp(0, 255),
        );
        final hsl = HSLColor.fromColor(avgColor);
        if (hsl.saturation < 0.10) {
          return HSLColor.fromAHSL(1, hsl.hue, 0.08, 0.56).toColor();
        }
        return HSLColor.fromAHSL(
          1,
          hsl.hue,
          (hsl.saturation * 1.18).clamp(0.32, 0.76),
          hsl.lightness.clamp(0.46, 0.62),
        ).toColor();
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
      fileBuffer?.dispose();
    }
  }
}

/// Subtle cover-tinted ambient halo placed behind a cover's bottom edge.
/// Renders purely via cached BoxShadow with zero ShaderMask/Image duplication.
class CoverBottomGlow extends StatefulWidget {
  const CoverBottomGlow({super.key, required this.novel, required this.width});

  final Novel novel;
  final double width;

  /// Stateless fast-path when the glow color is already resident in memory.
  /// A childless [CustomPaint] ignores hit tests and produces no semantics.
  static Widget cached({required Color color, required bool dark}) =>
      CustomPaint(
        painter: _CoverBottomGlowPainter(
          color: color,
          peakAlpha: dark ? 0.26 : 0.15,
        ),
      );

  @override
  State<CoverBottomGlow> createState() => _CoverBottomGlowState();
}

class _CoverBottomGlowState extends State<CoverBottomGlow> {
  Color? _color;
  bool _fadeIn = false;
  int _generation = 0;
  (int, String, int)? _key;
  VoidCallback? _cancel;
  ValueNotifier<bool>? _scrollNotifier;
  Timer? _settleTimer;

  @override
  void initState() {
    super.initState();
    _syncCached();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_color == null && _cancel == null && _settleTimer == null) {
      _detachScrollListener();
      _scheduleResolve();
    }
  }

  @override
  void didUpdateWidget(CoverBottomGlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextKey = CoverGlowColor._keyFor(widget.novel);
    if (_key != nextKey) {
      _cancelPending();
      _syncCached();
      if (_color == null) _scheduleResolve();
    }
  }

  void _syncCached() {
    _generation++;
    _key = CoverGlowColor._keyFor(widget.novel);
    final cached = CoverGlowColor.peek(widget.novel);
    if (cached != null) {
      _color = cached;
      _fadeIn = false;
      return;
    }
    _color = null;
    _fadeIn = true;
  }

  void _scheduleResolve() {
    if (_key == null || !mounted) return;
    final scrolling = Scrollable.maybeOf(context)?.position.isScrollingNotifier;
    _scrollNotifier = scrolling;
    scrolling?.addListener(_onScrollActivityChanged);
    if (scrolling?.value != true) _startSubscription();
  }

  void _onScrollActivityChanged() {
    _settleTimer?.cancel();
    if (_scrollNotifier?.value == true) {
      // Drop queued work when the user resumes scrolling. An active decode
      // can finish populating the cache without repainting this tile.
      _cancel?.call();
      _cancel = null;
      return;
    }
    _settleTimer = Timer(
      Duration(milliseconds: 220 + (widget.novel.id.abs() % 5) * 45),
      () {
        _settleTimer = null;
        _startSubscription();
      },
    );
  }

  void _startSubscription() {
    if (!mounted || _color != null || _key == null) return;
    final token = _generation;
    _cancel?.call();
    _cancel = CoverGlowColor.subscribe(widget.novel, (resolved) {
      _cancel = null;
      if (!mounted || token != _generation || resolved == null) return;
      _detachScrollListener();
      setState(() => _color = resolved);
    });
  }

  void _detachScrollListener() {
    _settleTimer?.cancel();
    _settleTimer = null;
    _scrollNotifier?.removeListener(_onScrollActivityChanged);
    _scrollNotifier = null;
  }

  void _cancelPending() {
    _detachScrollListener();
    _cancel?.call();
    _cancel = null;
  }

  @override
  void dispose() {
    _generation++;
    _cancelPending();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = _color;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final glow = color == null
        ? const SizedBox.shrink()
        : CustomPaint(
            painter: _CoverBottomGlowPainter(
              color: color,
              peakAlpha: dark ? 0.26 : 0.15,
            ),
          );
    return IgnorePointer(
      child: ExcludeSemantics(
        child: _fadeIn
            ? AnimatedOpacity(
                opacity: color == null ? 0 : 1,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                onEnd: () {
                  if (mounted && _color != null && _fadeIn) {
                    setState(() => _fadeIn = false);
                  }
                },
                child: glow,
              )
            : glow,
      ),
    );
  }
}

class _CoverBottomGlowPainter extends CustomPainter {
  const _CoverBottomGlowPainter({required this.color, required this.peakAlpha});

  final Color color;
  final double peakAlpha;

  static const _stops = <double>[0.0, 0.36, 0.70, 1.0];
  static const _unitRect = Rect.fromLTWH(-1, -1, 2, 2);
  static const _maxCachedPaints = 128;
  static final _paintCache = <(int, int), Paint>{};

  static Paint _cachedPaint(Color color, double peakAlpha) {
    final key = (color.toARGB32(), (peakAlpha * 1000).round());
    final cached = _paintCache.remove(key);
    if (cached != null) {
      _paintCache[key] = cached;
      return cached;
    }
    while (_paintCache.length >= _maxCachedPaints) {
      _paintCache.remove(_paintCache.keys.first);
    }
    return _paintCache[key] = Paint()
      ..shader = RadialGradient(
        colors: [
          color.withValues(alpha: peakAlpha),
          color.withValues(alpha: peakAlpha * 0.50),
          color.withValues(alpha: peakAlpha * 0.13),
          color.withValues(alpha: 0.0),
        ],
        stops: _stops,
      ).createShader(_unitRect);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || peakAlpha <= 0) return;
    final rx = size.width * 0.5;
    final ry = size.height * 0.5;
    final paint = _cachedPaint(color, peakAlpha);
    canvas.save();
    canvas.translate(rx, size.height * 0.44);
    canvas.scale(rx, ry);
    canvas.drawCircle(Offset.zero, 1.0, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CoverBottomGlowPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.peakAlpha != peakAlpha;
}

class NovelCover extends StatelessWidget {
  const NovelCover(
    this.novel, {
    super.key,
    this.width = 120,
    this.height = 164,
    this.heroTag,
    this.isDetailCover = false,
    this.fadeIn = false,
    this.showShadow = true,
    this.hardcover = true,
    this.dark,
    this.surfaceColor,
    this.disableAnimations,
    this.decodePixelRatio,
    this.locale,
    this.deferOnFastScroll = false,
  });
  final Novel novel;
  final double width;
  final double height;
  final Object? heroTag;
  final bool isDetailCover;
  final bool fadeIn;
  final bool showShadow;
  final bool hardcover;
  final bool? dark;
  final Color? surfaceColor;
  final bool? disableAnimations;
  final double? decodePixelRatio;
  final Locale? locale;
  final bool deferOnFastScroll;

  static const _hardcoverRadius = BorderRadius.only(
    topLeft: Radius.circular(2),
    bottomLeft: Radius.circular(2),
    topRight: Radius.circular(4.5),
    bottomRight: Radius.circular(4.5),
  );

  /// Idle-only prewarm for coverless TXT books: decodes an existing disk WebP
  /// into memory or bakes+persists it once before the user starts scrolling.
  static Future<bool> prewarmTypographicCover(
    Novel novel, {
    required double width,
    required double height,
    required bool dark,
    required double pixelRatio,
    required Locale locale,
    bool hardcover = true,
  }) => _HardcoverTypographicFace.prewarm(
    title: novel.title,
    author: novel.author,
    width: width,
    height: height,
    dark: dark,
    pixelRatio: pixelRatio,
    locale: locale,
    hardcover: hardcover,
  );

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? Theme.of(context).brightness == Brightness.dark;
    final hasCover = novel.coverUrl != null;
    final surface = !hasCover
        ? null
        : (surfaceColor ?? Theme.of(context).colorScheme.surface);
    final disableAnims =
        disableAnimations ?? MediaQuery.disableAnimationsOf(context);
    final decodeRatio =
        decodePixelRatio ??
        novelCoverEffectivePixelRatio(
          width,
          MediaQuery.devicePixelRatioOf(context),
          isDetailCover: isDetailCover,
        );
    final effectiveLocale =
        locale ??
        (hasCover
            ? null
            : (Localizations.maybeLocaleOf(context) ?? const Locale('zh', 'CN')));
    final cover = _visual(
      dark: isDark,
      surfaceColor: surface,
      disableAnims: disableAnims,
      decodeRatio: decodeRatio,
      locale: effectiveLocale,
    );
    final hasImportWarning = LocalBookImportWarningCover.hasWarning(novel.id);
    Widget wrapWarning(Widget child) => hasImportWarning
        ? LocalBookImportWarningCover(book: novel, width: width, child: child)
        : child;
    if (heroTag == null || disableAnims) {
      return wrapWarning(cover);
    }
    return wrapWarning(
      Hero(
        tag: heroTag!,
        transitionOnUserGestures: true,
        createRectTween: (begin, end) => PaperCoverRectTween.toHero(
          context: context,
          begin: begin,
          end: end,
          returning: !isDetailCover,
        ),
        flightShuttleBuilder: (context, animation, direction, from, to) {
          final pushing = direction == HeroFlightDirection.push;
          // Hero builds the shuttle before the destination has laid out. Both
          // cover faces already carry their explicit width in their container.
          double endpointWidth(BuildContext endpoint) {
            final hero = endpoint.widget;
            final face = hero is Hero ? hero.child : null;
            return face is Container
                ? face.constraints?.maxWidth ?? width
                : width;
          }

          final flightWidth = math.max(
            width,
            math.max(endpointWidth(from), endpointWidth(to)),
          );
          final shuttleTheme = Theme.of(context);
          final shuttleDark = shuttleTheme.brightness == Brightness.dark;
          final shuttleDpr = MediaQuery.devicePixelRatioOf(context);
          final shuttleDecodeRatio = novelCoverEffectivePixelRatio(
            width,
            shuttleDpr,
            isDetailCover: isDetailCover,
          );
          final detailDecodeRatio = novelCoverEffectivePixelRatio(
            flightWidth,
            shuttleDpr,
            isDetailCover: true,
          );
          // Prefer an already-resident cover image in ImageCache so the Hero
          // flight launches synchronously on frame 0 without blocking on a cold
          // multi-MB original decode; detail pages still decode full-res once
          // mounted.
          ImageProvider<Object>? shuttleProvider;
          final highResProvider = novelCoverImageProvider(
            novel,
            width: flightWidth,
            pixelRatio: detailDecodeRatio,
            isDetailCover: true,
            allowThumbnail: false,
          );
          if (highResProvider != null) {
            final cache = PaintingBinding.instance.imageCache;
            final highStatus = cache.statusForKey(highResProvider);
            if (highStatus.keepAlive || highStatus.live) {
              shuttleProvider = highResProvider;
            } else {
              final fastProvider = novelCoverImageProvider(
                novel,
                width: width,
                pixelRatio: shuttleDecodeRatio,
                isDetailCover: isDetailCover,
              );
              if (fastProvider != null) {
                final fastStatus = cache.statusForKey(fastProvider);
                if (fastStatus.keepAlive || fastStatus.live) {
                  shuttleProvider = fastProvider;
                } else {
                  shuttleProvider = novelCoverImageProvider(
                    novel,
                    width: width,
                    pixelRatio: shuttleDecodeRatio,
                    allowThumbnail: true,
                  );
                }
              } else {
                shuttleProvider = highResProvider;
              }
            }
          }
          return PaperCoverFlight(
            key: ValueKey('cover-flight-${novel.id}'),
            animation:
                ModalRoute.of(
                  direction == HeroFlightDirection.push ? to : from,
                )?.animation ??
                animation,
            imageProvider: shuttleProvider,
            faceSize: Size(width, height),
            beginPlane: PaperCoverPlane.fromHero(pushing ? from : to),
            endPlane: PaperCoverPlane.fromHero(pushing ? to : from),
            beginOcclusion: PaperCoverPlane.occlusionFromHero(
              pushing ? from : to,
            ),
            endOcclusion: PaperCoverPlane.occlusionFromHero(
              pushing ? to : from,
            ),
            backingColor: novel.coverUrl == null
                ? const Color(0xFF23252A)
                : shuttleTheme.colorScheme.surface,
            child: Material(
              type: MaterialType.transparency,
              child: FittedBox(
                fit: BoxFit.fill,
                child: _visual(
                  dark: shuttleDark,
                  surfaceColor: shuttleTheme.colorScheme.surface,
                  disableAnims: true,
                  decodeRatio: shuttleDecodeRatio,
                  recordArrival: false,
                ),
              ),
            ),
          );
        },
        child: cover,
      ),
    );
  }

  static const _spineCreaseColors = <Color>[
    Color(0x14000000),
    Color(0x24FFFFFF),
    Color(0x08FFFFFF),
    Color(0x1A000000),
    Color(0x0A000000),
    Color(0x29FFFFFF),
    Color(0x08FFFFFF),
    Color(0x00FFFFFF),
  ];
  static const _spineCreaseStops = <double>[
    0.0,
    0.114,
    0.243,
    0.343,
    0.414,
    0.529,
    0.700,
    1.0,
  ];

  // Compact grid/row covers avoid per-cover Gaussian blur passes on Impeller
  // (12-15 covers/frame during flings); detail covers retain full soft shadows.
  static const _compactDarkShadows = <BoxShadow>[];
  static const _compactLightShadows = <BoxShadow>[
    BoxShadow(color: Color(0x1618263E), blurRadius: 0, offset: Offset(0, 1.5)),
    BoxShadow(color: Color(0x0A18263E), blurRadius: 0, offset: Offset(0, 3)),
  ];
  static const _compactLightBorder = Border.fromBorderSide(
    BorderSide(color: Color(0x1418263E), width: 0.5),
  );
  static const _detailDarkShadows = <BoxShadow>[
    BoxShadow(color: Color(0x66000000), blurRadius: 16, offset: Offset(0, 7)),
    BoxShadow(color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 2)),
  ];
  static const _detailLightShadows = <BoxShadow>[
    BoxShadow(color: Color(0x1E18263E), blurRadius: 14, offset: Offset(0, 6)),
    BoxShadow(color: Color(0x1018263E), blurRadius: 4, offset: Offset(0, 2)),
  ];

  Widget _visual({
    required bool dark,
    Color? surfaceColor,
    required bool disableAnims,
    required double decodeRatio,
    Locale? locale,
    bool recordArrival = true,
  }) {
    const noCoverBg = Color(0xFF23252A);
    final radius = hardcover ? _hardcoverRadius : BorderRadius.zero;
    final url = novel.coverUrl;
    final compactShadow = !isDetailCover && width <= 160;
    Widget buildFallback({
      BorderRadius? borderRadius,
      bool includeChrome = false,
    }) => _HardcoverTypographicFace(
      title: novel.title,
      author: novel.author,
      width: width,
      height: height,
      dark: dark,
      borderRadius: borderRadius,
      hardcover: hardcover,
      includeChrome: includeChrome,
      pixelRatio: decodeRatio,
      locale: locale,
      deferOnFastScroll: deferOnFastScroll,
    );
    final Widget content;
    if (url == null) {
      // Pre-rendered to a cached ui.Image including gradient, vertical Songti
      // typography, 14% spine crease, and hardcover border in 1 drawImageRect.
      content = buildFallback(
        borderRadius: hardcover ? radius : null,
        includeChrome: hardcover,
      );
    } else {
      final revision = url.startsWith('wenku-local:')
          ? LocalBookMedia.revisionOf(url)
          : 0;
      final coverIdentity = (novel.id, url, revision);
      content = _RoundedCoverImage(
        key: ValueKey(('book-cover', novel.id, url)),
        provider: novelCoverImageProvider(
          novel,
          width: width,
          pixelRatio: decodeRatio,
          isDetailCover: isDetailCover,
        )!,
        identity: coverIdentity,
        hardcover: hardcover,
        borderRadius: radius,
        filterQuality: isDetailCover ? FilterQuality.medium : FilterQuality.low,
        recordArrival: recordArrival,
        disableAnims: disableAnims,
        fadeIn: fadeIn,
        deferOnFastScroll: deferOnFastScroll,
        surfaceColor: surfaceColor,
        fallbackBuilder: () => buildFallback(
          borderRadius: hardcover ? radius : null,
          includeChrome: hardcover,
        ),
      );
    }
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: url == null
            ? noCoverBg
            : (dark ? const Color(0xFF1A1B1E) : Colors.white),
        borderRadius: radius,
        border: showShadow && compactShadow && !dark
            ? _compactLightBorder
            : null,
        boxShadow: showShadow
            ? (compactShadow
                  ? (dark ? _compactDarkShadows : _compactLightShadows)
                  : (dark ? _detailDarkShadows : _detailLightShadows))
            : const [],
      ),
      child: content,
    );
  }
}

class _CoverShaderHolder {
  ImageShader? _shader;
  ui.Image? _image;
  Size? _size;
  FilterQuality? _quality;
  Paint? _paint;

  Paint paintFor(ui.Image image, Size size, FilterQuality quality) {
    if (_paint != null &&
        identical(_image, image) &&
        _size == size &&
        _quality == quality) {
      return _paint!;
    }
    _shader?.dispose();
    final iw = image.width.toDouble();
    final ih = image.height.toDouble();
    final scale = math.max(size.width / iw, size.height / ih);
    final dx = (size.width - iw * scale) * 0.5;
    final dy = (size.height - ih * scale) * 0.5;
    final matrix = Float64List(16)
      ..[0] = scale
      ..[5] = scale
      ..[10] = 1.0
      ..[12] = dx
      ..[13] = dy
      ..[15] = 1.0;
    final shader = ImageShader(
      image,
      TileMode.clamp,
      TileMode.clamp,
      matrix,
      filterQuality: quality,
    );
    _shader = shader;
    _image = image;
    _size = size;
    _quality = quality;
    return _paint = Paint()
      ..shader = shader
      ..filterQuality = quality
      ..isAntiAlias = true;
  }

  void dispose() {
    _shader?.dispose();
    _shader = null;
    _image = null;
    _size = null;
    _quality = null;
    _paint = null;
  }
}

/// Renders a rounded hardcover image + 14% left spine crease in a single
/// [CustomPaint] using [ImageShader] on [Canvas.drawRRect], eliminating the
/// per-tile [ClipRRect] stencil/layer pass, [Stack], and [Image]'s unused
/// [createLocalImageConfiguration] InheritedWidget subscriptions.
class _RoundedCoverImage extends StatefulWidget {
  const _RoundedCoverImage({
    super.key,
    required this.provider,
    required this.identity,
    required this.hardcover,
    required this.borderRadius,
    required this.filterQuality,
    required this.recordArrival,
    required this.disableAnims,
    required this.fadeIn,
    this.deferOnFastScroll = false,
    required this.surfaceColor,
    required this.fallbackBuilder,
  });

  final ImageProvider<Object> provider;
  final Object identity;
  final bool hardcover;
  final BorderRadius borderRadius;
  final FilterQuality filterQuality;
  final bool recordArrival;
  final bool disableAnims;
  final bool fadeIn;
  final bool deferOnFastScroll;
  final Color? surfaceColor;
  final Widget Function() fallbackBuilder;

  @override
  State<_RoundedCoverImage> createState() => _RoundedCoverImageState();
}

class _RoundedCoverImageState extends State<_RoundedCoverImage> {
  final _shaderHolder = _CoverShaderHolder();
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageInfo? _imageInfo;
  bool _failed = false;
  bool _resolvingInBuild = false;
  bool _deferred = false;
  int _deferEpoch = 0;

  @override
  void initState() {
    super.initState();
    _resolveOrDefer(widget.provider, inBuildPhase: true);
  }

  @override
  void didUpdateWidget(_RoundedCoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.provider != oldWidget.provider) {
      _resolveOrDefer(widget.provider, inBuildPhase: true);
    }
  }

  void _resolveOrDefer(
    ImageProvider<Object> provider, {
    required bool inBuildPhase,
  }) {
    _deferEpoch++;
    _deferred = false;
    // Already-decoded RAM hits attach synchronously with zero I/O or decode
    // cost even at peak fling velocity.
    final status = PaintingBinding.instance.imageCache.statusForKey(provider);
    if (status.keepAlive || status.live) {
      _resolve(provider, inBuildPhase: inBuildPhase);
      return;
    }
    if (widget.deferOnFastScroll &&
        Scrollable.recommendDeferredLoadingForContext(context)) {
      _unsubscribe();
      _failed = false;
      _deferred = true;
      final epoch = _deferEpoch;
      void poll(Duration _) {
        if (!mounted || !_deferred || _deferEpoch != epoch) return;
        if (Scrollable.recommendDeferredLoadingForContext(context)) {
          SchedulerBinding.instance.scheduleFrameCallback(poll);
          return;
        }
        _deferred = false;
        // Pace deferred wake-ups across frames so deceleration never triggers
        // a 15-cover thundering-herd decode + setState spike in a single frame.
        _DeferredCoverWakeQueue.enqueue(() {
          if (!mounted || _deferEpoch != epoch) return false;
          // Called from a frame callback (not initState/didUpdateWidget), so
          // synchronous ImageCache deliveries MUST trigger setState to repaint.
          _resolve(widget.provider, inBuildPhase: false);
          return true;
        });
      }

      SchedulerBinding.instance.scheduleFrameCallback(poll);
      return;
    }
    _resolve(provider, inBuildPhase: inBuildPhase);
  }

  void _resolve(
    ImageProvider<Object> provider, {
    required bool inBuildPhase,
  }) {
    _unsubscribe();
    _failed = false;
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      _handleImage,
      onError: _handleError,
    );
    _stream = stream;
    _listener = listener;
    _resolvingInBuild = inBuildPhase;
    stream.addListener(listener);
    _resolvingInBuild = false;
  }

  void _unsubscribe() {
    final stream = _stream;
    final listener = _listener;
    if (stream != null && listener != null) {
      stream.removeListener(listener);
    }
    _stream = null;
    _listener = null;
  }

  void _handleImage(ImageInfo info, bool synchronousCall) {
    final oldInfo = _imageInfo;
    if (oldInfo != null && identical(oldInfo.image, info.image)) {
      info.dispose();
      return;
    }
    void apply() {
      _shaderHolder.dispose();
      _imageInfo = info;
      _failed = false;
      oldInfo?.dispose();
    }

    if (_resolvingInBuild) {
      apply();
    } else if (mounted) {
      setState(apply);
    } else {
      info.dispose();
    }
  }

  void _handleError(Object exception, StackTrace? stackTrace) {
    void apply() {
      _shaderHolder.dispose();
      _imageInfo?.dispose();
      _imageInfo = null;
      _failed = true;
    }

    if (_resolvingInBuild) {
      apply();
    } else if (mounted) {
      setState(apply);
    }
  }

  @override
  void dispose() {
    _deferEpoch++;
    _deferred = false;
    _unsubscribe();
    _shaderHolder.dispose();
    _imageInfo?.dispose();
    _imageInfo = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.fallbackBuilder();
    final image = _imageInfo?.image;
    final painted = CustomPaint(
      painter: _RoundedCoverPainter(
        image: image,
        shaderHolder: _shaderHolder,
        hardcover: widget.hardcover,
        borderRadius: widget.borderRadius,
        filterQuality: widget.filterQuality,
      ),
    );
    if (widget.deferOnFastScroll && !widget.fadeIn) {
      if (image != null && widget.recordArrival) {
        CoverArrival.markPresented(widget.identity);
      }
      return painted;
    }
    if (image != null) {
      if (!widget.recordArrival ||
          widget.disableAnims ||
          CoverArrival.wasPresented(widget.identity) ||
          CoverThumbnailCache.scrolling) {
        if (widget.recordArrival) CoverArrival.markPresented(widget.identity);
        return painted;
      }
    } else if (CoverThumbnailCache.scrolling ||
        CoverArrival.wasPresented(widget.identity)) {
      return painted;
    }
    final arrival = CoverArrival(
      identity: widget.identity,
      ready: image != null,
      placeholder: ColoredBox(
        color: widget.surfaceColor ?? Theme.of(context).colorScheme.surface,
        child: const LoadingSkeleton(
          layout: SkeletonLayout.cover,
          label: '正在载入封面',
        ),
      ),
      recordArrival: widget.recordArrival,
      fade: widget.fadeIn,
      child: painted,
    );
    return widget.hardcover
        ? ClipRRect(borderRadius: widget.borderRadius, child: arrival)
        : arrival;
  }
}

class _RoundedCoverPainter extends CustomPainter {
  const _RoundedCoverPainter({
    required this.image,
    required this.shaderHolder,
    required this.hardcover,
    required this.borderRadius,
    required this.filterQuality,
  });

  final ui.Image? image;
  final _CoverShaderHolder shaderHolder;
  final bool hardcover;
  final BorderRadius borderRadius;
  final FilterQuality filterQuality;

  static final _creasePaintCache = <int, Paint>{};

  static Paint _creasePaintFor(double stripWidth) {
    final key = (stripWidth * 2).round().clamp(1, 2000);
    return _creasePaintCache.putIfAbsent(key, () {
      if (_creasePaintCache.length >= 24) {
        _creasePaintCache.remove(_creasePaintCache.keys.first);
      }
      return Paint()
        ..shader = const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: NovelCover._spineCreaseColors,
          stops: NovelCover._spineCreaseStops,
        ).createShader(Rect.fromLTWH(0, 0, key / 2, 1));
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final img = image;
    if (img != null && img.width > 0 && img.height > 0) {
      final paint = shaderHolder.paintFor(img, size, filterQuality);
      if (hardcover) {
        canvas.drawRRect(borderRadius.toRRect(rect), paint);
      } else {
        canvas.drawRect(rect, paint);
      }
    }
    if (hardcover) {
      final stripW = size.width * 0.14;
      if (stripW > 0) {
        final creaseRect = Rect.fromLTWH(0, 0, stripW, size.height);
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            creaseRect,
            topLeft: borderRadius.topLeft,
            bottomLeft: borderRadius.bottomLeft,
          ),
          _creasePaintFor(stripW),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_RoundedCoverPainter oldDelegate) =>
      !identical(oldDelegate.image, image) ||
      oldDelegate.hardcover != hardcover ||
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.filterQuality != filterQuality;
}

/// Editorial right-to-left vertical Songti hardcover face for coverless books.
/// Renders live on its first frame (never blank) while asynchronously baking a
/// GPU-backed `ui.Image` via `Picture.toImage` into a bounded LRU cache. Each
/// mounted tile holds its own ref-counted `.clone()` so cache eviction or
/// memory pressure can never dispose an image that is still on screen.
class _HardcoverTypographicFace extends StatefulWidget {
  const _HardcoverTypographicFace({
    required this.title,
    required this.author,
    required this.width,
    required this.height,
    required this.dark,
    this.borderRadius,
    this.hardcover = true,
    this.includeChrome = false,
    this.pixelRatio = 2.0,
    this.locale,
    this.deferOnFastScroll = false,
  });

  final String title;
  final String author;
  final double width;
  final double height;
  final bool dark;
  final BorderRadius? borderRadius;
  final bool hardcover;
  final bool includeChrome;
  final double pixelRatio;
  final Locale? locale;
  final bool deferOnFastScroll;

  static const _serifFallback = <String>[
    'Noto Serif CJK SC',
    'Source Han Serif SC',
    'Songti SC',
    'STSong',
    'serif',
  ];

  static const _orphanClose = <String>{
    '︶',
    '︼',
    '︾',
    '﹀',
    '﹂',
    '﹄',
    '。',
    '！',
    '？',
  };

  static const _darkGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF303238), Color(0xFF23252A), Color(0xFF1B1D22)],
    stops: [0.0, 0.52, 1.0],
  );

  static const _lightGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF2C2E34), Color(0xFF222429), Color(0xFF1A1B20)],
    stops: [0.0, 0.52, 1.0],
  );

  static const _maxRunsCache = 512;
  static final _runsCache = <String, List<String>>{};
  static const _maxPieceParagraphs = 256;
  static final _pieceParagraphCache = <Object, ui.Paragraph>{};
  static final _verticalStyleCache =
      <Object, (ui.ParagraphStyle, ui.TextStyle)>{};
  static final _bgPaintCache = <(int, int, bool), Paint>{};
  static final _creasePaintCache = <(int, int), Paint>{};
  static final _borderPaintCache = <bool, Paint>{};

  static const _maxImageCache = 200;
  static const _maxImageCacheBytes = 48 * 1024 * 1024;
  static int _imageCacheBytes = 0;
  static int _imageBytes(ui.Image image) => image.width * image.height * 4;
  static const _maxConcurrentBakes = 1;
  static const _bakeIdleDelay = Duration(milliseconds: 650);
  static const _persistIdleDelay = Duration(milliseconds: 1000);
  static const _persistStepDelay = Duration(milliseconds: 80);
  static const _maxPendingPersists = 24;
  static const _maxDiskThumbWidth = 420;
  static const _maxDiskThumbHeight = 1024;
  static final _imageCache = <Object, ui.Image>{};
  static final _pendingListeners = <Object, List<ValueChanged<ui.Image?>>>{};
  static final _pendingPictures = <Object, _SharedTypographicPicture>{};
  static final _pendingDiskLoads =
      <Object, ({Object id, CoverReadToken token})>{};
  static final _bakeQueue = <({Object key, VoidCallback run, VoidCallback cancel})>[];
  static final _persistQueue = <String, ui.Image>{};
  static int _activeBakes = 0;
  static bool _persistRunning = false;
  static Timer? _bakeIdleTimer;
  static Timer? _persistTimer;
  static DateTime? _bakeReadyAt;
  static DateTime? _persistReadyAt;
  static bool _memoryObserverAttached = false;

  static void _ensureMemoryObserver() {
    if (_memoryObserverAttached) return;
    _memoryObserverAttached = true;
    WidgetsBinding.instance.addObserver(_TypographicCacheObserver());
    CoverThumbnailCache.scrollingListenable.addListener(_onScrollStateChanged);
  }

  static void _onScrollStateChanged() {
    if (CoverThumbnailCache.scrolling) {
      _bakeIdleTimer?.cancel();
      _bakeIdleTimer = null;
      _bakeReadyAt = null;
      _persistTimer?.cancel();
      _persistTimer = null;
      _persistReadyAt = null;
      return;
    }
    _bakeReadyAt = DateTime.now().add(_bakeIdleDelay);
    if (_bakeQueue.isNotEmpty) {
      _scheduleBakePump(_bakeIdleDelay);
    }
    _persistReadyAt = DateTime.now().add(_persistIdleDelay);
    if (_persistQueue.isNotEmpty) {
      _schedulePersistPump(_persistIdleDelay, reset: true);
    }
  }

  static void _scheduleBakePump(Duration delay) {
    _bakeIdleTimer?.cancel();
    _bakeIdleTimer = Timer(delay, () {
      _bakeIdleTimer = null;
      _pumpBakes();
    });
  }

  static ui.Image? _peekClone(Object key) {
    final hit = _imageCache.remove(key);
    if (hit == null) return null;
    _imageCache[key] = hit;
    return hit.clone();
  }

  static Future<bool> prewarm({
    required String title,
    required String author,
    required double width,
    required double height,
    required bool dark,
    required double pixelRatio,
    required Locale locale,
    bool hardcover = true,
  }) async {
    if (width <= 0 || height <= 0 || CoverThumbnailCache.scrolling) {
      return false;
    }
    final borderRadius = hardcover ? NovelCover._hardcoverRadius : null;
    final includeChrome = hardcover;
    final displayTitle = ChineseText.convert(title, locale);
    final displayAuthor = ChineseText.convert(author, locale);
    final dpr = ((pixelRatio.clamp(1.0, 2.25) * 4).round() / 4.0);
    final qw = (width * 2).round();
    final qh = (height * 2).round();
    final localeTag = locale.toLanguageTag();
    final key = (
      displayTitle,
      displayAuthor,
      qw,
      qh,
      dark,
      hardcover,
      includeChrome,
      borderRadius,
      dpr,
      localeTag,
    );
    if (_imageCache.containsKey(key) || _pendingListeners.containsKey(key)) {
      return false;
    }
    _ensureMemoryObserver();
    final pixelW = math.max(1, (width * dpr).round());
    final pixelH = math.max(1, (height * dpr).round());
    final diskKey = _diskKey(
      displayTitle,
      displayAuthor,
      qw,
      qh,
      dark,
      hardcover,
      includeChrome,
      borderRadius,
      dpr,
      localeTag,
    );

    final thumbPath =
        pixelW <= _maxDiskThumbWidth && pixelH <= _maxDiskThumbHeight
        ? CoverThumbnailCache.peekRawThumbnailPath(diskKey)
        : null;
    if (thumbPath != null) {
      ui.Image? decoded;
      try {
        decoded = await LocalBookMedia.withCoverReadSlot<ui.Image?>(
          diskKey,
          () async {
            ImmutableBuffer? buf;
            Codec? codec;
            try {
              buf = await ImmutableBuffer.fromFilePath(thumbPath);
              codec = await instantiateImageCodecFromBuffer(buf);
              return (await codec.getNextFrame()).image;
            } catch (_) {
              CoverThumbnailCache.forgetRawThumbnail(diskKey);
              return null;
            } finally {
              codec?.dispose();
              buf?.dispose();
            }
          },
          fast: true,
        );
      } catch (_) {
        decoded = null;
      }
      if (decoded != null) {
        if (!_imageCache.containsKey(key)) {
          final keep = _putInImageCache(key, decoded);
          if (!keep) decoded.dispose();
        } else {
          decoded.dispose();
        }
        return true;
      }
    }

    if (CoverThumbnailCache.scrolling ||
        _imageCache.containsKey(key) ||
        _pendingListeners.containsKey(key)) {
      return false;
    }
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, pixelW.toDouble(), pixelH.toDouble()),
    );
    canvas.scale(pixelW / width, pixelH / height);
    final painters = _paintFace(
      canvas,
      width: width,
      height: height,
      dark: dark,
      borderRadius: borderRadius,
      hardcover: hardcover,
      includeChrome: includeChrome,
      displayTitle: displayTitle,
      displayAuthor: displayAuthor,
      locale: locale,
    );
    final picture = recorder.endRecording();
    for (final p in painters) {
      p.dispose();
    }
    ui.Image? baked;
    try {
      baked = await picture.toImage(pixelW, pixelH);
    } catch (_) {
      baked = null;
    } finally {
      picture.dispose();
    }
    if (baked == null) return false;
    if (!_imageCache.containsKey(key)) {
      final keep = _putInImageCache(key, baked);
      if (baked.width <= _maxDiskThumbWidth &&
          baked.height <= _maxDiskThumbHeight &&
          !CoverThumbnailCache.hasRawThumbnail(diskKey)) {
        _persistBakedToDisk(diskKey, baked.clone());
      }
      if (!keep) baked.dispose();
    } else {
      baked.dispose();
    }
    return true;
  }

  static bool _putInImageCache(Object key, ui.Image image) {
    final bytes = _imageBytes(image);
    if (bytes > _maxImageCacheBytes) return false;
    final existing = _imageCache.remove(key);
    if (existing != null) {
      _imageCacheBytes -= _imageBytes(existing);
      existing.dispose();
    }
    while (_imageCache.isNotEmpty &&
        (_imageCache.length >= _maxImageCache ||
            _imageCacheBytes + bytes > _maxImageCacheBytes)) {
      final oldest = _imageCache.remove(_imageCache.keys.first)!;
      _imageCacheBytes -= _imageBytes(oldest);
      oldest.dispose();
    }
    _imageCache[key] = image;
    _imageCacheBytes += bytes;
    return true;
  }

  static String _diskKey(
    String displayTitle,
    String displayAuthor,
    int qw,
    int qh,
    bool dark,
    bool hardcover,
    bool includeChrome,
    BorderRadius? borderRadius,
    double dpr,
    String localeTag,
  ) {
    final br = borderRadius == null
        ? 'none'
        : '${borderRadius.topLeft.x.toStringAsFixed(1)},'
          '${borderRadius.topLeft.y.toStringAsFixed(1)},'
          '${borderRadius.topRight.x.toStringAsFixed(1)},'
          '${borderRadius.topRight.y.toStringAsFixed(1)},'
          '${borderRadius.bottomRight.x.toStringAsFixed(1)},'
          '${borderRadius.bottomRight.y.toStringAsFixed(1)},'
          '${borderRadius.bottomLeft.x.toStringAsFixed(1)},'
          '${borderRadius.bottomLeft.y.toStringAsFixed(1)}';
    return 'typo_v1|${displayTitle.length}:$displayTitle|'
        '${displayAuthor.length}:$displayAuthor|$qw|$qh|'
        '${dark ? 1 : 0}|${hardcover ? 1 : 0}|${includeChrome ? 1 : 0}|'
        '$br|${dpr.toStringAsFixed(2)}|$localeTag';
  }

  static void _persistBakedToDisk(String diskKey, ui.Image clone) {
    if (CoverThumbnailCache.hasRawThumbnail(diskKey)) {
      clone.dispose();
      return;
    }
    final existing = _persistQueue.remove(diskKey);
    existing?.dispose();
    while (_persistQueue.length >= _maxPendingPersists) {
      final oldest = _persistQueue.remove(_persistQueue.keys.first);
      oldest?.dispose();
    }
    _persistQueue[diskKey] = clone;
    if (!CoverThumbnailCache.scrolling) {
      _schedulePersistPump(_persistIdleDelay);
    }
  }

  static void _schedulePersistPump(Duration delay, {bool reset = false}) {
    if (_persistRunning ||
        CoverThumbnailCache.scrolling ||
        _persistQueue.isEmpty) {
      return;
    }
    var effective = delay;
    final readyAt = _persistReadyAt;
    if (readyAt != null) {
      final remaining = readyAt.difference(DateTime.now());
      if (remaining > Duration.zero) {
        if (remaining > effective) effective = remaining;
      } else {
        _persistReadyAt = null;
      }
    }
    if (!reset && _persistTimer?.isActive == true) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(effective, () {
      _persistTimer = null;
      unawaited(_pumpPersistQueue());
    });
  }

  static Future<void> _pumpPersistQueue() async {
    if (_persistRunning ||
        CoverThumbnailCache.scrolling ||
        _persistQueue.isEmpty) {
      return;
    }
    final readyAt = _persistReadyAt;
    if (readyAt != null) {
      final remaining = readyAt.difference(DateTime.now());
      if (remaining > Duration.zero) {
        _schedulePersistPump(remaining, reset: true);
        return;
      }
      _persistReadyAt = null;
    }
    _persistRunning = true;
    final diskKey = _persistQueue.keys.last;
    final clone = _persistQueue.remove(diskKey)!;
    try {
      if (CoverThumbnailCache.scrolling ||
          CoverThumbnailCache.hasRawThumbnail(diskKey)) {
        return;
      }
      final byteData = await clone.toByteData(format: ImageByteFormat.png);
      if (byteData == null || CoverThumbnailCache.hasRawThumbnail(diskKey)) {
        return;
      }
      CoverThumbnailCache.scheduleRawThumbnail(
        rawKey: diskKey,
        sourceBytes: byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        ),
      );
    } catch (_) {
      // Disposable cache; ignore transient GPU readback failures.
    } finally {
      clone.dispose();
      _persistRunning = false;
      if (!CoverThumbnailCache.scrolling && _persistQueue.isNotEmpty) {
        _schedulePersistPump(_persistStepDelay, reset: true);
      }
    }
  }

  static void clearImageCache() {
    _persistTimer?.cancel();
    _persistTimer = null;
    if (_persistQueue.isNotEmpty) {
      final pending = List<ui.Image>.of(_persistQueue.values);
      _persistQueue.clear();
      for (final img in pending) {
        img.dispose();
      }
    }
    if (_pieceParagraphCache.isNotEmpty) {
      final oldParas = List<ui.Paragraph>.of(_pieceParagraphCache.values);
      _pieceParagraphCache.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final p in oldParas) {
          p.dispose();
        }
      });
    }
    if (_imageCache.isEmpty) return;
    final values = List<ui.Image>.of(_imageCache.values);
    _imageCache.clear();
    _imageCacheBytes = 0;
    // Mounted widgets own independent .clone() handles, so releasing cache
    // ownership is immediately safe.
    for (final img in values) {
      img.dispose();
    }
  }

  static void _pumpBakes() {
    // Pause Picture.toImage() baking during active scrolling and brief post-scroll
    // pauses so cold coverless cards never contend for the raster thread.
    if (CoverThumbnailCache.scrolling) return;
    final readyAt = _bakeReadyAt;
    if (readyAt != null) {
      final remaining = readyAt.difference(DateTime.now());
      if (remaining > Duration.zero) {
        if (_bakeQueue.isNotEmpty) _scheduleBakePump(remaining);
        return;
      }
      _bakeReadyAt = null;
    }
    while (_activeBakes < _maxConcurrentBakes && _bakeQueue.isNotEmpty) {
      final job = _bakeQueue.removeLast();
      final listeners = _pendingListeners[job.key];
      if (listeners == null || listeners.isEmpty) {
        job.cancel();
        continue;
      }
      _activeBakes++;
      job.run();
    }
  }

  static String _verticalGlyph(String glyph) => switch (glyph) {
    '（' || '(' => '︵',
    '）' || ')' => '︶',
    '【' || '[' => '︻',
    '】' || ']' => '︼',
    '《' => '︽',
    '》' => '︾',
    '〈' => '︿',
    '〉' => '﹀',
    '「' => '﹁',
    '」' => '﹂',
    '『' => '﹃',
    '』' => '﹄',
    '—' || '－' || '–' => '︱',
    _ => glyph,
  };

  static bool _isAsciiLatinCode(int code) =>
      (code >= 0x30 && code <= 0x39) ||
      (code >= 0x41 && code <= 0x5A) ||
      (code >= 0x61 && code <= 0x7A) ||
      code == 0x2E ||
      code == 0x2D ||
      code == 0x5F ||
      code == 0x2B ||
      code == 0x2F ||
      code == 0x23 ||
      code == 0x26 ||
      code == 0x3A;

  static bool _isLatinGlyph(String glyph) {
    if (glyph.isEmpty) return false;
    for (var i = 0; i < glyph.length; i++) {
      if (!_isAsciiLatinCode(glyph.codeUnitAt(i))) return false;
    }
    return true;
  }

  static bool _isLatinRun(String run) {
    if (run.isEmpty) return false;
    for (var i = 0; i < run.length; i++) {
      final code = run.codeUnitAt(i);
      if (code < 0x20 || code > 0x7E) return false;
    }
    return true;
  }

  static bool _isSimpleBmp(String s) {
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if ((c >= 0xD800 && c <= 0xDFFF) ||
          (c >= 0x0300 && c <= 0x036F) ||
          c == 0x200D ||
          (c >= 0xFE00 && c <= 0xFE0F)) {
        return false;
      }
    }
    return true;
  }

  static List<String> _verticalRuns(String text) {
    final trimmedInput = text.trim();
    if (trimmedInput.isEmpty) return const <String>[];
    final cached = _runsCache.length >= _maxRunsCache
        ? _runsCache.remove(trimmedInput)
        : _runsCache[trimmedInput];
    if (cached != null) {
      if (_runsCache.length >= _maxRunsCache) {
        _runsCache[trimmedInput] = cached;
      }
      return cached;
    }
    final runs = <String>[];
    final latin = StringBuffer();
    void flush() {
      if (latin.isEmpty) return;
      final trimmed = latin.toString().trim();
      if (trimmed.isNotEmpty) runs.add(trimmed);
      latin.clear();
    }

    if (_isSimpleBmp(trimmedInput)) {
      for (var i = 0; i < trimmedInput.length; i++) {
        final code = trimmedInput.codeUnitAt(i);
        if (code == 0x0A || code == 0x0D) {
          flush();
          continue;
        }
        if (_isAsciiLatinCode(code)) {
          latin.writeCharCode(code);
        } else if (code == 0x20 || code == 0x09 || code == 0x3000) {
          flush();
        } else {
          flush();
          runs.add(_verticalGlyph(String.fromCharCode(code)));
        }
      }
    } else {
      for (final glyph in trimmedInput.characters) {
        if (glyph == '\n' || glyph == '\r') {
          flush();
          continue;
        }
        if (_isLatinGlyph(glyph)) {
          latin.write(glyph);
        } else if (glyph.trim().isEmpty) {
          flush();
        } else {
          flush();
          runs.add(_verticalGlyph(glyph));
        }
      }
    }
    flush();
    final frozen = List<String>.unmodifiable(runs);
    if (trimmedInput.length <= 160) {
      while (_runsCache.length >= _maxRunsCache) {
        _runsCache.remove(_runsCache.keys.first);
      }
      _runsCache[trimmedInput] = frozen;
    }
    return frozen;
  }

  static (ui.ParagraphStyle, ui.TextStyle) _resolveVerticalStyles({
    required double fontSize,
    required double height,
    required Color color,
    required List<Shadow>? shadows,
    required Locale locale,
    required String localeTag,
    required bool centered,
    required int? maxLines,
  }) {
    final shadowKey = shadows == null
        ? 0
        : Object.hashAll(shadows);
    final key = (
      (fontSize * 10).round(),
      (height * 100).round(),
      color.toARGB32(),
      shadowKey,
      localeTag,
      centered,
      maxLines,
    );
    return _verticalStyleCache.putIfAbsent(key, () {
      if (_verticalStyleCache.length >= 64) _verticalStyleCache.clear();
      final pStyle = ui.ParagraphStyle(
        textAlign: centered ? TextAlign.center : TextAlign.left,
        textDirection: TextDirection.ltr,
        fontSize: fontSize,
        height: height,
        fontWeight: FontWeight.w400,
        fontFamily: 'serif',
        maxLines: maxLines,
        locale: locale,
      );
      final tStyle = ui.TextStyle(
        color: color,
        fontSize: fontSize,
        height: height,
        fontWeight: FontWeight.w400,
        fontFamily: 'serif',
        fontFamilyFallback: _serifFallback,
        shadows: shadows,
        decoration: TextDecoration.none,
      );
      return (pStyle, tStyle);
    });
  }

  static (ui.Paragraph, double, double, bool) _layoutVerticalParagraph({
    required String text,
    required double fontSize,
    required double height,
    required Color color,
    required List<Shadow>? shadows,
    required Locale locale,
    required String localeTag,
    required bool centered,
    int? maxLines,
  }) {
    final shadowKey = shadows == null ? 0 : Object.hashAll(shadows);
    final cacheable = text.length <= 32;
    final key = cacheable
        ? (
            text,
            (fontSize * 10).round(),
            (height * 100).round(),
            color.toARGB32(),
            shadowKey,
            localeTag,
            centered,
            maxLines,
          )
        : null;
    if (key != null) {
      final hit = _pieceParagraphCache.length >= _maxPieceParagraphs
          ? _pieceParagraphCache.remove(key)
          : _pieceParagraphCache[key];
      if (hit != null) {
        if (_pieceParagraphCache.length >= _maxPieceParagraphs) {
          _pieceParagraphCache[key] = hit;
        }
        final w = hit.maxIntrinsicWidth;
        return (hit, w, hit.height, false);
      }
    }
    final (pStyle, tStyle) = _resolveVerticalStyles(
      fontSize: fontSize,
      height: height,
      color: color,
      shadows: shadows,
      locale: locale,
      localeTag: localeTag,
      centered: centered,
      maxLines: maxLines,
    );
    final builder = ui.ParagraphBuilder(pStyle)
      ..pushStyle(tStyle)
      ..addText(text);
    final paragraph = builder.build()
      ..layout(const ui.ParagraphConstraints(width: double.infinity));
    final intrinsicW = paragraph.maxIntrinsicWidth;
    if (centered && text.contains('\n')) {
      paragraph.layout(
        ui.ParagraphConstraints(width: intrinsicW.ceilToDouble()),
      );
    }
    if (key != null) {
      _pieceParagraphCache[key] = paragraph;
      if (_pieceParagraphCache.length > _maxPieceParagraphs) {
        final evicted = _pieceParagraphCache.remove(
          _pieceParagraphCache.keys.first,
        );
        if (evicted != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => evicted.dispose());
        }
      }
      return (paragraph, intrinsicW, paragraph.height, false);
    }
    return (paragraph, intrinsicW, paragraph.height, true);
  }

  static _VerticalColumnLayout _layoutColumn(
    List<String> runs,
    int start,
    int end,
    double fontSize,
    double lineHeight,
    Color color,
    List<Shadow>? shadows,
    Locale locale,
    String localeTag, {
    bool ellipsize = false,
  }) {
    final pieces = <_VerticalPiece>[];
    final upright = StringBuffer();

    void flushUpright() {
      if (upright.isEmpty) return;
      final (paragraph, w, h, owned) = _layoutVerticalParagraph(
        text: upright.toString(),
        fontSize: fontSize,
        height: lineHeight,
        color: color,
        shadows: shadows,
        locale: locale,
        localeTag: localeTag,
        centered: true,
      );
      pieces.add(
        _VerticalPiece(
          paragraph: paragraph,
          owned: owned,
          rotated: false,
          padTop: 0,
          padBottom: 0,
          width: w,
          height: h,
        ),
      );
      upright.clear();
    }

    for (var i = start; i < end; i++) {
      final run = runs[i];
      if (_isLatinRun(run)) {
        flushUpright();
        final text = run.length > 8 ? '${run.substring(0, 7)}…' : run;
        final (paragraph, w, h, owned) = _layoutVerticalParagraph(
          text: text,
          fontSize: fontSize,
          height: 1.05,
          color: color,
          shadows: shadows,
          locale: locale,
          localeTag: localeTag,
          centered: false,
          maxLines: 1,
        );
        final pad = fontSize * .08;
        pieces.add(
          _VerticalPiece(
            paragraph: paragraph,
            owned: owned,
            rotated: true,
            padTop: pad,
            padBottom: pad,
            width: h,
            height: w,
          ),
        );
      } else {
        if (upright.isNotEmpty) upright.write('\n');
        upright.write(run);
      }
    }
    flushUpright();
    if (ellipsize) {
      final (paragraph, w, h, owned) = _layoutVerticalParagraph(
        text: '…',
        fontSize: fontSize,
        height: 1.0,
        color: color,
        shadows: shadows,
        locale: locale,
        localeTag: localeTag,
        centered: false,
        maxLines: 1,
      );
      pieces.add(
        _VerticalPiece(
          paragraph: paragraph,
          owned: owned,
          rotated: true,
          padTop: fontSize * .12,
          padBottom: 0,
          width: h,
          height: w,
        ),
      );
    }

    var colWidth = 0.0;
    var colHeight = 0.0;
    for (final p in pieces) {
      if (p.width > colWidth) colWidth = p.width;
      colHeight += p.padTop + p.height + p.padBottom;
    }
    return _VerticalColumnLayout(
      pieces: pieces,
      width: colWidth,
      height: colHeight,
    );
  }

  static void _paintColumn(
    Canvas canvas,
    _VerticalColumnLayout col,
    double left,
    double top,
  ) {
    var y = top;
    for (final p in col.pieces) {
      y += p.padTop;
      final cx = left + (col.width - p.width) * 0.5;
      if (p.rotated) {
        // quarterTurns: 1 rotates 90° clockwise around the piece box.
        canvas.save();
        canvas.translate(cx + p.width, y);
        canvas.rotate(math.pi / 2);
        canvas.drawParagraph(p.paragraph, Offset.zero);
        canvas.restore();
      } else {
        canvas.drawParagraph(p.paragraph, Offset(cx, y));
      }
      y += p.height + p.padBottom;
    }
  }

  static Paint _cachedBgPaint(double width, double height, bool dark) {
    final key = ((width * 2).round(), (height * 2).round(), dark);
    return _bgPaintCache.putIfAbsent(key, () {
      if (_bgPaintCache.length >= 24) _bgPaintCache.clear();
      final rect = Rect.fromLTWH(0, 0, width, height);
      return Paint()
        ..shader = (dark ? _darkGradient : _lightGradient).createShader(rect)
        ..isAntiAlias = true;
    });
  }

  static Paint _cachedCreasePaint(double stripW, double height) {
    final key = ((stripW * 2).round(), (height * 2).round());
    return _creasePaintCache.putIfAbsent(key, () {
      if (_creasePaintCache.length >= 24) _creasePaintCache.clear();
      return Paint()
        ..shader = const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: NovelCover._spineCreaseColors,
          stops: NovelCover._spineCreaseStops,
        ).createShader(Rect.fromLTWH(0, 0, stripW, height));
    });
  }

  static Paint _cachedBorderPaint(bool dark) => _borderPaintCache.putIfAbsent(
    dark,
    () => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.65
      ..color = Colors.white.withValues(alpha: dark ? .15 : .09)
      ..isAntiAlias = true,
  );

  /// Paints the typographic cover onto [canvas] and returns any uncached
  /// [ui.Paragraph]s so callers can dispose them AFTER `endRecording()` or live
  /// paint completes.
  static List<ui.Paragraph> _paintFace(
    Canvas canvas, {
    required double width,
    required double height,
    required bool dark,
    required BorderRadius? borderRadius,
    required bool hardcover,
    required bool includeChrome,
    required String displayTitle,
    required String displayAuthor,
    required Locale locale,
  }) {
    final rect = Rect.fromLTWH(0, 0, width, height);
    final radius = borderRadius;
    final bgPaint = _cachedBgPaint(width, height, dark);
    if (radius != null && radius != BorderRadius.zero) {
      canvas.drawRRect(radius.toRRect(rect), bgPaint);
    } else {
      canvas.drawRect(rect, bgPaint);
    }

    final owned = _paintTypography(
      canvas,
      width: width,
      height: height,
      displayTitle: displayTitle,
      displayAuthor: displayAuthor,
      locale: locale,
      titleColor: const Color(0xFFF0F2F6),
      subtitleColor: const Color(0x75FFFFFF),
    );

    if (includeChrome && hardcover) {
      final stripW = width * 0.14;
      if (stripW > 0) {
        final creaseRect = Rect.fromLTWH(0, 0, stripW, height);
        final creasePaint = _cachedCreasePaint(stripW, height);
        if (radius != null && radius != BorderRadius.zero) {
          canvas.drawRRect(
            RRect.fromRectAndCorners(
              creaseRect,
              topLeft: radius.topLeft,
              bottomLeft: radius.bottomLeft,
            ),
            creasePaint,
          );
        } else {
          canvas.drawRect(creaseRect, creasePaint);
        }
      }
      final borderPaint = _cachedBorderPaint(dark);
      final insetRect = rect.deflate(0.325);
      if (radius != null && radius != BorderRadius.zero) {
        canvas.drawRRect(radius.toRRect(insetRect), borderPaint);
      } else {
        canvas.drawRect(insetRect, borderPaint);
      }
    }
    return owned;
  }

  static List<ui.Paragraph> _paintTypography(
    Canvas canvas, {
    required double width,
    required double height,
    required String displayTitle,
    required String displayAuthor,
    required Locale locale,
    required Color titleColor,
    required Color subtitleColor,
    List<Shadow>? titleShadows,
    List<Shadow>? subtitleShadows,
  }) {
    final owned = <ui.Paragraph>[];
    final titleRuns = _verticalRuns(displayTitle);
    final subtitleText = displayAuthor.trim();
    final showSubtitle = width >= 58 && subtitleText.isNotEmpty;
    final subtitleRuns = showSubtitle
        ? _verticalRuns(subtitleText)
        : const <String>[];

    final maxPerColumn = width < 68 ? 6 : 7;
    final singleWithClosing =
        titleRuns.length == maxPerColumn + 1 &&
        _orphanClose.contains(titleRuns.last);
    final effectiveFirstLimit = singleWithClosing
        ? maxPerColumn + 1
        : maxPerColumn;
    final allowTwoColumns =
        width >= 68 && titleRuns.length > effectiveFirstLimit;
    final firstEnd = math.min(titleRuns.length, effectiveFirstLimit);
    final secondEnd = allowTwoColumns
        ? math.min(titleRuns.length, effectiveFirstLimit + maxPerColumn)
        : firstEnd;
    final overflowed = allowTwoColumns
        ? titleRuns.length > effectiveFirstLimit + maxPerColumn
        : titleRuns.length > effectiveFirstLimit;

    final titleSize = (width * .110).clamp(7.5, 21.0);
    final subtitleSize = (width * .050).clamp(5.0, 9.5);
    final localeTag = locale.toLanguageTag();

    final colGap = (width * .040).clamp(2.5, 7.0);
    final subGap = (width * .055).clamp(3.5, 9.0);

    final columns = <({
      _VerticalColumnLayout layout,
      double topOffset,
      double gapAfter,
    })>[];
    if (subtitleRuns.isNotEmpty) {
      columns.add((
        layout: _layoutColumn(
          subtitleRuns,
          0,
          math.min(subtitleRuns.length, 8),
          subtitleSize,
          1.22,
          subtitleColor,
          subtitleShadows,
          locale,
          localeTag,
          ellipsize: subtitleRuns.length > 8,
        ),
        topOffset: titleSize * .14,
        gapAfter: subGap,
      ));
    }
    if (secondEnd > firstEnd) {
      columns.add((
        layout: _layoutColumn(
          titleRuns,
          firstEnd,
          secondEnd,
          titleSize,
          1.12,
          titleColor,
          titleShadows,
          locale,
          localeTag,
          ellipsize: overflowed,
        ),
        topOffset: 0,
        gapAfter: colGap,
      ));
    }
    if (firstEnd > 0) {
      columns.add((
        layout: _layoutColumn(
          titleRuns,
          0,
          firstEnd,
          titleSize,
          1.12,
          titleColor,
          titleShadows,
          locale,
          localeTag,
          ellipsize: !allowTwoColumns && overflowed,
        ),
        topOffset: 0,
        gapAfter: 0,
      ));
    }

    if (columns.isNotEmpty) {
      var rowW = 0.0;
      var rowH = 0.0;
      for (var i = 0; i < columns.length; i++) {
        final col = columns[i];
        rowW += col.layout.width;
        if (i + 1 < columns.length) rowW += col.gapAfter;
        final h = col.topOffset + col.layout.height;
        if (h > rowH) rowH = h;
      }

      final padLeft = width * .16;
      final padTop = height * .11;
      final padRight = width * .135;
      final padBottom = height * .12;
      final availW = math.max(1.0, width - padLeft - padRight);
      final availH = math.max(1.0, height - padTop - padBottom);
      final scale = (rowW > 0 && rowH > 0)
          ? math.min(1.0, math.min(availW / rowW, availH / rowH))
          : 1.0;

      canvas.save();
      // Alignment.topRight inside padding box.
      canvas.translate(width - padRight - rowW * scale, padTop);
      if (scale != 1.0) canvas.scale(scale, scale);
      var x = 0.0;
      for (var i = 0; i < columns.length; i++) {
        final col = columns[i];
        _paintColumn(canvas, col.layout, x, col.topOffset);
        x += col.layout.width;
        if (i + 1 < columns.length) x += col.gapAfter;
      }
      canvas.restore();
      for (final col in columns) {
        for (final piece in col.layout.pieces) {
          if (piece.owned) owned.add(piece.paragraph);
        }
      }
    }
    return owned;
  }

  @override
  State<_HardcoverTypographicFace> createState() =>
      _HardcoverTypographicFaceState();
}

/// Ink tone choice when baking vertical Songti title typography onto a custom
/// cover image.
enum CoverOverlayInkMode { auto, light, dark }

const _kBakedCoverWidth = 900;
const _kBakedCoverHeight = 1230; // Exact 30:41 hardcover ratio.
const _kBakedLogicalWidth = 120.0;
const _kBakedLogicalHeight = 164.0;

const _kLightOverlayTitleShadows = <Shadow>[
  Shadow(color: Color(0x6E000000), offset: Offset(0, 0.7), blurRadius: 2.0),
  Shadow(color: Color(0x3D000000), offset: Offset(0, 1.8), blurRadius: 5.5),
];
const _kLightOverlaySubShadows = <Shadow>[
  Shadow(color: Color(0x66000000), offset: Offset(0, 0.5), blurRadius: 1.6),
  Shadow(color: Color(0x33000000), offset: Offset(0, 1.2), blurRadius: 3.8),
];
const _kDarkOverlayTitleShadows = <Shadow>[
  Shadow(color: Color(0x75FFFFFF), offset: Offset(0, 0.6), blurRadius: 1.8),
  Shadow(color: Color(0x47FFFFFF), offset: Offset(0, 1.5), blurRadius: 4.8),
];
const _kDarkOverlaySubShadows = <Shadow>[
  Shadow(color: Color(0x66FFFFFF), offset: Offset(0, 0.4), blurRadius: 1.4),
  Shadow(color: Color(0x38FFFFFF), offset: Offset(0, 1.0), blurRadius: 3.4),
];

Rect _centerCoverSourceRect(ui.Image image, Size targetSize) {
  final imageSize = Size(image.width.toDouble(), image.height.toDouble());
  final fitted = applyBoxFit(BoxFit.cover, imageSize, targetSize);
  return Alignment.center.inscribe(fitted.source, Offset.zero & imageSize);
}

List<ui.Paragraph> _paintCustomCoverCanvas(
  Canvas canvas,
  Size size, {
  required ui.Image image,
  required bool overlayTypography,
  required bool useLightInk,
  bool textShadow = true,
  required String displayTitle,
  required String displayAuthor,
  required Locale locale,
  bool includeHardcoverChrome = false,
  bool darkTheme = false,
}) {
  if (size.isEmpty) return const <ui.Paragraph>[];
  final rect = Offset.zero & size;
  final owned = <ui.Paragraph>[];
  if (includeHardcoverChrome) {
    canvas.save();
    canvas.clipRRect(NovelCover._hardcoverRadius.toRRect(rect));
  }
  final src = _centerCoverSourceRect(image, size);
  canvas.drawImageRect(
    image,
    src,
    rect,
    Paint()
      ..filterQuality = FilterQuality.high
      ..isAntiAlias = true,
  );
  if (overlayTypography) {
    if (textShadow) {
      // Ultra-restrained top-right radial veil behind the vertical Songti stack
      // so delicate serif strokes remain readable without muting the photo.
      final veil = RadialGradient(
        center: const Alignment(0.76, -0.58),
        radius: 0.98,
        colors: useLightInk
            ? const [Color(0x52080A0F), Color(0x26080A0F), Color(0x00080A0F)]
            : const [Color(0x56F5F7FA), Color(0x28F5F7FA), Color(0x00F5F7FA)],
        stops: const [0.0, 0.48, 1.0],
      );
      canvas.drawRect(rect, Paint()..shader = veil.createShader(rect));
    }

    final scaleX = size.width / _kBakedLogicalWidth;
    final logicalHeight = _kBakedLogicalWidth * (size.height / size.width);
    canvas.save();
    canvas.scale(scaleX, size.height / logicalHeight);
    owned.addAll(
      _HardcoverTypographicFace._paintTypography(
        canvas,
        width: _kBakedLogicalWidth,
        height: logicalHeight,
        displayTitle: displayTitle,
        displayAuthor: displayAuthor,
        locale: locale,
        titleColor: useLightInk
            ? const Color(0xFFF6F7FA)
            : const Color(0xFF16181D),
        subtitleColor: useLightInk
            ? const Color(0xC7F6F7FA)
            : const Color(0xB816181D),
        titleShadows: textShadow
            ? (useLightInk
                  ? _kLightOverlayTitleShadows
                  : _kDarkOverlayTitleShadows)
            : null,
        subtitleShadows: textShadow
            ? (useLightInk ? _kLightOverlaySubShadows : _kDarkOverlaySubShadows)
            : null,
      ),
    );
    canvas.restore();
  }
  if (includeHardcoverChrome) {
    final stripW = size.width * 0.14;
    if (stripW > 0) {
      final creaseRect = Rect.fromLTWH(0, 0, stripW, size.height);
      canvas.drawRect(
        creaseRect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: NovelCover._spineCreaseColors,
            stops: NovelCover._spineCreaseStops,
          ).createShader(creaseRect),
      );
    }
    canvas.restore();
    final insetRect = rect.deflate(0.325);
    canvas.drawRRect(
      NovelCover._hardcoverRadius.toRRect(insetRect),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.65
        ..color = Colors.white.withValues(alpha: darkTheme ? .16 : .10)
        ..isAntiAlias = true,
    );
  }
  return owned;
}

/// Samples the upper-right vertical-title region of the center-cropped `30:41`
/// cover image and returns `true` when light ivory typography reads better than
/// dark ink typography.
Future<bool> detectLightCoverTypographyInk(ui.Image image) async {
  const sampleW = 18;
  const sampleH = 24;
  final fullSrc = _centerCoverSourceRect(
    image,
    const Size(_kBakedLogicalWidth, _kBakedLogicalHeight),
  );
  final titleSrc = Rect.fromLTRB(
    fullSrc.left + fullSrc.width * 0.46,
    fullSrc.top + fullSrc.height * 0.06,
    fullSrc.left + fullSrc.width * 0.92,
    fullSrc.top + fullSrc.height * 0.78,
  );
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, sampleW.toDouble(), sampleH.toDouble()),
    Paint()..color = const Color(0xFF1E2025),
  );
  canvas.drawImageRect(
    image,
    titleSrc,
    Rect.fromLTWH(0, 0, sampleW.toDouble(), sampleH.toDouble()),
    Paint()..filterQuality = FilterQuality.low,
  );
  final picture = recorder.endRecording();
  ui.Image? sample;
  try {
    sample = await picture.toImage(sampleW, sampleH);
    final data = await sample.toByteData(format: ImageByteFormat.rawRgba);
    if (data == null) return true;
    final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    double sumLuma = 0;
    double sumWeight = 0;
    double linearize(double c) => c <= 0.03928
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
    for (var y = 0; y < sampleH; y++) {
      // Weight upper half slightly higher where short book titles sit.
      final wy = y < sampleH * 0.6 ? 1.4 : 0.85;
      for (var x = 0; x < sampleW; x++) {
        // Weight rightmost column highest (primary vertical title column).
        final wx = x >= sampleW * 0.45 ? 1.5 : 0.75;
        final w = wx * wy;
        final i = (y * sampleW + x) * 4;
        final luma =
            0.2126 * linearize(bytes[i] / 255.0) +
            0.7152 * linearize(bytes[i + 1] / 255.0) +
            0.0722 * linearize(bytes[i + 2] / 255.0);
        sumLuma += luma * w;
        sumWeight += w;
      }
    }
    if (sumWeight <= 0) return true;
    final avgLuma = sumLuma / sumWeight;
    final lightContrast = (1.0 + 0.05) / (avgLuma + 0.05);
    final darkContrast = (avgLuma + 0.05) / (0.015 + 0.05);
    // Slight editorial bias toward ivory ink over medium-dark moody artwork.
    return darkContrast <= lightContrast * 1.15;
  } catch (_) {
    return true;
  } finally {
    sample?.dispose();
    picture.dispose();
  }
}

/// Bakes a center-cropped `30:41` (`900x1230`) custom cover image with the
/// editorial vertical Songti title/author permanently flattened into PNG bytes
/// so shelf scrolling incurs zero runtime text-overlay cost.
Future<Uint8List> bakeCustomCoverWithTypography({
  required ui.Image image,
  required bool useLightInk,
  bool textShadow = true,
  required String displayTitle,
  required String displayAuthor,
  required Locale locale,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const size = Size(900, 1230);
  final painters = _paintCustomCoverCanvas(
    canvas,
    size,
    image: image,
    overlayTypography: true,
    useLightInk: useLightInk,
    textShadow: textShadow,
    displayTitle: displayTitle,
    displayAuthor: displayAuthor,
    locale: locale,
    includeHardcoverChrome: false,
  );
  final picture = recorder.endRecording();
  ui.Image? baked;
  try {
    baked = await picture.toImage(_kBakedCoverWidth, _kBakedCoverHeight);
    final data = await baked.toByteData(format: ImageByteFormat.png);
    if (data == null || data.lengthInBytes > 16 * 1024 * 1024) {
      throw const FormatException('封面生成未完成，请选择较小的图片');
    }
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    baked?.dispose();
    picture.dispose();
    for (final painter in painters) {
      painter.dispose();
    }
  }
}

/// Pixel-exact live hardcover preview sharing the exact same canvas renderer as
/// [bakeCustomCoverWithTypography].
class CustomCoverPreview extends StatelessWidget {
  const CustomCoverPreview({
    super.key,
    required this.image,
    required this.overlayTypography,
    required this.useLightInk,
    this.textShadow = true,
    required this.displayTitle,
    required this.displayAuthor,
    required this.locale,
    this.width = 150,
    this.height = 205,
  });

  final ui.Image image;
  final bool overlayTypography;
  final bool useLightInk;
  final bool textShadow;
  final String displayTitle;
  final String displayAuthor;
  final Locale locale;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: NovelCover._hardcoverRadius,
        boxShadow: dark
            ? NovelCover._detailDarkShadows
            : NovelCover._detailLightShadows,
      ),
      child: SizedBox(
        width: width,
        height: height,
        child: CustomPaint(
          painter: _CustomCoverPreviewPainter(
            image: image,
            overlayTypography: overlayTypography,
            useLightInk: useLightInk,
            textShadow: textShadow,
            displayTitle: displayTitle,
            displayAuthor: displayAuthor,
            locale: locale,
            darkTheme: dark,
          ),
        ),
      ),
    );
  }
}

class _CustomCoverPreviewPainter extends CustomPainter {
  const _CustomCoverPreviewPainter({
    required this.image,
    required this.overlayTypography,
    required this.useLightInk,
    required this.textShadow,
    required this.displayTitle,
    required this.displayAuthor,
    required this.locale,
    required this.darkTheme,
  });

  final ui.Image image;
  final bool overlayTypography;
  final bool useLightInk;
  final bool textShadow;
  final String displayTitle;
  final String displayAuthor;
  final Locale locale;
  final bool darkTheme;

  @override
  void paint(Canvas canvas, Size size) {
    final painters = _paintCustomCoverCanvas(
      canvas,
      size,
      image: image,
      overlayTypography: overlayTypography,
      useLightInk: useLightInk,
      textShadow: textShadow,
      displayTitle: displayTitle,
      displayAuthor: displayAuthor,
      locale: locale,
      includeHardcoverChrome: true,
      darkTheme: darkTheme,
    );
    for (final painter in painters) {
      painter.dispose();
    }
  }

  @override
  bool shouldRepaint(_CustomCoverPreviewPainter oldDelegate) =>
      !identical(oldDelegate.image, image) ||
      oldDelegate.overlayTypography != overlayTypography ||
      oldDelegate.useLightInk != useLightInk ||
      oldDelegate.textShadow != textShadow ||
      oldDelegate.displayTitle != displayTitle ||
      oldDelegate.displayAuthor != displayAuthor ||
      oldDelegate.locale != locale ||
      oldDelegate.darkTheme != darkTheme;
}

class _HardcoverTypographicFaceState extends State<_HardcoverTypographicFace> {
  ui.Image? _image;
  _SharedTypographicPicture? _sharedPicture;
  Object? _activeKey;
  ValueChanged<ui.Image?>? _listener;
  Locale _resolvedLocale = const Locale('zh', 'CN');
  bool _initialized = false;
  bool _loadingDiskThumb = false;
  bool _deferred = false;
  int _deferEpoch = 0;

  @override
  void initState() {
    super.initState();
    _HardcoverTypographicFace._ensureMemoryObserver();
    if (widget.locale != null) {
      _resolvedLocale = widget.locale!;
      _initialized = true;
      _sync();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextLocale =
        widget.locale ??
        Localizations.maybeLocaleOf(context) ??
        const Locale('zh', 'CN');
    if (!_initialized || _resolvedLocale != nextLocale) {
      _resolvedLocale = nextLocale;
      _initialized = true;
      _sync();
    }
  }

  @override
  void didUpdateWidget(_HardcoverTypographicFace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.locale != null) _resolvedLocale = widget.locale!;
    _sync();
  }

  void _detachListener() {
    final key = _activeKey;
    final listener = _listener;
    if (key != null && listener != null) {
      final list = _HardcoverTypographicFace._pendingListeners[key];
      list?.remove(listener);
      if (list != null && list.isEmpty) {
        _HardcoverTypographicFace._pendingListeners.remove(key);
        _HardcoverTypographicFace._pendingPictures.remove(key);
        _HardcoverTypographicFace._pendingDiskLoads
            .remove(key)
            ?.token
            .cancelPending();
        for (var i = _HardcoverTypographicFace._bakeQueue.length - 1;
            i >= 0;
            i--) {
          if (_HardcoverTypographicFace._bakeQueue[i].key == key) {
            _HardcoverTypographicFace._bakeQueue.removeAt(i).cancel();
          }
        }
      }
    }
    _listener = null;
  }

  void _startLivePictureAndBake({
    required Object key,
    required String diskKey,
    required String displayTitle,
    required String displayAuthor,
    required double dpr,
    required Locale locale,
    required _HardcoverTypographicFace face,
    required ValueChanged<ui.Image?> onReady,
  }) {
    _listener = onReady;
    final listeners = _HardcoverTypographicFace._pendingListeners[key];
    final existingPicture = _HardcoverTypographicFace._pendingPictures[key];
    if (listeners != null && existingPicture != null) {
      existingPicture.retain();
      _sharedPicture = existingPicture;
      listeners.add(onReady);
      return;
    }

    final w = face.width;
    final h = face.height;
    final shared = _SharedTypographicPicture(w, h, () {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder, Offset.zero & Size(w, h));
      final painters = _HardcoverTypographicFace._paintFace(
        canvas,
        width: w,
        height: h,
        dark: face.dark,
        borderRadius: face.borderRadius,
        hardcover: face.hardcover,
        includeChrome: face.includeChrome,
        displayTitle: displayTitle,
        displayAuthor: displayAuthor,
        locale: locale,
      );
      final picture = recorder.endRecording();
      for (final painter in painters) {
        painter.dispose();
      }
      return picture;
    });
    _sharedPicture = shared;
    _HardcoverTypographicFace._pendingPictures[key] = shared;
    _HardcoverTypographicFace._pendingListeners[key] = [onReady];
    // Hold 1 ref for the scheduled post-frame / queued bake job.
    shared.retain();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final waiting = _HardcoverTypographicFace._pendingListeners[key];
      if (waiting == null ||
          waiting.isEmpty ||
          !identical(_HardcoverTypographicFace._pendingPictures[key], shared)) {
        shared.release();
        return;
      }
      _HardcoverTypographicFace._bakeQueue.add((
        key: key,
        cancel: shared.release,
        run: () {
          unawaited(() async {
            final pixelW = math.max(1, (w * dpr).round());
            final pixelH = math.max(1, (h * dpr).round());
            ui.Image? baked;
            try {
              final scaledRecorder = ui.PictureRecorder();
              final scaledCanvas = Canvas(
                scaledRecorder,
                Rect.fromLTWH(0, 0, pixelW.toDouble(), pixelH.toDouble()),
              );
              scaledCanvas.save();
              scaledCanvas.scale(
                w > 0 ? pixelW / w : 1.0,
                h > 0 ? pixelH / h : 1.0,
              );
              scaledCanvas.drawPicture(shared.picture);
              scaledCanvas.restore();
              final scaledPicture = scaledRecorder.endRecording();
              try {
                baked = await scaledPicture.toImage(pixelW, pixelH);
              } finally {
                scaledPicture.dispose();
              }
            } catch (_) {
              baked = null;
            } finally {
              shared.release();
            }
            try {
              // A tile can leave and re-enter with the same key during toImage().
              if (!identical(
                _HardcoverTypographicFace._pendingPictures[key],
                shared,
              )) {
                baked?.dispose();
                return;
              }
              final callbacks =
                  _HardcoverTypographicFace._pendingListeners.remove(key) ??
                  const <ValueChanged<ui.Image?>>[];
              _HardcoverTypographicFace._pendingPictures.remove(key);
              if (baked != null) {
                final keep = _HardcoverTypographicFace._putInImageCache(
                  key,
                  baked,
                );
                if (baked.width <= _HardcoverTypographicFace._maxDiskThumbWidth &&
                    baked.height <=
                        _HardcoverTypographicFace._maxDiskThumbHeight &&
                    !CoverThumbnailCache.hasRawThumbnail(diskKey)) {
                  _HardcoverTypographicFace._persistBakedToDisk(
                    diskKey,
                    baked.clone(),
                  );
                }
                for (final cb in callbacks) {
                  cb(baked.clone());
                }
                if (!keep) baked.dispose();
              }
            } finally {
              _HardcoverTypographicFace._activeBakes--;
              _HardcoverTypographicFace._pumpBakes();
            }
          }());
        },
      ));
      _HardcoverTypographicFace._pumpBakes();
    });
  }

  void _sync() {
    final displayTitle = ChineseText.convert(widget.title, _resolvedLocale);
    final displayAuthor = ChineseText.convert(widget.author, _resolvedLocale);
    final dpr = ((widget.pixelRatio.clamp(1.0, 2.25) * 4).round() / 4.0);
    final qw = (widget.width * 2).round();
    final qh = (widget.height * 2).round();
    final localeTag = _resolvedLocale.toLanguageTag();
    final key = (
      displayTitle,
      displayAuthor,
      qw,
      qh,
      widget.dark,
      widget.hardcover,
      widget.includeChrome,
      widget.borderRadius,
      dpr,
      localeTag,
    );
    if (_activeKey == key &&
        (_image != null ||
            _sharedPicture != null ||
            _loadingDiskThumb ||
            _deferred)) {
      return;
    }

    _detachListener();
    _image?.dispose();
    _image = null;
    _sharedPicture?.release();
    _sharedPicture = null;
    _loadingDiskThumb = false;
    _deferred = false;
    _deferEpoch++;
    _activeKey = key;

    final cached = _HardcoverTypographicFace._peekClone(key);
    if (cached != null) {
      _image = cached;
      return;
    }

    final face = widget;
    final locale = _resolvedLocale;
    final diskKey = _HardcoverTypographicFace._diskKey(
      displayTitle,
      displayAuthor,
      qw,
      qh,
      face.dark,
      face.hardcover,
      face.includeChrome,
      face.borderRadius,
      dpr,
      localeTag,
    );

    void onReady(ui.Image? bakedClone) {
      if (!mounted || _activeKey != key) {
        bakedClone?.dispose();
        return;
      }
      _listener = null;
      if (bakedClone == null) {
        // Cached WebP was missing/corrupt or interrupted; fall back cleanly to
        // live vertical Songti painting + idle GPU bake.
        setState(() {
          _loadingDiskThumb = false;
          _startLivePictureAndBake(
            key: key,
            diskKey: diskKey,
            displayTitle: displayTitle,
            displayAuthor: displayAuthor,
            dpr: dpr,
            locale: locale,
            face: face,
            onReady: onReady,
          );
        });
        return;
      }
      setState(() {
        _loadingDiskThumb = false;
        _image?.dispose();
        _image = bakedClone;
        _sharedPicture?.release();
        _sharedPicture = null;
      });
    }

    final listeners = _HardcoverTypographicFace._pendingListeners[key];
    if (listeners != null &&
        _HardcoverTypographicFace._pendingDiskLoads.containsKey(key)) {
      _listener = onReady;
      _loadingDiskThumb = true;
      listeners.add(onReady);
      return;
    }
    final existingPicture = _HardcoverTypographicFace._pendingPictures[key];
    if (listeners != null && existingPicture != null) {
      _listener = onReady;
      existingPicture.retain();
      _sharedPicture = existingPicture;
      listeners.add(onReady);
      return;
    }

    // During a fast fling on scrolling collection tiles, skip uncached disk
    // reads and synchronous vertical Songti TextPainter.layout() until scroll
    // velocity drops below threshold.
    if (widget.deferOnFastScroll &&
        Scrollable.recommendDeferredLoadingForContext(context)) {
      _deferred = true;
      final epoch = ++_deferEpoch;
      void poll(Duration _) {
        if (!mounted || !_deferred || _deferEpoch != epoch) return;
        if (Scrollable.recommendDeferredLoadingForContext(context)) {
          SchedulerBinding.instance.scheduleFrameCallback(poll);
          return;
        }
        _DeferredCoverWakeQueue.enqueue(() {
          if (!mounted || _deferEpoch != epoch) return false;
          setState(() {
            _deferred = false;
            _sync();
          });
          return true;
        });
      }

      SchedulerBinding.instance.scheduleFrameCallback(poll);
      return;
    }

    final pixelW = math.max(1, (face.width * dpr).round());
    final pixelH = math.max(1, (face.height * dpr).round());
    final thumbPath =
        pixelW <= _HardcoverTypographicFace._maxDiskThumbWidth &&
            pixelH <= _HardcoverTypographicFace._maxDiskThumbHeight
        ? CoverThumbnailCache.peekRawThumbnailPath(diskKey)
        : null;
    if (thumbPath != null) {
      final loadId = Object();
      final readToken = CoverReadToken();
      _listener = onReady;
      _loadingDiskThumb = true;
      _HardcoverTypographicFace._pendingDiskLoads[key] = (
        id: loadId,
        token: readToken,
      );
      _HardcoverTypographicFace._pendingListeners[key] = [onReady];
      unawaited(() async {
        ui.Image? decoded;
        try {
          decoded = await LocalBookMedia.withCoverReadSlot<ui.Image?>(
            diskKey,
            () async {
              ImmutableBuffer? buf;
              Codec? codec;
              try {
                buf = await ImmutableBuffer.fromFilePath(thumbPath);
                codec = await instantiateImageCodecFromBuffer(buf);
                return (await codec.getNextFrame()).image;
              } catch (_) {
                CoverThumbnailCache.forgetRawThumbnail(diskKey);
                return null;
              } finally {
                codec?.dispose();
                buf?.dispose();
              }
            },
            token: readToken,
            fast: true,
          );
        } catch (_) {
          // e.g. LocalBookMedia.root reload cancelled queued slot; keep index.
          decoded = null;
        }
        if (!identical(
          _HardcoverTypographicFace._pendingDiskLoads[key]?.id,
          loadId,
        )) {
          decoded?.dispose();
          return;
        }
        _HardcoverTypographicFace._pendingDiskLoads.remove(key);
        final callbacks =
            _HardcoverTypographicFace._pendingListeners.remove(key) ??
            const <ValueChanged<ui.Image?>>[];
        if (decoded != null) {
          final keep = _HardcoverTypographicFace._putInImageCache(key, decoded);
          for (final cb in callbacks) {
            cb(decoded.clone());
          }
          if (!keep) decoded.dispose();
        } else {
          for (final cb in callbacks) {
            cb(null);
          }
        }
      }());
      return;
    }

    // Queue an async Picture.toImage() bake after frame 0 paints the recorded
    // logical ui.Picture so _paintFace() runs only once per cover.
    _startLivePictureAndBake(
      key: key,
      diskKey: diskKey,
      displayTitle: displayTitle,
      displayAuthor: displayAuthor,
      dpr: dpr,
      locale: locale,
      face: face,
      onReady: onReady,
    );
  }

  @override
  void dispose() {
    _deferEpoch++;
    _deferred = false;
    _loadingDiskThumb = false;
    _detachListener();
    _image?.dispose();
    _image = null;
    _sharedPicture?.release();
    _sharedPicture = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image != null) {
      return CustomPaint(painter: _TypographicCoverImagePainter(image));
    }
    final shared = _sharedPicture;
    if (shared != null) {
      return CustomPaint(painter: _PictureTypographicCoverPainter(shared));
    }
    if (_loadingDiskThumb || _deferred) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: widget.dark
              ? _HardcoverTypographicFace._darkGradient
              : _HardcoverTypographicFace._lightGradient,
          borderRadius: widget.borderRadius,
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

class _SharedTypographicPicture {
  _SharedTypographicPicture(this.width, this.height, this._record);

  final ui.Picture Function() _record;
  ui.Picture? _picture;
  ui.Picture get picture => _picture ??= _record();
  final double width;
  final double height;
  int _refs = 1;
  bool _disposed = false;

  void retain() {
    assert(!_disposed);
    _refs++;
  }

  void release() {
    if (_disposed) return;
    _refs--;
    if (_refs <= 0) {
      _disposed = true;
      _picture?.dispose();
    }
  }
}

class _PictureTypographicCoverPainter extends CustomPainter {
  const _PictureTypographicCoverPainter(this.shared);

  final _SharedTypographicPicture shared;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || shared._disposed) return;
    if (shared.width > 0 &&
        shared.height > 0 &&
        ((size.width - shared.width).abs() > 0.01 ||
            (size.height - shared.height).abs() > 0.01)) {
      canvas.save();
      canvas.scale(size.width / shared.width, size.height / shared.height);
      canvas.drawPicture(shared.picture);
      canvas.restore();
    } else {
      canvas.drawPicture(shared.picture);
    }
  }

  @override
  bool shouldRepaint(_PictureTypographicCoverPainter oldDelegate) =>
      !identical(oldDelegate.shared, shared);
}

class _TypographicCacheObserver with WidgetsBindingObserver {
  @override
  void didHaveMemoryPressure() => _HardcoverTypographicFace.clearImageCache();
}

class _VerticalPiece {
  const _VerticalPiece({
    required this.paragraph,
    required this.owned,
    required this.rotated,
    required this.padTop,
    required this.padBottom,
    required this.width,
    required this.height,
  });

  final ui.Paragraph paragraph;
  final bool owned;
  final bool rotated;
  final double padTop;
  final double padBottom;
  final double width;
  final double height;
}

class _VerticalColumnLayout {
  const _VerticalColumnLayout({
    required this.pieces,
    required this.width,
    required this.height,
  });

  final List<_VerticalPiece> pieces;
  final double width;
  final double height;
}

class _TypographicCoverImagePainter extends CustomPainter {
  const _TypographicCoverImagePainter(this.image);

  final ui.Image image;

  static final _paint = Paint()..filterQuality = FilterQuality.low;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Offset.zero & size,
      _paint,
    );
  }

  @override
  bool shouldRepaint(_TypographicCoverImagePainter oldDelegate) =>
      !identical(oldDelegate.image, image);
}

/// Extends grayscale cover luminance behind floating controls.
class CoverGlow extends StatelessWidget {
  const CoverGlow(this.novel, {super.key});

  final Novel novel;

  @override
  Widget build(BuildContext context) {
    if (novel.coverUrl == null ||
        novel.coverUrl!.startsWith('wenku-local:') ||
        !PerformanceScope.of(context).blur) {
      return const SizedBox.shrink();
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = dark ? ArchiveDesign.darkBackground : Colors.white;
    return FutureBuilder(
      future: LegacyCover.bytes(novel.id, url: novel.coverUrl),
      builder: (context, snapshot) {
        if (!snapshot.hasData) return const SizedBox.shrink();
        return ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) {
            final top = MediaQuery.viewPaddingOf(context).top;
            // Fade within the header, while the layer itself spans the screen.
            // There is no fractional-height clipping edge below the app bar.
            return LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: const [
                Colors.white,
                Colors.white,
                Colors.transparent,
                Colors.transparent,
              ],
              stops: [
                0,
                ((top + 36) / rect.height).clamp(0.0, 1.0),
                ((top + 170) / rect.height).clamp(0.0, 1.0),
                1,
              ],
            ).createShader(rect);
          },
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ImageFiltered(
                  imageFilter: ImageFilter.blur(
                    sigmaX: 30,
                    sigmaY: 30,
                    tileMode: TileMode.clamp,
                  ),
                  child: ColorFiltered(
                    colorFilter: const ColorFilter.matrix([
                      .2126,
                      .7152,
                      .0722,
                      0,
                      0,
                      .2126,
                      .7152,
                      .0722,
                      0,
                      0,
                      .2126,
                      .7152,
                      .0722,
                      0,
                      0,
                      0,
                      0,
                      0,
                      1,
                      0,
                    ]),
                    child: Image.memory(snapshot.data!, fit: BoxFit.cover),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        background.withValues(alpha: dark ? .45 : .53),
                        background.withValues(alpha: .84),
                        background,
                      ],
                      stops: const [0, .58, 1],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Consistent recovery/empty states use the same typography, spacing and glass
/// action as the rest of the app, rather than unrelated stock dialog styles.
class ContentNotice extends StatelessWidget {
  const ContentNotice({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.onRetry,
    this.actionLabel = '重试',
    this.secondaryAction,
  });
  final IconData icon;
  final String title;
  final String? message;
  final VoidCallback? onRetry;
  final String actionLabel;
  final Widget? secondaryAction;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ArchiveIcon(
            icon,
            ambient: true,
            size: 34,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 16),
          AppText(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          if (message != null) ...[
            const SizedBox(height: 8),
            AppText(
              message!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.6,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (onRetry != null) ...[
            const SizedBox(height: 16),
            GlassTextButton(onPressed: onRetry, child: AppText(actionLabel)),
          ],
          ?secondaryAction,
        ],
      ),
    ),
  );
}

PageRoute<T> softRoute<T>(
  Widget page, {
  bool reduceMotion = false,
  bool paperFlight = false,
  RouteSettings? settings,
}) => _NovelPageRoute<T>(
  page: page,
  reduceMotion: reduceMotion,
  paperFlight: paperFlight,
  settings: settings,
);

class _NovelPageRoute<T> extends CupertinoPageRoute<T> {
  _NovelPageRoute({
    required Widget page,
    required this.reduceMotion,
    required this.paperFlight,
    super.settings,
  }) : super(builder: (_) => RepaintBoundary(child: page));

  final bool reduceMotion;
  final bool paperFlight;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => RouteIdentity(
    route: this,
    child: super.buildPage(context, animation, secondaryAnimation),
  );

  @override
  Duration get transitionDuration => reduceMotion
      ? Duration.zero
      : paperFlight
      ? NovelMotion.coverFlight
      : NovelMotion.enter;

  @override
  Duration get reverseTransitionDuration => reduceMotion
      ? Duration.zero
      : paperFlight
      ? NovelMotion.coverReturn
      : NovelMotion.exit;
}

Future<T?> showJellySheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool reduceMotion = false,
  bool guardDragDismiss = false,
  ValueListenable<bool>? previewing,
  double? heightFactor,
  double maxWidth = 440,
  double? maxHeight,
  Widget Function(Widget)? surfaceWrapper,
  Rect? anchor,
  BuildContext? sourceContext,
}) => _showGlassOverlay<T>(
  context: context,
  builder: builder,
  reduceMotion: reduceMotion,
  kind: GlassOverlayKind.sheet,
  guardDragDismiss: guardDragDismiss,
  previewing: previewing,
  heightFactor: heightFactor,
  maxWidth: maxWidth,
  maxHeight: maxHeight,
  surfaceWrapper: surfaceWrapper,
  anchor: anchor,
  sourceContext: sourceContext,
);

/// The trigger holds its layout slot while its material stretches into the
/// route. Restore it after the reverse transition, never behind a second lens.
class GlassMenuAnchor extends StatefulWidget {
  const GlassMenuAnchor({super.key, required this.child});
  final Widget child;

  @override
  State<GlassMenuAnchor> createState() => _GlassMenuAnchorState();
}

class _GlassMenuAnchorState extends State<GlassMenuAnchor> {
  bool open = false;

  void setOpen(bool value) {
    if (mounted && open != value) setState(() => open = value);
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: open,
    child: ExcludeSemantics(
      excluding: open,
      child: Opacity(opacity: open ? 0 : 1, child: widget.child),
    ),
  );
}

final _activeGlassOverlays = Expando<bool>('active-glass-overlay');

GlassMenuSource? _captureGlassSource(
  BuildContext context,
  NavigatorState navigator,
) {
  GlassMenuSource? source;
  void capture(Element element) {
    if (source != null) return;
    final widget = element.widget;
    if (widget is LiquidGlass) {
      RenderBox? sourceBox;
      void findSurface(Element candidate) {
        if (sourceBox != null) return;
        if (candidate.widget is NativeBackdrop) {
          final render = candidate.findRenderObject();
          if (render is RenderBox && render.attached && render.hasSize) {
            sourceBox = render;
          }
        }
        if (sourceBox == null) candidate.visitChildElements(findSurface);
      }

      element.visitChildElements(findSurface);
      final compactFace = element
          .findAncestorWidgetOfExactType<_CompactControlFace>();
      final foreground = Padding(padding: widget.padding, child: widget.child);
      source = GlassMenuSource(
        box: sourceBox,
        radius: widget.radius,
        thickness: widget.thickness,
        blur: widget.blur ?? 0,
        foreground: InheritedTheme.capture(from: element, to: navigator.context)
            .wrap(
              compactFace == null
                  ? foreground
                  : Transform.scale(
                      scaleX: compactFace.scaleX,
                      scaleY: compactFace.scaleY,
                      child: foreground,
                    ),
            ),
      );
      return;
    }
    element.visitChildElements(capture);
  }

  capture(context as Element);
  return source;
}

Future<T?> showGlassMenu<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool reduceMotion = false,
  bool preferBelow = false,
}) async {
  if (!context.mounted) return null;
  if (_activeGlassOverlays[context] == true) return null;
  final owner = context.findAncestorStateOfType<_GlassMenuAnchorState>();
  if (owner?.open ?? false) return null;
  final navigator = Navigator.of(context);
  final box = context.findRenderObject();
  final overlay = navigator.overlay?.context.findRenderObject();
  if (box is! RenderBox ||
      overlay is! RenderBox ||
      !box.attached ||
      !box.hasSize ||
      box.size.isEmpty) {
    return null;
  }
  final appearance = GlassAppearance.of(context);
  final source = _captureGlassSource(context, navigator);
  final sourceBox = source?.box ?? box;
  final route = _GlassOverlayRoute<T>(
    builder: builder,
    reduceMotion: reduceMotion || MediaQuery.disableAnimationsOf(context),
    appearance: appearance,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    kind: GlassOverlayKind.menu,
    preferBelow: preferBelow,
    // Layout, stretching and hit testing all use the owning Overlay's space.
    // A global offset is wrong for an inset/scaled/nested Navigator.
    anchor: MatrixUtils.transformRect(
      sourceBox.getTransformTo(overlay),
      Offset.zero & sourceBox.size,
    ),
    source: source,
  );
  owner?.setOpen(true);
  _activeGlassOverlays[context] = true;
  try {
    FocusManager.instance.primaryFocus?.unfocus();
    final result = await navigator.push<T>(route);
    await route.completed;
    return result;
  } finally {
    _activeGlassOverlays[context] = false;
    owner?.setOpen(false);
  }
}

Future<T?> _showGlassOverlay<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  required bool reduceMotion,
  required GlassOverlayKind kind,
  bool guardDragDismiss = false,
  Rect? anchor,
  BuildContext? sourceContext,
  ValueListenable<bool>? previewing,
  double? heightFactor,
  double maxWidth = 440,
  double? maxHeight,
  Widget Function(Widget)? surfaceWrapper,
}) async {
  if (!context.mounted) return null;
  if (_activeGlassOverlays[context] == true) return null;
  final navigator = Navigator.of(context);
  final sourceBox = sourceContext?.findRenderObject();
  final source = sourceContext == null
      ? null
      : _captureGlassSource(sourceContext, navigator);
  final owner = sourceContext?.findAncestorStateOfType<_GlassMenuAnchorState>();
  final route = _GlassOverlayRoute<T>(
    builder: builder,
    kind: kind,
    anchor: anchor,
    anchorBox: sourceBox is RenderBox && sourceBox.attached && sourceBox.hasSize
        ? sourceBox
        : null,
    source: source,
    reduceMotion: reduceMotion || MediaQuery.disableAnimationsOf(context),
    appearance: GlassAppearance.of(context),
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    previewing: previewing,
    heightFactor: heightFactor,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    surfaceWrapper: surfaceWrapper,
    guardDragDismiss: guardDragDismiss,
  );
  _activeGlassOverlays[context] = true;
  owner?.setOpen(true);
  try {
    FocusManager.instance.primaryFocus?.unfocus();
    final result = await navigator.push<T>(route);
    // Do not reflow/load the obscured page during the reverse animation.
    await route.completed;
    return result;
  } finally {
    _activeGlassOverlays[context] = false;
    owner?.setOpen(false);
  }
}

class GlassOverlaySurface extends StatefulWidget {
  const GlassOverlaySurface({
    super.key,
    required this.child,
    this.preserveOptics = false,
    this.morph,
    this.transparent = false,
  });
  final Widget child;
  final bool preserveOptics;
  final NativeGlassMorph? morph;
  final bool transparent;

  @override
  State<GlassOverlaySurface> createState() => _GlassOverlaySurfaceState();
}

class _GlassOverlaySurfaceState extends State<GlassOverlaySurface> {
  // Keep the active slider/gesture state when switching between the filtered
  // surface and its transparent preview, including lightweight renderers.
  final _contentKey = GlobalKey();
  @override
  Widget build(BuildContext context) {
    final content = KeyedSubtree(key: _contentKey, child: widget.child);
    if (widget.transparent) {
      return lgw.InheritedGlassSurfaceStyle(
        surfaceStyle: lgw.GlassSurfaceStyle.solid,
        child: content,
      );
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final useGlass = PerformanceScope.of(context).glass && !highContrast;
    if (!useGlass) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: Theme.of(context).dividerColor, width: 0.8),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(26),
          child: lgw.InheritedGlassSurfaceStyle(
            surfaceStyle: lgw.GlassSurfaceStyle.solid,
            child: content,
          ),
        ),
      );
    }
    // Matches liquid_glass_widgets' native iOS 27 overlay platter optics with
    // balanced opacity so menu text reads clearly while staying glassy.
    final menuSettings = lgw.LiquidGlassSettings.ios27(context).copyWith(
      frost: 12.0,
      frostOpacity: dark ? 0.88 : 0.84,
      bodyShade: dark ? 0.16 : 0.0,
      glassColor: dark ? const Color(0x66141416) : const Color(0x8CF8FBFF),
      rimLight: dark ? 0.95 : 1.0,
      sizeAdaptive: true,
    );
    return lgw.GlassContainer(
      useOwnLayer: true,
      allowElevation: false,
      clipBehavior: Clip.antiAlias,
      shape: const lgw.LiquidRoundedSuperellipse(borderRadius: 26),
      quality: lgw.GlassQuality.premium,
      settings: menuSettings,
      child: Material(
        color: Colors.transparent,
        child: lgw.InheritedGlassSurfaceStyle(
          surfaceStyle: lgw.GlassSurfaceStyle.solid,
          child: content,
        ),
      ),
    );
  }
}

class GlassMenuSource {
  const GlassMenuSource({
    required this.foreground,
    this.radius = 24,
    this.thickness = 20,
    this.blur = 0,
    this.box,
  });
  final Widget foreground;
  final double radius;
  final double thickness;
  final double blur;
  final RenderBox? box;
}

/// Both the route and rendering fixtures use this same material/content split.
class GlassMenuSurface extends StatelessWidget {
  const GlassMenuSurface({
    super.key,
    required this.animation,
    required this.anchor,
    required this.child,
    this.source,
    this.reduceMotion = false,
  });
  final Animation<double> animation;
  final Rect anchor;
  final Widget child;
  final GlassMenuSource? source;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final reduced = reduceMotion || MediaQuery.disableAnimationsOf(context);
    return GlassOverlaySurface(
      preserveOptics: true,
      morph: reduced
          ? null
          : NativeGlassMorph(
              animation: animation,
              radius: source?.radius ?? 24,
              thickness: source?.thickness ?? 20,
              blur: source?.blur ?? 0,
            ),
      child: reduced
          ? child
          : GlassMenuContents(
              animation: animation,
              sourceSize: anchor.size,
              sourceRadius: source?.radius ?? 24,
              source: source?.foreground ?? const SizedBox.shrink(),
              child: ArchiveMotionScope(animation: animation, child: child),
            ),
    );
  }
}

class GlassMenuItem extends StatelessWidget {
  const GlassMenuItem({
    super.key,
    required this.label,
    required this.onPressed,
    this.selected = false,
    this.order = 0,
    this.icon,
  });
  final String label;
  final VoidCallback onPressed;
  final bool selected;
  final int order;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final iconColor = dark ? Colors.white : Colors.black;
    final selectedTint = dark
        ? const Color(0x20FFFFFF)
        : const Color(0x12000000);
    final selectedInk = iconColor;
    return Semantics(
      selected: selected,
      child: JellyTapSurface(
        onTap: onPressed,
        haptic: HapticCue.selection,
        child: GlassForeground(
          child: ArchivePart(
            start: .06 + order.clamp(0, 8) * .025,
            end: .62 + order.clamp(0, 8) * .025,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: selected ? selectedTint : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  if (icon != null)
                    ArchiveIcon(icon, size: 19, color: iconColor)
                  else
                    ExcludeSemantics(
                      child: SizedBox(
                        width: 4,
                        height: 4,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: selected
                                ? selectedInk
                                : Theme.of(context).colorScheme.onSurfaceVariant
                                      .withValues(alpha: .55),
                          ),
                        ),
                      ),
                    ),
                  SizedBox(width: icon == null ? 10 : 12),
                  Expanded(
                    child: AppText(
                      label,
                      style: TextStyle(
                        color: selected ? selectedInk : null,
                        fontSize: 14,
                        fontWeight: selected
                            ? FontWeight.w500
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (selected)
                    ArchiveIcon(
                      CupertinoIcons.check_mark,
                      size: 16,
                      color: iconColor,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassOverlayRoute<T> extends PopupRoute<T>
    with AppHapticModalBarrier<T> {
  _GlassOverlayRoute({
    required this.builder,
    required this.kind,
    required this.reduceMotion,
    required this.appearance,
    required this.themes,
    this.anchor,
    this.anchorBox,
    this.source,
    this.previewing,
    this.heightFactor,
    this.maxWidth = 440,
    this.maxHeight,
    this.surfaceWrapper,
    this.preferBelow = false,
    this.guardDragDismiss = false,
  });
  final WidgetBuilder builder;
  final GlassOverlayKind kind;
  final bool reduceMotion;
  final GlassAppearance appearance;
  final CapturedThemes themes;
  final Rect? anchor;
  final RenderBox? anchorBox;
  final GlassMenuSource? source;
  final ValueListenable<bool>? previewing;
  final double? heightFactor;
  final double maxWidth;
  final double? maxHeight;
  final Widget Function(Widget)? surfaceWrapper;
  final bool preferBelow;
  final bool guardDragDismiss;

  @override
  void install() {
    super.install();
    previewing?.addListener(changedInternalState);
  }

  @override
  void dispose() {
    previewing?.removeListener(changedInternalState);
    super.dispose();
  }

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : NovelMotion.enter;
  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : NovelMotion.exit;
  @override
  bool get barrierDismissible => true;
  @override
  Color get barrierColor =>
      kind == GlassOverlayKind.menu || (previewing?.value ?? false)
      ? Colors.transparent
      : Colors.black.withValues(alpha: .16);
  @override
  String get barrierLabel => '关闭弹层';

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final overlay =
        navigator!.overlay!.context.findRenderObject()! as RenderBox;
    final trigger = anchorBox;
    final origin = trigger != null && trigger.attached && trigger.hasSize
        ? MatrixUtils.transformRect(
            trigger.getTransformTo(overlay),
            Offset.zero & trigger.size,
          )
        : anchor;
    final dockSheet =
        kind == GlassOverlayKind.sheet && origin != null && source != null;
    final material = GlassOverlayTransition(
      animation: animation,
      kind: dockSheet ? GlassOverlayKind.menu : kind,
      reduceMotion: reduceMotion,
      anchor: origin,
      coordinateSpace: overlay,
      child: kind == GlassOverlayKind.sheet
          ? _GlassSheet(
              reduceMotion: reduceMotion,
              guardDragDismiss: guardDragDismiss,
              previewing: previewing,
              animation: animation,
              anchor: dockSheet ? origin : null,
              source: dockSheet ? source : null,
              child: ArchiveMotionScope(
                animation: animation,
                enabled: !reduceMotion,
                child: Builder(builder: builder),
              ),
            )
          : GlassMenuSurface(
              animation: animation,
              anchor: origin!,
              source: source,
              reduceMotion: reduceMotion,
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.all(8),
                child: ArchiveMotionScope(
                  animation: animation,
                  enabled: !reduceMotion,
                  child: Builder(builder: builder),
                ),
              ),
            ),
    );
    final surface = surfaceWrapper?.call(material) ?? material;
    return themes.wrap(
      GlassAppearance(
        blur: appearance.blur,
        opacity: appearance.opacity,
        child: Material(
          type: MaterialType.transparency,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final safe = _popupSafeRect(
                overlay,
                constraints.biggest,
                MediaQuery.of(context),
              );
              if (kind == GlassOverlayKind.menu) {
                return CustomSingleChildLayout(
                  delegate: _GlassMenuPlacement(origin!, safe, preferBelow),
                  child: surface,
                );
              }
              final width = math.min(maxWidth, math.max(0.0, safe.width - 24));
              final sheetBottom = math.min(
                dockSheet ? origin.bottom : origin?.top ?? safe.bottom,
                safe.bottom,
              );
              final height = math.min(
                maxHeight ?? double.infinity,
                math.max(0.0, sheetBottom - safe.top - 22),
              );
              return Stack(
                children: [
                  Positioned(
                    left: safe.center.dx - width / 2,
                    bottom:
                        math.max(0, constraints.maxHeight - sheetBottom) +
                        (dockSheet
                            ? 0
                            : origin == null
                            ? 10
                            : 8),
                    width: width,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: height),
                      child: heightFactor == null
                          ? surface
                          : SizedBox(
                              height: math.min(760, height * heightFactor!),
                              child: surface,
                            ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

// Window insets are expressed in view coordinates, not an inset Navigator's
// local coordinates. Intersect once; do not add keyboard + bottom safe area.
Rect _popupSafeRect(RenderBox overlay, Size size, MediaQueryData media) {
  final padding = media.padding;
  final keyboard = media.viewInsets;
  final left = math.max(padding.left, keyboard.left);
  final top = math.max(padding.top, keyboard.top);
  final global = Rect.fromLTRB(
    left,
    top,
    math.max(left, media.size.width - math.max(padding.right, keyboard.right)),
    math.max(
      top,
      media.size.height - math.max(padding.bottom, keyboard.bottom),
    ),
  );
  final inverse = Matrix4.tryInvert(overlay.getTransformTo(null));
  final local = inverse == null
      ? Rect.zero
      : MatrixUtils.transformRect(inverse, global);
  final clipped = local.intersect(Offset.zero & size);
  if (clipped.width >= 0 && clipped.height >= 0) return clipped;
  return Rect.fromLTWH(
    local.left.clamp(0, size.width),
    local.top.clamp(0, size.height),
    0,
    0,
  );
}

class _GlassMenuPlacement extends SingleChildLayoutDelegate {
  _GlassMenuPlacement(this.anchor, this.safe, this.preferBelow);
  final Rect anchor;
  final Rect safe;
  final bool preferBelow;
  Rect get available => Rect.fromLTWH(
    safe.left + math.min(12, safe.width / 2),
    math.min(safe.top + math.min(12, safe.height / 2), math.max(0, anchor.top)),
    math.max(0, safe.width - 24),
    math.max(0, safe.height - 24),
  );
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        minWidth: math.min(248, available.width),
        maxWidth: math.min(248, available.width),
        maxHeight: available.height,
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final area = available;
    final x = (anchor.right - childSize.width).clamp(
      area.left,
      math.max(area.left, area.right - childSize.width),
    );
    final below = preferBelow ? anchor.bottom + 8 : anchor.top;
    final y = below + childSize.height <= area.bottom
        ? below
        : (preferBelow ? anchor.top - 8 : anchor.bottom) - childSize.height;
    return Offset(
      x.toDouble(),
      y.clamp(area.top, math.max(area.top, area.bottom - childSize.height)),
    );
  }

  @override
  bool shouldRelayout(_GlassMenuPlacement oldDelegate) =>
      anchor != oldDelegate.anchor ||
      safe != oldDelegate.safe ||
      preferBelow != oldDelegate.preferBelow;
}

class _GlassSheet extends StatefulWidget {
  const _GlassSheet({
    required this.child,
    required this.reduceMotion,
    this.guardDragDismiss = false,
    this.previewing,
    this.animation,
    this.anchor,
    this.source,
  });
  final Widget child;
  final bool reduceMotion;
  final bool guardDragDismiss;
  final ValueListenable<bool>? previewing;
  final Animation<double>? animation;
  final Rect? anchor;
  final GlassMenuSource? source;
  @override
  State<_GlassSheet> createState() => _GlassSheetState();
}

class _GlassSheetState extends State<_GlassSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drag = AnimationController.unbounded(
    vsync: this,
  );
  final _surfaceKey = GlobalKey();
  bool _cancelled = false;
  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  void _restore() {
    if (widget.reduceMotion || MediaQuery.disableAnimationsOf(context)) {
      _drag.value = 0;
    } else {
      _drag.animateTo(0, duration: NovelMotion.enter, curve: NovelMotion.ease);
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _cancelled = false,
    onPointerCancel: (_) => _cancelled = true,
    child: GestureDetector(
      onVerticalDragStart: (_) => _drag.stop(),
      onVerticalDragUpdate: (details) =>
          _drag.value = math.max(0, _drag.value + details.delta.dy),
      onVerticalDragEnd: (details) {
        if (_cancelled) {
          _restore();
          return;
        }
        final box =
            _surfaceKey.currentContext!.findRenderObject()! as RenderBox;
        if ((details.primaryVelocity ?? 0) > 550 ||
            _drag.value > box.size.height * .24) {
          AppHaptics.play(context, HapticCue.action);
          if (widget.guardDragDismiss) {
            // Editors opt in without changing existing sheets' drag contract.
            if (ModalRoute.of(context)?.popDisposition ==
                RoutePopDisposition.doNotPop) {
              _restore();
            }
            Navigator.of(context).maybePop();
          } else {
            Navigator.of(context).pop();
          }
        } else {
          _restore();
        }
      },
      onVerticalDragCancel: _restore,
      child: AnimatedBuilder(
        animation: _drag,
        child: RepaintBoundary(
          child: ValueListenableBuilder<bool>(
            valueListenable:
                widget.previewing ?? const AlwaysStoppedAnimation(false),
            builder: (context, previewing, child) {
              return GlassOverlaySurface(
                key: _surfaceKey,
                transparent: previewing,
                preserveOptics: widget.source != null,
                morph:
                    widget.source == null ||
                        widget.reduceMotion ||
                        MediaQuery.disableAnimationsOf(context)
                    ? null
                    : NativeGlassMorph(
                        animation: widget.animation!,
                        radius: widget.source!.radius,
                        thickness: widget.source!.thickness,
                        blur: widget.source!.blur,
                      ),
                child: child!,
              );
            },
            child: _contents(context),
          ),
        ),
        builder: (context, child) => Transform.translate(
          key: const ValueKey('glass-sheet-drag'),
          offset: Offset(0, _drag.value),
          child: child,
        ),
      ),
    ),
  );

  Widget _contents(BuildContext context) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 12),
        ValueListenableBuilder<bool>(
          valueListenable:
              widget.previewing ?? const AlwaysStoppedAnimation(false),
          builder: (context, previewing, child) =>
              Opacity(opacity: previewing ? 0 : 1, child: child),
          child: Container(
            width: 32,
            height: 3,
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.onSurface.withValues(alpha: .18),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        Flexible(child: widget.child),
      ],
    );
    if (widget.source == null ||
        widget.reduceMotion ||
        MediaQuery.disableAnimationsOf(context)) {
      return content;
    }
    return GlassMenuContents(
      animation: widget.animation!,
      sourceSize: widget.anchor!.size,
      sourceRadius: widget.source!.radius,
      source: widget.source!.foreground,
      child: content,
    );
  }
}
