import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data' show Float32List;
import 'dart:ui' as ui;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import 'app_ui.dart';
import 'archive_scroll_simulation.dart';
import 'archive_shelf_geometry.dart';
import 'archive_shelf_loading.dart';
import 'catalog.dart';
import 'book_source_badge.dart';
import 'cover_thumbnail_cache.dart';
import 'performance_preferences.dart';
import 'library_reflow.dart';
import 'archive_spine_title.dart';
import 'library_state.dart';
import 'ui_notifiers.dart';

/// Scroll position is the single clock for the continuous extraction wave.
class ArchiveFileCarousel extends StatefulWidget {
  const ArchiveFileCarousel({
    super.key,
    required this.books,
    required this.onOpen,
    this.reduceMotion = false,
    this.animateEntrance = false,
    this.sourceLabel,
    this.library,
    this.repeatFill = true,
    this.showChrome = true,
    this.initialIndex = 0,
    this.chromeHorizontalPadding = 0,
  });
  final List<Novel> books;
  final void Function(Novel book, Object heroTag) onOpen;
  final bool reduceMotion;
  final bool animateEntrance;
  final String? Function(Novel)? sourceLabel;
  final LibraryState? library;
  final bool repeatFill;

  /// Keeps the physical bank while omitting its browsing labels and actions.
  final bool showChrome;

  /// Applied only when this carousel is first mounted, within the book range.
  final int initialIndex;

  /// Horizontal inset applied only to the focus card below the shelf so the
  /// 3D CoverFlow bank can extend full-bleed to the viewport edges.
  final double chromeHorizontalPadding;
  @override
  State<ArchiveFileCarousel> createState() => _ArchiveFileCarouselState();
}

class _ArchiveFileCarouselState extends State<ArchiveFileCarousel>
    with SingleTickerProviderStateMixin {
  ScrollController? _scroll;
  ValueNotifier<bool>? _parentScrolling;
  late final _WavePose _pose;
  late final ValueNotifier<int> _active;
  final _slotReflections = <int, ValueNotifier<ui.Image?>>{};
  List<double>? _lastBookRatios;
  int? _targetIndex;
  int _command = 0;
  bool _reduced = false;
  bool _hapticGesture = false;
  int? _lastDetent;
  late final _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    value: widget.animateEntrance ? 0 : 1,
  );

  @visibleForTesting
  AnimationController get debugEntranceClock => _entrance;

  static final _glowProgram = ui.FragmentProgram.fromAsset(
    'shaders/cover_glow.frag',
  );

  Future<void> _loadGlow() async {
    try {
      final program = await _glowProgram;
      if (!mounted) return;
      _pose.glowProgram = program;
      _pose.inkChanged();
    } catch (error) {
      // Unsupported backends retain the neutral gradient under each book.
      debugPrint('Cover glow unavailable: $error');
    }
  }

  void _finishEntrance() {
    if (!_entrance.isCompleted) _entrance.value = 1;
  }

  @override
  void initState() {
    super.initState();
    final initialIndex = widget.books.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, widget.books.length - 1).toInt();
    _pose = _WavePose(
      widget.books.length,
      initialIndex.toDouble(),
      _entrance,
      repeatFill: widget.repeatFill,
    );
    unawaited(_loadGlow());
    _entrance.addListener(_pose.inkChanged);
    CoverThumbnailCache.aspectRatioChanges.addListener(_onAspectRatioChanged);
    _active = ValueNotifier(initialIndex);
  }

  void _onAspectRatioChanged() {
    if (!mounted) return;
    final previous = _lastBookRatios;
    if (previous != null && previous.length == widget.books.length) {
      var changed = false;
      for (var i = 0; i < widget.books.length; i++) {
        if ((novelCoverAspectRatio(widget.books[i]) - previous[i]).abs() >=
            0.005) {
          changed = true;
          break;
        }
      }
      if (!changed) return;
    }
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final parent = Scrollable.maybeOf(context, axis: Axis.vertical)
        ?.position.isScrollingNotifier;
    if (!identical(parent, _parentScrolling)) {
      _parentScrolling?.removeListener(_syncEntrance);
      _parentScrolling = parent;
      parent?.addListener(_syncEntrance);
    }
    if (widget.reduceMotion ||
        !PerformanceScope.of(context).shelf3d ||
        MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _finishEntrance();
    } else {
      _syncEntrance();
    }
  }

  void _syncEntrance() {
    if (_entrance.isCompleted) return;
    final moving = _parentScrolling?.value == true;
    _pose.pauseWave(moving);
    if (moving) {
      if (_entrance.isAnimating) _entrance.stop();
    } else if (!_entrance.isAnimating) {
      _entrance.forward();
    }
  }

  @override
  void didUpdateWidget(ArchiveFileCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final repeatChanged = oldWidget.repeatFill != widget.repeatFill;
    final oldIndex = oldWidget.books.isEmpty
        ? 0
        : _pose.logicalFocus.round() % oldWidget.books.length;
    final oldBook = oldWidget.books.isEmpty
        ? null
        : oldWidget.books[oldIndex].id;
    _pose.repeatFill = widget.repeatFill;
    _pose.count = widget.books.length;
    if (repeatChanged) {
      final nextIndex = widget.books.indexWhere((book) => book.id == oldBook);
      _pose.move(nextIndex < 0 ? 0 : nextIndex.toDouble());
      _command++;
      _targetIndex = null;
      _hapticGesture = false;
      if (_scroll?.hasClients == true) {
        _scroll!.jumpTo(_pose.logicalFocus * _pose.pitch);
      }
    } else {
      _pose.move(_pose.logicalFocus);
    }
    _active.value = _pose.logicalFocus.round();
    if (widget.reduceMotion) _finishEntrance();
  }

  void _scrolled() {
    if (_scroll?.hasClients != true) return;
    _pose.move(_scroll!.offset / _pose.pitch);
    final lane = _pose.logicalFocus.round();
    if (_active.value != lane) {
      _active.value = lane;
    }
    if (!_hapticGesture || widget.books.length < 2) return;
    // 0.4.6's click belonged to the approaching book centre, not to the
    // halfway selection boundary. Detect the crossed centre interval too, so
    // a fast frame cannot skip it. The last centre prevents reversal chatter.
    final previous = _lastDetent ?? lane;
    final focus = _pose.logicalFocus;
    final crossed = focus > previous
        ? (focus + .12).floor()
        : focus < previous
        ? (focus - .12).ceil()
        : previous;
    if (crossed == previous) return;
    // Always consume crossings, even when frequency gating drops a fast tick.
    // Never replay skipped books on release, snapping, or a later idle frame.
    _lastDetent = crossed;
    AppHaptics.play(context, HapticCue.shelfStep);
  }

  void _tap(int index) {
    if ((_pose.focus - index).abs() < .03 &&
        _scroll?.position.isScrollingNotifier.value == false) {
      _open(index);
    } else {
      unawaited(_centre(_pose.logicalLane(index)));
    }
  }

  Future<void> _centre(int index) async {
    if (widget.books.length < 2 || _scroll?.hasClients != true) {
      return;
    }
    if (!widget.repeatFill) index = index.clamp(0, widget.books.length - 1);
    if ((_scroll!.offset - index * _pose.pitch).abs() < .01) return;
    _finishEntrance();
    final command = ++_command;
    _targetIndex = index;
    if (!_hapticGesture) _lastDetent = _pose.logicalFocus.round();
    _hapticGesture = true;
    final target = index * _pose.pitch;
    if (_reduced) {
      _scroll!.jumpTo(target);
    } else {
      await _scroll!.animateTo(
        target,
        duration: NovelMotion.enter,
        curve: const Cubic(.2, 1.06, .35, 1),
      );
    }
    if (mounted && command == _command) {
      _targetIndex = null;
      _hapticGesture = false;
    }
  }

  void _step(int delta) =>
      unawaited(_centre((_targetIndex ?? _active.value) + delta));
  void _open(int index) {
    if (widget.books.isEmpty) return;
    AppHaptics.play(context, HapticCue.action);
    _finishEntrance();
    _command++;
    _targetIndex = null;
    _hapticGesture = false;
    if (_scroll?.hasClients == true) {
      (_scroll!.position as ScrollPositionWithSingleContext).goIdle();
    }
    final book = widget.books[_pose.bookIndex(index)];
    widget.onOpen(book, CoverHeroTag(this, book.id));
  }

  ValueNotifier<ui.Image?> _reflectionForSlot(int index) =>
      _slotReflections.putIfAbsent(index, () => ValueNotifier<ui.Image?>(null));

  @override
  void dispose() {
    CoverThumbnailCache.scrollActivity(this, false);
    CoverThumbnailCache.aspectRatioChanges.removeListener(
      _onAspectRatioChanged,
    );
    _scroll?.removeListener(_scrolled);
    _scroll?.dispose();
    _parentScrolling?.removeListener(_syncEntrance);
    _entrance.removeListener(_pose.inkChanged);
    _entrance.dispose();
    _pose.dispose();
    _active.dispose();
    for (final notifier in _slotReflections.values) {
      notifier.dispose();
    }
    _slotReflections.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.books.isEmpty) return const SizedBox.shrink();
    if (!PerformanceScope.of(context).shelf3d) {
      return LibraryReflowPart(
        id: this,
        child: _FlatArchiveCarousel(
          books: widget.books,
          onOpen: widget.onOpen,
          sourceLabel: widget.sourceLabel,
          repeatFill: widget.repeatFill,
          showChrome: widget.showChrome,
          initialIndex: widget.initialIndex,
        ),
      );
    }
    _reduced = widget.reduceMotion || MediaQuery.disableAnimationsOf(context);
    return LibraryReflowPart(
      id: this,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Use the browsing pane's actual width, not the device width.
          // Opening an existing workspace detail pane naturally returns
          // this shelf to its compact form instead of nesting two splits.
          final wide =
              widget.showChrome &&
              constraints.maxWidth >= 880 &&
              MediaQuery.orientationOf(context) == Orientation.landscape;
          final inset = widget.chromeHorizontalPadding;
          final contentWidth = math.max(0.0, constraints.maxWidth - inset * 2);
          final metricWidth = math.min(
            contentWidth,
            ArchiveShelfGeometry.maxViewportWidth,
          );
          final shelfWidth = wide ? metricWidth : constraints.maxWidth;
          // When hosted inside a horizontally padded column (e.g. discovery /
          // bookshelf), bleed the 3D viewport out to the screen edges so books
          // never get clipped by an inner page margin.
          final horizontalBleed = !wide && inset == 0
              ? ((MediaQuery.sizeOf(context).width - constraints.maxWidth) / 2)
                    .clamp(0.0, 48.0)
              : 0.0;
          final spine = _WavePose.spineFor(metricWidth);
          final pitch = _WavePose.pitchFor(metricWidth);
          final cover = _WavePose.coverFor(metricWidth);
          final ratios = List<double>.filled(widget.books.length, 0.0);
          var shelfHeight = 0.0;
          for (var i = 0; i < widget.books.length; i++) {
            final ratio = novelCoverAspectRatio(widget.books[i]);
            ratios[i] = ratio;
            final bookHeight = coverHeightFor(cover, ratio);
            if (bookHeight > shelfHeight) shelfHeight = bookHeight;
          }
          _lastBookRatios = ratios;
          shelfHeight = math.max(shelfHeight, cover * 0.65);
          _pose.configure(
            shelfWidth,
            pitch,
            metricWidth: metricWidth,
            bleed: horizontalBleed,
            horizontalInset: wide ? 0 : inset,
          );
          _scroll ??= ScrollController(
            initialScrollOffset: _pose.logicalFocus * pitch,
            // This state owns the unbounded lane. Nested discovery PageStorage
            // must not restore vertical feed pixels into the horizontal bank.
            keepScrollOffset: false,
          )..addListener(_scrolled);
          final rowHeight = ArchiveShelfGeometry.rowHeight(cover, shelfHeight);
          final dark = Theme.of(context).brightness == Brightness.dark;
          final shelf = SizedBox(
            width: shelfWidth,
            child: Column(
              key: const ValueKey('archive-shelf-arrival'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: shelfWidth,
                  height: rowHeight,
                  // Keep horizontal CoverFlow scroll events local so swiping
                  // books at the top never triggers bottom-bar GPU readbacks.
                  child: NotificationListener<ScrollMetricsNotification>(
                    onNotification: (_) => true,
                    child: NotificationListener<ScrollNotification>(
                      onNotification: (notification) {
                        if (notification is ScrollStartNotification) {
                          CoverThumbnailCache.scrollActivity(this, true);
                          if (notification.dragDetails != null) {
                            _finishEntrance();
                            _targetIndex = null;
                            _command++;
                            _hapticGesture = true;
                            _lastDetent = _pose.logicalFocus.round();
                          } else if (_targetIndex != null) {
                            _hapticGesture = true;
                          }
                        } else if (notification is ScrollEndNotification) {
                          CoverThumbnailCache.scrollActivity(this, false);
                          _hapticGesture = false;
                        }
                        return true;
                      },
                      child: Scrollable(
                        key: const ValueKey('archive-file-carousel'),
                        controller: _scroll,
                        axisDirection: AxisDirection.right,
                        physics: widget.books.length == 1
                            ? const NeverScrollableScrollPhysics()
                            : _ArchiveSnapPhysics(pose: _pose),
                        viewportBuilder: (context, offset) => _ShelfRow(
                          offset: offset,
                          pose: _pose,
                          spine: spine,
                          cover: cover,
                          height: shelfHeight,
                          dark: dark,
                          bleed: horizontalBleed,
                          children: [
                            for (var i = 0; i < _pose.poolCount; i++)
                              _volume(
                                context,
                                widget.books[_pose.bookIndex(i)],
                                i,
                                spine,
                                cover,
                                coverHeightFor(
                                  cover,
                                  novelCoverAspectRatio(
                                    widget.books[_pose.bookIndex(i)],
                                  ),
                                ),
                                shelfHeight,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                // Only labels change at index crossings. Never rebuild the bank for
                // each scroll pixel, and never restart a separate extraction timer.
                if (widget.showChrome && !wide)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: inset),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: metricWidth),
                      // Keep the outer LiquidGlass plate hoisted outside
                      // ValueListenableBuilder and reserve a fixed 2-line title
                      // height so switching books never resizes the card,
                      // regenerates its SDF glass geometry, or shifts the
                      // precedingScrollExtent of the book grid below.
                      child: LiquidGlass(
                        radius: 22,
                        padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
                        child: lgw.InheritedGlassSurfaceStyle(
                          surfaceStyle: lgw.GlassSurfaceStyle.solid,
                          child: Builder(
                            builder: (context) {
                              final titleBoxHeight = math.max(
                                34.0,
                                (MediaQuery.textScalerOf(context).scale(17) *
                                        1.32 *
                                        2)
                                    .ceilToDouble(),
                              );
                              return ValueListenableBuilder<int>(
                                valueListenable: _active,
                                builder: (context, index, _) {
                                  final book =
                                      widget.books[index % widget.books.length];
                                  return Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (widget.books.length > 1)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 6,
                                          ),
                                          child: Row(
                                            children: [
                                              ArchiveCode(
                                                book.isComplete ? '已完结' : '连载中',
                                              ),
                                              const Spacer(),
                                              ArchiveIconButton(
                                                tooltip: '上一份档案',
                                                haptic: null,
                                                onPressed:
                                                    widget.repeatFill ||
                                                        index > 0
                                                    ? () => _step(-1)
                                                    : null,
                                                icon: const ArchiveIcon(
                                                  CupertinoIcons.chevron_left,
                                                  size: 13,
                                                ),
                                                visualDensity:
                                                    VisualDensity.compact,
                                              ),
                                              Semantics(
                                                label:
                                                    '第 ${index % widget.books.length + 1} 本，共 ${widget.books.length} 本${widget.repeatFill ? '，循环浏览' : ''}',
                                                child: ArchiveCode(
                                                  '${(index % widget.books.length + 1).toString().padLeft(2, '0')} / ${widget.books.length.toString().padLeft(2, '0')}',
                                                ),
                                              ),
                                              ArchiveIconButton(
                                                tooltip: '下一份档案',
                                                haptic: null,
                                                onPressed:
                                                    widget.repeatFill ||
                                                        index <
                                                            widget.books.length -
                                                                1
                                                    ? () => _step(1)
                                                    : null,
                                                icon: const ArchiveIcon(
                                                  CupertinoIcons.chevron_right,
                                                  size: 13,
                                                ),
                                                visualDensity:
                                                    VisualDensity.compact,
                                              ),
                                            ],
                                          ),
                                        ),
                                      LoadingHandoff(
                                        animation: _entrance,
                                        crossfade: true,
                                        start: .2,
                                        end: .75,
                                        placeholder: const LoadingSkeleton(
                                          layout: SkeletonLayout.actions,
                                        ),
                                        child: JellyTapSurface(
                                          key: const ValueKey(
                                            'archive-shelf-open',
                                          ),
                                          // Opening from the cover, caption, or semantics
                                          // uses the same committed-action feedback in _open.
                                          haptic: null,
                                          onTap: () =>
                                              _open(_pose.focus.round()),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 2,
                                            ),
                                            child: Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.center,
                                              children: [
                                                Expanded(
                                                  child: Column(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      SizedBox(
                                                        height: titleBoxHeight,
                                                        child: Align(
                                                          alignment: Alignment
                                                              .centerLeft,
                                                          child: AppText(
                                                            book.title,
                                                            maxLines: 2,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style:
                                                                const TextStyle(
                                                                  fontSize: 17,
                                                                  height: 1.32,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w500,
                                                                ),
                                                          ),
                                                        ),
                                                      ),
                                                      if (widget.books.length <=
                                                          1)
                                                        AppText(
                                                          book.isComplete
                                                              ? '已完结'
                                                              : '连载中',
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 12,
                                                            height: 1.4,
                                                            color: Theme.of(
                                                              context,
                                                            ).colorScheme.onSurfaceVariant,
                                                          ),
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Container(
                                                  width: 34,
                                                  height: 34,
                                                  decoration: BoxDecoration(
                                                    shape: BoxShape.circle,
                                                    color: dark
                                                        ? const Color(
                                                            0x2EFFFFFF,
                                                          )
                                                        : const Color(
                                                            0xDCFFFFFF,
                                                          ),
                                                  ),
                                                  alignment: Alignment.center,
                                                  child: ArchiveIcon(
                                                    CupertinoIcons
                                                        .arrow_up_right,
                                                    size: 16,
                                                    color: dark
                                                        ? Colors.white
                                                        : Colors.black,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                if (widget.showChrome && wide)
                  ValueListenableBuilder<int>(
                    valueListenable: _active,
                    builder: (context, index, _) => Row(
                      children: [
                        const Spacer(),
                        if (widget.books.length > 1) ...[
                          ArchiveIconButton(
                            tooltip: '上一份档案',
                            haptic: null,
                            onPressed: widget.repeatFill || index > 0
                                ? () => _step(-1)
                                : null,
                            icon: const ArchiveIcon(
                              CupertinoIcons.chevron_left,
                              size: 13,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                          Semantics(
                            label:
                                '第 ${index % widget.books.length + 1} 本，共 ${widget.books.length} 本${widget.repeatFill ? '，循环浏览' : ''}',
                            child: ArchiveCode(
                              '${(index % widget.books.length + 1).toString().padLeft(2, '0')} / ${widget.books.length.toString().padLeft(2, '0')}',
                            ),
                          ),
                          ArchiveIconButton(
                            tooltip: '下一份档案',
                            haptic: null,
                            onPressed:
                                widget.repeatFill ||
                                    index < widget.books.length - 1
                                ? () => _step(1)
                                : null,
                            icon: const ArchiveIcon(
                              CupertinoIcons.chevron_right,
                              size: 13,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          );
          return Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 1040 : shelfWidth),
              child: Row(
                children: [
                  shelf,
                  if (wide) ...[
                    const SizedBox(width: 48),
                    Expanded(
                      child: KeyedSubtree(
                        key: const ValueKey('archive-shelf-wide'),
                        child: _information(context),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _information(BuildContext context) => ActiveListenableBuilder(
    listenable: widget.library?.historyChanges ?? _active,
    builder: (context) => ValueListenableBuilder<int>(
      valueListenable: _active,
      builder: (context, index, _) {
        final book = widget.books[index % widget.books.length];
        final library = widget.library;
        final read = library?.hasRead(book.id) == true;
        final chapter = library?.chapterForNovel(book) ?? 0;
        final count = book.chapters.isEmpty
            ? book.chapterCount
            : book.chapters.length;
        final saved = library?.positionFor(book.id);
        final progress = count > 0
            ? ((chapter + (saved?.fraction ?? 0)) / count).clamp(0.0, 1.0)
            : null;
        final chapterTitle = read && book.chapters.isNotEmpty
            ? book.readingTitleFor(
                chapter.clamp(0, book.chapters.length - 1),
                paragraph: saved?.paragraphIndex ?? 0,
                offset: saved?.textOffset ?? 0,
              )
            : null;
        final colors = Theme.of(context).colorScheme;
        final muted = colors.onSurfaceVariant;
        final summary = book.summary.trim();
        final scaler = MediaQuery.textScalerOf(context);
        return AnimatedSwitcher(
          key: const ValueKey('archive-shelf-information-switch'),
          duration: _reduced ? Duration.zero : NovelMotion.enter,
          reverseDuration: _reduced ? Duration.zero : NovelMotion.exit,
          switchInCurve: NovelMotion.ease,
          switchOutCurve: NovelMotion.retract,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topLeft,
            children: [
              // Fast swipes can cross many books before a fade completes.
              // Paint only the latest outgoing book, and never let it take taps.
              if (previous.isNotEmpty)
                IgnorePointer(child: ExcludeSemantics(child: previous.last)),
              ?current,
            ],
          ),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: animation.drive(
                Tween(begin: const Offset(0, .04), end: Offset.zero),
              ),
              child: child,
            ),
          ),
          child: Column(
            key: ValueKey(book.id),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ArchiveCode(
                '${(index % widget.books.length + 1).toString().padLeft(2, '0')} / ${widget.books.length.toString().padLeft(2, '0')}',
              ),
              const SizedBox(height: 16),
              SizedBox(
                key: const ValueKey('archive-shelf-title-slot'),
                height: scaler.scale(28) * 1.25 * 2,
                child: AppText(
                  book.title,
                  key: const ValueKey('archive-shelf-wide-title'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 28,
                    height: 1.25,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: scaler.scale(14) * 1.5,
                child: AppText(
                  '${book.author} · ${book.isComplete ? '已完结' : '连载中'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, height: 1.5, color: muted),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: scaler.scale(12) * 1.5 * 2,
                child: AppText(
                  book.tags.take(3).join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, height: 1.5, color: muted),
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                key: const ValueKey('archive-shelf-summary-slot'),
                height: scaler.scale(14) * 1.7 * 3,
                child: AppText(
                  summary,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, height: 1.7, color: muted),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                key: const ValueKey('archive-shelf-progress-slot'),
                height: scaler.scale(13) * 1.5 * 2 + 13,
                child: library == null
                    ? null
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AppText(
                            !read
                                ? '尚未开始阅读'
                                : library.finishedReading(book)
                                ? '已读完'
                                : chapterTitle == null
                                ? '读到第 ${chapter + 1} 章'
                                : '读到 $chapterTitle',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.5,
                              color: muted,
                            ),
                          ),
                          const Spacer(),
                          if (read && progress != null)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: LinearProgressIndicator(
                                value: progress,
                                minHeight: 3,
                                color: colors.onSurface.withValues(alpha: .65),
                                backgroundColor: colors.onSurface.withValues(
                                  alpha: .08,
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
              const SizedBox(height: 24),
              Align(
                alignment: Alignment.centerLeft,
                child: GlassPillButton(
                  key: const ValueKey('archive-shelf-wide-open'),
                  icon: CupertinoIcons.arrow_up_right,
                  label: '查看详情',
                  onPressed: () => _open(_pose.focus.round()),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );

  Widget _volume(
    BuildContext context,
    Novel book,
    int index,
    double spine,
    double cover,
    double height,
    double shelfHeight,
  ) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final number = _pose.bookIndex(index) + 1;
    final spineInk = Colors.white.withValues(alpha: .92);
    final spineMuted = Colors.white.withValues(alpha: .56);
    void tap() => _tap(index);
    Widget ink(Widget child, {bool spine = false}) => ArchiveShelfInk(
      animation: _entrance,
      start: _pose.inkStart(index),
      end: _pose.inkStart(index) + .35,
      base: const Color(0xFF202020),
      ink: Colors.white,
      spine: spine,
      child: RepaintBoundary(child: child),
    );
    final spineFontSize = (spine * .50).clamp(8.2, 9.5);
    final spineIconSize = (spine * .42).clamp(6.4, 7.8);
    final spineTitleHeight = math.max(
      36.0,
      height - 18.0 - 12.5 - 8.0 - 6.0 - spineIconSize,
    );
    final spineMaxUnits =
        ((spineTitleHeight / (spineFontSize * 1.12)) - 0.5).floor().clamp(
          4,
          15,
        );
    final reflectionImage = _reflectionForSlot(index);
    return _BookVolume(
      key: ValueKey('archive-slot-$index'),
      pose: _pose,
      index: index,
      spine: spine,
      cover: cover,
      height: height,
      shelfHeight: shelfHeight,
      dark: dark,
      label: book.title,
      direction: Directionality.of(context),
      reflectionImage: reflectionImage,
      onTap: tap,
      children: [
        ExcludeSemantics(
          child: ink(
            _SculptedBookFace(
              key: ValueKey('archive-spine-$index'),
              spine: true,
              dark: dark,
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 9),
              onTap: tap,
              child: MediaQuery.withNoTextScaling(
                child: Column(
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: ArchiveCode(
                        number.toString().padLeft(2, '0'),
                        color: spineMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: Center(
                        child: DefaultTextStyle.merge(
                          style: TextStyle(color: spineInk),
                          child: ArchiveSpineTitle(
                            book.title,
                            fontSize: spineFontSize,
                            maxUnits: spineMaxUnits,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    ArchiveIcon(
                      CupertinoIcons.circle,
                      size: spineIconSize,
                      color: spineMuted,
                    ),
                  ],
                ),
              ),
            ),
            spine: true,
          ),
        ),
        ExcludeSemantics(
          child: ink(
            _SculptedBookFace(
              key: ValueKey('archive-cover-$index'),
              spine: false,
              dark: dark,
              padding: EdgeInsets.zero,
              onTap: tap,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _LazyArchiveCover(
                    book: book,
                    pose: _pose,
                    index: index,
                    width: cover,
                    height: height,
                    // Only the focused copy participates in Hero. Its stable
                    // identity survives pool wrapping and viewport resizing.
                    heroTag: CoverHeroTag(this, book.id),
                    reduced: _reduced,
                    reflectionImage: reflectionImage,
                  ),
                  if (widget.sourceLabel?.call(book) case final label?)
                    Positioned(top: 5, right: 5, child: BookSourceBadge(label)),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A virtual, lazily built loop with no perspective mesh or extraction layers.
/// It keeps discovery's cover navigation available on the lightweight preset.
class _FlatArchiveCarousel extends StatefulWidget {
  const _FlatArchiveCarousel({
    required this.books,
    required this.onOpen,
    this.sourceLabel,
    required this.repeatFill,
    required this.showChrome,
    required this.initialIndex,
  });
  final List<Novel> books;
  final void Function(Novel book, Object heroTag) onOpen;
  final String? Function(Novel)? sourceLabel;
  final bool repeatFill;
  final bool showChrome;
  final int initialIndex;
  @override
  State<_FlatArchiveCarousel> createState() => _FlatArchiveCarouselState();
}

class _FlatArchiveCarouselState extends State<_FlatArchiveCarousel> {
  final _heroSource = Object();
  bool _userPaging = false;
  late var _pages = PageController(
    initialPage:
        (widget.repeatFill ? widget.books.length * 10000 : 0) +
        widget.initialIndex.clamp(0, widget.books.length - 1).toInt(),
    viewportFraction: .62,
    keepPage: false,
  );

  @override
  void didUpdateWidget(_FlatArchiveCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repeatFill == widget.repeatFill &&
        (widget.repeatFill || oldWidget.books.length == widget.books.length)) {
      return;
    }
    final oldPage = _pages.hasClients
        ? _pages.page?.round() ?? 0
        : _pages.initialPage;
    final oldId = oldWidget.books.isEmpty
        ? null
        : oldWidget.books[oldPage % oldWidget.books.length].id;
    final matching = widget.books.indexWhere((book) => book.id == oldId);
    final next = matching < 0 ? 0 : matching;
    final previous = _pages;
    _pages = PageController(
      initialPage: (widget.repeatFill ? widget.books.length * 10000 : 0) + next,
      viewportFraction: .62,
      // A finite bank must not restore a previously saved unbounded lane.
      keepPage: false,
    );
    _userPaging = false;
    previous.dispose();
  }

  List<double>? _lastBookRatios;

  @override
  void initState() {
    super.initState();
    CoverThumbnailCache.aspectRatioChanges.addListener(_onAspectRatioChanged);
  }

  void _onAspectRatioChanged() {
    if (!mounted) return;
    final previous = _lastBookRatios;
    if (previous != null && previous.length == widget.books.length) {
      var changed = false;
      for (var i = 0; i < widget.books.length; i++) {
        if ((novelCoverAspectRatio(widget.books[i]) - previous[i]).abs() >=
            0.005) {
          changed = true;
          break;
        }
      }
      if (!changed) return;
    }
    setState(() {});
  }

  @override
  void dispose() {
    CoverThumbnailCache.scrollActivity(this, false);
    CoverThumbnailCache.aspectRatioChanges.removeListener(
      _onAspectRatioChanged,
    );
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _lastBookRatios = [
      for (final book in widget.books) novelCoverAspectRatio(book),
    ];
    return SizedBox(
      key: const ValueKey('archive-flat-carousel'),
    height: 300,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) => true,
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is ScrollStartNotification &&
                  notification.dragDetails != null) {
                _userPaging = true;
              } else if (notification is ScrollEndNotification) {
                _userPaging = false;
              }
              return true;
            },
            child: PageView.builder(
            key: ObjectKey(_pages),
            controller: _pages,
            itemCount: widget.repeatFill ? null : widget.books.length,
            onPageChanged: (_) {
              if (_userPaging) AppHaptics.play(context, HapticCue.shelfStep);
            },
            physics: widget.books.length == 1
                ? const NeverScrollableScrollPhysics()
                : null,
            itemBuilder: (context, index) {
              final book = widget.books[index % widget.books.length];
              final tag = (_heroSource, index, book.id);
              return Semantics(
                label: '${book.title}，${book.author}',
                button: true,
                child: JellyTapSurface(
                  onTap: () {
                    widget.onOpen(book, tag);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: FittedBox(
                              fit: BoxFit.contain,
                              child: Stack(
                                children: [
                                  NovelCover(
                                    book,
                                    width: 154,
                                    height: coverHeightFor(
                                      154,
                                      novelCoverAspectRatio(book),
                                    ),
                                    heroTag: tag,
                                  ),
                                  if (widget.sourceLabel?.call(book)
                                      case final label?)
                                    Positioned(
                                      top: 5,
                                      right: 5,
                                      child: BookSourceBadge(label),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (widget.showChrome) ...[
                          const SizedBox(height: 12),
                          Center(
                            child: SizedBox(
                              width: 154,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  AppText(
                                    book.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      height: 1.4,
                                    ),
                                  ),
                                  AppText(
                                    book.author,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        ),
      ),
    ),
  );
  }
}

/// Keep only the crest and its two neighbours mounted as actual image widgets.
class _LazyArchiveCover extends StatefulWidget {
  const _LazyArchiveCover({
    required this.book,
    required this.pose,
    required this.index,
    required this.width,
    required this.height,
    required this.heroTag,
    required this.reduced,
    required this.reflectionImage,
  });
  final Novel book;
  final _WavePose pose;
  final int index;
  final double width, height;
  final Object heroTag;
  final bool reduced;
  final ValueNotifier<ui.Image?> reflectionImage;
  @override
  State<_LazyArchiveCover> createState() => _LazyArchiveCoverState();
}

class _LazyArchiveCoverState extends State<_LazyArchiveCover> {
  // Keep the phone's buffer and expand it with the visible stack on tablets.
  int get _radius => math.max(7, widget.pose.edgeSlots);
  int get _delta => (widget.index - widget.pose.focus.round()).abs();
  bool get _near => _delta <= _radius;
  bool get _warm => _delta <= _radius + 2;

  bool get _focused => widget.pose.focus.round() == widget.index;
  late bool _lastNear, _lastFocused, _lastWarm;
  Object? _warming;
  Widget? _face;
  ImageProvider<Object>? _reflectionProvider;
  ImageStream? _reflectionStream;
  ImageStreamListener? _reflectionListener;
  ImageInfo? _reflectionInfo;
  Locale _locale = const Locale('zh', 'CN');
  double _dpr = 2.0;

  @override
  void initState() {
    super.initState();
    _lastNear = _near;
    _lastFocused = _focused;
    _lastWarm = _warm;
    widget.pose.windowRevision.addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextLocale =
        Localizations.maybeLocaleOf(context) ?? const Locale('zh', 'CN');
    final nextDpr = MediaQuery.devicePixelRatioOf(context);
    if (nextLocale != _locale || nextDpr != _dpr) {
      _locale = nextLocale;
      _dpr = nextDpr;
      _face = null;
    }
    _prewarm();
    _syncReflection();
  }

  void _syncReflection() {
    if (!_near) {
      _clearReflection();
      return;
    }
    final decodeRatio = novelCoverEffectivePixelRatio(widget.width, _dpr);
    final next = novelDisplayCoverImageProvider(
      widget.book,
      width: widget.width,
      pixelRatio: decodeRatio,
      locale: _locale,
    );
    if (next == _reflectionProvider) return;
    _clearReflection();
    _reflectionProvider = next;
    if (next == null) return;
    final stream = next.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (info, _) {
        if (!mounted || !_near || _reflectionProvider != next) {
          info.dispose();
          return;
        }
        final old = _reflectionInfo;
        if (old != null && identical(old.image, info.image)) {
          info.dispose();
          return;
        }
        _reflectionInfo = info;
        widget.reflectionImage.value = info.image;
        old?.dispose();
      },
      onError: (_, _) {
        if (!mounted || _reflectionProvider != next) return;
        widget.reflectionImage.value = null;
        _reflectionInfo?.dispose();
        _reflectionInfo = null;
      },
    );
    _reflectionStream = stream;
    _reflectionListener = listener;
    stream.addListener(listener);
  }

  void _clearReflection() {
    if (_reflectionStream != null && _reflectionListener != null) {
      _reflectionStream!.removeListener(_reflectionListener!);
    }
    _reflectionStream = null;
    _reflectionListener = null;
    _reflectionProvider = null;
    if (widget.reflectionImage.value != null) {
      widget.reflectionImage.value = null;
    }
    _reflectionInfo?.dispose();
    _reflectionInfo = null;
  }

  void _prewarm() {
    final book = widget.book;
    if (_near || !_warm || !TickerMode.valuesOf(context).enabled) {
      return;
    }
    final pixelRatio = novelCoverEffectivePixelRatio(
      widget.width,
      MediaQuery.devicePixelRatioOf(context),
    );
    final provider = novelDisplayCoverImageProvider(
      book,
      width: widget.width,
      pixelRatio: pixelRatio,
      locale: _locale,
    );
    if (provider == null) return;
    if (_warming == provider) return;
    _warming = provider;
    unawaited(() async {
      try {
        if (!mounted || !_warm || _warming != provider) return;
        // Decode ahead of the visible window, at exactly the same
        // resolution/key as NovelCover. No extra image widgets or tickers.
        await precacheImage(provider, context, onError: (_, _) {});
      } catch (_) {
        // Visible covers retain their normal error/retry path.
      }
    }());
  }

  @override
  void didUpdateWidget(_LazyArchiveCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.book.id != widget.book.id ||
        oldWidget.book.coverUrl != widget.book.coverUrl ||
        oldWidget.width != widget.width ||
        oldWidget.height != widget.height ||
        oldWidget.heroTag != widget.heroTag ||
        oldWidget.reduced != widget.reduced) {
      _face = null;
    }
    if (oldWidget.pose != widget.pose) {
      oldWidget.pose.windowRevision.removeListener(_changed);
      widget.pose.windowRevision.addListener(_changed);
    }
    if (oldWidget.reflectionImage != widget.reflectionImage) {
      oldWidget.reflectionImage.value = null;
      _clearReflection();
    }
    _lastNear = _near;
    _lastFocused = _focused;
    _lastWarm = _warm;
    _prewarm();
    _syncReflection();
  }

  void _changed() {
    if (_warm != _lastWarm) {
      _lastWarm = _warm;
      if (_warm) {
        _prewarm();
      } else {
        _warming = null;
      }
    }
    final nearChanged = _near != _lastNear;
    if (!nearChanged && _focused == _lastFocused) return;
    setState(() {
      _lastNear = _near;
      if (!_lastNear) _face = null;
      _lastFocused = _focused;
    });
    if (nearChanged) _syncReflection();
  }

  @override
  void dispose() {
    widget.pose.windowRevision.removeListener(_changed);
    _clearReflection();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !_near
      ? const _OffFocusHardcoverBacking()
      : Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: widget.width,
            height: widget.height,
            child: TickerMode(
              enabled: _near,
              // Keep the face mounted as focus crosses a detent. Swapping
              // Hero for a plain cover would restart a partly loaded fade.
              child: HeroMode(
                enabled: _focused,
                // Focus changes only the Hero wrapper, not the decoded face.
                // Pass disableAnimations/decodePixelRatio/locale directly so
                // each visible slot avoids subscribing to full MediaQueryData.
                child: _face ??= NovelCover(
                  widget.book,
                  width: widget.width,
                  height: widget.height,
                  heroTag: widget.heroTag,
                  fadeIn: true,
                  showShadow: false,
                  hardcover: true,
                  disableAnimations: widget.reduced,
                  decodePixelRatio: novelCoverEffectivePixelRatio(
                    widget.width,
                    _dpr,
                  ),
                  locale: _locale,
                ),
              ),
            ),
          ),
        );
}

class _ArchiveSnapPhysics extends ScrollPhysics {
  const _ArchiveSnapPhysics({
    required this.pose,
    super.parent = const ClampingScrollPhysics(),
  });
  final _WavePose pose;
  @override
  _ArchiveSnapPhysics applyTo(ScrollPhysics? ancestor) =>
      _ArchiveSnapPhysics(pose: pose, parent: buildParent(ancestor));
  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    // Preserve fractional focus during layout instead of jumping a frame later.
    if (!oldPosition.hasViewportDimension ||
        oldPosition.viewportDimension <= 0) {
      return newPosition.pixels.clamp(
        newPosition.minScrollExtent,
        newPosition.maxScrollExtent,
      );
    }
    // Infinite extents keep extentBefore/After unchanged, so the framework's
    // last metrics can hold old pixels. Use live pixels with the old pitch.
    final focus =
        newPosition.pixels / pose.pitchForViewport(oldPosition.viewportDimension);
    if (!isScrolling &&
        oldPosition.viewportDimension != newPosition.viewportDimension) {
      pose.holdLayoutFocus = true;
    }
    return (focus * pose.pitchForViewport(newPosition.viewportDimension)).clamp(
      newPosition.minScrollExtent,
      newPosition.maxScrollExtent,
    );
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (pose.holdLayoutFocus && velocity == 0) {
      pose.holdLayoutFocus = false;
      return null;
    }
    pose.holdLayoutFocus = false;
    if (position.outOfRange) {
      return super.createBallisticSimulation(position, velocity);
    }
    final pitch = pose.pitch;
    final simulation = ArchiveScrollSimulation(
      position: position.pixels,
      velocity: velocity,
      pitch: pitch,
      minimumVelocity: minFlingVelocity,
      tolerance: toleranceFor(position),
    );
    if ((simulation.target - position.pixels).abs() < .01 && velocity == 0) {
      return null;
    }
    return simulation;
  }
}

class _WavePose extends ChangeNotifier {
  _WavePose(
    this._count,
    this.logicalFocus,
    this.entrance, {
    required bool repeatFill,
  }) : _repeatFill = repeatFill;
  final Animation<double> entrance;
  int _count;
  bool _repeatFill;
  bool get repeatFill => _repeatFill;
  set repeatFill(bool value) {
    if (_repeatFill == value) return;
    _repeatFill = value;
    revision++;
  }

  // Only the scene needs fractional scroll updates. Cover loading and Hero
  // selection change at whole-slot boundaries, including wrap-around.
  final windowRevision = ValueNotifier<int>(0);
  ui.FragmentProgram? glowProgram;

  @override
  void dispose() {
    windowRevision.dispose();
    super.dispose();
  }

  int revision = 0;
  int get count => _count;
  set count(int value) {
    if (_count == value) return;
    _count = value;
    revision++;
  }

  double logicalFocus;
  double viewport = 340, pitch = pitchFor(340);
  bool _configured = false;
  int edgeSlots = 15;
  bool holdLayoutFocus = false;
  void inkChanged() {
    revision++;
    notifyListeners();
  }

  double inkStart(int index) => ((index - focus + 8) / 24).clamp(0.0, .65);
  double inkProgress(int index) => Interval(
    inkStart(index),
    inkStart(index) + .35,
    curve: Curves.easeOutCubic,
  ).transform(entrance.value.clamp(0.0, 1.0));
  // Hold both clocks during the parent drag and fling. Otherwise a book moves
  // vertically under the finger even on a frame delivered exactly on time.
  Duration? _pausedAt;
  Duration _pausedTime = Duration.zero;
  void pauseWave(bool paused) {
    final now = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    if (paused) {
      _pausedAt ??= now;
    } else if (_pausedAt case final start?) {
      _pausedTime += now - start;
      _pausedAt = null;
    }
  }

  double loadingLift(int index) => entrance.value >= 1
      ? 0
      : archiveLoadingLift(
          index - focus,
          (_pausedAt ?? SchedulerBinding.instance.currentSystemFrameTimeStamp) -
              _pausedTime,
          1 - inkProgress(index),
        );
  double get focus => count < 2
      ? 0
      : repeatFill
      ? edgeSlots + logicalFocus % count
      : logicalFocus;
  int get poolCount => count < 2 || !repeatFill ? count : count + edgeSlots * 2;
  int bookIndex(int slot) => count < 2
      ? 0
      : repeatFill
      ? (slot - edgeSlots) % count
      : slot.clamp(0, count - 1);
  int logicalLane(int slot) => count < 2
      ? 0
      : repeatFill
      ? (logicalFocus / count).floor() * count + slot - edgeSlots
      : slot.clamp(0, count - 1);
  static const radius = 1.48;
  static double spineFor(double width) => ArchiveShelfGeometry.spineFor(width);
  static double pitchFor(double width) => ArchiveShelfGeometry.pitchFor(width);
  static double coverFor(double width) => ArchiveShelfGeometry.coverFor(width);
  double pitchForViewport(double viewportWidth) => pitchFor(
    math.min(
      math.max(0.0, viewportWidth - _horizontalInset * 2),
      ArchiveShelfGeometry.maxViewportWidth,
    ),
  );

  void configure(
    double width,
    double nextPitch, {
    double? metricWidth,
    double bleed = 0,
    double horizontalInset = 0,
  }) {
    final sizing = metricWidth ?? width;
    final visualWidth = width + bleed * 2;
    if (_configured &&
        viewport == width &&
        pitch == nextPitch &&
        _visualWidth == visualWidth &&
        _metricWidth == sizing &&
        _horizontalInset == horizontalInset) {
      return;
    }
    _configured = true;
    viewport = width;
    pitch = nextPitch;
    _visualWidth = visualWidth;
    _metricWidth = sizing;
    _horizontalInset = horizontalInset;
    final cover = coverFor(sizing);
    final stackStep = ArchiveShelfGeometry.stackStepFor(cover);
    edgeSlots =
        (((visualWidth / 2 + cover * 0.55) - cover * 0.70) / stackStep)
            .ceil()
            .clamp(3, 12) +
        2;
    revision++;
  }

  double _visualWidth = 0;
  double _metricWidth = 0;
  double _horizontalInset = 0;

  void move(double next, {bool notify = true}) {
    if (count < 2) next = 0;
    if (!repeatFill && count > 1) next = next.clamp(0, count - 1).toDouble();
    if ((logicalFocus - next).abs() < .000001) return;
    final oldSlot = focus.round();
    logicalFocus = next;
    revision++;
    if (notify) {
      if (oldSlot != focus.round()) windowRevision.value++;
      notifyListeners();
    }
  }

  double railY(int slot) {
    return ArchiveShelfGeometry.railY(slot - focus);
  }

  double weight(int index) {
    final distance = (index - focus).abs();
    if (distance >= radius) return 0;
    final value = math.cos(distance / radius * math.pi / 2);
    // The loading skeleton already shows this crest. Keep its pose throughout
    // the ink handoff instead of dropping the selected book then lifting it.
    return value * value;
  }
}

class _ShelfRow extends MultiChildRenderObjectWidget {
  const _ShelfRow({
    required this.offset,
    required this.pose,
    required this.spine,
    required this.cover,
    required this.height,
    required this.dark,
    this.bleed = 0,
    required super.children,
  });
  final ViewportOffset offset;
  final _WavePose pose;
  final double spine, cover, height, bleed;
  final bool dark;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      ArchiveShelfSceneRender._(
        offset,
        pose,
        spine,
        cover,
        height,
        dark,
        bleed,
      );
  @override
  void updateRenderObject(
    BuildContext context,
    ArchiveShelfSceneRender renderObject,
  ) => renderObject._update(offset, pose, spine, cover, height, dark, bleed);
}

class _ShelfParentData extends ContainerBoxParentData<RenderBox> {}

/// Symmetrical Cover Flow scene renderer: paints flanking covers from farthest
/// to nearest so the centered full-size 30:41 book always sits cleanly in front.
class ArchiveShelfSceneRender extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _ShelfParentData>
    implements PaperCoverOcclusionSource {
  ArchiveShelfSceneRender._(
    this._scrollOffset,
    this._pose,
    this._spine,
    this._cover,
    this._height,
    this._dark,
    this._bleed,
  );
  ViewportOffset _scrollOffset;
  _WavePose _pose;
  double _spine, _cover, _height, _bleed;
  bool _dark;
  final _boxes = <RenderBox>[];
  final _clipLayer = LayerHandle<ClipRectLayer>();
  int debugLayoutCount = 0;

  /// Retained for test compatibility. Each book now owns its glow.
  @visibleForTesting
  int debugFloorShaderBuildCount = 0;

  /// Number of visibility projections, shared by paint, touch and cover flight.
  @visibleForTesting
  int debugVisibilityCount = 0;
  int _visibleRevision = -1;
  List<int> _visibleSlots = const [];
  List<int> _lastSemanticsVisible = const [];
  bool _layoutPending = true;
  double get debugFocus => _pose.logicalFocus;
  int get debugCentreSlot => _pose.focus.round();
  int get debugPoolCount => _pose.poolCount;
  double get debugPitch => _pose.pitch;
  List<int> get debugPaintOrder => _visible;
  @override
  Path? coverOcclusion(RenderBox face) {
    RenderObject? volume = face;
    while (volume != null && volume.parent != this) {
      volume = volume.parent;
    }
    if (volume is! RenderBox) return null;
    final slot = _boxes.indexOf(volume);
    if (slot < 0) return null;
    final visible = _visible;
    final slotOrder = visible.indexOf(slot);
    if (slotOrder < 0 || slotOrder >= visible.length - 1) return null;
    final faceBounds = MatrixUtils.transformRect(
      face.getTransformTo(null),
      Offset.zero & face.size,
    );
    var mask = Path();
    var occluded = false;
    for (var k = slotOrder + 1; k < visible.length; k++) {
      final box = _boxes[visible[k]] as ArchiveBoxDepthRender;
      final path = box._solidPath.transform(box.getTransformTo(null).storage);
      if (!path.getBounds().overlaps(faceBounds)) continue;
      mask = Path.combine(PathOperation.union, mask, path);
      occluded = true;
    }
    return occluded ? mask : null;
  }

  // Isolate per-frame shelf transforms from the title, buttons and glass
  // around them. Include the lateral bleed in this layer's culling bounds.
  @override
  bool get isRepaintBoundary => true;

  @override
  Rect get paintBounds => _viewport;

  Rect get _viewport =>
      Rect.fromLTRB(-_bleed, 0, size.width + _bleed, size.height);
  Offset _offset(int i) {
    final child = _boxes[i];
    final bookHeight = child is ArchiveBoxDepthRender
        ? child.bookHeight
        : _height;
    return Offset(
      size.width * 0.5 -
          _cover * 0.5 +
          ArchiveShelfGeometry.coverFlowOffsetX(_cover, i - _pose.focus),
      ArchiveShelfGeometry.coverFlowTopPad +
          (_height - bookHeight) +
          _pose.loadingLift(i),
    );
  }
  List<int> get _visible {
    if (_visibleRevision == _pose.revision) return _visibleSlots;
    _visibleRevision = _pose.revision;
    debugVisibilityCount++;
    if (_boxes.isEmpty) return _visibleSlots = const [];
    final halfSpan = _pose.edgeSlots + 1;
    final minSlot = math.max(0, _pose.focus.floor() - halfSpan);
    final maxSlot = math.min(_boxes.length - 1, _pose.focus.ceil() + halfSpan);
    final viewport = _viewport;
    final slots = <int>[
      for (var i = minSlot; i <= maxSlot; i++)
        if (viewport.overlaps(_boxes[i].paintBounds.shift(_offset(i)))) i,
    ];
    final focus = _pose.focus;
    // Draw farthest flanking covers first and the centered cover last.
    slots.sort((a, b) {
      final cmp = (b - focus).abs().compareTo((a - focus).abs());
      return cmp != 0 ? cmp : a.compareTo(b);
    });
    return _visibleSlots = slots;
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ShelfParentData) {
      child.parentData = _ShelfParentData();
    }
  }

  void _update(
    ViewportOffset offset,
    _WavePose pose,
    double spine,
    double cover,
    double height,
    bool dark,
    double bleed,
  ) {
    final geometryChanged =
        _scrollOffset != offset ||
        _pose != pose ||
        _spine != spine ||
        _cover != cover ||
        _height != height ||
        _bleed != bleed;
    final inkChanged = _dark != dark;
    _scrollOffset = offset;
    if (_pose != pose) {
      if (attached) {
        _pose.removeListener(_onPosePaint);
        _pose.windowRevision.removeListener(markNeedsSemanticsUpdate);
      }
      _pose = pose;
      if (attached) {
        _pose.addListener(_onPosePaint);
        _pose.windowRevision.addListener(markNeedsSemanticsUpdate);
      }
    }
    _spine = spine;
    _cover = cover;
    _height = height;
    _dark = dark;
    _bleed = bleed;
    if (geometryChanged) {
      _visibleRevision = -1;
      markNeedsLayout();
    } else if (inkChanged) {
      markNeedsPaint();
    }
  }

  void _onPosePaint() {
    markNeedsPaint();
    if (hasSize &&
        !_layoutPending &&
        owner?.semanticsOwner != null &&
        !_sameSlots(_visible, _lastSemanticsVisible)) {
      markNeedsSemanticsUpdate();
    }
  }

  @override
  void markNeedsLayout() {
    _layoutPending = true;
    super.markNeedsLayout();
  }

  static bool _sameSlots(List<int> a, List<int> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _pose.addListener(_onPosePaint);
    _pose.windowRevision.addListener(markNeedsSemanticsUpdate);
  }

  @override
  void detach() {
    _pose.removeListener(_onPosePaint);
    _pose.windowRevision.removeListener(markNeedsSemanticsUpdate);
    super.detach();
  }

  @override
  void performLayout() {
    _visibleRevision = -1;
    _lastSemanticsVisible = const [];
    size = constraints.biggest;
    _scrollOffset.applyViewportDimension(size.width);
    // A resized viewport may correct its pixels on the first attempt. Accept
    // the new dimensions before deriving the pool's fractional lane.
    for (var attempt = 0; attempt < 3; attempt++) {
      if (_scrollOffset.applyContentDimensions(
        _pose.count < 2 || !_pose.repeatFill ? 0 : double.negativeInfinity,
        _pose.count < 2
            ? 0
            : _pose.repeatFill
            ? double.infinity
            : (_pose.count - 1) * _pose.pitch,
      )) {
        break;
      }
    }
    _pose.move(_scrollOffset.pixels / _pose.pitch, notify: false);
    _boxes.clear();
    var child = firstChild;
    while (child != null) {
      final bookHeight = child is ArchiveBoxDepthRender
          ? child.bookHeight
          : _height;
      child.layout(BoxConstraints.tight(Size(_cover, bookHeight)));
      _boxes.add(child);
      child = childAfter(child);
    }
    _layoutPending = false;
    debugLayoutCount++;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    // The volumes are direct non-boundary children. A scene repaint draws
    // every visible transform without dirtying the entire offscreen pool.
    final visible = _visible;
    _clipLayer.layer = context.pushClipRect(
      needsCompositing,
      offset,
      _viewport,
      (context, offset) {
        // Paint the entire floor first so a spreading glow never washes over
        // another book. Share the same projected origin with the cover pass.
        final entrance = Curves.easeOut.transform(_pose.entrance.value);
        for (final i in visible) {
          final book = _boxes[i] as ArchiveBoxDepthRender;
          final data = book.parentData! as _ShelfParentData;
          data.offset = _offset(i);
          book._paintGlow(context.canvas, offset + data.offset, entrance);
        }
        for (final i in visible) {
          final data = _boxes[i].parentData! as _ShelfParentData;
          context.paintChild(_boxes[i], offset + data.offset);
        }
      },
      oldLayer: _clipLayer.layer,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final i in _visible.reversed) {
      if (result.addWithPaintOffset(
        offset: _offset(i),
        position: position,
        hitTest: (result, position) =>
            _boxes[i].hitTest(result, position: position),
      )) {
        return true;
      }
    }
    return false;
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final slot = _boxes.indexOf(child);
    if (slot < 0) return;
    final offset = _offset(slot);
    transform.translateByDouble(offset.dx, offset.dy, 0, 1);
  }

  @override
  Rect describeApproximatePaintClip(RenderObject child) => _viewport;

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    final visible = _visible;
    _lastSemanticsVisible = visible;
    for (final i in visible.reversed) {
      visitor(_boxes[i]);
    }
  }

  @override
  void dispose() {
    _clipLayer.layer = null;
    super.dispose();
  }
}

class _BookVolume extends MultiChildRenderObjectWidget {
  const _BookVolume({
    super.key,
    required this.pose,
    required this.index,
    required this.spine,
    required this.cover,
    required this.height,
    required this.shelfHeight,
    required this.dark,
    required this.label,
    required this.direction,
    required this.reflectionImage,
    required this.onTap,
    required super.children,
  });
  final _WavePose pose;
  final int index;
  final double spine, cover, height, shelfHeight;
  final bool dark;
  final String label;
  final TextDirection direction;
  final ValueNotifier<ui.Image?> reflectionImage;
  final VoidCallback onTap;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      ArchiveBoxDepthRender._(
        pose,
        index,
        spine,
        cover,
        height,
        shelfHeight,
        dark,
        label,
        direction,
        reflectionImage,
        onTap,
      );
  @override
  void updateRenderObject(
    BuildContext context,
    ArchiveBoxDepthRender renderObject,
  ) => renderObject._update(
    pose,
    index,
    spine,
    cover,
    height,
    shelfHeight,
    dark,
    label,
    direction,
    reflectionImage,
    onTap,
  );
}

/// Projects a hardcover and its shallow pool of light without a saveLayer.
class ArchiveBoxDepthRender extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _ShelfParentData> {
  ArchiveBoxDepthRender._(
    this._pose,
    this._index,
    this._spine,
    this._cover,
    this._height,
    this._shelfHeight,
    this._dark,
    this._label,
    this._direction,
    this._reflectionImage,
    this._onTap,
  );
  _WavePose _pose;
  int _index;
  double _spine, _cover, _height, _shelfHeight;
  double get bookHeight => _height;
  bool _dark;
  String _label;
  TextDirection _direction;
  ValueNotifier<ui.Image?> _reflectionImage;
  VoidCallback _onTap;
  final _spineLayer = LayerHandle<TransformLayer>();
  final _coverLayer = LayerHandle<TransformLayer>();
  ui.FragmentShader? _glowShader;
  final _glowPaint = Paint();
  Paint? _neutralGlow;
  Paint? _leftShade, _rightShade;
  Paint? _focusShadow;
  RRect? _focusShadowRRect;
  RRect? _coverRRect;
  final _edgeShade = Paint();
  late RRect _pages, _back;
  late Float32List _pageLines;
  int debugLayoutCount = 0;

  @visibleForTesting
  int debugTopShaderBuildCount = 0;

  /// Culling, paint and accessibility reuse one exact pose per wave revision.
  @visibleForTesting
  int debugGeometryCount = 0;
  int _geometryRevision = -1;
  double? _resolvedDistance;
  Matrix4? _resolvedCover;
  Matrix4? _resolvedSide;
  Rect? _resolvedBounds;
  Rect? _resolvedPaintBounds;
  Paint? _pagesFillPaint;
  Paint? _pageLinePaint;
  Paint? _backCoverEdgePaint;
  double get _distance => _index - _pose.focus;
  double get debugOpenFraction => _pose.weight(_index);
  bool get debugSelected => _pose.focus.round() == _index;
  Matrix4 get debugTransform => _coverTransform.clone();
  Matrix4 get debugSpineTransform => (_resolvedSide ?? _coverTransform).clone();
  double get debugFootprint => _cover;

  // Extend just beyond the corners and keep the arc proportional to the book.
  double get _glowRadius => _cover * .54;
  double get _glowHeight => _cover * .08;
  Rect get _glowRect =>
      Rect.fromLTWH(_cover / 2 - _glowRadius, 0, 2 * _glowRadius, _glowHeight);
  double get _glowTop => _height - .5;
  static const _hardcoverRadius = BorderRadius.only(
    topLeft: Radius.circular(2.0),
    bottomLeft: Radius.circular(2.0),
    topRight: Radius.circular(4.5),
    bottomRight: Radius.circular(4.5),
  );
  void _ensurePagePaints() {
    if (_pagesFillPaint != null) return;
    const radius = Radius.circular(1.8);
    final backWidth = (_spine * 0.13).clamp(1.8, 2.4);
    _pages = RRect.fromRectAndCorners(
      Rect.fromLTWH(0, 0.8, _spine, _height - 1.6),
      topRight: radius,
      bottomRight: radius,
    );
    _back = RRect.fromRectAndCorners(
      Rect.fromLTRB(_spine - backWidth, 0.4, _spine, _height - 0.4),
      topRight: radius,
      bottomRight: radius,
    );
    _pagesFillPaint = Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(_spine - backWidth, 0),
        _dark
            ? const [
                Color(0xFF88898E),
                Color(0xFFC9C7C3),
                Color(0xFFDEDBD4),
                Color(0xFFAAA9AA),
              ]
            : const [
                Color(0xFFB7B5B1),
                Color(0xFFF2EEE7),
                Color(0xFFFFFCF5),
                Color(0xFFD6D2CC),
              ],
        const [0, .31, .74, 1],
      );
    _pageLinePaint = Paint()
      ..color = _dark ? const Color(0x240F131A) : const Color(0x201E293B)
      ..strokeWidth = 0.5;
    final step = (_spine - backWidth - 2) / 6;
    _pageLines = Float32List.fromList([
      for (var i = 1; i <= 5; i++) ...[
        2 + step * i,
        1.4,
        2 + step * i,
        _height - 1.4,
      ],
    ]);
    _backCoverEdgePaint = Paint()
      ..color = _dark ? const Color(0xFF1D1F24) : const Color(0xFF23262C);
    debugTopShaderBuildCount++;
  }

  void _ensureGeometry() {
    if (_geometryRevision == _pose.revision && _resolvedCover != null) return;
    _geometryRevision = _pose.revision;
    // Beyond five slots both angle and scale are constant. The parent still
    // moves each book along the rail independently of its local transform.
    final d = _distance.clamp(-5.0, 5.0);
    if (_resolvedCover != null && _resolvedDistance == d) return;
    _resolvedDistance = d;
    debugGeometryCount++;
    final matrix = ArchiveShelfGeometry.coverFlowTransform(
      _cover,
      _height,
      d,
      pivotY: _height - _shelfHeight * 0.5,
    );
    _resolvedCover = matrix;
    var bounds = MatrixUtils.transformRect(
      matrix,
      Rect.fromLTWH(0, 0, _cover, _height),
    );
    final glowBounds = MatrixUtils.transformRect(
      matrix,
      _glowRect.translate(0, _glowTop),
    );
    if (d.abs() > 0.015) {
      final sideMatrix = d < 0
          ? ArchiveShelfGeometry.coverFlowLeftSpineTransform(matrix, _spine)
          : ArchiveShelfGeometry.coverFlowRightPagesTransform(matrix, _cover);
      _resolvedSide = sideMatrix;
      final sideBounds = MatrixUtils.transformRect(
        sideMatrix,
        Rect.fromLTWH(0, 0, _spine, _height),
      );
      bounds = bounds.expandToInclude(sideBounds);
    } else {
      _resolvedSide = null;
    }
    _resolvedBounds = bounds;
    var paintBounds = bounds.expandToInclude(glowBounds);
    if (d.abs() < 0.72) {
      paintBounds = paintBounds.expandToInclude(bounds.inflate(20));
    }
    _resolvedPaintBounds = paintBounds;
  }

  Matrix4 get _coverTransform {
    _ensureGeometry();
    return _resolvedCover!;
  }

  Path get _solidPath {
    final matrix = _coverTransform;
    final path = Path()
      ..addPolygon([
        MatrixUtils.transformPoint(matrix, Offset.zero),
        MatrixUtils.transformPoint(matrix, Offset(_cover, 0)),
        MatrixUtils.transformPoint(matrix, Offset(_cover, _height)),
        MatrixUtils.transformPoint(matrix, Offset(0, _height)),
      ], true);
    final side = _resolvedSide;
    if (side != null) {
      path.addPolygon([
        MatrixUtils.transformPoint(side, Offset.zero),
        MatrixUtils.transformPoint(side, Offset(_spine, 0)),
        MatrixUtils.transformPoint(side, Offset(_spine, _height)),
        MatrixUtils.transformPoint(side, Offset(0, _height)),
      ], true);
    }
    return path;
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ShelfParentData) {
      child.parentData = _ShelfParentData();
    }
  }

  void _update(
    _WavePose pose,
    int index,
    double spine,
    double cover,
    double height,
    double shelfHeight,
    bool dark,
    String label,
    TextDirection direction,
    ValueNotifier<ui.Image?> reflectionImage,
    VoidCallback onTap,
  ) {
    final geometryChanged =
        _pose != pose ||
        _index != index ||
        _spine != spine ||
        _cover != cover ||
        _height != height ||
        _shelfHeight != shelfHeight;
    final visualChanged =
        geometryChanged ||
        _dark != dark ||
        _reflectionImage != reflectionImage;
    final semanticsChanged =
        geometryChanged || _label != label || _direction != direction;
    _onTap = onTap;
    if (!visualChanged && !semanticsChanged) return;
    if (geometryChanged) {
      _geometryRevision = -1;
      _resolvedCover = null;
      _resolvedSide = null;
      _resolvedBounds = null;
      _resolvedPaintBounds = null;
    }
    if (_cover != cover ||
        _height != height ||
        _dark != dark ||
        _reflectionImage != reflectionImage) {
      _neutralGlow = null;
      _disposeGlow();
    }
    if (_spine != spine || _height != height || _dark != dark) {
      _pagesFillPaint = null;
      _pageLinePaint = null;
      _backCoverEdgePaint = null;
    }
    if (_pose != pose) {
      if (attached) {
        _pose.windowRevision.removeListener(markNeedsSemanticsUpdate);
      }
      _pose = pose;
      if (attached) _pose.windowRevision.addListener(markNeedsSemanticsUpdate);
    }
    if (_reflectionImage != reflectionImage) {
      if (attached) _reflectionImage.removeListener(_onReflectionChanged);
      _reflectionImage = reflectionImage;
      if (attached) _reflectionImage.addListener(_onReflectionChanged);
    }
    if (_spine != spine || _cover != cover || _height != height) {
      final heightChanged = _height != height;
      _leftShade = _rightShade = null;
      _focusShadowRRect = null;
      _coverRRect = null;
      _spine = spine;
      _cover = cover;
      _height = height;
      markNeedsLayout();
      if (heightChanged && parent is RenderObject) {
        (parent as RenderObject).markNeedsLayout();
      }
    }
    _shelfHeight = shelfHeight;
    _index = index;
    _dark = dark;
    _label = label;
    _direction = direction;
    if (visualChanged) markNeedsPaint();
    if (semanticsChanged) markNeedsSemanticsUpdate();
  }

  void _onReflectionChanged() {
    _disposeGlow();
    markNeedsPaint();
  }

  void _disposeGlow() {
    _glowPaint.shader = null;
    _glowShader?.dispose();
    _glowShader = null;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _pose.windowRevision.addListener(markNeedsSemanticsUpdate);
    _reflectionImage.addListener(_onReflectionChanged);
  }

  @override
  void detach() {
    _pose.windowRevision.removeListener(markNeedsSemanticsUpdate);
    _reflectionImage.removeListener(_onReflectionChanged);
    _disposeGlow();
    _spineLayer.layer = null;
    _coverLayer.layer = null;
    super.detach();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    firstChild!.layout(BoxConstraints.tight(Size(_spine, _height)));
    lastChild!.layout(BoxConstraints.tight(Size(_cover, _height)));
    debugLayoutCount++;
  }

  void _paintRightPageBlock(Canvas canvas, Offset offset, double d) {
    final sideMatrix = _resolvedSide;
    if (sideMatrix == null) return;
    _ensurePagePaints();
    final shadeAlpha = ArchiveShelfGeometry.coverFlowShadeAlpha(d, dark: _dark);
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    canvas.transform(sideMatrix.storage);
    canvas.drawRRect(_pages, _pagesFillPaint!);
    canvas.drawRawPoints(ui.PointMode.lines, _pageLines, _pageLinePaint!);
    canvas.drawRRect(_back, _backCoverEdgePaint!);
    if (shadeAlpha > 0.004) {
      _edgeShade.color = Color.fromRGBO(0, 0, 0, shadeAlpha * 0.42);
      canvas.drawRRect(_pages, _edgeShade);
    }
    canvas.restore();
  }

  void _paintGlow(Canvas canvas, Offset offset, double entrance) {
    if (entrance <= 0) return;
    final depth = ArchiveShelfGeometry.coverFlowFlankFactor(_distance);
    final opacity = (_dark ? .14 : .09) * (1 - .60 * depth) * entrance;
    final image = _reflectionImage.value;
    final program = _pose.glowProgram;
    canvas
      ..save()
      ..translate(offset.dx, offset.dy)
      ..transform(_coverTransform.storage)
      ..translate(_cover / 2, _glowTop)
      ..scale(_glowRadius, _glowHeight);
    const bounds = Rect.fromLTRB(-1, 0, 1, 1);
    if (image != null && program != null) {
      // Only opacity changes while scrolling. Retain the texture binding.
      if (_glowShader == null) {
        // Match the centered BoxFit.cover crop of the actual book face.
        final source = Size(image.width.toDouble(), image.height.toDouble());
        final crop = applyBoxFit(
          BoxFit.cover,
          source,
          Size(_cover, _height),
        ).source;
        _glowShader = program.fragmentShader()
          ..setFloat(0, _dark ? 1 : 0)
          ..setFloat(2, crop.width / source.width)
          ..setFloat(3, crop.height / source.height)
          ..setFloat(4, _glowRadius / _cover)
          ..setImageSampler(0, image, filterQuality: FilterQuality.low);
        _glowPaint.shader = _glowShader;
      }
      _glowShader!.setFloat(1, opacity);
      canvas.drawRect(bounds, _glowPaint);
    } else {
      final paint = _neutralGlow ??= Paint()
        ..shader = ui.Gradient.radial(
          Offset.zero, 1,
          _dark
              ? const [Color(0x66828BA0), Color(0x52828BA0), Color(0x00828BA0)]
              : const [Color(0x66283345), Color(0x52283345), Color(0x00283345)],
          const [0, .68, 1],
        );
      paint.color = Color.fromRGBO(255, 255, 255, opacity);
      canvas.drawRect(bounds, paint);
    }
    canvas.restore();
  }

  Paint _wingShade(bool left) {
    final edge = Offset(_cover, 0);
    return Paint()
      ..shader = ui.Gradient.linear(
        left ? edge : Offset.zero,
        left ? Offset.zero : edge,
        const [
          Color(0xFF000000),
          Color(0xCA050713),
          Color(0x46060810),
          Color(0x18FFFFFF),
        ],
        const [0, .26, .92, 1],
      );
  }

  // Soft floating elevation shadow behind the focused book. Uses Impeller's
  // analytic single-pass RRect blur with cached Paint/RRect (zero per-frame
  // allocation) so all four edges and corners feather cleanly without seams.
  static const _focusShadowSigma = 7.5;

  @override
  void paint(PaintingContext context, Offset offset) {
    final matrix = _coverTransform;
    final d = _distance;
    final absD = d.abs();
    final shadeAlpha = ArchiveShelfGeometry.coverFlowShadeAlpha(d, dark: _dark);
    if (absD < 0.72) {
      final elevation = 1.0 - (absD / 0.72);
      final alpha = (_dark ? 0.38 : 0.17) * elevation * elevation;
      final shadow = _focusShadow ??= Paint()
        ..maskFilter = const ui.MaskFilter.blur(
          ui.BlurStyle.normal,
          _focusShadowSigma,
        );
      shadow.color = (_dark ? const Color(0xFF000000) : const Color(0xFF18263E))
          .withValues(alpha: alpha);
      final shadowRRect = _focusShadowRRect ??= _hardcoverRadius.toRRect(
        Rect.fromLTWH(0, 3.0, _cover, _height - 1.0),
      );
      context.canvas
        ..save()
        ..translate(offset.dx, offset.dy)
        ..transform(matrix.storage)
        ..drawRRect(shadowRRect, shadow)
        ..restore();
    }

    // Left wing: composite the real titled spine widget in 3D perspective.
    // Right wing: draw the clean borderless layered paper page block.
    if (d < -0.015 && _resolvedSide != null) {
      _spineLayer.layer = context.pushTransform(
        needsCompositing,
        offset,
        _resolvedSide!,
        (context, offset) {
          context.paintChild(firstChild!, offset);
          if (shadeAlpha > 0.004) {
            final rect = offset & Size(_spine, _height);
            context.canvas.drawRect(
              rect,
              _edgeShade..color = Color.fromRGBO(0, 0, 0, shadeAlpha * 0.45),
            );
          }
        },
        oldLayer: _spineLayer.layer,
      );
    } else {
      _spineLayer.layer = null;
      if (d > 0.015) {
        _paintRightPageBlock(context.canvas, offset, d);
      }
    }

    _coverLayer.layer = context.pushTransform(
      needsCompositing,
      offset,
      matrix,
      (context, offset) {
        context.paintChild(lastChild!, offset);
        if (shadeAlpha > 0.004) {
          final shade = d < 0
              ? (_leftShade ??= _wingShade(true))
              : (_rightShade ??= _wingShade(false));
          shade.color = Color.fromRGBO(255, 255, 255, shadeAlpha * 1.55);
          final coverRRect = _coverRRect ??= _hardcoverRadius.toRRect(
            Rect.fromLTWH(0, 0, _cover, _height),
          );
          context.canvas
            ..save()
            ..translate(offset.dx, offset.dy)
            ..drawRRect(coverRRect, shade)
            ..restore();
        }
      },
      oldLayer: _coverLayer.layer,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintTransform(
        transform: _coverTransform,
        position: position,
        hitTest: (result, position) =>
            lastChild!.hitTest(result, position: position),
      ) ||
      // The painted page edge shares the spine's size and tap handler.
      (_resolvedSide != null &&
          result.addWithPaintTransform(
            transform: _resolvedSide!,
            position: position,
            hitTest: (result, position) =>
                firstChild!.hitTest(result, position: position),
          ));

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!semanticBounds.inflate(.5).contains(position)) return false;
    if (hitTestChildren(result, position: position)) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return false;
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    _ensureGeometry();
    transform.multiply(
      child == firstChild
          ? (_resolvedSide ?? _coverTransform)
          : _coverTransform,
    );
  }

  @override
  Rect get paintBounds {
    _ensureGeometry();
    return _resolvedPaintBounds!.inflate(.5);
  }

  @override
  Rect get semanticBounds {
    _ensureGeometry();
    return _resolvedBounds!;
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config.isSemanticBoundary = true;
    config.isButton = true;
    config.isSelected = debugSelected;
    config.label = _label;
    config.textDirection = _direction;
    config.onTap = _onTap;
    config.hint = debugSelected ? '中心档案，点按打开书籍' : '点按滚动到中心';
  }

  @override
  void dispose() {
    _disposeGlow();
    _spineLayer.layer = null;
    _coverLayer.layer = null;
    super.dispose();
  }
}

/// Zero-cost matte hardcover backing for off-focus volumes whose left hinge
/// edge peeks out between neighbouring spines on the 3D shelf.
class _OffFocusHardcoverBacking extends StatelessWidget {
  const _OffFocusHardcoverBacking();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      color: Color(0xFF202020),
      gradient: LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [
          Color(0xFF1B1B1B),
          Color(0xFF282828),
          Color(0xFF222222),
          Color(0xFF191919),
          Color(0xFF1D1D1D),
          Color(0xFF2A2A2A),
          Color(0xFF222222),
          Color(0xFF202020),
          Color(0xFF202020),
          Color(0xFF1C1C1C),
        ],
        stops: [
          0.0,
          0.016,
          0.034,
          0.048,
          0.058,
          0.074,
          0.098,
          0.135,
          0.975,
          1.0,
        ],
      ),
    ),
  );
}

/// Pure-code sculpted 3D hardcover face matching the grid's matte `#202020`
/// hardcover aesthetic with full-bleed cover art, vertical spine specular
/// ridge highlights, and clean fore-edge bevels.
class _SculptedBookFace extends StatelessWidget {
  const _SculptedBookFace({
    super.key,
    required this.spine,
    required this.dark,
    required this.padding,
    required this.onTap,
    required this.child,
  });

  final bool spine;
  final bool dark;
  final EdgeInsetsGeometry padding;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = spine
        ? const BorderRadius.only(
            topLeft: Radius.circular(1.0),
            bottomLeft: Radius.circular(1.0),
          )
        : const BorderRadius.only(
            topLeft: Radius.circular(2.0),
            bottomLeft: Radius.circular(2.0),
            topRight: Radius.circular(4.5),
            bottomRight: Radius.circular(4.5),
          );

    final spineGradient = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: dark
          ? const [
              Color(0xFF16171A),
              Color(0xFF1F2024),
              Color(0xFF25262B),
              Color(0xFF303238),
              Color(0xFF1B1C1F),
            ]
          : const [
              Color(0xFF161618),
              Color(0xFF1F1F22),
              Color(0xFF242428),
              Color(0xFF2E2E33),
              Color(0xFF1A1A1D),
            ],
      stops: const [0.0, 0.20, 0.68, 0.88, 1.0],
    );

    final borderColor = spine
        ? Colors.white.withValues(alpha: dark ? .12 : .08)
        : (dark
              ? Colors.white.withValues(alpha: .10)
              : Colors.black.withValues(alpha: .10));

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ClipRRect(
        borderRadius: radius,
        child: DecoratedBox(
          decoration: spine
              ? BoxDecoration(gradient: spineGradient)
              : const BoxDecoration(color: Color(0xFF202020)),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (spine)
                // Vertical studio depth shading along the hardcover spine.
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.white.withValues(alpha: dark ? .055 : .045),
                          Colors.transparent,
                          Colors.black.withValues(alpha: .26),
                        ],
                        stops: const [0.0, 0.45, 1.0],
                      ),
                    ),
                  ),
                ),
              Padding(padding: padding, child: child),
              // Subtle right fore-edge bevel & outer hardcover perimeter rim.
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    gradient: spine
                        ? null
                        : LinearGradient(
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                            colors: [
                              Colors.transparent,
                              Colors.transparent,
                              Colors.black.withValues(alpha: .16),
                            ],
                            stops: const [0.0, 0.96, 1.0],
                          ),
                    border: Border.all(color: borderColor, width: .6),
                  ),
                ),
              ),
              // Soft top inner specular rim highlight.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: spine ? .9 : .8,
                child: IgnorePointer(
                  child: ColoredBox(
                    color: Colors.white.withValues(
                      alpha: spine ? (dark ? .13 : .11) : (dark ? .11 : .08),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
