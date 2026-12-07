import 'package:flutter/material.dart';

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
    required this.trailing,
    this.coverHeroTag,
    this.sourceLabel,
    this.progress,
  });

  final Novel book;
  final VoidCallback onTap;
  final Widget trailing;
  final Object? coverHeroTag;
  final String? sourceLabel, progress;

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
          trailing,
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
    Color? mutedColor,
    TextStyle? footerStyle,
    Locale? locale,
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
          mutedColor: resolved.mutedColor,
          footerStyle: resolved.footerStyle,
          locale: resolved.locale,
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
