import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'app_language.dart' show chineseLocale;
import 'book_scroll_anchor.dart';
import 'cover_thumbnail_cache.dart';
import 'library_reflow.dart';
import 'grid_tile_retention.dart';
import 'native_effects.dart';
import 'book_grid_density.dart';

/// Keep a book's cover, metadata and actions together. Wider panes add columns,
/// not wider covers or fixed-height tiles that clip larger text.
abstract final class BookCollectionLayout {
  // Profile builds can compare the old row layout with identical data.
  static final optimizedGrid = ValueNotifier<bool>(true);
  static final retainGridTiles = ValueNotifier<bool>(false);
  static const gap = 24.0;
  static const gridGap = 16.0;
  static const gridRowGap = 18.0;
  static const twoColumnGridRowGap = 22.0;
  static const twoColumnAutoRowGap = 24.0;
  static const mediumTwoColumnRowGap = 28.0;
  static const mediumMultiColumnRowGap = 24.0;
  static const gridCoverAspectRatio = defaultCoverAspectRatio;

  static double gridGapForColumns(int columns) =>
      BookGridViewport.gapForColumns(columns);

  static double gridRowGapForColumns(
    int columns, {
    required bool fixed,
    BookGridSize? size,
  }) {
    if (size == BookGridSize.medium && columns >= 2) {
      return columns == 2 ? mediumTwoColumnRowGap : mediumMultiColumnRowGap;
    }
    return columns == 2
        ? (fixed ? twoColumnGridRowGap : twoColumnAutoRowGap)
        : (fixed ? gridGap : gridRowGap);
  }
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
      final rowGap = gridRowGapForColumns(
        geometry.columns!,
        fixed: true,
        size: density.size,
      );
      return ((geometry.rowHeight + rowGap) * 2.4).clamp(540.0, 960.0);
    }
    if (grid) {
      final columns = gridColumnsFor(width);
      final columnGap = gridGapForColumns(columns);
      final rowGap = gridRowGapForColumns(columns, fixed: false);
      final cellWidth = ((width - (columns - 1) * columnGap) / columns)
          .clamp(0.0, double.infinity);
      final estimatedRow = (cellWidth / gridCoverAspectRatio) + 74.0 + rowGap;
      return (estimatedRow * 2.4).clamp(540.0, 960.0);
    }
    return (base / columnsFor(width)).clamp(180.0, base);
  }

  static BookGridAutoMetrics? autoMetricsOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_BookGridAutoMetricsScope>()
      ?.metrics;

  static BookGridTileResolved? resolvedTileOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_BookGridTileScope>()
      ?.resolved;

  static double? rowCoverHeightOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_BookGridRowScope>()
      ?.rowCoverHeight;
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
  Color mutedColor,
  TextStyle footerStyle,
  Locale locale,
  bool needsTraditional,
  bool disableAnimations,
  double devicePixelRatio,
});

typedef _TileAppearance = ({
  bool dark,
  Color surfaceColor,
  Color mutedColor,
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

class _BookGridRowScope extends InheritedWidget {
  const _BookGridRowScope({
    required this.rowCoverHeight,
    required super.child,
  });
  final double rowCoverHeight;

  @override
  bool updateShouldNotify(_BookGridRowScope oldWidget) =>
      oldWidget.rowCoverHeight != rowCoverHeight;
}

class BookCollectionSliver extends StatefulWidget {
  const BookCollectionSliver({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.itemAspectRatio,
    this.shareRowGlass = false,
    this.grid = false,
    this.gridDensity = const BookGridDensity.auto(),
    this.gridBottomInset = 0,
    this.onGridViewport,
    this.onCollectionMetrics,
  });
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double Function(int index)? itemAspectRatio;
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
  Float64List? _lastRowCoverHeights;
  Float64List? _lastItemCoverHeights;
  double? _lastProportionalCoverWidth;
  final Map<int, Set<VoidCallback>> _itemListeners = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    BookCollectionLayout.optimizedGrid.addListener(_invalidateGrid);
    BookCollectionLayout.retainGridTiles.addListener(_invalidateGrid);
    CoverThumbnailCache.aspectRatioChanges.addListener(_onAspectRatiosChanged);
  }

  void _onAspectRatiosChanged() {
    if (!widget.grid || widget.itemAspectRatio == null || !mounted) return;
    final previousRows = _lastRowCoverHeights;
    final previousItems = _lastItemCoverHeights;
    final columns = _columns;
    final coverWidth = _lastProportionalCoverWidth;
    if (previousRows != null &&
        previousItems != null &&
        columns != null &&
        coverWidth != null &&
        previousItems.length == widget.itemCount) {
      final rowCount = (widget.itemCount / columns).ceil();
      if (previousRows.length == rowCount) {
        final aspectRatioOf = widget.itemAspectRatio!;
        var rowHeightChanged = false;
        List<int>? changedItems;
        for (var row = 0; row < rowCount; row++) {
          final start = row * columns;
          final end = math.min(widget.itemCount, start + columns);
          var maxH = 0.0;
          for (var i = start; i < end; i++) {
            final h = coverHeightFor(coverWidth, aspectRatioOf(i));
            if (h > maxH) maxH = h;
            if ((h - previousItems[i]).abs() >= 0.5) {
              (changedItems ??= <int>[]).add(i);
            }
          }
          if (maxH <= 0) {
            maxH = coverHeightFor(coverWidth, defaultCoverAspectRatio);
          }
          if ((maxH - previousRows[row]).abs() >= 0.5) {
            rowHeightChanged = true;
            break;
          }
        }
        if (!rowHeightChanged) {
          if (changedItems == null) return;
          for (final i in changedItems) {
            previousItems[i] = coverHeightFor(coverWidth, aspectRatioOf(i));
            final listeners = _itemListeners[i];
            if (listeners != null && listeners.isNotEmpty) {
              for (final cb in List<VoidCallback>.of(listeners)) {
                cb();
              }
            }
          }
          return;
        }
      }
    }
    _invalidateGrid();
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
    CoverThumbnailCache.aspectRatioChanges.removeListener(
      _onAspectRatiosChanged,
    );
    BookCollectionLayout.optimizedGrid.removeListener(_invalidateGrid);
    BookCollectionLayout.retainGridTiles.removeListener(_invalidateGrid);
    WidgetsBinding.instance.removeObserver(this);
    _itemListeners.clear();
    super.dispose();
  }

  @override
  void didUpdateWidget(BookCollectionSliver oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemCount != widget.itemCount ||
        oldWidget.itemBuilder != widget.itemBuilder ||
        (oldWidget.itemAspectRatio == null) !=
            (widget.itemAspectRatio == null) ||
        oldWidget.grid != widget.grid ||
        oldWidget.gridDensity != widget.gridDensity ||
        oldWidget.gridBottomInset != widget.gridBottomInset ||
        oldWidget.shareRowGlass != widget.shareRowGlass) {
      _rows = null;
      _lastCrossAxis = null;
    }
  }

  Widget _gridRowItem(BuildContext context, int index) {
    final item = widget.itemBuilder(context, index);
    final part = _lastReflowActive == true
        ? LibraryReflowPart(relocate: false, order: index, child: item)
        : item;
    return BookCollectionLayout.retainGridTiles.value
        ? RetainedGridTile(pool: _retention, index: index, child: part)
        : part;
  }

  Widget _item(BuildContext context, int index) {
    final item = widget.itemBuilder(context, index);
    final part = _lastReflowActive == true
        ? LibraryReflowPart(relocate: false, order: index, child: item)
        : item;
    return widget.grid
        ? Padding(
            padding: EdgeInsets.only(
              bottom: BookCollectionLayout.gridRowGapForColumns(
                _columns ?? 3,
                fixed: _geometry?.fixed == true,
                size: widget.gridDensity.size,
              ),
            ),
            child: BookCollectionLayout.retainGridTiles.value
                ? RetainedGridTile(pool: _retention, index: index, child: part)
                : part,
          )
        : part;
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
        mutedColor: colors.onSurfaceVariant,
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
    final rowExtent = _geometry?.fixed == true
        ? _geometry!.rowHeight +
              BookCollectionLayout.gridRowGapForColumns(
                _columns ?? _geometry!.columns ?? 3,
                fixed: true,
                size: widget.gridDensity.size,
              )
        : 300.0;
    _retention.focus = (scrollOffset / rowExtent).floor() * (_columns ?? 2);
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
          ? (_geometry?.fixed == true
                ? _geometry!.columnGap
                : BookCollectionLayout.gridGapForColumns(columns))
          : BookCollectionLayout.gap;
      final horizontalInset = widget.grid && _geometry?.fixed == true
          ? _geometry!.horizontalInset
          : 0.0;
      final rowGap = BookCollectionLayout.gridRowGapForColumns(
        columns,
        fixed: _geometry?.fixed == true,
        size: widget.gridDensity.size,
      );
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
          fixedRowExtent = _geometry!.rowHeight + rowGap;
        } else if (autoMetrics != null &&
            autoMetrics.rowHeight.isFinite &&
            autoMetrics.rowHeight > 0) {
          fixedRowExtent = autoMetrics.rowHeight + rowGap;
        } else {
          fixedRowExtent = null;
        }
      } else {
        fixedRowExtent = null;
      }
      final aspectRatioOf = widget.itemAspectRatio;
      final useProportionalGrid =
          widget.grid &&
          aspectRatioOf != null &&
          widget.itemCount > 0 &&
          (_geometry?.fixed == true || autoMetrics != null);
      final reportedRowExtent = fixedRowExtent ?? (widget.grid ? 240.0 : 124.0);
      Float64List? prefixOffsets;
      final Widget rows;
      if (useProportionalGrid) {
        final coverWidth = _geometry?.fixed == true
            ? _geometry!.coverWidth
            : autoMetrics!.cellWidth;
        final metadataHeight = _geometry!.viewport.metadataHeight;
        final rowCount = (widget.itemCount / columns).ceil();
        final defaultCoverH = coverHeightFor(
          coverWidth,
          defaultCoverAspectRatio,
        );
        final rowCoverHeights = Float64List(rowCount);
        final rowExtents = Float64List(rowCount);
        final itemCoverHeights = Float64List(widget.itemCount);
        final offsets = Float64List(rowCount + 1);
        var cumulative = 0.0;
        for (var row = 0; row < rowCount; row++) {
          final start = row * columns;
          final end = math.min(widget.itemCount, start + columns);
          var maxH = 0.0;
          for (var i = start; i < end; i++) {
            final h = coverHeightFor(coverWidth, aspectRatioOf(i));
            itemCoverHeights[i] = h;
            if (h > maxH) maxH = h;
          }
          final coverH = maxH > 0 ? maxH : defaultCoverH;
          final extent = coverH + metadataHeight + rowGap;
          rowCoverHeights[row] = coverH;
          rowExtents[row] = extent;
          cumulative += extent;
          offsets[row + 1] = cumulative;
        }
        prefixOffsets = offsets;
        _lastRowCoverHeights = rowCoverHeights;
        _lastItemCoverHeights = itemCoverHeights;
        _lastProportionalCoverWidth = coverWidth;

        rows = _SliverPrefixExtentList(
          rowExtents: rowExtents,
          prefixOffsets: offsets,
          structureKey: (widget.itemCount, columns),
          delegate: SliverChildBuilderDelegate(
            (context, row) {
              final rowCoverH = rowCoverHeights[row];
              final start = row * columns;
              return Padding(
                key: ValueKey<int>(row),
                padding: EdgeInsets.only(bottom: rowGap),
                child: _BookGridRowScope(
                  rowCoverHeight: rowCoverH,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var col = 0; col < columns; col++) ...[
                        if (col != 0) SizedBox(width: gap),
                        Expanded(
                          child: start + col < widget.itemCount
                              ? RepaintBoundary(
                                  child: _ProportionalTileHost(
                                    index: start + col,
                                    listeners: _itemListeners,
                                    builder: (context) =>
                                        _gridRowItem(context, start + col),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
            childCount: rowCount,
            // Keep RepaintBoundary per individual book tile instead of per row so
            // one cover arriving/decoding never forces its two row siblings to
            // re-rasterize during fast 120Hz scrolling.
            addRepaintBoundaries: false,
            addAutomaticKeepAlives: BookCollectionLayout.retainGridTiles.value,
          ),
        );
      } else if (widget.grid &&
          fixedRowExtent != null &&
          BookCollectionLayout.optimizedGrid.value) {
        _lastRowCoverHeights = null;
        _lastItemCoverHeights = null;
        _lastProportionalCoverWidth = null;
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
        _lastRowCoverHeights = null;
        _lastItemCoverHeights = null;
        _lastProportionalCoverWidth = null;
        rows = fixedRowExtent != null
            ? SliverFixedExtentList.builder(
                itemExtent: fixedRowExtent,
                addRepaintBoundaries: addRowBoundaries,
                addAutomaticKeepAlives: false,
                itemCount: widget.itemCount,
                itemBuilder: _item,
              )
            : SliverList.builder(
                addRepaintBoundaries: addRowBoundaries,
                addAutomaticKeepAlives: false,
                itemCount: widget.itemCount,
                itemBuilder: _item,
              );
      } else {
        _lastRowCoverHeights = null;
        _lastItemCoverHeights = null;
        _lastProportionalCoverWidth = null;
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
      final collectionMetrics = (
        precedingScrollExtent: info.precedingScrollExtent,
        columns: columns,
        rowExtent: reportedRowExtent,
        rowOffsets: prefixOffsets,
      );
      if (widget.onCollectionMetrics != null &&
          !_sameReportedMetrics(_lastReportedMetrics, collectionMetrics)) {
        _lastReportedMetrics = collectionMetrics;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onCollectionMetrics?.call(collectionMetrics);
        });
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
        if (_geometry?.fixed == true) {
          resolvedTile = (
            width: _geometry!.coverWidth,
            coverHeight: _geometry!.coverHeight,
            rowHeight: _geometry!.rowHeight,
            titleHeight: _geometry!.viewport.titleHeight,
            footerHeight: _geometry!.viewport.footerHeight,
            dark: appearance.dark,
            surfaceColor: appearance.surfaceColor,
            mutedColor: appearance.mutedColor,
            footerStyle: footerStyle,
            locale: appearance.locale,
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
            mutedColor: appearance.mutedColor,
            footerStyle: footerStyle,
            locale: appearance.locale,
            needsTraditional: needsTraditional,
            disableAnimations: appearance.disableAnimations,
            devicePixelRatio: appearance.devicePixelRatio,
          );
        }
      }
      final Widget insetRows = horizontalInset > 0
          ? SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: horizontalInset),
              sliver: rows,
            )
          : rows;
      final Widget tileScopedRows = resolvedTile != null
          ? _BookGridTileScope(resolved: resolvedTile, child: insetRows)
          : insetRows;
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

  static bool _sameReportedMetrics(
    BookCollectionMetrics? a,
    BookCollectionMetrics b,
  ) {
    if (a == null) return false;
    if ((a.precedingScrollExtent - b.precedingScrollExtent).abs() >= 0.5 ||
        a.columns != b.columns ||
        (a.rowExtent - b.rowExtent).abs() >= 0.5) {
      return false;
    }
    final oa = a.rowOffsets;
    final ob = b.rowOffsets;
    if (identical(oa, ob)) return true;
    if (oa == null || ob == null || oa.length != ob.length) return false;
    for (var i = 0; i < oa.length; i++) {
      if ((oa[i] - ob[i]).abs() >= 0.5) return false;
    }
    return true;
  }
}

/// Rebuilds only a single grid tile when its cover aspect ratio updates without
/// changing the parent row's maximum height.
class _ProportionalTileHost extends StatefulWidget {
  const _ProportionalTileHost({
    required this.index,
    required this.listeners,
    required this.builder,
  });
  final int index;
  final Map<int, Set<VoidCallback>> listeners;
  final WidgetBuilder builder;

  @override
  State<_ProportionalTileHost> createState() => _ProportionalTileHostState();
}

class _ProportionalTileHostState extends State<_ProportionalTileHost> {
  void _refresh() {
    if (mounted) setState(() {});
  }

  void _attach(Map<int, Set<VoidCallback>> map, int index) {
    (map[index] ??= <VoidCallback>{}).add(_refresh);
  }

  void _detach(Map<int, Set<VoidCallback>> map, int index) {
    final set = map[index];
    if (set == null) return;
    set.remove(_refresh);
    if (set.isEmpty) map.remove(index);
  }

  @override
  void initState() {
    super.initState();
    _attach(widget.listeners, widget.index);
  }

  @override
  void didUpdateWidget(_ProportionalTileHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index ||
        !identical(oldWidget.listeners, widget.listeners)) {
      _detach(oldWidget.listeners, oldWidget.index);
      _attach(widget.listeners, widget.index);
    }
  }

  @override
  void dispose() {
    _detach(widget.listeners, widget.index);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// Variable-extent sliver backed by a prefix-sum array:
/// O(1) index-to-offset and max-scroll-extent, O(log n) offset-to-index,
/// with same-frame scrollOffsetCorrection when in-place row heights change.
class _SliverPrefixExtentList extends SliverMultiBoxAdaptorWidget {
  const _SliverPrefixExtentList({
    required super.delegate,
    required this.rowExtents,
    required this.prefixOffsets,
    required this.structureKey,
  });

  final Float64List rowExtents;
  final Float64List prefixOffsets;
  final (int, int) structureKey;

  @override
  _RenderSliverPrefixExtentList createRenderObject(BuildContext context) {
    final element = context as SliverMultiBoxAdaptorElement;
    return _RenderSliverPrefixExtentList(
      childManager: element,
      rowExtents: rowExtents,
      prefixOffsets: prefixOffsets,
      structureKey: structureKey,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSliverPrefixExtentList renderObject,
  ) {
    renderObject.updateExtents(
      rowExtents,
      prefixOffsets,
      structureKey: structureKey,
    );
  }
}

class _RenderSliverPrefixExtentList extends RenderSliverFixedExtentBoxAdaptor {
  _RenderSliverPrefixExtentList({
    required super.childManager,
    required Float64List rowExtents,
    required Float64List prefixOffsets,
    required (int, int) structureKey,
  }) : _rowExtents = rowExtents,
       _prefixOffsets = prefixOffsets,
       _structureKey = structureKey;

  Float64List _rowExtents;
  Float64List _prefixOffsets;
  (int, int) _structureKey;
  Float64List? _pendingPrevOffsets;

  late final ItemExtentBuilder _extentBuilder = _extentForRow;

  double? _extentForRow(int index, SliverLayoutDimensions _) =>
      index >= 0 && index < _rowExtents.length ? _rowExtents[index] : null;

  void updateExtents(
    Float64List rowExtents,
    Float64List prefixOffsets, {
    required (int, int) structureKey,
  }) {
    final sameStructure = _structureKey == structureKey;
    if (sameStructure &&
        identical(_rowExtents, rowExtents) &&
        identical(_prefixOffsets, prefixOffsets)) {
      return;
    }
    var changed = !sameStructure || _rowExtents.length != rowExtents.length;
    if (!changed) {
      for (var i = 0; i < rowExtents.length; i++) {
        if ((_rowExtents[i] - rowExtents[i]).abs() >= 0.01) {
          changed = true;
          break;
        }
      }
    }
    if (changed) {
      if (sameStructure && _prefixOffsets.length == prefixOffsets.length) {
        _pendingPrevOffsets ??= _prefixOffsets;
      } else {
        _pendingPrevOffsets = null;
      }
    }
    _structureKey = structureKey;
    _rowExtents = rowExtents;
    _prefixOffsets = prefixOffsets;
    if (changed) {
      markNeedsLayout();
    }
  }

  @override
  void performLayout() {
    final prevOffsets = _pendingPrevOffsets;
    if (prevOffsets != null) {
      _pendingPrevOffsets = null;
      final scrollOffset = constraints.scrollOffset;
      if (scrollOffset > 0.5 &&
          prevOffsets.length == _prefixOffsets.length &&
          prevOffsets.length >= 2) {
        final count = prevOffsets.length - 1;
        final double newScrollOffset;
        if (scrollOffset >= prevOffsets[count]) {
          newScrollOffset =
              scrollOffset + (_prefixOffsets[count] - prevOffsets[count]);
        } else {
          final row = _binarySearchRowStart(prevOffsets, scrollOffset);
          final sub = scrollOffset - prevOffsets[row];
          final newRowExtent = (_prefixOffsets[row + 1] - _prefixOffsets[row])
              .clamp(1.0, double.infinity);
          newScrollOffset =
              _prefixOffsets[row] + sub.clamp(0.0, newRowExtent * 0.99);
        }
        final clampedNew = newScrollOffset < 0.0 ? 0.0 : newScrollOffset;
        final correction = clampedNew - scrollOffset;
        if (correction.isFinite && correction.abs() >= 0.5) {
          geometry = SliverGeometry(scrollOffsetCorrection: correction);
          return;
        }
      }
    }
    super.performLayout();
  }

  static int _binarySearchRowStart(Float64List offsets, double scrollOffset) {
    final count = offsets.length - 1;
    var lo = 1;
    var hi = count;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (offsets[mid] <= scrollOffset) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo - 1;
  }

  @override
  double? get itemExtent => null;

  @override
  ItemExtentBuilder get itemExtentBuilder => _extentBuilder;

  @override
  double indexToLayoutOffset(double itemExtent, int index) {
    final count = _rowExtents.length;
    if (count == 0 || index <= 0) return 0.0;
    if (index >= count) return _prefixOffsets[count];
    return _prefixOffsets[index];
  }

  int _binarySearchIndex(double scrollOffset) {
    final count = _rowExtents.length;
    if (count == 0 || scrollOffset <= 0.0) return 0;
    if (scrollOffset >= _prefixOffsets[count]) return count - 1;
    var lo = 1;
    var hi = count;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_prefixOffsets[mid] < scrollOffset) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo - 1;
  }

  @override
  int getMinChildIndexForScrollOffset(double scrollOffset, double itemExtent) =>
      _binarySearchIndex(scrollOffset);

  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset, double itemExtent) =>
      _binarySearchIndex(scrollOffset);

  @override
  double computeMaxScrollOffset(
    SliverConstraints constraints,
    double itemExtent,
  ) => _prefixOffsets.isEmpty ? 0.0 : _prefixOffsets.last;

  @override
  double estimateMaxScrollOffset(
    SliverConstraints constraints, {
    int? firstIndex,
    int? lastIndex,
    double? leadingScrollOffset,
    double? trailingScrollOffset,
  }) => _prefixOffsets.isEmpty ? 0.0 : _prefixOffsets.last;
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
    this.itemAspectRatio,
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
  final double Function(int index)? itemAspectRatio;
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
                itemAspectRatio: itemAspectRatio,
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
