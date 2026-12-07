import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'app_language.dart' show chineseLocale;
import 'book_scroll_anchor.dart';
import 'library_reflow.dart';
import 'grid_tile_retention.dart';
import 'native_effects.dart';
import 'book_grid_density.dart';

/// Keep a book's cover, metadata and actions together. Wider panes add columns,
/// not wider covers or fixed-height tiles that clip larger text.
abstract final class BookCollectionLayout {
  // Profile builds can compare the old row layout with identical data.
  static final optimizedGrid = ValueNotifier<bool>(true);
  // Keep up to 48 recently traversed tiles warm (their Element, ImageShader,
  // TextPainter layout, and RepaintBoundary) so 120Hz scrolling avoids constant
  // offscreen teardown/rebuild and young-gen GC spikes; clears on memory pressure.
  static final retainGridTiles = ValueNotifier<bool>(true);
  static const gap = 24.0;
  static const gridGap = 16.0;
  static const gridCoverAspectRatio = 30 / 41;
  // Experimental: pixel parity passed, but matched device runs have not shown
  // a repeatable frame-time benefit. Keep ordinary builds on independent inputs.
  static const rowGlassSharingEnabled = bool.fromEnvironment('GLASS_ROW_BATCH');
  static int columnsFor(double width) =>
      ((width + gap) / (272 + gap)).floor().clamp(1, 3);
  static int gridColumnsFor(double width) =>
      ((width + gridGap) / (100 + gridGap)).floor().clamp(1, 6);
  // Preserve visible books and prefetch roughly 1.8 rows ahead/behind on dense
  // phone grids so async cover decodes finish before entering the viewport.
  static double cacheExtentFor(
    double width, {
    double base = 500,
    bool grid = false,
    BookGridDensity density = const BookGridDensity.auto(),
    TextScaler textScaler = TextScaler.noScaling,
  }) {
    if (grid && density.size != null) {
      final geometry = BookGridViewport(
        width: width,
        height: 1000,
        textScaler: textScaler,
      ).resolve(density);
      return ((geometry.rowHeight + gridGap) * 1.8).clamp(380.0, 800.0);
    }
    if (grid) {
      final columns = gridColumnsFor(width);
      final cellWidth = ((width - (columns - 1) * gridGap) / columns)
          .clamp(0.0, double.infinity);
      final estimatedRow =
          (cellWidth / gridCoverAspectRatio) + 74.0 + gridGap;
      return (estimatedRow * 1.8).clamp(400.0, 720.0);
    }
    return (base / columnsFor(width)).clamp(180.0, base);
  }

  static BookGridAutoMetrics? autoMetricsOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_BookGridAutoMetricsScope>()
      ?.metrics;

  static BookGridTileResolved? resolvedTileOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_BookGridTileScope>()
      ?.resolved;
}

typedef BookGridAutoMetrics = ({
  double cellWidth,
  double rowHeight,
  double titleHeight,
  double footerHeight,
});

/// Pre-resolved per-grid tile geometry and inherited visual context, hoisted
/// once in [BookCollectionSliver] so scrolling [BookGridTile]s perform 1
/// InheritedWidget lookup instead of 6 and reuse a single footer [TextStyle].
typedef BookGridTileResolved = ({
  double width,
  double coverHeight,
  double rowHeight,
  double titleHeight,
  double footerHeight,
  bool dark,
  Color surfaceColor,
  Color textColor,
  Color mutedColor,
  String? fontFamily,
  double titleFontSize,
  double footerFontSize,
  TextStyle footerStyle,
  Locale locale,
  String localeTag,
  bool needsTraditional,
  bool disableAnimations,
  double devicePixelRatio,
});

typedef _TileAppearance = ({
  bool dark,
  Color surfaceColor,
  Color textColor,
  Color mutedColor,
  String? fontFamily,
  Locale locale,
  bool disableAnimations,
  double devicePixelRatio,
});

class _BookGridTileScope extends InheritedWidget {
  const _BookGridTileScope({
    required this.resolved,
    required super.child,
  });
  final BookGridTileResolved resolved;

  @override
  bool updateShouldNotify(_BookGridTileScope oldWidget) =>
      oldWidget.resolved != resolved;
}

class _BookGridAutoMetricsScope extends InheritedWidget {
  const _BookGridAutoMetricsScope({
    required this.metrics,
    required super.child,
  });
  final BookGridAutoMetrics metrics;

  @override
  bool updateShouldNotify(_BookGridAutoMetricsScope oldWidget) =>
      oldWidget.metrics != metrics;
}

class BookCollectionSliver extends StatefulWidget {
  const BookCollectionSliver({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.shareRowGlass = false,
    this.grid = false,
    this.gridDensity = const BookGridDensity.auto(),
    this.gridBottomInset = 0,
    this.onGridViewport,
    this.onCollectionMetrics,
  });
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final bool grid;
  final BookGridDensity gridDensity;
  final double gridBottomInset;
  final ValueChanged<BookGridViewport>? onGridViewport;
  final ValueChanged<BookCollectionMetrics>? onCollectionMetrics;

  /// Opt in only for clear controls in empty, separated row trailing lanes.
  /// Headings/featured content belong outside this input-sharing scope.
  final bool shareRowGlass;

  @override
  State<BookCollectionSliver> createState() => _BookCollectionSliverState();
}

class _BookCollectionSliverState extends State<BookCollectionSliver>
    with WidgetsBindingObserver {
  Widget? _rows;
  final _retention = GridTileRetentionPool();
  int? _columns;
  Object? _gridLayoutKey, _viewportKey;
  BookCollectionMetrics? _lastReportedMetrics;
  double? _lastCrossAxis, _lastViewportMainAxis, _lastPrecedingExtent;
  TextScaler? _lastTextScaler;
  bool? _lastReflowActive;
  _TileAppearance? _lastTileAppearance;
  BookGridGeometry? _geometry;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    BookCollectionLayout.optimizedGrid.addListener(_invalidateGrid);
    BookCollectionLayout.retainGridTiles.addListener(_invalidateGrid);
  }

  @override
  void didHaveMemoryPressure() => _retention.clear();

  void _invalidateGrid() {
    setState(() {
      _rows = null;
      _lastCrossAxis = null;
    });
  }

  @override
  void dispose() {
    BookCollectionLayout.optimizedGrid.removeListener(_invalidateGrid);
    BookCollectionLayout.retainGridTiles.removeListener(_invalidateGrid);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(BookCollectionSliver oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemCount != widget.itemCount ||
        oldWidget.itemBuilder != widget.itemBuilder ||
        oldWidget.grid != widget.grid ||
        oldWidget.gridDensity != widget.gridDensity ||
        oldWidget.gridBottomInset != widget.gridBottomInset ||
        oldWidget.shareRowGlass != widget.shareRowGlass) {
      _rows = null;
      _lastCrossAxis = null;
    }
  }

  Widget _item(BuildContext context, int index) {
    final item = widget.itemBuilder(context, index);
    final part = _lastReflowActive == true
        ? LibraryReflowPart(relocate: false, order: index, child: item)
        : item;
    final retained = BookCollectionLayout.retainGridTiles.value
        ? RetainedGridTile(pool: _retention, index: index, child: part)
        : part;
    return widget.grid
        ? Padding(
            padding: EdgeInsets.only(
              bottom: _geometry?.fixed == true
                  ? BookCollectionLayout.gridGap
                  : BookCollectionLayout.gap,
            ),
            child: retained,
          )
        : retained;
  }

  @override
  Widget build(BuildContext context) {
    final _TileAppearance? appearance;
    if (widget.grid) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      appearance = (
        dark: theme.brightness == Brightness.dark,
        surfaceColor: colors.surface,
        textColor: colors.onSurface,
        mutedColor: colors.onSurfaceVariant,
        fontFamily: DefaultTextStyle.of(context).style.fontFamily,
        locale:
            Localizations.maybeLocaleOf(context) ?? const Locale('zh', 'CN'),
        disableAnimations: MediaQuery.disableAnimationsOf(context),
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      );
      if (_lastTileAppearance != appearance) {
        _lastTileAppearance = appearance;
        _rows = null;
      }
    } else {
      appearance = null;
      _lastTileAppearance = null;
    }
    final rows = _buildRows(appearance);
    if (!widget.shareRowGlass || !BookCollectionLayout.rowGlassSharingEnabled) {
      return rows;
    }
    return NativeGlassGroup(
      inherit: false,
      preserveMemberClip: true,
      // Reflow can move a trailing lane across another row's painted content.
      // Read each current backdrop independently until the lanes settle again.
      enabled: LibraryReflowScope.of(context)?.active != true,
      child: rows,
    );
  }

  void _onRetainedScrollOffset(double scrollOffset) {
    final rowExtent = widget.grid
        ? (_geometry?.fixed == true
              ? _geometry!.rowHeight + BookCollectionLayout.gridGap
              : 300.0)
        : 102.0;
    _retention.focus = (scrollOffset / rowExtent).floor() * (_columns ?? 1);
  }

  Widget _buildRows(_TileAppearance? appearance) => _GeometrySliverLayoutBuilder(
    onScrollOffset: BookCollectionLayout.retainGridTiles.value
        ? _onRetainedScrollOffset
        : null,
    builder: (context, info) {
      final reflowActive = LibraryReflowScope.of(context)?.active == true;
      final textScaler = widget.grid ? MediaQuery.textScalerOf(context) : null;
      if (_rows != null &&
          _lastReflowActive == reflowActive &&
          _lastCrossAxis == info.crossAxisExtent &&
          (!widget.grid ||
              (_lastViewportMainAxis == info.viewportMainAxisExtent &&
                  _lastPrecedingExtent == info.precedingScrollExtent &&
                  _lastTextScaler == textScaler))) {
        return _rows!;
      }
      _lastReflowActive = reflowActive;
      _lastCrossAxis = info.crossAxisExtent;
      _lastViewportMainAxis = info.viewportMainAxisExtent;
      _lastPrecedingExtent = info.precedingScrollExtent;
      _lastTextScaler = textScaler;
      if (widget.grid) {
        final viewport = BookGridViewport(
          width: info.crossAxisExtent,
          height:
              (info.viewportMainAxisExtent -
                      info.precedingScrollExtent -
                      widget.gridBottomInset)
                  .clamp(0.0, double.infinity),
          textScaler: textScaler!,
        );
        _geometry = viewport.resolve(widget.gridDensity);
        if (_viewportKey != viewport.layoutKey) {
          _viewportKey = viewport.layoutKey;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onGridViewport?.call(viewport);
          });
        }
      } else {
        _geometry = null;
      }
      final columns = widget.grid
          ? _geometry?.columns ??
                BookCollectionLayout.gridColumnsFor(info.crossAxisExtent)
          : BookCollectionLayout.columnsFor(info.crossAxisExtent);
      final gap = widget.grid
          ? BookCollectionLayout.gridGap
          : BookCollectionLayout.gap;
      final BookGridAutoMetrics? autoMetrics;
      if (widget.grid && widget.gridDensity.automatic && _geometry != null) {
        final cellWidth =
            ((info.crossAxisExtent - (columns - 1) * gap) / columns).clamp(
              0.0,
              double.infinity,
            );
        final vp = _geometry!.viewport;
        autoMetrics = (
          cellWidth: cellWidth,
          rowHeight:
              vp.metadataHeight +
              cellWidth / BookCollectionLayout.gridCoverAspectRatio,
          titleHeight: vp.titleHeight,
          footerHeight: vp.footerHeight,
        );
      } else {
        autoMetrics = null;
      }
      final gridLayoutKey = (
        _geometry?.layoutKey,
        autoMetrics,
        reflowActive,
        appearance,
      );
      if (_rows != null &&
          _columns == columns &&
          _gridLayoutKey == gridLayoutKey) {
        return _rows!;
      }
      _columns = columns;
      _gridLayoutKey = gridLayoutKey;
      // LibraryReflowPart(relocate: false) bypasses its wrapper while idle, so
      // let the sliver own a single native RepaintBoundary per cell/row.
      final addRowBoundaries = true;
      final double? fixedRowExtent;
      if (widget.grid && widget.itemCount > 1) {
        if (_geometry?.fixed == true &&
            _geometry!.rowHeight.isFinite &&
            _geometry!.rowHeight > 0) {
          fixedRowExtent = _geometry!.rowHeight + BookCollectionLayout.gridGap;
        } else if (autoMetrics != null &&
            autoMetrics.rowHeight.isFinite &&
            autoMetrics.rowHeight > 0) {
          fixedRowExtent = autoMetrics.rowHeight + BookCollectionLayout.gap;
        } else {
          fixedRowExtent = null;
        }
      } else {
        fixedRowExtent = null;
      }
      final reportedRowExtent = fixedRowExtent ?? (widget.grid ? 260.0 : 124.0);
      final collectionMetrics = (
        precedingScrollExtent: info.precedingScrollExtent,
        columns: columns,
        rowExtent: reportedRowExtent,
      );
      if (widget.onCollectionMetrics != null &&
          _lastReportedMetrics != collectionMetrics) {
        _lastReportedMetrics = collectionMetrics;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onCollectionMetrics?.call(collectionMetrics);
        });
      }
      final Widget rows;
      if (widget.grid &&
          fixedRowExtent != null &&
          BookCollectionLayout.optimizedGrid.value) {
        // Individual cells avoid the Row/Expanded layout and lifecycle shared
        // by an entire row. Keep the old trailing space, including the last row.
        rows = SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: gap,
            mainAxisExtent: fixedRowExtent,
          ),
          delegate: SliverChildBuilderDelegate(
            _item,
            childCount: widget.itemCount,
            addRepaintBoundaries: true,
            addAutomaticKeepAlives: BookCollectionLayout.retainGridTiles.value,
          ),
        );
      } else if (columns == 1) {
        final keepAlive = BookCollectionLayout.retainGridTiles.value;
        rows = fixedRowExtent != null
            ? SliverFixedExtentList.builder(
                itemExtent: fixedRowExtent,
                addRepaintBoundaries: addRowBoundaries,
                addAutomaticKeepAlives: keepAlive,
                itemCount: widget.itemCount,
                itemBuilder: _item,
              )
            : SliverList.builder(
                addRepaintBoundaries: addRowBoundaries,
                addAutomaticKeepAlives: keepAlive,
                itemCount: widget.itemCount,
                itemBuilder: _item,
              );
      } else {
        final rowCount = (widget.itemCount / columns).ceil();
        Widget buildRow(BuildContext context, int row) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var column = 0; column < columns; column++) ...[
              if (column != 0) SizedBox(width: gap),
              Expanded(
                child: row * columns + column < widget.itemCount
                    ? _item(context, row * columns + column)
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        );
        // Both fixed and automatic grid densities have deterministic row heights
        // derived from cover aspect ratio and scaled text metrics; itemCount > 1
        // skips single-item empty-state placeholders whose height can differ.
        rows = fixedRowExtent != null
            ? SliverFixedExtentList.builder(
                itemExtent: fixedRowExtent,
                addRepaintBoundaries: addRowBoundaries,
                addAutomaticKeepAlives: false,
                itemCount: rowCount,
                itemBuilder: buildRow,
              )
            : SliverList.builder(
                addRepaintBoundaries: addRowBoundaries,
                addAutomaticKeepAlives: false,
                itemCount: rowCount,
                itemBuilder: buildRow,
              );
      }
      BookGridTileResolved? resolvedTile;
      if (widget.grid && appearance != null) {
        final footerStyle = TextStyle(
          fontSize: 11.5,
          height: 1.4,
          fontWeight: FontWeight.w400,
          color: appearance.mutedColor,
        );
        final needsTraditional =
            chineseLocale(appearance.locale).countryCode != 'CN';
        final localeTag = appearance.locale.toLanguageTag();
        final titleFontSize = textScaler!.scale(13.5);
        final footerFontSize = textScaler.scale(11.5);
        if (_geometry?.fixed == true) {
          resolvedTile = (
            width: _geometry!.coverWidth,
            coverHeight: _geometry!.coverHeight,
            rowHeight: _geometry!.rowHeight,
            titleHeight: _geometry!.viewport.titleHeight,
            footerHeight: _geometry!.viewport.footerHeight,
            dark: appearance.dark,
            surfaceColor: appearance.surfaceColor,
            textColor: appearance.textColor,
            mutedColor: appearance.mutedColor,
            fontFamily: appearance.fontFamily,
            titleFontSize: titleFontSize,
            footerFontSize: footerFontSize,
            footerStyle: footerStyle,
            locale: appearance.locale,
            localeTag: localeTag,
            needsTraditional: needsTraditional,
            disableAnimations: appearance.disableAnimations,
            devicePixelRatio: appearance.devicePixelRatio,
          );
        } else if (autoMetrics != null) {
          resolvedTile = (
            width: autoMetrics.cellWidth,
            coverHeight:
                autoMetrics.cellWidth / BookCollectionLayout.gridCoverAspectRatio,
            rowHeight: autoMetrics.rowHeight,
            titleHeight: autoMetrics.titleHeight,
            footerHeight: autoMetrics.footerHeight,
            dark: appearance.dark,
            surfaceColor: appearance.surfaceColor,
            textColor: appearance.textColor,
            mutedColor: appearance.mutedColor,
            fontFamily: appearance.fontFamily,
            titleFontSize: titleFontSize,
            footerFontSize: footerFontSize,
            footerStyle: footerStyle,
            locale: appearance.locale,
            localeTag: localeTag,
            needsTraditional: needsTraditional,
            disableAnimations: appearance.disableAnimations,
            devicePixelRatio: appearance.devicePixelRatio,
          );
        }
      }
      final Widget tileScopedRows = resolvedTile != null
          ? _BookGridTileScope(resolved: resolvedTile, child: rows)
          : rows;
      if (autoMetrics != null) {
        return _rows = _BookGridAutoMetricsScope(
          metrics: autoMetrics,
          child: tileScopedRows,
        );
      }
      if (widget.grid && !widget.gridDensity.automatic) {
        return _rows = BookGridScope(
          geometry: _geometry!,
          child: widget.gridDensity.size != null
              ? tileScopedRows
              : SliverMainAxisGroup(
                  slivers: [
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: _geometry!.viewport.statusHeight,
                        child: Text(
                          _geometry!.status,
                          key: const ValueKey('grid-density-status'),
                          maxLines: 2,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: appearance?.mutedColor ??
                                Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    tileScopedRows,
                  ],
                ),
        );
      }
      return _rows = tileScopedRows;
    },
  );
}

typedef _SliverGeometryLayoutInfo = ({
  double crossAxisExtent,
  double viewportMainAxisExtent,
  double precedingScrollExtent,
});

/// Like [SliverLayoutBuilder], but ignores scroll-offset-only constraint
/// changes so 120Hz flings never invoke [BuildOwner.buildScope] per frame.
class _GeometrySliverLayoutBuilder
    extends AbstractLayoutBuilder<_SliverGeometryLayoutInfo> {
  const _GeometrySliverLayoutBuilder({
    required this.builder,
    this.onScrollOffset,
  });

  @override
  final Widget Function(BuildContext context, _SliverGeometryLayoutInfo info)
  builder;
  final ValueChanged<double>? onScrollOffset;

  @override
  RenderAbstractLayoutBuilderMixin<_SliverGeometryLayoutInfo, RenderSliver>
  createRenderObject(BuildContext context) =>
      _RenderGeometrySliverLayoutBuilder(onScrollOffset: onScrollOffset);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderGeometrySliverLayoutBuilder renderObject,
  ) {
    renderObject.onScrollOffset = onScrollOffset;
  }
}

class _RenderGeometrySliverLayoutBuilder extends RenderSliver
    with
        RenderObjectWithChildMixin<RenderSliver>,
        RenderObjectWithLayoutCallbackMixin,
        RenderAbstractLayoutBuilderMixin<
          _SliverGeometryLayoutInfo,
          RenderSliver
        > {
  _RenderGeometrySliverLayoutBuilder({this.onScrollOffset});

  ValueChanged<double>? onScrollOffset;
  _SliverGeometryLayoutInfo? _lastLayoutInfo;
  bool _callbackScheduled = true;

  @override
  _SliverGeometryLayoutInfo get layoutInfo => (
    crossAxisExtent: constraints.crossAxisExtent,
    viewportMainAxisExtent: constraints.viewportMainAxisExtent,
    precedingScrollExtent: constraints.precedingScrollExtent,
  );

  @override
  void scheduleLayoutCallback() {
    _callbackScheduled = true;
    super.scheduleLayoutCallback();
  }

  @override
  double childMainAxisPosition(RenderObject child) {
    assert(child == this.child);
    return 0;
  }

  @override
  void performLayout() {
    onScrollOffset?.call(constraints.scrollOffset);
    final info = layoutInfo;
    if (child == null || _callbackScheduled || info != _lastLayoutInfo) {
      _callbackScheduled = false;
      _lastLayoutInfo = info;
      runLayoutCallback();
    }
    child?.layout(constraints, parentUsesSize: true);
    geometry = child?.geometry ?? SliverGeometry.zero;
  }

  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) {
    assert(child == this.child);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child?.geometry?.visible ?? false) {
      context.paintChild(child!, offset);
    }
  }

  @override
  bool hitTestChildren(
    SliverHitTestResult result, {
    required double mainAxisPosition,
    required double crossAxisPosition,
  }) {
    return child != null &&
        child!.geometry!.hitTestExtent > 0 &&
        child!.hitTest(
          result,
          mainAxisPosition: mainAxisPosition,
          crossAxisPosition: crossAxisPosition,
        );
  }
}

/// Full-width headings/featured books, followed by a lazy responsive collection.
class BookCollectionView extends StatelessWidget {
  const BookCollectionView.builder({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.leadingCount = 0,
    this.trailingCount = 0,
    this.padding = EdgeInsets.zero,
    this.physics,
    this.shareRowGlass = false,
    this.grid = false,
    this.gridDensity = const BookGridDensity.auto(),
    this.onGridViewport,
    this.onCollectionMetrics,
  }) : assert(itemCount >= leadingCount + trailingCount);
  final int itemCount, leadingCount, trailingCount;
  final IndexedWidgetBuilder itemBuilder;
  final EdgeInsets padding;
  final ScrollPhysics? physics;
  final bool grid;
  final BookGridDensity gridDensity;
  final ValueChanged<BookGridViewport>? onGridViewport;
  final ValueChanged<BookCollectionMetrics>? onCollectionMetrics;

  /// Share backdrop input only across the ordinary collection's row controls.
  final bool shareRowGlass;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => CustomScrollView(
      physics: physics,
      clipBehavior: LibraryReflowScope.clipOf(context),
      cacheExtent: BookCollectionLayout.cacheExtentFor(
        constraints.maxWidth - padding.horizontal,
        base: 250,
        grid: grid,
        density: gridDensity,
        textScaler: MediaQuery.textScalerOf(context),
      ),
      slivers: [
        SliverPadding(
          padding: padding,
          sliver: SliverMainAxisGroup(
            slivers: [
              if (leadingCount > 0)
                SliverList.builder(
                  itemCount: leadingCount,
                  itemBuilder: itemBuilder,
                ),
              BookCollectionSliver(
                shareRowGlass: shareRowGlass,
                grid: grid,
                gridDensity: gridDensity,
                gridBottomInset: padding.bottom,
                onGridViewport: onGridViewport,
                onCollectionMetrics: onCollectionMetrics,
                itemCount: itemCount - leadingCount - trailingCount,
                itemBuilder: (context, index) =>
                    itemBuilder(context, index + leadingCount),
              ),
              if (trailingCount > 0)
                SliverList.builder(
                  itemCount: trailingCount,
                  itemBuilder: (context, index) =>
                      itemBuilder(context, itemCount - trailingCount + index),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}
