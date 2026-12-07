import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'app_interactions.dart';
import 'app_ui.dart';
import 'cover_thumbnail_cache.dart';
import 'app_search_field.dart';
import 'archive_carousel.dart';
import 'book_collection_layout.dart';
import 'book_collection_grid.dart';
import 'book_scroll_anchor.dart';
import 'book_collection_view_options.dart';
import 'book_collection_region_toolbar.dart';
import 'book_shelf_content_preferences.dart';
import 'book_grid_density.dart';
import 'book_categories.dart';
import 'book_documents.dart';
import 'book_sync.dart';
import 'catalog.dart';
import 'cloud_sources.dart';
import 'dock_layout.dart';
import 'glass_choices.dart';
import 'library_state.dart';
import 'library_toolbar.dart';
import 'library_reflow.dart';
import 'local_books.dart';
import 'local_book_importer.dart';
import 'local_library_preferences.dart';
import 'local_series_editor.dart';
import 'local_book_removal.dart';
import 'local_book_batch_page.dart';
import 'pages.dart' show NovelRow;
import 'ui_notifiers.dart';

export 'cloud_book_sync_panel.dart' show CloudBookSyncPanel;

// A single-factor profile baseline; ordinary builds retain the toolbar paint.
Widget _localToolbarPaint(Widget child) =>
    const bool.fromEnvironment(
      'LOCAL_TOOLBAR_REPAINT_BOUNDARY',
      defaultValue: true,
    )
    ? RepaintBoundary(child: child)
    : child;

// Dense rows use a painted action: tablet profiling found that per-row live
// refraction dominates scrolling. Keep the old surface as a diagnostic baseline.
const _localRowGlassAction = bool.fromEnvironment(
  'LOCAL_ROW_GLASS_ACTION',
  defaultValue: false,
);

class LocalLibraryController extends ChangeNotifier {
  void Function(BuildContext)? importMenu;
  VoidCallback? search, refresh;
  bool importing = false;
  void changed() => notifyListeners();
}

Widget _localLibraryHeader(
  BuildContext context,
  LocalLibraryController? controller, {
  bool back = false,
  ValueListenable<bool>? actionsHidden,
  bool reduceMotion = false,
}) {
  Widget wrapAction(
    Widget action, {
    Duration hideDelay = Duration.zero,
    Duration showDelay = Duration.zero,
  }) => actionsHidden == null
      ? action
      : ScrollHideGlassAction(
          hidden: actionsHidden,
          hideDelay: hideDelay,
          showDelay: showDelay,
          reduceMotion: reduceMotion,
          child: action,
        );

  Widget header() => Row(
    children: [
      if (back)
        GlassIconButton(
          icon: CupertinoIcons.back,
          label: '返回',
          onPressed: () => Navigator.pop(context),
        ),
      const Expanded(
        child: ArchiveMasthead(title: '本地', code: '03 / LOCAL ARCHIVE'),
      ),
      wrapAction(
        GlassMenuAnchor(
          child: Builder(
            builder: (anchor) => GlassIconButton(
              key: const ValueKey('local-import-book'),
              icon: CupertinoIcons.arrow_down_doc,
              label: '本地书籍操作',
              onPressed: controller?.importMenu == null
                  ? null
                  : () => controller!.importMenu!(anchor),
            ),
          ),
        ),
        hideDelay: const Duration(milliseconds: 38),
        showDelay: Duration.zero,
      ),
      const SizedBox(width: 10),
      wrapAction(
        GlassIconButton(
          key: const ValueKey('local-search'),
          icon: CupertinoIcons.search,
          label: '搜索本地书籍',
          onPressed: controller?.search,
        ),
        hideDelay: Duration.zero,
        showDelay: const Duration(milliseconds: 38),
      ),
    ],
  );
  return controller == null
      ? header()
      : AnimatedBuilder(animation: controller, builder: (_, _) => header());
}

class LocalLibraryPage extends StatefulWidget {
  const LocalLibraryPage({
    super.key,
    required this.books,
    required this.state,
    required this.onOpen,
    this.onOpenWithCover,
    this.showHeader = true,
    this.compactMainPageControls = false,
    this.controller,
    this.documents,
    this.cloudSettings,
    this.onSearch,
    this.headerActionsHidden,
  });
  final LocalBookStore books;
  final LibraryState state;
  final void Function(BuildContext, Novel) onOpen;
  final void Function(BuildContext, Novel, Object)? onOpenWithCover;
  final bool showHeader;
  final bool compactMainPageControls;
  final LocalLibraryController? controller;
  final BookDocuments? documents;
  final CloudSourceSettings? cloudSettings;
  final VoidCallback? onSearch;
  final ValueListenable<bool>? headerActionsHidden;

  Widget buildHeader(BuildContext context) => _localLibraryHeader(
    context,
    controller,
    back: showHeader,
    actionsHidden: headerActionsHidden,
    reduceMotion: state.reduceMotion,
  );

  @override
  State<LocalLibraryPage> createState() => _LocalLibraryPageState();
}

class _LocalLibraryPageState extends State<LocalLibraryPage>
    with WidgetsBindingObserver {
  late final _documents = widget.documents ?? BookDocuments();
  late final _controller = widget.controller ?? LocalLibraryController();
  late final VoidCallback _reloadCallback = _reload;
  late final void Function(BuildContext) _importMenuCallback = _importMenu;
  late VoidCallback _searchCallback = widget.onSearch ?? _toggleSearch;
  late final _cloudSources = widget.cloudSettings ?? CloudSourceSettings();
  late final _importer = LocalBookImporter(
    books: widget.books,
    library: widget.state,
    documents: _documents,
    cloudSettings: _cloudSources,
  );
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'local-library-search');
  bool _searchOpen = false;
  BookSync? _sync;
  LocalLibraryPreferences? _organization;
  final _gridViewport = ValueNotifier<BookGridViewport?>(null);
  final _scrollAnchor = BookScrollAnchor();
  bool _pendingResumeScan = false;
  String? _error;
  bool _importing = false;
  (int, int)? _importProgress;
  bool? _routeCurrent;
  bool _scanActive = false;
  int? _activeHeroBookId;
  Timer? _coverPrewarmTimer;
  int _coverPrewarmEpoch = 0;
  bool _coverPrewarmRunning = false;
  Object? _lastPrewarmGeometryKey;
  Object? _prewarmSessionKey;
  Object? _prewarmCompletedKey;
  int _prewarmMetaCursor = 0;
  int _prewarmCoverCursor = 0;
  final _prewarmedCoverKeys = <Object>{};
  late final _bookChanges = Listenable.merge([
    widget.books,
    widget.state.historyChanges,
    widget.state.shelfViewChanges,
  ]);
  Listenable? _viewChanges;
  List<Novel>? _visibleBooks;
  List<int>? _visibleBookIds;
  String? _visibleQuery;
  List<Novel>? _membershipBooks;
  List<Novel>? _shelfBooks;
  Map<String, String>? _shelfCategories;

  void _invalidateBooks() {
    _visibleBooks = null;
    _visibleBookIds = null;
    _membershipBooks = null;
    _shelfBooks = null;
    _shelfCategories = null;
    _prewarmCompletedKey = null;
    _scheduleCoverPrewarm();
  }

  void _scheduleCoverPrewarm({
    Duration delay = const Duration(milliseconds: 250),
  }) {
    _coverPrewarmTimer?.cancel();
    _coverPrewarmTimer = Timer(delay, _startCoverPrewarm);
  }

  void _startCoverPrewarm() {
    if (!mounted ||
        _coverPrewarmRunning ||
        CoverThumbnailCache.scrolling ||
        _organization == null) {
      return;
    }
    final organization = _organization!;
    final books = _filteredBooks(organization);
    if (books.isEmpty) return;
    final grid = organization.viewMode.isGrid;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final fontFamily = DefaultTextStyle.of(context).style.fontFamily;
    final textScaler = MediaQuery.textScalerOf(context);
    final locale =
        Localizations.maybeLocaleOf(context) ?? const Locale('zh', 'CN');
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final double coverWidth;
    final double coverHeight;
    if (grid) {
      final viewport = _gridViewport.value;
      if (viewport != null) {
        final geometry = viewport.resolve(organization.gridDensity);
        if (geometry.fixed) {
          coverWidth = geometry.coverWidth;
          coverHeight = geometry.coverHeight;
        } else {
          final columns = BookCollectionLayout.gridColumnsFor(viewport.width);
          coverWidth =
              ((viewport.width - (columns - 1) * BookCollectionLayout.gridGap) /
                      columns)
                  .clamp(48.0, 240.0);
          coverHeight = coverWidth / BookCollectionLayout.gridCoverAspectRatio;
        }
      } else {
        final width = (MediaQuery.sizeOf(context).width - 48).clamp(
          120.0,
          1200.0,
        );
        final columns = BookCollectionLayout.gridColumnsFor(width);
        coverWidth =
            ((width - (columns - 1) * BookCollectionLayout.gridGap) / columns)
                .clamp(48.0, 240.0);
        coverHeight = coverWidth / BookCollectionLayout.gridCoverAspectRatio;
      }
    } else {
      coverWidth = 56.0;
      coverHeight = 76.0;
    }
    final decodeRatio = novelCoverEffectivePixelRatio(coverWidth, dpr);
    final geometryKey = (
      grid,
      (coverWidth * 2).round(),
      (coverHeight * 2).round(),
      dark,
      locale.toLanguageTag(),
      organization.gridDensity.value,
    );
    final sessionKey = (
      geometryKey,
      books.length,
      books.first.id,
      books.last.id,
    );
    _lastPrewarmGeometryKey = geometryKey;
    if (_prewarmCompletedKey == sessionKey) return;
    if (_prewarmSessionKey != sessionKey) {
      _prewarmSessionKey = sessionKey;
      _prewarmMetaCursor = 0;
      _prewarmCoverCursor = 0;
    }
    final metaCandidates = books.take(72).toList(growable: false);
    final coverCandidates = books.take(36).toList(growable: false);
    final epoch = ++_coverPrewarmEpoch;
    _coverPrewarmRunning = true;
    unawaited(() async {
      try {
        // Ensure persisted WebP thumbnail & glow indexes finished loading
        // before checking disk hits so cold starts never re-bake existing
        // TXT covers.
        await CoverThumbnailCache.warmGlowColors().catchError((Object _) {});
        if (!mounted ||
            _coverPrewarmEpoch != epoch ||
            CoverThumbnailCache.scrolling) {
          return;
        }
        // Phase 1: pre-shape title & progress ui.Paragraphs for the initial
        // shelf viewport + next few screens in tiny frame-friendly chunks.
        if (grid) {
          for (var i = _prewarmMetaCursor; i < metaCandidates.length; i++) {
            if (!mounted ||
                _coverPrewarmEpoch != epoch ||
                CoverThumbnailCache.scrolling) {
              return;
            }
            final book = metaCandidates[i];
            BookGridTile.prewarmMeta(
              title: book.title,
              progress: _gridProgress(book),
              width: coverWidth,
              textColor: colors.onSurface,
              mutedColor: colors.onSurfaceVariant,
              fontFamily: fontFamily,
              textScaler: textScaler,
              locale: locale,
            );
            _prewarmMetaCursor = i + 1;
            if ((i + 1) % 6 == 0) {
              await Future<void>.delayed(const Duration(milliseconds: 16));
            }
          }
        }
        // Phase 2: gently pre-decode up to 36 head-of-shelf covers within a
        // conservative 64 MiB RAM guardrail so we never trigger OS memory
        // pressure or evict tiles from lower down the shelf.
        const maxWarmCacheBytes = 64 * 1024 * 1024;
        for (var i = _prewarmCoverCursor; i < coverCandidates.length; i++) {
          if (!mounted ||
              _coverPrewarmEpoch != epoch ||
              CoverThumbnailCache.scrolling) {
            return;
          }
          if (PaintingBinding.instance.imageCache.currentSizeBytes >=
              maxWarmCacheBytes) {
            _prewarmCompletedKey = sessionKey;
            return;
          }
          final book = coverCandidates[i];
          _prewarmCoverCursor = i + 1;
          final url = book.coverUrl;
          if (url == null) {
            final warmed = await NovelCover.prewarmTypographicCover(
              book,
              width: coverWidth,
              height: coverHeight,
              dark: dark,
              pixelRatio: decodeRatio,
              locale: locale,
            );
            if (!warmed) continue;
            if (!mounted ||
                _coverPrewarmEpoch != epoch ||
                CoverThumbnailCache.scrolling) {
              return;
            }
            await Future<void>.delayed(const Duration(milliseconds: 24));
            continue;
          }
          final provider = novelCoverImageProvider(
            book,
            width: coverWidth,
            pixelRatio: decodeRatio,
          );
          if (provider == null) continue;
          final status = PaintingBinding.instance.imageCache.statusForKey(
            provider,
          );
          if (status.keepAlive || status.live) {
            _prewarmedCoverKeys.add(provider);
            continue;
          }
          if (_prewarmedCoverKeys.contains(provider)) continue;
          try {
            await precacheImage(provider, context, onError: (_, _) {});
            _prewarmedCoverKeys.add(provider);
          } catch (_) {}
          if (!mounted ||
              _coverPrewarmEpoch != epoch ||
              CoverThumbnailCache.scrolling) {
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 24));
        }
        if (mounted && _coverPrewarmEpoch == epoch) {
          _prewarmCompletedKey = sessionKey;
        }
      } finally {
        if (_coverPrewarmEpoch == epoch) {
          _coverPrewarmRunning = false;
        }
      }
    }());
  }

  List<Novel> _localMembership() => _membershipBooks ??= widget.books.books
      .where((book) => widget.state.localBookVisible(book.id))
      .toList(growable: false);

  Map<String, String> _shelfCategoryOptions(
    LocalLibraryPreferences organization,
  ) {
    if (_shelfCategories != null) return _shelfCategories!;
    final categories = {
      LocalLibraryPreferences.all: '全部书籍',
      LocalLibraryPreferences.unfiled: '未分类',
      ...organization.groups,
      for (final author
          in (_localMembership()
              .map((book) => LocalLibraryPreferences.authorName(book.author))
              .toSet()
              .toList()
            ..sort()))
        LocalLibraryPreferences.authorCategory(author): '作者 · $author',
    };
    final selected = organization.shelfContent.category;
    final selectedAuthor = LocalLibraryPreferences.categoryAuthor(selected);
    if (selectedAuthor != null && !categories.containsKey(selected)) {
      categories[selected] = '作者 · $selectedAuthor（暂无匹配）';
    }
    return _shelfCategories = categories;
  }

  String _shelfCategory(LocalLibraryPreferences organization) {
    final requested = organization.shelfContent.category;
    // An author is a query, not a named category that can be deleted. Keep its
    // condition when no visible book matches instead of broadening to all books.
    if (LocalLibraryPreferences.categoryAuthor(requested) != null) {
      return requested;
    }
    return _shelfCategoryOptions(organization).containsKey(requested)
        ? requested
        : LocalLibraryPreferences.all;
  }

  List<Novel> _featuredBooks(
    LocalLibraryPreferences? organization,
    List<Novel> collection,
  ) {
    if (organization == null) return const [];
    final preferences = organization.shelfContent;
    if (preferences.followCollection) return collection;
    if (_shelfBooks != null) return _shelfBooks!;
    final category = _shelfCategory(organization);
    final result = _localMembership().where((book) {
      if (!organization.matchesCategory(book, category)) return false;
      return switch (preferences.readingFilter) {
        'recent' => widget.state.hasRead(book.id),
        'unread' => !widget.state.hasRead(book.id),
        'reading' =>
          widget.state.hasRead(book.id) && !widget.state.finishedReading(book),
        'finished' => widget.state.finishedReading(book),
        _ => true,
      };
    }).toList();
    // The independent shelf shares membership, not the index's active query or
    // category. Resolve sort keys once and retain this projection until data changes.
    if (preferences.sort != BookShelfContentSort.original) {
      final readTimes = preferences.sort == BookShelfContentSort.recentRead
          ? {
              for (final book in result)
                book.id: widget.state.lastReadAt(book.id),
            }
          : const <int, int>{};
      final addedTimes = preferences.sort == BookShelfContentSort.recentAdded
          ? {
              for (final book in result)
                book.id: widget.books.importedAt(book.id),
            }
          : const <int, int>{};
      result.sort((a, b) {
        final order = switch (preferences.sort) {
          BookShelfContentSort.recentRead => readTimes[b.id]!.compareTo(
            readTimes[a.id]!,
          ),
          BookShelfContentSort.recentAdded => addedTimes[b.id]!.compareTo(
            addedTimes[a.id]!,
          ),
          BookShelfContentSort.title => a.title.compareTo(b.title),
          BookShelfContentSort.original => 0,
        };
        return order != 0 ? order : a.title.compareTo(b.title);
      });
    }
    return _shelfBooks = result;
  }

  List<Novel> _filteredBooks(LocalLibraryPreferences? organization) {
    if (organization == null) return const [];
    final query = _search.text;
    if (_visibleBooks != null && _visibleQuery == query) return _visibleBooks!;
    _visibleQuery = query;
    _visibleBookIds = null;
    final addedTimes = <int, int>{};
    final readTimes = <int, int>{};
    // A combined volume may derive its import date from hundreds of originals.
    // Each sort key is read at most once, even when many comparisons tie.
    int addedAt(int id) => addedTimes[id] ??= widget.books.importedAt(id);
    int readAt(int id) =>
        readTimes[id] ??= widget.state.positionFor(id)?.updatedAt ?? 0;
    return _visibleBooks = organization
        .filter(
          _localMembership(),
          query: query,
          addedAt: addedAt,
          readAt: readAt,
        )
        .where(
          (book) => switch (organization.readingFilter) {
            'unread' => !widget.state.hasRead(book.id),
            'reading' =>
              widget.state.hasRead(book.id) &&
                  !widget.state.finishedReading(book),
            'finished' => widget.state.finishedReading(book),
            _ => true,
          },
        )
        .toList(growable: false);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller
      ..refresh = _reloadCallback
      ..search = _searchCallback
      ..importMenu = _importMenuCallback;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _controller.changed();
        _scheduleCoverPrewarm();
      }
    });
    _importer.addListener(_importChanged);
    // Keep data invalidation cheap even while this retained tab is offstage.
    // Import progress, keyboard and viewport changes reuse the ordered books.
    _bookChanges.addListener(_invalidateBooks);
    _load();
  }

  @override
  void didUpdateWidget(LocalLibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onSearch != widget.onSearch) {
      final previous = _searchCallback;
      _searchCallback = widget.onSearch ?? _toggleSearch;
      if (_controller.search == previous || _controller.search == null) {
        _controller
          ..search = _searchCallback
          ..changed();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    final scroll = PrimaryScrollController.maybeOf(context);
    _scrollAnchor.onLifecycleState(state, controller: scroll);
    if (state == AppLifecycleState.resumed) {
      // Defer resume folder scanning while scrolled down so returning from
      // multitasking never flashes an import banner or shifts visible books.
      if (_scrollAnchor.currentPixels > 48) {
        _pendingResumeScan = true;
      } else {
        _pendingResumeScan = false;
        _importer.scanOnEntry(context, resumed: true);
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context);
    final scanActive = current != false && TickerMode.valuesOf(context).enabled;
    if (scanActive && !_scanActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _importer.scanOnEntry(context);
      });
    }
    _scanActive = scanActive;
    if (current == true && _routeCurrent == false) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true) {
          _reload(force: false);
        }
      });
    }
    _routeCurrent = current;
  }

  void _toggleSearch() {
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) {
        _searchFocus.unfocus();
        _search.clear();
      }
    });
    if (_searchOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _searchOpen &&
            _searchFocus.canRequestFocus &&
            ModalRoute.isCurrentOf(context) != false) {
          _searchFocus.requestFocus();
        }
      });
    }
  }

  Future<void> _importMenu(BuildContext anchor) async {
    _searchFocus.unfocus();
    await _importer.showMenu(
      anchor,
      sync: _sync,
      onBatch: () => openLocalBookBatch(
        context,
        books: widget.books,
        library: widget.state,
      ),
    );
    if (mounted) _reload();
  }

  void _importChanged() {
    if (!mounted) return;
    setState(() {
      _importing = _importer.busy;
      _importProgress = _importer.progress;
      _error = _importer.error;
    });
    _controller
      ..importing = _importing
      ..importMenu = _importing ? null : _importMenuCallback
      ..changed();
  }

  Future<void> _load({bool retry = false}) async {
    try {
      final organization = widget.state.organization;
      final prefs = organization.preferences;
      if (_organization != organization) {
        _organization?.removeListener(_invalidateBooks);
        organization.addListener(_invalidateBooks);
      }
      final sync = BookSync(
        books: widget.books,
        state: widget.state,
        preferences: prefs,
        documents: _documents,
        organization: organization,
        cloudSources: _cloudSources,
      );
      if (retry && mounted) {
        setState(() {
          _error = null;
          _invalidateBooks();
          _organization = organization;
          _viewChanges = Listenable.merge([_bookChanges, organization]);
          _sync = sync;
        });
      } else {
        _error = null;
        _organization = organization;
        _viewChanges = Listenable.merge([_bookChanges, organization]);
        _sync = sync;
      }
      await Future.wait([sync.load(), _cloudSources.load()]);
      if (mounted) _scheduleCoverPrewarm();
    } catch (_) {
      if (mounted) setState(() => _error = '本地书库设置读取失败，请重试');
    }
  }

  void _reload({bool force = true}) {
    try {
      final changed = _organization?.refresh() ?? false;
      if (mounted && (force || changed)) setState(() {});
    } catch (_) {
      if (mounted) setState(() => _error = '本地分类读取失败，请重试');
    }
  }

  Future<void> _save(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) {
        showNovelFeedback(
          context,
          e is FormatException ? e.message : '设置保存失败，请重试',
        );
      }
    }
  }

  Future<void> _volumes(Novel book, {bool suggested = false}) async {
    final result = await pushNovelPage<LocalSeriesEditResult>(
      context,
      LocalSeriesEditor(
        book: book,
        books: widget.books,
        library: widget.state,
        suggested: suggested,
      ),
      reduceMotion: widget.state.reduceMotion,
    );
    if (!mounted || result == null) return;
    _organization?.refresh();
    showNovelFeedback(
      context,
      result.dissolved
          ? '已恢复为独立书籍'
          : '已保存《${widget.books.book(result.bookId!)!.title}》的分卷',
    );
  }

  Future<void> _remove(Novel book) async {
    await _save(() async {
      await chooseLocalBookRemoval(
        context,
        book: book,
        books: widget.books,
        library: widget.state,
      );
    });
  }

  Future<void> _bookMenu(Novel book) async {
    final organization = _organization!;
    final currentCategory = organization.groupOf(book.id);
    final seriesLabel = widget.books.seriesFor(book.id) == null
        ? '合并分卷'
        : '管理分卷';
    final value = await showJellySheet<String>(
      context: context,
      reduceMotion: widget.state.reduceMotion,
      builder: (sheet) {
        Widget action(
          String value,
          String label,
          IconData icon, {
          bool destructive = false,
        }) {
          final color = destructive ? Theme.of(sheet).colorScheme.error : null;
          return GlassTextButton(
            key: ValueKey('local-book-action-$value'),
            onPressed: () => Navigator.pop(sheet, value),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ArchiveIcon(icon, size: 18, color: color),
                const SizedBox(width: 8),
                Flexible(
                  child: AppText(label, style: TextStyle(color: color)),
                ),
              ],
            ),
          );
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ArchiveSection(title: book.title, code: 'LOCAL / ORGANIZE'),
              GlassChoiceGroup<String>(
                name: 'local-book-category',
                label: '移至分类',
                value: currentCategory,
                options: {
                  LocalLibraryPreferences.unfiled: '未分类',
                  ...organization.groups,
                },
                leading: (category) => ArchiveIcon(
                  category == currentCategory
                      ? CupertinoIcons.check_mark
                      : CupertinoIcons.folder,
                  size: 16,
                ),
                onChanged: (category) => Navigator.pop(sheet, category),
              ),
              const SizedBox(height: 20),
              Divider(height: 1, color: Theme.of(sheet).dividerColor),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: action(
                      '_series',
                      seriesLabel,
                      CupertinoIcons.rectangle_stack,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: action(
                      '_batch',
                      '批量选择',
                      CupertinoIcons.checkmark_circle,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              action(
                '_delete',
                '移除书籍',
                CupertinoIcons.trash,
                destructive: true,
              ),
            ],
          ),
        );
      },
    );
    if (!mounted || value == null) return;
    if (value == '_series') {
      await _volumes(book);
    } else if (value == '_delete') {
      await _remove(book);
    } else if (value == '_batch') {
      await openLocalBookBatch(
        context,
        books: widget.books,
        library: widget.state,
        selected: {book.id},
      );
    } else {
      await _save(() => organization.assign(book.id, value));
    }
  }

  Future<void> _categories() => showBookCategories(
    context,
    _organization!,
    books: widget.books.books.where(
      (book) => widget.state.localBookVisible(book.id),
    ),
    reduceMotion: widget.state.reduceMotion,
  );

  Future<void> _display({
    BookCollectionViewTarget target = BookCollectionViewTarget.all,
  }) async {
    final organization = _organization!;
    final layout = await showJellySheet<bool>(
      context: context,
      reduceMotion: widget.state.reduceMotion,
      heightFactor: .82,
      builder: (_) => AnimatedBuilder(
        animation: Listenable.merge([organization, _gridViewport]),
        builder: (context, _) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: BookCollectionViewOptions(
            target: target,
            mode: organization.viewMode,
            onModeChanged: (mode) =>
                _save(() => organization.setViewMode(mode)),
            gridDensity: organization.gridDensity,
            shelfPreferences: organization.shelfPreferences,
            shelfContent: organization.shelfContent,
            shelfCategoryOptions: _shelfCategoryOptions(organization),
            shelfSortOptions: const {
              BookShelfContentSort.original: '原始顺序',
              BookShelfContentSort.recentRead: '最近阅读',
              BookShelfContentSort.recentAdded: '最近导入',
              BookShelfContentSort.title: '书名',
            },
            shelfContentHint: '上方立体书架可独立展示本地分类与阅读状态；下方仍按页面筛选。',
            reduceMotion: widget.state.reduceMotion,
            onShelfPreferencesChanged: (preferences) =>
                _save(() => organization.setShelfPreferences(preferences)),
            gridViewport: _gridViewport.value,
            onGridDensityChanged: (density) =>
                _save(() => organization.setGridDensity(density)),
            onShowLayoutOptions: target == BookCollectionViewTarget.all
                ? null
                : () => Navigator.pop(context, true),
          ),
        ),
      ),
    );
    if (mounted && layout == true) await _display();
  }

  Future<void> _shelfFilters() => showJellySheet<void>(
    context: context,
    reduceMotion: widget.state.reduceMotion,
    heightFactor: .82,
    builder: (_) => AnimatedBuilder(
      animation: _organization!,
      builder: (context, _) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: BookShelfContentOptions(
          value: _organization!.shelfContent,
          categoryOptions: _shelfCategoryOptions(_organization!),
          sortOptions: const {
            BookShelfContentSort.original: '原始顺序',
            BookShelfContentSort.recentRead: '最近阅读',
            BookShelfContentSort.recentAdded: '最近导入',
            BookShelfContentSort.title: '书名',
          },
          reduceMotion: widget.state.reduceMotion,
          onChanged: (value) =>
              _save(() => _organization!.setShelfContent(value)),
        ),
      ),
    ),
  );

  Future<void> _chooseShelfCategory() async {
    final organization = _organization!;
    final category = await chooseBookCollectionRegionCategory(
      context,
      options: _shelfCategoryOptions(organization),
      selected: organization.shelfContent.followCollection
          ? organization.selected
          : _shelfCategory(organization),
      reduceMotion: widget.state.reduceMotion,
    );
    if (category != null && mounted) {
      await _save(
        () => organization.setShelfContent(
          organization.shelfContent.copyWith(
            followCollection: false,
            category: category,
          ),
        ),
      );
    }
  }

  Widget _collectionToolbar(
    LocalLibraryPreferences? organization,
    int count, {
    bool region = false,
  }) {
    final category = organization?.nameOf(organization.selected) ?? '全部书籍';
    if (region) {
      return BookCollectionRegionToolbar(
        key: const ValueKey('local-collection-region-toolbar'),
        title: '本地书籍',
        category: category,
        count: count,
        loading: organization == null,
        activeFilters: organization?.readingFilter == 'all' ? 0 : 1,
        categoryKey: const ValueKey('local-category'),
        filterKey: const ValueKey('local-filter'),
        viewKey: const ValueKey('local-display'),
        onCategory: organization == null ? null : _categories,
        onFilter: organization == null ? null : _filters,
        onView: organization == null
            ? null
            : () => _display(target: BookCollectionViewTarget.collection),
      );
    }
    return LibraryToolbar(
      categoryKey: const ValueKey('local-category'),
      optionsKey: const ValueKey('local-filter'),
      viewKey: const ValueKey('local-display'),
      category: category,
      count: count,
      loading: organization == null,
      activeFilters: organization?.readingFilter == 'all' ? 0 : 1,
      onCategory: organization == null ? null : _categories,
      onOptions: organization == null ? null : _filters,
      onView: organization == null ? null : () => _display(),
    );
  }

  Widget _searchField() => AnimatedOptionSection(
    expanded: _searchOpen,
    child: Padding(
      padding: const EdgeInsets.only(top: 14),
      child: AppSearchField(
        controller: _search,
        focusNode: _searchFocus,
        hint: '搜索本地书名、作者',
        onChanged: (_) => setState(() {}),
      ),
    ),
  );

  Widget _shelfToolbar(LocalLibraryPreferences organization, int count) =>
      BookCollectionRegionToolbar(
        key: const ValueKey('local-shelf-region-heading'),
        title: '立体书架',
        category: organization.shelfContent.followCollection
            ? organization.nameOf(organization.selected)
            : organization.nameOf(_shelfCategory(organization)),
        count: count,
        categoryKey: const ValueKey('local-shelf-category'),
        filterKey: const ValueKey('local-shelf-filter'),
        viewKey: const ValueKey('local-shelf-display'),
        onCategory: _chooseShelfCategory,
        onFilter: _shelfFilters,
        onView: () => _display(target: BookCollectionViewTarget.shelf),
      );

  Future<void> _filters() async {
    final organization = _organization!;
    await showJellySheet<void>(
      context: context,
      reduceMotion: widget.state.reduceMotion,
      heightFactor: .72,
      builder: (_) => AnimatedBuilder(
        animation: organization,
        builder: (_, _) => LibraryViewOptions(
          showView: false,
          shelf: organization.viewMode.hasShelf,
          reading: organization.readingFilter,
          sort: organization.sort.name,
          onView: (v) => _save(
            () => organization.setView(
              v ? LocalLibraryView.shelf : LocalLibraryView.list,
            ),
          ),
          onReading: (v) => _save(() => organization.setReadingFilter(v)),
          onSort: (v) => _save(
            () => organization.setSort(LocalLibrarySort.values.byName(v)),
          ),
        ),
      ),
    );
  }

  void _open(Novel book, Object tag) {
    if (widget.onOpenWithCover case final open?) {
      if (_activeHeroBookId != book.id) {
        setState(() => _activeHeroBookId = book.id);
      }
      open(context, book, tag);
    } else {
      widget.onOpen(context, book);
    }
  }

  String _gridProgress(Novel book) => !widget.state.hasRead(book.id)
      ? '未读'
      : widget.state.finishedReading(book)
      ? '已读完'
      : (book.chapters.isNotEmpty || book.chapterCount > 0)
      ? '${widget.state.chapterForNovel(book) + 1}/${book.chapters.isNotEmpty ? book.chapters.length : book.chapterCount}'
      : '第 ${widget.state.chapterFor(book.id) + 1} 章';

  @override
  void dispose() {
    _coverPrewarmEpoch++;
    _coverPrewarmTimer?.cancel();
    _prewarmedCoverKeys.clear();
    WidgetsBinding.instance.removeObserver(this);
    if (_controller.importMenu == _importMenuCallback) {
      _controller.importMenu = null;
    }
    if (_controller.search == _searchCallback) {
      _controller.search = null;
    }
    if (_controller.refresh == _reloadCallback) {
      _controller.refresh = null;
    }
    if (widget.controller == null) _controller.dispose();
    _sync?.dispose();
    _importer.removeListener(_importChanged);
    _importer.dispose();
    _bookChanges.removeListener(_invalidateBooks);
    _organization?.removeListener(_invalidateBooks);
    if (widget.cloudSettings == null) _cloudSources.dispose();
    _search.dispose();
    _gridViewport.dispose();
    _scrollAnchor.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Widget _header(BuildContext context) =>
      _localLibraryHeader(context, _controller, back: true);
  @override
  Widget build(BuildContext context) {
    final organization = _organization;
    final body = CoverScrollWorkGuard(
      child: GlassHeaderLayout(
        showHeader: widget.showHeader,
        header: _header(context),
        body: CompactMainPageControls(
          enabled: widget.compactMainPageControls,
          child: ActiveListenableBuilder(
            listenable: _viewChanges ?? _bookChanges,
            builder: (context) {
              final books = _filteredBooks(organization);
              final featured = organization?.viewMode.hasShelf == true
                  ? _featuredBooks(organization, books)
                  : const <Novel>[];
              final shelf = organization?.showsShelf(featured.length) == true;
              final mixed = organization?.viewMode.hasShelf == true;
              final grid = organization?.viewMode.isGrid == true;
              final independent =
                  organization?.viewMode.hasShelf == true &&
                  organization?.shelfContent.followCollection == false;
              // A carousel is a featured view, not a replacement for the index.
              // Every filtered book remains reachable in the same complete list.
              final rows = books;
              final rowIds = _visibleBookIds ??= [
                for (final b in rows) b.id,
              ];
              final primaryScroll = PrimaryScrollController.maybeOf(context);
              _scrollAnchor.updateList(
                rowIds,
                scopeKey: (
                  organization?.selected,
                  organization?.readingFilter,
                  organization?.sort,
                  _search.text,
                  grid,
                ),
                controller: primaryScroll,
              );
              return LoadedContentSequence(
                generation: (
                  organization?.selected,
                  organization?.readingFilter,
                  organization?.sort,
                  organization?.shelfContent.record,
                  _search.text,
                  shelf,
                  grid,
                ),
                child: Builder(
                  builder: (seqContext) {
                    final sequenceAnimation =
                        LoadedContentSequence.animationOf(seqContext);
                    return NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    _scrollAnchor.handleScrollNotification(
                      notification,
                      controller: primaryScroll,
                    );
                    if (notification is ScrollStartNotification &&
                        notification.metrics.axis == Axis.vertical) {
                      _coverPrewarmEpoch++;
                      _coverPrewarmTimer?.cancel();
                      _coverPrewarmRunning = false;
                    } else if (notification is ScrollEndNotification &&
                        notification.depth == 0 &&
                        notification.metrics.axis == Axis.vertical &&
                        _prewarmCompletedKey == null &&
                        notification.metrics.pixels <= 200) {
                      _scheduleCoverPrewarm(
                        delay: const Duration(milliseconds: 650),
                      );
                    }
                    if (_pendingResumeScan &&
                        notification is ScrollEndNotification &&
                        notification.depth == 0 &&
                        notification.metrics.axis == Axis.vertical &&
                        notification.metrics.pixels <= 24) {
                      _pendingResumeScan = false;
                      _importer.scanOnEntry(context, resumed: true);
                    }
                    return false;
                  },
                  child: CustomScrollView(
                  key: const PageStorageKey('local-library'),
                  clipBehavior: LibraryReflowScope.clipOf(context),
                  cacheExtent: BookCollectionLayout.cacheExtentFor(
                    MediaQuery.sizeOf(context).width - 48,
                    base: 250,
                    grid: grid,
                    density:
                        organization?.gridDensity ??
                        const BookGridDensity.auto(),
                    textScaler: MediaQuery.textScalerOf(context),
                  ),
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        24,
                        MediaQuery.paddingOf(context).top +
                            FrostedHeader.toolbarHeight +
                            20,
                        24,
                        14,
                      ),
                      sliver: SliverToBoxAdapter(
                        // SliverToBoxAdapter does not retain its child's picture
                        // like SliverList does. Keep the toolbar/labels out of the
                        // scroll repaint path; glass still resolves its transform
                        // and live backdrop when the retained layers composite.
                        child: _localToolbarPaint(
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (mixed)
                                _shelfToolbar(organization!, featured.length)
                              else ...[
                                _collectionToolbar(organization, books.length),
                                _searchField(),
                              ],
                              const SizedBox(height: 14),
                              if (widget.books.books.isEmpty &&
                                  organization != null) ...[
                                const AppText(
                                  '还没有本地书籍，点击右上角导入按钮添加。',
                                  style: TextStyle(height: 1.7),
                                ),
                              ],
                              if (organization == null)
                                BookCollectionSkeleton(
                                  rows: 2,
                                  grid: grid,
                                  gridDensity:
                                      organization?.gridDensity ??
                                      const BookGridDensity.auto(),
                                  label: _importProgress == null
                                      ? '正在整理本地书库'
                                      : '正在导入 ${_importProgress!.$1} / ${_importProgress!.$2} 本',
                                )
                              else if (_importing) ...[
                                AppText(
                                  _importProgress == null
                                      ? '正在导入书籍'
                                      : '正在导入 ${_importProgress!.$1} / ${_importProgress!.$2} 本',
                                  style: const TextStyle(fontSize: 12),
                                ),
                                const SizedBox(
                                  height: 8,
                                  child: RefreshProgress(label: '正在导入书籍'),
                                ),
                              ],
                              if ((_error ?? widget.books.seriesError) !=
                                  null) ...[
                                AppText(
                                  (_error ?? widget.books.seriesError)!,
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                                if (organization == null)
                                  GlassTextButton(
                                    onPressed: () => _load(retry: true),
                                    child: const AppText('重试'),
                                  ),
                              ],
                              if (organization != null &&
                                  books.isEmpty &&
                                  widget.books.books.isNotEmpty &&
                                  !mixed)
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 24),
                                  child: AppText('没有符合条件的书籍，换个分类或关键词试试。'),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (mixed && featured.isEmpty)
                      const SliverPadding(
                        padding: EdgeInsets.fromLTRB(24, 0, 24, 20),
                        sliver: SliverToBoxAdapter(
                          child: AppText('立体书架暂无符合条件的书籍'),
                        ),
                      ),
                    if (mixed && featured.isNotEmpty && !shelf)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
                        sliver: SliverToBoxAdapter(
                          child: AppText(
                            '当前范围共 ${featured.length} 本，达到 ${organization!.shelfPreferences.minimumBooks} 本时显示立体书架。',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                    if (shelf)
                      SliverToBoxAdapter(
                        child: RepaintBoundary(
                          child: ArchiveFileCarousel(
                            key: ValueKey((
                              'local-shelf',
                              independent
                                  ? organization!.shelfContent.record
                                  : (
                                      organization!.selected,
                                      organization.readingFilter,
                                      organization.sort,
                                      _search.text,
                                    ),
                              independent ? _shelfCategory(organization) : null,
                            )),
                            books: featured
                                .take(
                                  organization.shelfPreferences.featuredCount(
                                    featured.length,
                                  ),
                                )
                                .toList(),
                            repeatFill:
                                organization.shelfPreferences.repeatFill,
                            library: widget.state,
                            reduceMotion: widget.state.reduceMotion,
                            animateEntrance: true,
                            chromeHorizontalPadding: 24,
                            onOpen: _open,
                          ),
                        ),
                      ),
                    if (mixed)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
                        sliver: SliverToBoxAdapter(
                          child: _localToolbarPaint(
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _collectionToolbar(
                                  organization,
                                  books.length,
                                  region: true,
                                ),
                                _searchField(),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (mixed && books.isEmpty)
                      const SliverPadding(
                        padding: EdgeInsets.fromLTRB(24, 20, 24, 24),
                        sliver: SliverToBoxAdapter(
                          child: AppText('下方暂无符合条件的书籍，换个分类或关键词试试。'),
                        ),
                      ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      sliver: BookCollectionSliver(
                        shareRowGlass: !grid,
                        grid: grid,
                        gridDensity:
                            organization?.gridDensity ??
                            const BookGridDensity.auto(),
                        gridBottomInset: widget.showHeader
                            ? MediaQuery.paddingOf(context).bottom + 32
                            : DockLayout.scrollPaddingOf(context),
                        onGridViewport: (v) {
                          final changed = _gridViewport.value?.layoutKey != v.layoutKey;
                          _gridViewport.value = v;
                          if (changed && _lastPrewarmGeometryKey != null) {
                            _coverPrewarmEpoch++;
                            _coverPrewarmRunning = false;
                            _prewarmCompletedKey = null;
                            _scheduleCoverPrewarm(
                              delay: const Duration(milliseconds: 250),
                            );
                          }
                        },
                        onCollectionMetrics: (m) => _scrollAnchor.updateMetrics(
                          m,
                          controller: primaryScroll,
                        ),
                        itemCount: rows.length,
                        itemBuilder: (context, index) {
                          final book = rows[index];
                          final tag = ValueKey('local-cover-${book.id}');
                          final heroTag = _activeHeroBookId == book.id
                              ? tag
                              : null;
                          final tile = grid
                              ? BookGridTile(
                                  key: ValueKey('local-grid-book-${book.id}'),
                                  book: book,
                                  coverHeroTag: heroTag,
                                  onTap: () => _open(book, tag),
                                  onMenu: () => _bookMenu(book),
                                  menuLabel: '整理 ${book.title}',
                                  progress: _gridProgress(book),
                                )
                              : NovelRow(
                                  key: ValueKey('local-list-book-${book.id}'),
                                  novel: book,
                                  coverHeroTag: heroTag,
                                  onTap: () => _open(book, tag),
                                  trailing: GlassIconButton(
                                    icon: CupertinoIcons.ellipsis,
                                    label: '整理 ${book.title}',
                                    onPressed: () => _bookMenu(book),
                                    liveGlass: _localRowGlassAction,
                                  ),
                                );
                          final sequenceDone =
                              sequenceAnimation == null ||
                              sequenceAnimation.value >= 1.0;
                          if (sequenceDone) return tile;
                          return LoadedContentItem(
                            key: ValueKey(book.id),
                            index: index,
                            animation: sequenceAnimation,
                            placeholder: grid
                                ? const BookGridSkeleton()
                                : const BookRowSkeleton(),
                            child: tile,
                          );
                        },
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: widget.showHeader
                            ? MediaQuery.paddingOf(context).bottom + 32
                            : DockLayout.scrollPaddingOf(context),
                      ),
                    ),
                  ],
                ),
              );
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
    return widget.showHeader ? Scaffold(body: Atmosphere(child: body)) : body;
  }
}
