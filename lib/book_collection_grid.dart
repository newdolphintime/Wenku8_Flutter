import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

import 'app_ui.dart';
import 'book_collection_layout.dart';
import 'book_source_badge.dart';
import 'catalog.dart';
import 'book_grid_density.dart';

/// The cover is an uninterrupted reading target; actions live below the title.
/// Height follows readable text instead of clipping larger accessibility text.
class BookGridTile extends StatelessWidget {
  const BookGridTile({
    super.key,
    required this.book,
    required this.onTap,
    this.trailing,
    this.onMenu,
    this.menuLabel,
    this.coverHeroTag,
    this.sourceLabel,
    this.progress,
  }) : assert(trailing != null || onMenu != null);

  final Novel book;
  final VoidCallback onTap;
  final Widget? trailing;
  final VoidCallback? onMenu;
  final String? menuLabel;
  final Object? coverHeroTag;
  final String? sourceLabel, progress;

  /// Pre-shapes title and progress [ui.Paragraph]s into the shared LRU cache
  /// during idle frames so first-time scrolling skips HarfBuzz layout on the
  /// critical UI frame.
  static void prewarmMeta({
    required String title,
    required String? progress,
    required double width,
    required Color textColor,
    required Color mutedColor,
    required String? fontFamily,
    required TextScaler textScaler,
    required Locale locale,
  }) {
    if (width <= 0) return;
    final needsTraditional = chineseLocale(locale).countryCode != 'CN';
    final localeTag = locale.toLanguageTag();
    final displayTitle = needsTraditional
        ? ChineseText.convert(title, locale)
        : title;
    final displayProgress = progress == null
        ? null
        : (needsTraditional ? ChineseText.convert(progress, locale) : progress);
    _GridMetaParagraphCache.getOrLayout(
      text: displayTitle,
      maxWidth: width,
      fontSize: textScaler.scale(13.5),
      height: 1.38,
      maxLines: 2,
      color: textColor,
      fontFamily: fontFamily,
      locale: locale,
      localeTag: localeTag,
    );
    if (displayProgress != null && displayProgress.isNotEmpty) {
      final footerMaxW = (width - 40.0).clamp(16.0, width);
      _GridMetaParagraphCache.getOrLayout(
        text: displayProgress,
        maxWidth: footerMaxW,
        fontSize: textScaler.scale(11.5),
        height: 1.4,
        maxLines: 1,
        color: mutedColor,
        fontFamily: fontFamily,
        locale: locale,
        localeTag: localeTag,
      );
    }
  }

  Widget _cover(
    BuildContext context,
    double width,
    double height, {
    bool? dark,
    Color? surfaceColor,
    bool? disableAnimations,
    double? decodePixelRatio,
    Locale? locale,
    bool flat = false,
  }) {
    final isDark = dark ?? Theme.of(context).brightness == Brightness.dark;
    final coverWidget = Semantics(
      label: book.title,
      image: true,
      child: NovelCover(
        book,
        width: width,
        height: height,
        heroTag: coverHeroTag,
        dark: isDark,
        surfaceColor: surfaceColor,
        disableAnimations: disableAnimations,
        decodePixelRatio: decodePixelRatio,
        locale: locale,
        deferOnFastScroll: true,
      ),
    );
    final Widget face = sourceLabel == null
        ? coverWidget
        : SizedBox(
            width: width,
            height: height,
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                coverWidget,
                Positioned(
                  top: 4,
                  right: 4,
                  child: BookSourceBadge(sourceLabel!),
                ),
              ],
            ),
          );
    if (flat) return Center(child: face);
    if (BookCollectionLayout.optimizedGrid.value) {
      return SizedBox(
        height: height + 10,
        child: Align(alignment: Alignment.topCenter, child: face),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: height,
          child: Center(child: face),
        ),
        const SizedBox(height: 10),
      ],
    );
  }

  void _handleOpenTap(BuildContext context) {
    AppHaptics.play(context, HapticCue.action);
    onTap();
  }

  void _handleMenuTap(BuildContext context) {
    AppHaptics.play(context, HapticCue.action);
    onMenu?.call();
  }

  static const _titleStyle = TextStyle(
    fontSize: 13.5,
    fontWeight: FontWeight.w400,
    height: 1.38,
  );

  Widget _metadata(
    BuildContext context, {
    double? height,
    Locale? locale,
    bool? needsTraditional,
    Color? mutedColor,
    TextStyle? footerStyle,
  }) {
    final effectiveLocale =
        locale ?? Localizations.maybeLocaleOf(context) ?? const Locale('zh', 'CN');
    final effectiveStyle =
        footerStyle ??
        TextStyle(
          fontSize: 11.5,
          height: 1.4,
          fontWeight: FontWeight.w400,
          color: mutedColor ?? Theme.of(context).colorScheme.onSurfaceVariant,
        );
    final progressText = progress == null
        ? null
        : (needsTraditional ?? true)
        ? ChineseText.convert(progress!, effectiveLocale)
        : progress!;
    return SizedBox(
      key: ValueKey('grid-metadata-${book.id}'),
      height: height,
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _handleOpenTap(context),
              child: Align(
                alignment: Alignment.centerLeft,
                child: progressText == null
                    ? const SizedBox.shrink()
                    : Text(
                        progressText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: effectiveStyle,
                      ),
              ),
            ),
          ),
          // This sibling is never inside the cover's open-book gesture target.
          trailing ?? const SizedBox.shrink(),
        ],
      ),
    );
  }

  Widget _title(Locale locale, {bool needsTraditional = true}) => Text(
    needsTraditional ? ChineseText.convert(book.title, locale) : book.title,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: _titleStyle,
  );

  Widget _fixedTile(
    BuildContext context, {
    required double width,
    required double coverHeight,
    required double rowHeight,
    required double titleHeight,
    required double footerHeight,
    bool? dark,
    Color? surfaceColor,
    Color? textColor,
    Color? mutedColor,
    String? fontFamily,
    double? titleFontSize,
    double? footerFontSize,
    TextStyle? footerStyle,
    Locale? locale,
    String? localeTag,
    bool? needsTraditional,
    bool? disableAnimations,
    double? devicePixelRatio,
  }) {
    // Reuse hoisted per-grid values when provided by BookCollectionSliver;
    // fall back to local InheritedWidget lookups for standalone callers.
    final resolvedDark =
        dark ?? Theme.of(context).brightness == Brightness.dark;
    final resolvedSurface =
        surfaceColor ?? Theme.of(context).colorScheme.surface;
    final resolvedText =
        textColor ?? Theme.of(context).colorScheme.onSurface;
    final resolvedMuted =
        mutedColor ?? Theme.of(context).colorScheme.onSurfaceVariant;
    final resolvedLocale =
        locale ?? Localizations.maybeLocaleOf(context) ?? const Locale('zh', 'CN');
    final resolvedDisableAnims =
        disableAnimations ?? MediaQuery.disableAnimationsOf(context);
    final resolvedDpr =
        devicePixelRatio ?? MediaQuery.devicePixelRatioOf(context);
    final decodePixelRatio = novelCoverEffectivePixelRatio(width, resolvedDpr);
    final openHeight = coverHeight + 10 + titleHeight;

    // Ultra-light path for standard bookshelf grid tiles (1 GestureDetector,
    // 0 RenderParagraph widgets via cached ui.Paragraph CustomPaint, ~10
    // Elements instead of ~45) to stay under the 8.33ms 120Hz budget on first
    // cold scroll.
    if (onMenu != null && trailing == null) {
      final resolvedNeedsTrad = needsTraditional ?? true;
      final displayTitle = resolvedNeedsTrad
          ? ChineseText.convert(book.title, resolvedLocale)
          : book.title;
      final displayProgress = progress == null
          ? null
          : (resolvedNeedsTrad
                ? ChineseText.convert(progress!, resolvedLocale)
                : progress!);
      final resolvedTitleSize =
          titleFontSize ?? MediaQuery.textScalerOf(context).scale(13.5);
      final resolvedFooterSize =
          footerFontSize ?? MediaQuery.textScalerOf(context).scale(11.5);
      final resolvedLocaleTag = localeTag ?? resolvedLocale.toLanguageTag();
      final resolvedFont =
          fontFamily ?? DefaultTextStyle.of(context).style.fontFamily;
      final Widget coverCore = NovelCover(
        book,
        width: width,
        height: coverHeight,
        heroTag: coverHeroTag,
        dark: resolvedDark,
        surfaceColor: resolvedSurface,
        disableAnimations: resolvedDisableAnims,
        decodePixelRatio: decodePixelRatio,
        locale: resolvedLocale,
        deferOnFastScroll: true,
      );
      final Widget coverFace = sourceLabel == null
          ? coverCore
          : Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                coverCore,
                Positioned(
                  top: 4,
                  right: 4,
                  child: BookSourceBadge(sourceLabel!),
                ),
              ],
            );
      final actionLabel = menuLabel ?? '整理 ${book.title}';
      return Semantics(
        button: true,
        label: displayTitle,
        customSemanticsActions: {
          CustomSemanticsAction(label: actionLabel): () =>
              _handleMenuTap(context),
        },
        child: GestureDetector(
          key: ValueKey('grid-open-${book.id}'),
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) {
            final pos = details.localPosition;
            if (pos.dy >= openHeight && pos.dx >= width - 44.0) {
              _handleMenuTap(context);
            } else {
              _handleOpenTap(context);
            }
          },
          child: SizedBox(
            width: width,
            height: rowHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: width, height: coverHeight, child: coverFace),
                Expanded(
                  child: CustomPaint(
                    painter: _GridTileMetaPainter(
                      title: displayTitle,
                      progress: displayProgress,
                      titleTop: 10.0,
                      footerTop: 10.0 + titleHeight + 2.0,
                      footerHeight: footerHeight,
                      textColor: resolvedText,
                      mutedColor: resolvedMuted,
                      fontFamily: resolvedFont,
                      titleFontSize: resolvedTitleSize,
                      footerFontSize: resolvedFooterSize,
                      locale: resolvedLocale,
                      localeTag: resolvedLocaleTag,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: rowHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: openHeight,
            child: GestureDetector(
              key: ValueKey('grid-open-${book.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => _handleOpenTap(context),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: coverHeight,
                    child: _cover(
                      context,
                      width,
                      coverHeight,
                      dark: resolvedDark,
                      surfaceColor: resolvedSurface,
                      disableAnimations: resolvedDisableAnims,
                      decodePixelRatio: decodePixelRatio,
                      locale: resolvedLocale,
                      flat: true,
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: coverHeight + 10,
                    height: titleHeight,
                    child: _title(
                      resolvedLocale,
                      needsTraditional: needsTraditional ?? true,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: openHeight + 2,
            height: footerHeight,
            child: _metadata(
              context,
              height: footerHeight,
              locale: resolvedLocale,
              needsTraditional: needsTraditional,
              mutedColor: resolvedMuted,
              footerStyle: footerStyle,
            ),
          ),
        ],
      ),
    );
  }

  Widget _tile(
    BuildContext context, {
    required double coverWidth,
    required double coverHeight,
    double? rowHeight,
    double? titleHeight,
    double? footerHeight,
  }) {
    final locale =
        Localizations.maybeLocaleOf(context) ?? const Locale('zh', 'CN');
    return SizedBox(
      height: rowHeight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          JellyTapSurface(
            key: ValueKey('grid-open-${book.id}'),
            onTap: onTap,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                _cover(context, coverWidth, coverHeight),
                SizedBox(height: titleHeight, child: _title(locale)),
              ],
            ),
          ),
          const SizedBox(height: 2),
          _metadata(context, height: footerHeight, locale: locale),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (BookCollectionLayout.optimizedGrid.value) {
      final resolved = BookCollectionLayout.resolvedTileOf(context);
      if (resolved != null) {
        return _fixedTile(
          context,
          width: resolved.width,
          coverHeight: resolved.coverHeight,
          rowHeight: resolved.rowHeight,
          titleHeight: resolved.titleHeight,
          footerHeight: resolved.footerHeight,
          dark: resolved.dark,
          surfaceColor: resolved.surfaceColor,
          textColor: resolved.textColor,
          mutedColor: resolved.mutedColor,
          fontFamily: resolved.fontFamily,
          titleFontSize: resolved.titleFontSize,
          footerFontSize: resolved.footerFontSize,
          footerStyle: resolved.footerStyle,
          locale: resolved.locale,
          localeTag: resolved.localeTag,
          needsTraditional: resolved.needsTraditional,
          disableAnimations: resolved.disableAnimations,
          devicePixelRatio: resolved.devicePixelRatio,
        );
      }
    }
    final geometry = BookGridScope.of(context);
    if (geometry?.fixed == true) {
      if (BookCollectionLayout.optimizedGrid.value) {
        return _fixedTile(
          context,
          width: geometry!.coverWidth,
          coverHeight: geometry.coverHeight,
          rowHeight: geometry.rowHeight,
          titleHeight: geometry.viewport.titleHeight,
          footerHeight: geometry.viewport.footerHeight,
        );
      }
      return _tile(
        context,
        coverWidth: geometry!.coverWidth,
        coverHeight: geometry.coverHeight,
        rowHeight: geometry.rowHeight,
        titleHeight: geometry.viewport.titleHeight,
        footerHeight: geometry.viewport.footerHeight,
      );
    }
    final auto = BookCollectionLayout.autoMetricsOf(context);
    if (auto != null) {
      if (BookCollectionLayout.optimizedGrid.value) {
        return _fixedTile(
          context,
          width: auto.cellWidth,
          coverHeight:
              auto.cellWidth / BookCollectionLayout.gridCoverAspectRatio,
          rowHeight: auto.rowHeight,
          titleHeight: auto.titleHeight,
          footerHeight: auto.footerHeight,
        );
      }
      return _tile(
        context,
        coverWidth: auto.cellWidth,
        coverHeight: auto.cellWidth / BookCollectionLayout.gridCoverAspectRatio,
        rowHeight: auto.rowHeight,
        titleHeight: auto.titleHeight,
        footerHeight: auto.footerHeight,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => _tile(
        context,
        coverWidth: constraints.maxWidth,
        coverHeight:
            constraints.maxWidth / BookCollectionLayout.gridCoverAspectRatio,
      ),
    );
  }
}

/// Metadata recovery keeps a cover-sized retry target and a separate menu.
class BookGridFailure extends StatelessWidget {
  const BookGridFailure({
    super.key,
    required this.id,
    required this.onRetry,
    required this.trailing,
  });
  final int id;
  final VoidCallback onRetry;
  final Widget trailing;

  Widget _cover(BuildContext context, double width, double height) => Center(
    child: SizedBox(
      width: width,
      height: height,
      child: Semantics(
        button: true,
        label: '重新载入书籍 $id',
        child: JellyTapSurface(
          onTap: onRetry,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.onSurface.withValues(alpha: .04),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
            child: const Center(
              child: AppText(
                '重试',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, height: 1.4),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _tile(
    BuildContext context, {
    required double coverWidth,
    required double coverHeight,
    double? rowHeight,
    double? titleHeight,
    double? footerHeight,
  }) => SizedBox(
    height: rowHeight,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _cover(context, coverWidth, coverHeight),
        const SizedBox(height: 10),
        SizedBox(
          height: titleHeight,
          child: AppText(
            '书籍 $id 暂未载入',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, height: 1.4),
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: footerHeight,
          child: Align(alignment: Alignment.centerRight, child: trailing),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final geometry = BookGridScope.of(context);
    if (geometry?.fixed == true) {
      return _tile(
        context,
        coverWidth: geometry!.coverWidth,
        coverHeight: geometry.coverHeight,
        rowHeight: geometry.rowHeight,
        titleHeight: geometry.viewport.titleHeight,
        footerHeight: geometry.viewport.footerHeight,
      );
    }
    final auto = BookCollectionLayout.autoMetricsOf(context);
    if (auto != null) {
      return _tile(
        context,
        coverWidth: auto.cellWidth,
        coverHeight: auto.cellWidth / BookCollectionLayout.gridCoverAspectRatio,
        rowHeight: auto.rowHeight,
        titleHeight: auto.titleHeight,
        footerHeight: auto.footerHeight,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => _tile(
        context,
        coverWidth: constraints.maxWidth,
        coverHeight:
            constraints.maxWidth / BookCollectionLayout.gridCoverAspectRatio,
      ),
    );
  }
}

typedef _GridParagraphKey = (
  String text,
  int maxWidthHalfPx,
  int fontSizeTenths,
  int heightHundredths,
  int maxLines,
  int colorArgb,
  String? fontFamily,
  String localeTag,
);

/// Bounded LRU cache of pre-shaped [ui.Paragraph]s for grid titles and progress
/// labels, eliminating per-tile RenderParagraph inflation & HarfBuzz shaping
/// on first scroll.
abstract final class _GridMetaParagraphCache {
  static const _maxEntries = 480;
  static final _cache = <_GridParagraphKey, ui.Paragraph>{};
  static final _styleCache = <Object, (ui.ParagraphStyle, ui.TextStyle)>{};
  static bool _observerAttached = false;

  static void _ensureObserver() {
    if (_observerAttached) return;
    _observerAttached = true;
    WidgetsBinding.instance.addObserver(_GridMetaMemoryObserver());
  }

  static void clear() {
    if (_cache.isEmpty) return;
    final old = List<ui.Paragraph>.of(_cache.values);
    _cache.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final p in old) {
        p.dispose();
      }
    });
  }

  static ui.Paragraph getOrLayout({
    required String text,
    required double maxWidth,
    required double fontSize,
    required double height,
    required int maxLines,
    required Color color,
    required String? fontFamily,
    required Locale locale,
    required String localeTag,
  }) {
    _ensureObserver();
    final fontSizeTenths = (fontSize * 10).round();
    final heightHundredths = (height * 100).round();
    final colorArgb = color.toARGB32();
    final key = (
      text,
      (maxWidth * 2).round(),
      fontSizeTenths,
      heightHundredths,
      maxLines,
      colorArgb,
      fontFamily,
      localeTag,
    );
    // Avoid Map remove+reinsert churn on every paint() while under capacity.
    final hit = _cache.length >= _maxEntries
        ? _cache.remove(key)
        : _cache[key];
    if (hit != null) {
      if (_cache.length >= _maxEntries) _cache[key] = hit;
      return hit;
    }
    final styleKey = (
      fontSizeTenths,
      heightHundredths,
      maxLines,
      colorArgb,
      fontFamily,
      localeTag,
    );
    final (pStyle, tStyle) = _styleCache.putIfAbsent(styleKey, () {
      if (_styleCache.length >= 32) _styleCache.clear();
      return (
        ui.ParagraphStyle(
          textDirection: TextDirection.ltr,
          fontSize: fontSize,
          height: height,
          fontWeight: FontWeight.w400,
          fontFamily: fontFamily,
          maxLines: maxLines,
          ellipsis: '…',
          locale: locale,
        ),
        ui.TextStyle(
          color: color,
          fontSize: fontSize,
          height: height,
          fontWeight: FontWeight.w400,
          fontFamily: fontFamily,
        ),
      );
    });
    final builder = ui.ParagraphBuilder(pStyle)
      ..pushStyle(tStyle)
      ..addText(text);
    final paragraph = builder.build()
      ..layout(ui.ParagraphConstraints(width: maxWidth));
    _cache[key] = paragraph;
    if (_cache.length > _maxEntries) {
      final evicted = _cache.remove(_cache.keys.first);
      if (evicted != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => evicted.dispose());
      }
    }
    return paragraph;
  }
}

class _GridMetaMemoryObserver with WidgetsBindingObserver {
  @override
  void didHaveMemoryPressure() => _GridMetaParagraphCache.clear();
}

class _GridTileMetaPainter extends CustomPainter {
  const _GridTileMetaPainter({
    required this.title,
    required this.progress,
    required this.titleTop,
    required this.footerTop,
    required this.footerHeight,
    required this.textColor,
    required this.mutedColor,
    required this.fontFamily,
    required this.titleFontSize,
    required this.footerFontSize,
    required this.locale,
    required this.localeTag,
  });

  final String title;
  final String? progress;
  final double titleTop;
  final double footerTop;
  final double footerHeight;
  final Color textColor;
  final Color mutedColor;
  final String? fontFamily;
  final double titleFontSize;
  final double footerFontSize;
  final Locale locale;
  final String localeTag;

  static final _dotPaintCache = <int, Paint>{};

  static Paint _dotPaint(Color color) {
    final c = color.withValues(alpha: 0.72);
    final key = c.toARGB32();
    return _dotPaintCache.putIfAbsent(key, () {
      if (_dotPaintCache.length >= 12) _dotPaintCache.clear();
      return Paint()
        ..color = c
        ..isAntiAlias = true;
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final titleParagraph = _GridMetaParagraphCache.getOrLayout(
      text: title,
      maxWidth: size.width,
      fontSize: titleFontSize,
      height: 1.38,
      maxLines: 2,
      color: textColor,
      fontFamily: fontFamily,
      locale: locale,
      localeTag: localeTag,
    );
    canvas.drawParagraph(titleParagraph, Offset(0, titleTop));

    final prog = progress;
    if (prog != null && prog.isNotEmpty) {
      final footerMaxW = (size.width - 40.0).clamp(16.0, size.width);
      final progParagraph = _GridMetaParagraphCache.getOrLayout(
        text: prog,
        maxWidth: footerMaxW,
        fontSize: footerFontSize,
        height: 1.4,
        maxLines: 1,
        color: mutedColor,
        fontFamily: fontFamily,
        locale: locale,
        localeTag: localeTag,
      );
      final progY = footerTop + ((footerHeight - progParagraph.height) * 0.5);
      canvas.drawParagraph(progParagraph, Offset(0, progY));
    }

    // Crisp three-dot ellipsis matching CupertinoIcons.ellipsis without a 3rd
    // icon-font RenderParagraph.
    final dotY = footerTop + footerHeight * 0.5;
    final dotPaint = _dotPaint(textColor);
    const radius = 1.6;
    canvas.drawCircle(Offset(size.width - 14.5, dotY), radius, dotPaint);
    canvas.drawCircle(Offset(size.width - 9.5, dotY), radius, dotPaint);
    canvas.drawCircle(Offset(size.width - 4.5, dotY), radius, dotPaint);
  }

  @override
  bool shouldRepaint(_GridTileMetaPainter oldDelegate) =>
      oldDelegate.title != title ||
      oldDelegate.progress != progress ||
      oldDelegate.titleTop != titleTop ||
      oldDelegate.footerTop != footerTop ||
      oldDelegate.footerHeight != footerHeight ||
      oldDelegate.textColor != textColor ||
      oldDelegate.mutedColor != mutedColor ||
      oldDelegate.fontFamily != fontFamily ||
      oldDelegate.titleFontSize != titleFontSize ||
      oldDelegate.footerFontSize != footerFontSize ||
      oldDelegate.localeTag != localeTag;
}
