import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

typedef BookCollectionMetrics = ({
  double precedingScrollExtent,
  int columns,
  double rowExtent,
  Float64List? rowOffsets,
});

/// Preserves the top-visible book in memory across multitasking resumes, window
/// inset changes, dynamic proportional cover-height updates, and background
/// list updates within the active app session.
/// Does not persist or restore scroll positions across app restarts.
class BookScrollAnchor {
  BookCollectionMetrics? _metrics;
  List<int> _bookIds = const [];
  Object? _scopeKey;
  int? _anchorBookId;
  double _subRowOffset = 0;
  double _rawPixels = 0;
  bool _userScrolling = false;
  bool _restoreScheduled = false;
  bool _disposed = false;
  Timer? _resumeRecheckTimer;
  ScrollController? _controller;

  double get currentPixels {
    final pos = _position();
    return pos?.pixels ?? _rawPixels;
  }

  ScrollPosition? _position([ScrollController? controller]) {
    final c = controller ?? _controller;
    if (c == null || !c.hasClients) return null;
    return c.positions.last;
  }

  void attachController(ScrollController? controller) {
    if (controller != null) _controller = controller;
  }

  void updateList(
    List<int> bookIds, {
    required Object scopeKey,
    ScrollController? controller,
  }) {
    attachController(controller);
    if (_scopeKey != null && _scopeKey != scopeKey) {
      // User explicitly changed filter/category/sort/query; clear old anchor.
      _scopeKey = scopeKey;
      _bookIds = bookIds;
      _anchorBookId = null;
      _subRowOffset = 0;
      _rawPixels = 0;
      return;
    }
    _scopeKey = scopeKey;
    final changed = !_sameIds(_bookIds, bookIds);
    _bookIds = bookIds;
    if (!changed) return;
    if (!_userScrolling && _anchorBookId != null && _metrics != null) {
      _scheduleRestore();
    }
  }

  void updateMetrics(
    BookCollectionMetrics metrics, {
    ScrollController? controller,
  }) {
    attachController(controller);
    final prev = _metrics;
    if (prev != null && _sameMetrics(prev, metrics)) {
      return;
    }
    _metrics = metrics;
    if (prev != null && !_userScrolling && _anchorBookId != null) {
      final phase = SchedulerBinding.instance.schedulerPhase;
      if (phase == SchedulerPhase.postFrameCallbacks ||
          phase == SchedulerPhase.idle) {
        _restoreNow();
      } else {
        _scheduleRestore();
      }
    }
  }

  void handleScrollNotification(
    ScrollNotification notification, {
    ScrollController? controller,
  }) {
    if (notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical) {
      return;
    }
    attachController(controller);
    if (notification is ScrollStartNotification) {
      _userScrolling = true;
      _resumeRecheckTimer?.cancel();
    } else if (notification is ScrollEndNotification) {
      _userScrolling = false;
      _captureFromPixels(notification.metrics.pixels);
    }
  }

  void onLifecycleState(
    AppLifecycleState state, {
    ScrollController? controller,
  }) {
    attachController(controller);
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _resumeRecheckTimer?.cancel();
      final pos = _position();
      if (pos != null) _captureFromPixels(pos.pixels);
    } else if (state == AppLifecycleState.resumed) {
      if (!_userScrolling && (_anchorBookId != null || _rawPixels > 4.0)) {
        _scheduleRestore();
        // Android window insets can settle 1-2 frames after returning from
        // multitasking; verify once more shortly after resume.
        _resumeRecheckTimer?.cancel();
        _resumeRecheckTimer = Timer(const Duration(milliseconds: 140), () {
          if (!_disposed && !_userScrolling) {
            _restoreNow();
          }
        });
      }
    }
  }

  void _captureFromPixels(double pixels) {
    final safePixels = pixels.isFinite ? pixels.clamp(0.0, double.infinity) : 0.0;
    _rawPixels = safePixels;
    final m = _metrics;
    if (m == null ||
        m.rowExtent <= 0 ||
        m.columns <= 0 ||
        _bookIds.isEmpty ||
        safePixels <= m.precedingScrollExtent + 1.0) {
      _anchorBookId = null;
      _subRowOffset = 0;
      return;
    }
    final relY = safePixels - m.precedingScrollExtent;
    final maxRow = (_bookIds.length - 1) ~/ m.columns;
    final topRow = _rowForRelY(m, relY, maxRow);
    final idx = (topRow * m.columns).clamp(0, _bookIds.length - 1);
    final rowTop = _offsetForRow(m, topRow);
    final rowHeight = _extentForRow(m, topRow);
    _anchorBookId = _bookIds[idx];
    _subRowOffset = (relY - rowTop).clamp(0.0, rowHeight);
  }

  void _scheduleRestore() {
    if (_disposed || _restoreScheduled) return;
    _restoreScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restoreScheduled = false;
      if (_disposed) return;
      _restoreNow();
    });
  }

  void _restoreNow() {
    final pos = _position();
    final m = _metrics;
    if (pos == null || m == null || _userScrolling || _bookIds.isEmpty) return;
    double? target;
    final anchorId = _anchorBookId;
    if (anchorId != null && m.rowExtent > 0 && m.columns > 0) {
      final idx = _bookIds.indexOf(anchorId);
      if (idx >= 0) {
        final row = idx ~/ m.columns;
        final rowHeight = _extentForRow(m, row);
        target =
            m.precedingScrollExtent +
            _offsetForRow(m, row) +
            _subRowOffset.clamp(0.0, rowHeight * 0.99);
      } else if (_rawPixels > 0) {
        target = _rawPixels;
      }
    } else if (_rawPixels > 0) {
      target = _rawPixels;
    }
    if (target == null) return;
    final clamped = target.clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if ((pos.pixels - clamped).abs() > 0.5) {
      pos.jumpTo(clamped);
    } else {
      _rawPixels = pos.pixels;
    }
  }

  static int _rowForRelY(BookCollectionMetrics m, double relY, int maxRow) {
    final offsets = m.rowOffsets;
    if (offsets != null && offsets.length >= 2) {
      final count = offsets.length - 1;
      if (relY <= 0) return 0;
      if (relY >= offsets[count]) return (count - 1).clamp(0, maxRow);
      var lo = 1;
      var hi = count;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (offsets[mid] <= relY) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      return (lo - 1).clamp(0, maxRow);
    }
    return (relY / m.rowExtent).floor().clamp(0, maxRow);
  }

  static double _offsetForRow(BookCollectionMetrics m, int row) {
    final offsets = m.rowOffsets;
    if (offsets != null && offsets.length >= 2) {
      return offsets[row.clamp(0, offsets.length - 1)];
    }
    return row * m.rowExtent;
  }

  static double _extentForRow(BookCollectionMetrics m, int row) {
    final offsets = m.rowOffsets;
    if (offsets != null && offsets.length >= 2) {
      final r = row.clamp(0, offsets.length - 2);
      return (offsets[r + 1] - offsets[r]).clamp(1.0, double.infinity);
    }
    return m.rowExtent;
  }

  static bool _sameMetrics(BookCollectionMetrics a, BookCollectionMetrics b) {
    if ((a.precedingScrollExtent - b.precedingScrollExtent).abs() >= 0.5 ||
        a.columns != b.columns ||
        (a.rowExtent - b.rowExtent).abs() >= 0.5) {
      return false;
    }
    return _sameOffsets(a.rowOffsets, b.rowOffsets);
  }

  static bool _sameOffsets(Float64List? a, Float64List? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if ((a[i] - b[i]).abs() >= 0.5) return false;
    }
    return true;
  }

  static bool _sameIds(List<int> a, List<int> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void dispose() {
    _disposed = true;
    _resumeRecheckTimer?.cancel();
  }
}
