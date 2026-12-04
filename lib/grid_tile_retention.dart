import 'package:flutter/widgets.dart';

/// Bound retained card subtrees independently of the decoded image cache.
/// Recently traversed cards keep their image stream, text layout and layers.
class GridTileRetentionPool {
  GridTileRetentionPool({this.capacity = 48});
  final int capacity;
  final _entries = <_RetainedGridTileState, int>{};
  int focus = 0;

  void _register(_RetainedGridTileState state, int index) {
    _entries[state] = index;
    while (_entries.length > capacity) {
      final farthest = _entries.keys.reduce(
        (a, b) => (_entries[a]! - focus).abs() >= (_entries[b]! - focus).abs()
            ? a
            : b,
      );
      _entries.remove(farthest);
      farthest.release();
    }
  }

  void clear() {
    final states = _entries.keys.toList();
    _entries.clear();
    for (final state in states) {
      state.release();
    }
  }

  void _unregister(_RetainedGridTileState state) => _entries.remove(state);
}

class RetainedGridTile extends StatefulWidget {
  const RetainedGridTile({
    super.key,
    required this.pool,
    required this.index,
    required this.child,
  });
  final GridTileRetentionPool pool;
  final int index;
  final Widget child;
  @override
  State<RetainedGridTile> createState() => _RetainedGridTileState();
}

class _RetainedGridTileState extends State<RetainedGridTile>
    with AutomaticKeepAliveClientMixin {
  bool _retained = true;
  @override
  bool get wantKeepAlive => _retained;
  @override
  void initState() {
    super.initState();
    widget.pool._register(this, widget.index);
  }

  @override
  void didUpdateWidget(RetainedGridTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pool != widget.pool || oldWidget.index != widget.index) {
      oldWidget.pool._unregister(this);
      _retained = true;
      widget.pool._register(this, widget.index);
      updateKeepAlive();
    }
  }

  void release() {
    _retained = false;
    // Registration occurs inside sliver layout. Release old offscreen slots
    // after that frame so no previously built ancestor is dirtied mid-build.
    WidgetsBinding.instance.ensureVisualUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) updateKeepAlive();
    });
  }

  @override
  void dispose() {
    widget.pool._unregister(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
