import 'package:flutter/material.dart';
import 'library_reflow.dart';
import 'grid_tile_retention.dart';
import 'native_effects.dart';
import 'book_grid_density.dart';

/// Keep a book's cover, metadata and actions together. Wider panes add columns,
/// not wider covers or fixed-height tiles that clip larger text.
abstract final class BookCollectionLayout {
  // Profile builds can compare the old row layout with identical data.
  static final optimizedGrid = ValueNotifier<bool>(true);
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
  // Preserve visible books and prefetch roughly one row ahead/behind on dense
  // phone grids without multiplying speculative work on wide multi-column panes.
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
      return (geometry.rowHeight + gridGap).clamp(220.0, 800.0);
    }
    final effectiveBase = grid && base < 480 ? 480.0 : base;
    return (effectiveBase / (grid ? gridColumnsFor(width) : columnsFor(width)))
        .clamp(grid ? 220.0 : 180.0, effectiveBase);
  }

  static BookGridAutoMetrics? autoMetricsOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_BookGridAutoMetricsScope>()
      ?.metrics;
}

typedef BookGridAutoMetrics = ({
  double cellWidth,
  double rowHeight,
  double titleHeight,
  double footerHeight,
});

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
  });
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final bool grid;
  final BookGridDensity gridDensity;
  final double gridBottomInset;
  final ValueChanged<BookGridViewport>? onGridViewport;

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
  double? _lastCrossAxis, _lastViewportMainAxis, _lastPrecedingExtent;
  TextScaler? _lastTextScaler;
  bool? _lastHasReflow;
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
    _rows = null;
    _lastCrossAxis = null;
  }

  Widget _item(BuildContext context, int index) {
    final item = widget.itemBuilder(context, index);
    final part = LibraryReflowPart(relocate: false, order: index, child: item);
    return widget.grid
        ? Padding(
            padding: EdgeInsets.only(
              bottom: _geometry?.fixed == true
                  ? BookCollectionLayout.gridGap
                  : BookCollectionLayout.gap,
            ),
            child: BookCollectionLayout.retainGridTiles.value
                ? RetainedGridTile(pool: _retention, index: index, child: part)
                : part,
          )
        : part;
  }

  @override
  Widget build(BuildContext context) {
    final rows = _buildRows();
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

  Widget _buildRows() => SliverLayoutBuilder(
    builder: (context, constraints) {
      final hasReflow = LibraryReflowScope.of(context) != null;
      final rowExtent = _geometry?.fixed == true
          ? _geometry!.rowHeight + BookCollectionLayout.gridGap
          : 300.0;
      _retention.focus =
          (constraints.scrollOffset / rowExtent).floor() * (_columns ?? 2);
      final textScaler = widget.grid ? MediaQuery.textScalerOf(context) : null;
      // Fast-path every fling frame where only scrollOffset changed, avoiding
      // repeated BookGridViewport/BookGridGeometry allocations.
      if (_rows != null &&
          _lastHasReflow == hasReflow &&
          _lastCrossAxis == constraints.crossAxisExtent &&
          (!widget.grid ||
              (_lastViewportMainAxis == constraints.viewportMainAxisExtent &&
                  _lastPrecedingExtent == constraints.precedingScrollExtent &&
                  _lastTextScaler == textScaler))) {
        return _rows!;
      }
      _lastHasReflow = hasReflow;
      _lastCrossAxis = constraints.crossAxisExtent;
      _lastViewportMainAxis = constraints.viewportMainAxisExtent;
      _lastPrecedingExtent = constraints.precedingScrollExtent;
      _lastTextScaler = textScaler;
      if (widget.grid) {
        final viewport = BookGridViewport(
          width: constraints.crossAxisExtent,
          height:
              (constraints.viewportMainAxisExtent -
                      constraints.precedingScrollExtent -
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
                BookCollectionLayout.gridColumnsFor(constraints.crossAxisExtent)
          : BookCollectionLayout.columnsFor(constraints.crossAxisExtent);
      final gap = widget.grid
          ? BookCollectionLayout.gridGap
          : BookCollectionLayout.gap;
      // SliverConstraints include scrollOffset, so this builder is called on
      // every fling frame. Replacing the delegate here rebuilds all mounted
      // book rows, including covers and glass. Only a new data builder or a
      // column-count or density-geometry change needs a new delegate.
      final BookGridAutoMetrics? autoMetrics;
      if (widget.grid && widget.gridDensity.automatic && _geometry != null) {
        final cellWidth =
            ((constraints.crossAxisExtent - (columns - 1) * gap) / columns)
                .clamp(0.0, double.infinity);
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
      final gridLayoutKey = (_geometry?.layoutKey, autoMetrics, hasReflow);
      if (_rows != null &&
          _columns == columns &&
          _gridLayoutKey == gridLayoutKey) {
        return _rows!;
      }
      _columns = columns;
      _gridLayoutKey = gridLayoutKey;
      // LibraryReflowPart already isolates each individual tile inside a
      // RepaintBoundary when reflow scope is present; avoid double-nesting
      // another OffsetLayer around every row.
      final addRowBoundaries = !hasReflow;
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
            addRepaintBoundaries: addRowBoundaries,
          ),
        );
      } else if (columns == 1) {
        rows = fixedRowExtent != null
            ? SliverFixedExtentList.builder(
                itemExtent: fixedRowExtent,
                addRepaintBoundaries: addRowBoundaries,
                itemCount: widget.itemCount,
                itemBuilder: _item,
              )
            : SliverList.builder(
                addRepaintBoundaries: addRowBoundaries,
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
                itemCount: rowCount,
                itemBuilder: buildRow,
              )
            : SliverList.builder(
                addRepaintBoundaries: addRowBoundaries,
                itemCount: rowCount,
                itemBuilder: buildRow,
              );
      }
      if (autoMetrics != null) {
        return _rows = _BookGridAutoMetricsScope(
          metrics: autoMetrics,
          child: rows,
        );
      }
      if (widget.grid && !widget.gridDensity.automatic) {
        return _rows = BookGridScope(
          geometry: _geometry!,
          child: widget.gridDensity.size != null
              ? rows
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
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    rows,
                  ],
                ),
        );
      }
      return _rows = rows;
    },
  );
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
  }) : assert(itemCount >= leadingCount + trailingCount);
  final int itemCount, leadingCount, trailingCount;
  final IndexedWidgetBuilder itemBuilder;
  final EdgeInsets padding;
  final ScrollPhysics? physics;
  final bool grid;
  final BookGridDensity gridDensity;
  final ValueChanged<BookGridViewport>? onGridViewport;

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
