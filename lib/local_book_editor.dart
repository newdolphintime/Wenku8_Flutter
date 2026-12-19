import 'dart:math' as math;
import 'dart:ui' as ui show Image;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app_ui.dart';
import 'app_interactions.dart' show pushNovelPage, showNovelFeedback;
import 'catalog.dart';
import 'cover_thumbnail_cache.dart';
import 'glass_choices.dart';
import 'library_state.dart';
import 'local_books.dart';
import 'local_library_preferences.dart';
import 'local_series_editor.dart';
import 'local_book_removal.dart';
import 'book_documents.dart';
import 'local_text_recovery.dart';
import 'local_book_edit_widgets.dart';
import 'local_book_tags_editor.dart';
import 'book_tag_catalog.dart';
import 'local_book_import_warning.dart';
import 'personal_images.dart' show decodePersonalCoverImage;
import 'feature_pages.dart' show FeatureEntry, FeatureError, featurePadding;

enum LocalBookEditResult { saved, hidden, deleted, regrouped }

class LocalBookEditor extends StatefulWidget {
  const LocalBookEditor({
    super.key,
    required this.book,
    required this.books,
    required this.library,
    this.documents,
  });
  final Novel book;
  final LocalBookStore books;
  final LibraryState library;
  final BookDocuments? documents;
  @override
  State<LocalBookEditor> createState() => _LocalBookEditorState();
}

class _LocalBookEditorState extends State<LocalBookEditor> {
  late final _title = TextEditingController(text: widget.book.title),
      _author = TextEditingController(text: widget.book.author);
  late List<String> _tags = normalizeBookTags(widget.book.tags);
  LocalLibraryPreferences? _groups;
  String _group = LocalLibraryPreferences.unfiled;
  bool _busy = false;
  String? _error;
  bool _coverChanged = false;
  Future<void> _chooseCover() async {
    final volumes = widget.books.volumeCoverChoices(widget.book.id);
    if (volumes.isEmpty) return _cover();
    final choice = await showJellySheet<int>(
      context: context,
      reduceMotion: widget.library.reduceMotion,
      heightFactor: .72,
      builder: (sheet) => ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        children: [
          const ArchiveSection(title: '更换封面', code: 'LOCAL / COVER'),
          const SizedBox(height: 16),
          GlassTextButton(
            key: const ValueKey('local-cover-pick-image'),
            onPressed: () => Navigator.pop(sheet, -1),
            child: const AppText('从图片选择'),
          ),
          const SizedBox(height: 16),
          const AppText('使用分卷封面'),
          const SizedBox(height: 12),
          for (final volume in volumes)
            GlassTextButton(
              key: ValueKey('local-cover-volume-${volume.id}'),
              onPressed: () => Navigator.pop(sheet, volume.id),
              child: Row(
                children: [
                  NovelCover(
                    volume,
                    width: 48,
                    height: coverHeightFor(48, novelCoverAspectRatio(volume)),
                  ),
                  const SizedBox(width: 16),
                  Expanded(child: AppText(volume.title)),
                ],
              ),
            ),
        ],
      ),
    );
    if (mounted && choice != null) {
      await _cover(volume: choice == -1 ? null : choice);
    }
  }

  Future<
    ({
      bool overlay,
      bool useLightInk,
      bool textShadow,
      bool showAuthor,
      String displayTitle,
      Rect sourceRect,
      double aspectRatio,
      bool needsBake,
    })?
  >
  _previewCustomCover({
    required ui.Image image,
    required bool autoLightInk,
    required bool defaultOverlay,
    required String initialTitle,
    required String displayAuthor,
    required Locale locale,
  }) {
    // Hand the sheet route its own ref-counted clone so the closing transition
    // can keep painting safely after the caller disposes its handle.
    final sheetImage = image.clone();
    var sheetMounted = false;
    return showJellySheet<
      ({
        bool overlay,
        bool useLightInk,
        bool textShadow,
        bool showAuthor,
        String displayTitle,
        Rect sourceRect,
        double aspectRatio,
        bool needsBake,
      })
    >(
      context: context,
      reduceMotion: widget.library.reduceMotion,
      heightFactor: .90,
      maxWidth: 520,
      builder: (sheet) {
        sheetMounted = true;
        return _CustomCoverComposerSheet(
          image: sheetImage,
          autoLightInk: autoLightInk,
          defaultOverlay: defaultOverlay,
          initialTitle: initialTitle,
          displayAuthor: displayAuthor,
          locale: locale,
        );
      },
    ).whenComplete(() {
      if (!sheetMounted) sheetImage.dispose();
    });
  }

  Future<void> _cover({bool restore = false, int? volume}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final documents = widget.documents ?? BookDocuments();
    late final String feedback;
    try {
      if (restore) {
        await widget.books.restoreCover(widget.book.id);
        feedback = '已恢复默认封面';
      } else if (volume != null) {
        await widget.books.setVolumeCover(widget.book.id, volume);
        feedback = '已更换为分卷封面';
      } else {
        final selected = await documents.pickImage();
        if (selected == null) return;
        ui.Image? decoded;
        try {
          decoded = await decodePersonalCoverImage(selected.path!);
          final initialRatio = clampCoverAspectRatio(
            decoded.height > 0 ? decoded.width / decoded.height : null,
          );
          final initialSrc = _computeCropSourceRect(
            decoded,
            targetRatio: initialRatio,
            zoom: 1.0,
            pan: Offset.zero,
          );
          final autoLightInk = await detectLightCoverTypographyInk(
            decoded,
            sourceRect: initialSrc,
          );
          if (!mounted) return;
          final currentBook = widget.books.book(widget.book.id) ?? widget.book;
          final locale =
              Localizations.maybeLocaleOf(context) ?? const Locale('zh', 'CN');
          final rawTitle = _title.text.trim().isEmpty
              ? currentBook.title
              : _title.text.trim();
          final rawAuthor = _author.text.trim();
          final displayAuthor = ChineseText.convert(rawAuthor, locale);
          final defaultOverlay = !widget.books.hasOriginalCover(widget.book.id);
          final choice = await _previewCustomCover(
            image: decoded,
            autoLightInk: autoLightInk,
            defaultOverlay: defaultOverlay,
            initialTitle: rawTitle,
            displayAuthor: displayAuthor,
            locale: locale,
          );
          if (choice == null || !mounted) return;
          if (choice.needsBake) {
            final baked = await bakeCustomCover(
              image: decoded,
              sourceRect: choice.sourceRect,
              aspectRatio: choice.aspectRatio,
              overlayTypography: choice.overlay,
              useLightInk: choice.useLightInk,
              textShadow: choice.textShadow,
              displayTitle: choice.displayTitle,
              displayAuthor: choice.showAuthor ? displayAuthor : '',
              locale: locale,
            );
            await widget.books.setCoverBytes(widget.book.id, baked);
            feedback = choice.overlay ? '已生成并固化封面' : '已按比例裁剪并保存封面';
          } else {
            await widget.books.setCover(widget.book.id, selected.path!);
            feedback = '封面已更新';
          }
        } finally {
          decoded?.dispose();
          await documents.releaseBooks([selected]);
        }
      }
      _coverChanged = true;
      final book = widget.books.book(widget.book.id)!;
      await widget.library.setShelfMembership(
        book.id,
        widget.library.contains(book.id),
        novel: book,
      );
      if (mounted) {
        showNovelFeedback(context, feedback);
      }
    } catch (e) {
      if (mounted) {
        final message = e is FormatException ? e.message : '封面保存未完成，请重试';
        setState(() => _error = message);
        showNovelFeedback(context, message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _booksChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    widget.books.addListener(_booksChanged);
    CoverThumbnailCache.aspectRatioChanges.addListener(_booksChanged);
    _load();
  }

  @override
  void didUpdateWidget(LocalBookEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.books != widget.books) {
      oldWidget.books.removeListener(_booksChanged);
      widget.books.addListener(_booksChanged);
    }
  }

  Future<void> _load() async {
    try {
      if (!mounted) return;
      final groups = widget.library.organization;
      setState(() {
        _groups = groups;
        _group = groups.groupOf(widget.book.id);
      });
    } catch (_) {
      if (mounted) setState(() => _error = '分类读取失败，请返回后重试');
    }
  }

  @override
  void dispose() {
    widget.books.removeListener(_booksChanged);
    CoverThumbnailCache.aspectRatioChanges.removeListener(_booksChanged);
    _title.dispose();
    _author.dispose();
    super.dispose();
  }

  Future<void> _chooseGroup() async {
    final groups = _groups!;
    final value = await showJellySheet<String>(
      context: context,
      reduceMotion: widget.library.reduceMotion,
      heightFactor: .6,
      builder: (sheet) => ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        children: [
          const ArchiveSection(title: '选择分类', code: 'LOCAL / CATEGORY'),
          const SizedBox(height: 16),
          for (final e in {
            LocalLibraryPreferences.unfiled: '未分类',
            ...groups.groups,
          }.entries)
            GlassTextButton(
              onPressed: () => Navigator.pop(sheet, e.key),
              child: AppText(e.value),
            ),
        ],
      ),
    );
    if (mounted && value != null) setState(() => _group = value);
  }

  Future<void> _save() async {
    if (_busy || _groups == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final groups = _groups!;
      if (_group != LocalLibraryPreferences.unfiled &&
          !groups.groups.containsKey(_group)) {
        throw const FormatException('分类已变化，请重新选择分类');
      }
      final updated = await widget.books.updateMetadata(
        widget.book.id,
        title: _title.text,
        author: _author.text,
        summary: widget.book.summary,
        tags: _tags,
      );
      await groups.assign(updated.id, _group);
      await widget.library.setShelfMembership(
        updated.id,
        widget.library.contains(updated.id),
        novel: updated,
      );
      if (mounted) Navigator.pop(context, LocalBookEditResult.saved);
    } catch (e) {
      if (mounted) {
        final message = e is FormatException ? e.message : '书籍信息保存未完成，请重试';
        setState(() {
          _busy = false;
          _error = message;
        });
        showNovelFeedback(context, message);
      }
    }
  }

  Future<void> _delete() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await chooseLocalBookRemoval(
        context,
        book: widget.book,
        books: widget.books,
        library: widget.library,
      );
      if (!mounted) return;
      if (result == null) {
        setState(() => _busy = false);
        return;
      }
      Navigator.pop(
        context,
        result == LocalBookRemoval.files
            ? LocalBookEditResult.deleted
            : LocalBookEditResult.hidden,
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '删除未完成，请重试';
        });
        showNovelFeedback(context, _error!);
      }
    }
  }

  Future<void> _volumes() async {
    final result = await pushNovelPage<LocalSeriesEditResult>(
      context,
      LocalSeriesEditor(
        book: widget.books.book(widget.book.id) ?? widget.book,
        books: widget.books,
        library: widget.library,
      ),
      reduceMotion: widget.library.reduceMotion,
    );
    if (!mounted || result == null) return;
    Navigator.pop(
      context,
      result.dissolved || result.bookId != widget.book.id
          ? LocalBookEditResult.regrouped
          : LocalBookEditResult.saved,
    );
  }

  void _back() =>
      Navigator.pop(context, _coverChanged ? LocalBookEditResult.saved : null);

  Future<void> _originalFiles() async {
    var refresh = 0;
    await showJellySheet<void>(
      context: context,
      reduceMotion: widget.library.reduceMotion,
      heightFactor: .72,
      builder: (sheet) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final originals = widget.books.linkedOriginals(widget.book.id);
          return ListView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            children: [
              const ArchiveSection(title: '关联原文件', code: 'LOCAL / ORIGINALS'),
              const SizedBox(height: 20),
              if (originals.isEmpty)
                AppText(
                  '当前书籍已保存独立副本，无外部关联原文件。',
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(sheetContext).colorScheme.onSurfaceVariant,
                  ),
                ),
              for (final original in originals)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ContentPanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppText(
                          original.title,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 8),
                        _LinkedOriginalPathView(
                          key: ValueKey('original-path-${original.id}-$refresh'),
                          bookId: original.id,
                          books: widget.books,
                          documents: widget.documents,
                        ),
                        const SizedBox(height: 12),
                        LocalTextRecovery(
                          books: widget.books,
                          bookId: original.id,
                          documents: widget.documents,
                          allowCopy: true,
                          onChanged: () {
                            setSheetState(() => refresh++);
                            if (mounted) setState(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _importIssues() async {
    await showLocalBookImportIssues(
      context,
      book: widget.books.book(widget.book.id) ?? widget.book,
      books: widget.books,
      reduceMotion: widget.library.reduceMotion,
    );
    if (mounted) setState(() {});
  }

  Widget _identity() {
    final book = widget.books.book(widget.book.id) ?? widget.book;
    final series = widget.books.seriesFor(book.id);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        NovelCover(
          book,
          width: 88,
          height: coverHeightFor(88, novelCoverAspectRatio(book)),
          fadeIn: true,
        ),
        const SizedBox(width: 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppText(
                book.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 7),
              AppText(
                '${series == null ? '本地书籍' : '${series.volumes.length} 卷合订本'} · ${book.chapters.length} 章',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  GlassTextButton(
                    key: const ValueKey('local-edit-cover'),
                    compact: true,
                    onPressed: _busy ? null : _chooseCover,
                    child: const AppText('更换封面'),
                  ),
                  if (widget.books.hasCustomCover(widget.book.id))
                    GlassTextButton(
                      key: const ValueKey('local-restore-cover'),
                      compact: true,
                      onPressed: _busy ? null : () => _cover(restore: true),
                      child: const AppText('恢复封面'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _content() {
    final series = widget.books.seriesFor(widget.book.id);
    final linked = widget.books.linkedOriginals(widget.book.id);
    final issues = widget.books.importIssues(widget.book.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _identity(),
        const SizedBox(height: 30),
        const ArchiveSection(title: '书籍信息', code: '01 / PROFILE'),
        const SizedBox(height: 18),
        LocalBookEditField(
          label: '书名',
          controller: _title,
          inputKey: const ValueKey('local-edit-书名'),
          enabled: !_busy,
        ),
        const SizedBox(height: 20),
        LocalBookEditField(
          label: '作者',
          controller: _author,
          inputKey: const ValueKey('local-edit-作者'),
          enabled: !_busy,
        ),
        const SizedBox(height: 20),
        LocalBookTagsEditor(
          value: _tags,
          availableTagsBuilder: () => [
            for (final id in {
              ...widget.library.shelf,
              ...widget.library.readingPositions.keys,
            })
              ...?widget.library.cachedNovel(id)?.tags,
            for (final book in widget.books.books) ...book.tags,
          ],
          enabled: !_busy,
          reduceMotion: widget.library.reduceMotion,
          onChanged: (tags) => setState(() => _tags = tags),
        ),
        const SizedBox(height: 24),
        FeatureEntry(
          key: const ValueKey('local-edit-category'),
          title: '书籍分类',
          subtitle: _groups?.nameOf(_group) ?? '正在读取分类',
          icon: CupertinoIcons.folder,
          onTap: _busy || _groups == null ? null : _chooseGroup,
        ),
        const SizedBox(height: 30),
        const ArchiveSection(title: '本地管理', code: '02 / LIBRARY'),
        const SizedBox(height: 18),
        if (issues.isNotEmpty) ...[
          FeatureEntry(
            key: const ValueKey('local-edit-import-issues'),
            title: '导入问题',
            subtitle:
                '${issues.length} 项 · ${widget.books.shouldShowImportWarning(widget.book.id) ? '查看已发现的问题' : '封面警告已隐藏'}',
            icon: CupertinoIcons.exclamationmark_triangle,
            onTap: _busy ? null : _importIssues,
          ),
          const SizedBox(height: 12),
        ],
        FeatureEntry(
          key: const ValueKey('local-edit-volumes'),
          title: series == null ? '合并分卷' : '管理分卷',
          subtitle: series == null
              ? '将同一作品的多本书合为一本'
              : '${series.volumes.length} 卷 · 排序、改名与移出',
          icon: CupertinoIcons.square_stack,
          onTap: _busy ? null : _volumes,
        ),
        if (linked.isNotEmpty) ...[
          const SizedBox(height: 12),
          FeatureEntry(
            key: const ValueKey('local-edit-originals'),
            title: '关联原文件',
            subtitle: '${linked.length} 个文件 · 重新关联或保存副本',
            icon: CupertinoIcons.link,
            onTap: _busy ? null : _originalFiles,
          ),
        ],
        const SizedBox(height: 20),
        Align(
          alignment: Alignment.centerLeft,
          child: GlassTextButton(
            key: const ValueKey('local-edit-delete'),
            compact: true,
            onPressed: _busy ? null : _delete,
            child: AppText(
              '移除书籍',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ),
        FeatureError(_error),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope<LocalBookEditResult>(
    canPop: !_busy && !_coverChanged,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop && !_busy) Navigator.pop(context, LocalBookEditResult.saved);
    },
    child: LocalBookEditLayout(
      title: '书籍配置',
      code: 'LOCAL / BOOK PROFILE',
      onBack: _busy ? null : _back,
      primaryKey: const ValueKey('local-edit-save'),
      primaryLabel: _busy ? '正在处理' : '保存修改',
      primaryIcon: CupertinoIcons.checkmark,
      onPrimary: _busy || _groups == null ? null : _save,
      secondaryLabel: '取消',
      secondaryIcon: CupertinoIcons.xmark,
      onSecondary: _busy ? null : _back,
      slivers: [
        SliverPadding(
          padding: featurePadding(context).copyWith(bottom: 12),
          sliver: SliverToBoxAdapter(child: _content()),
        ),
      ],
    ),
  );
}

class _LinkedOriginalPathView extends StatefulWidget {
  const _LinkedOriginalPathView({
    super.key,
    required this.bookId,
    required this.books,
    this.documents,
  });

  final int bookId;
  final LocalBookStore books;
  final BookDocuments? documents;

  @override
  State<_LinkedOriginalPathView> createState() =>
      _LinkedOriginalPathViewState();
}

class _LinkedOriginalPathViewState extends State<_LinkedOriginalPathView> {
  late final Future<String?> _pathFuture = widget.books.linkedOriginalPath(
    widget.bookId,
    resolveReference: (widget.documents ?? BookDocuments()).linkedDocumentPath,
  );

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final fileName = widget.books.linkedOriginalName(widget.bookId);
    return FutureBuilder<String?>(
      future: _pathFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return AppText(
            '原文件路径：正在读取…',
            style: TextStyle(fontSize: 12, color: muted, height: 1.45),
          );
        }
        final path = snapshot.data;
        final label = path != null && path.isNotEmpty
            ? path
            : (fileName != null && fileName.isNotEmpty
                  ? '$fileName（未能获取完整路径）'
                  : '未能获取原文件路径');
        return InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: path == null || path.isEmpty
              ? null
              : () async {
                  await Clipboard.setData(ClipboardData(text: path));
                  if (context.mounted) {
                    showNovelFeedback(context, '已复制原文件路径');
                  }
                },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.surfaceContainerHighest.withValues(alpha: .45),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(CupertinoIcons.doc, size: 13, color: muted),
                    const SizedBox(width: 5),
                    Expanded(
                      child: AppText(
                        '原文件路径',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: muted,
                        ),
                      ),
                    ),
                    if (path != null && path.isNotEmpty)
                      AppText(
                        '点击复制',
                        style: TextStyle(
                          fontSize: 11,
                          color: muted.withValues(alpha: .85),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  key: ValueKey('local-original-path-${widget.bookId}'),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: Theme.of(context).colorScheme.onSurface,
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

enum _CoverCropPreset {
  original('原图', null),
  classic('30:41', defaultCoverAspectRatio),
  ratio2x3('2:3', 2 / 3),
  ratio3x4('3:4', 3 / 4),
  square('1:1', 1.0),
  ratio4x3('4:3', 4 / 3);

  const _CoverCropPreset(this.label, this.ratio);
  final String label;
  final double? ratio;
}

({double srcW, double srcH, double maxDx, double maxDy}) _cropBoundsFor(
  ui.Image image, {
  required double targetRatio,
  required double zoom,
}) {
  final iw = image.width.toDouble();
  final ih = image.height.toDouble();
  final imageRatio = iw / ih;
  final double baseW;
  final double baseH;
  if (imageRatio > targetRatio) {
    baseH = ih;
    baseW = ih * targetRatio;
  } else {
    baseW = iw;
    baseH = iw / targetRatio;
  }
  final clampedZoom = zoom.clamp(1.0, 4.0);
  final srcW = baseW / clampedZoom;
  final srcH = baseH / clampedZoom;
  final maxDx = math.max(0.0, (iw - srcW) * 0.5);
  final maxDy = math.max(0.0, (ih - srcH) * 0.5);
  return (srcW: srcW, srcH: srcH, maxDx: maxDx, maxDy: maxDy);
}

Rect _computeCropSourceRect(
  ui.Image image, {
  required double targetRatio,
  required double zoom,
  required Offset pan,
}) {
  final iw = image.width.toDouble();
  final ih = image.height.toDouble();
  final bounds = _cropBoundsFor(image, targetRatio: targetRatio, zoom: zoom);
  final dx = pan.dx.clamp(-bounds.maxDx, bounds.maxDx);
  final dy = pan.dy.clamp(-bounds.maxDy, bounds.maxDy);
  return Rect.fromCenter(
    center: Offset(iw * 0.5 - dx, ih * 0.5 - dy),
    width: bounds.srcW,
    height: bounds.srcH,
  );
}

class _CustomCoverComposerSheet extends StatefulWidget {
  const _CustomCoverComposerSheet({
    required this.image,
    required this.autoLightInk,
    required this.defaultOverlay,
    required this.initialTitle,
    required this.displayAuthor,
    required this.locale,
  });

  final ui.Image image;
  final bool autoLightInk;
  final bool defaultOverlay;
  final String initialTitle;
  final String displayAuthor;
  final Locale locale;

  @override
  State<_CustomCoverComposerSheet> createState() =>
      _CustomCoverComposerSheetState();
}

class _CustomCoverComposerSheetState extends State<_CustomCoverComposerSheet> {
  _CoverCropPreset _preset = _CoverCropPreset.original;
  late bool _overlay = widget.defaultOverlay;
  CoverOverlayInkMode _inkMode = CoverOverlayInkMode.auto;
  late bool _autoLightInk = widget.autoLightInk;
  bool _textShadow = true;
  late bool _showAuthor = widget.displayAuthor.trim().isNotEmpty;
  late final _titleController = TextEditingController(
    text: widget.initialTitle,
  );
  double _zoom = 1.0;
  Offset _pan = Offset.zero;
  double _gestureStartZoom = 1.0;
  Offset _gestureStartPan = Offset.zero;
  Offset _gestureStartFocal = Offset.zero;
  int _activePointers = 0;
  bool get _interacting => _activePointers > 0;
  int _inkTicket = 0;

  double get _naturalRatio => widget.image.height > 0
      ? widget.image.width / widget.image.height
      : defaultCoverAspectRatio;

  double get _targetRatio =>
      clampCoverAspectRatio(_preset.ratio ?? _naturalRatio);

  bool get _naturalClamped =>
      _naturalRatio < minCoverAspectRatio || _naturalRatio > maxCoverAspectRatio;

  bool get _hasCropAdjustment => _zoom > 1.001 || _pan.distance > 0.5;

  bool get _needsBake =>
      _overlay ||
      _preset != _CoverCropPreset.original ||
      _hasCropAdjustment ||
      _naturalClamped;

  Size _previewSize(double ratio) {
    const maxW = 216.0;
    const maxH = 224.0;
    final width = math.min(maxW, maxH * ratio);
    return Size(width, width / ratio);
  }

  Rect get _sourceRect => _computeCropSourceRect(
    widget.image,
    targetRatio: _targetRatio,
    zoom: _zoom,
    pan: _pan,
  );

  void _refreshAutoInk() {
    final ticket = ++_inkTicket;
    final src = _sourceRect;
    detectLightCoverTypographyInk(widget.image, sourceRect: src).then((light) {
      if (mounted && ticket == _inkTicket && light != _autoLightInk) {
        setState(() => _autoLightInk = light);
      }
    });
  }

  void _selectPreset(_CoverCropPreset preset) {
    if (_preset == preset) return;
    setState(() {
      _preset = preset;
      _zoom = 1.0;
      _pan = Offset.zero;
    });
    _refreshAutoInk();
  }

  void _resetCrop() {
    setState(() {
      _zoom = 1.0;
      _pan = Offset.zero;
    });
    _refreshAutoInk();
  }

  void _onScaleStart(ScaleStartDetails details) {
    _gestureStartZoom = _zoom;
    _gestureStartPan = _pan;
    _gestureStartFocal = details.localFocalPoint;
  }

  void _onScaleUpdate(ScaleUpdateDetails details, Size frameSize) {
    final nextZoom = (_gestureStartZoom * details.scale).clamp(1.0, 4.0);
    final startBounds = _cropBoundsFor(
      widget.image,
      targetRatio: _targetRatio,
      zoom: _gestureStartZoom,
    );
    final nextBounds = _cropBoundsFor(
      widget.image,
      targetRatio: _targetRatio,
      zoom: nextZoom,
    );
    final focalDelta = details.localFocalPoint - _gestureStartFocal;
    final frameCenter = Offset(frameSize.width * 0.5, frameSize.height * 0.5);
    final focalOffsetFromCenter = _gestureStartFocal - frameCenter;
    // Keep the image point under the focal center steady while zooming.
    final zoomShiftX =
        focalOffsetFromCenter.dx *
        ((nextBounds.srcW - startBounds.srcW) / frameSize.width);
    final zoomShiftY =
        focalOffsetFromCenter.dy *
        ((nextBounds.srcH - startBounds.srcH) / frameSize.height);
    final rawPan = Offset(
      _gestureStartPan.dx +
          focalDelta.dx * (nextBounds.srcW / frameSize.width) +
          zoomShiftX,
      _gestureStartPan.dy +
          focalDelta.dy * (nextBounds.srcH / frameSize.height) +
          zoomShiftY,
    );
    setState(() {
      _zoom = nextZoom;
      _pan = Offset(
        rawPan.dx.clamp(-nextBounds.maxDx, nextBounds.maxDx),
        rawPan.dy.clamp(-nextBounds.maxDy, nextBounds.maxDy),
      );
    });
  }

  void _onScaleEnd(ScaleEndDetails details) {
    _refreshAutoInk();
  }

  @override
  void dispose() {
    _titleController.dispose();
    widget.image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasAuthor = widget.displayAuthor.trim().isNotEmpty;
    final useLightInk = switch (_inkMode) {
      CoverOverlayInkMode.auto => _autoLightInk,
      CoverOverlayInkMode.light => true,
      CoverOverlayInkMode.dark => false,
    };
    final previewTitle = ChineseText.convert(
      _titleController.text.trim(),
      widget.locale,
    );
    final previewAuthor = _showAuthor ? widget.displayAuthor : '';
    final hintColor = Theme.of(context).colorScheme.onSurfaceVariant;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final ratio = _targetRatio;
    final previewSize = _previewSize(ratio);
    final srcRect = _sourceRect;
    final dimLabel = '${widget.image.width}×${widget.image.height}';
    final presetHint = _preset == _CoverCropPreset.original
        ? (_naturalClamped ? '原图 $dimLabel（已适配展示比例）' : '原图比例 $dimLabel')
        : '原图 $dimLabel · 裁剪比例 ${_preset.label}';
    return ListView(
      physics: _interacting ? const NeverScrollableScrollPhysics() : null,
      padding: EdgeInsets.fromLTRB(24, 8, 24, 24 + keyboardInset),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        const ArchiveSection(title: '自定义封面预览', code: 'LOCAL / COVER'),
        const SizedBox(height: 16),
        Center(
          child: Listener(
            onPointerDown: (_) => setState(() => _activePointers++),
            onPointerUp: (_) {
              if (_activePointers > 0) {
                setState(() => _activePointers = math.max(0, _activePointers - 1));
              }
            },
            onPointerCancel: (_) {
              if (_activePointers > 0) {
                setState(() => _activePointers = math.max(0, _activePointers - 1));
              }
            },
            child: GestureDetector(
              key: const ValueKey('local-cover-crop-viewport'),
              behavior: HitTestBehavior.opaque,
              onScaleStart: _onScaleStart,
              onScaleUpdate: (d) => _onScaleUpdate(d, previewSize),
              onScaleEnd: _onScaleEnd,
              child: CustomCoverPreview(
                image: widget.image,
                sourceRect: srcRect,
                overlayTypography: _overlay,
                useLightInk: useLightInk,
                textShadow: _textShadow,
                showCropGrid: _interacting,
                displayTitle: previewTitle,
                displayAuthor: previewAuthor,
                locale: widget.locale,
                width: previewSize.width,
                height: previewSize.height,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: AppText(
                '$presetHint · 拖动或双指缩放裁剪',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: hintColor),
              ),
            ),
            if (_hasCropAdjustment) ...[
              const SizedBox(width: 8),
              GlassTextButton(
                key: const ValueKey('local-cover-crop-reset'),
                compact: true,
                onPressed: _resetCrop,
                child: const AppText('重置', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        GlassChoiceGroup<_CoverCropPreset>(
          name: 'custom-cover-aspect',
          label: '封面比例',
          value: _preset,
          options: {
            for (final preset in _CoverCropPreset.values) preset: preset.label,
          },
          optionName: (preset) => preset.name,
          onChanged: _selectPreset,
        ),
        GlassChoiceGroup<bool>(
          name: 'custom-cover-style',
          label: '封面样式',
          value: _overlay,
          options: const {true: '叠加竖排书名', false: '仅使用原图'},
          onChanged: (value) => setState(() => _overlay = value),
        ),
        AnimatedOptionSection(
          expanded: _overlay,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 16),
              LocalBookEditField(
                label: '封面展示书名（仅影响封面，不修改原书名）',
                controller: _titleController,
                inputKey: const ValueKey('local-cover-compose-title'),
                placeholder: '输入封面显示的竖排书名',
                maxLength: 80,
                onChanged: (_) => setState(() {}),
              ),
              GlassChoiceGroup<CoverOverlayInkMode>(
                name: 'custom-cover-ink',
                label: '文字颜色',
                value: _inkMode,
                options: {
                  CoverOverlayInkMode.auto: _autoLightInk
                      ? '自动（浅色字）'
                      : '自动（深色字）',
                  CoverOverlayInkMode.light: '浅色字',
                  CoverOverlayInkMode.dark: '深色字',
                },
                onChanged: (value) => setState(() => _inkMode = value),
              ),
              GlassChoiceGroup<bool>(
                name: 'custom-cover-shadow',
                label: '文字阴影与护底',
                value: _textShadow,
                options: const {true: '柔和阴影', false: '无阴影'},
                onChanged: (value) => setState(() => _textShadow = value),
              ),
              if (hasAuthor)
                GlassChoiceGroup<bool>(
                  name: 'custom-cover-author',
                  label: '副标题（作者）',
                  value: _showAuthor,
                  options: const {true: '显示', false: '隐藏'},
                  onChanged: (value) => setState(() => _showAuthor = value),
                ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(
              child: GlassTextButton(
                key: const ValueKey('local-cover-compose-cancel'),
                capsule: true,
                onPressed: () {
                  FocusManager.instance.primaryFocus?.unfocus();
                  Navigator.pop(context);
                },
                child: const AppText('取消'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: GlassTextButton(
                key: const ValueKey('local-cover-compose-confirm'),
                capsule: true,
                selected: true,
                onPressed: () {
                  FocusManager.instance.primaryFocus?.unfocus();
                  Navigator.pop(context, (
                    overlay: _overlay,
                    useLightInk: useLightInk,
                    textShadow: _textShadow,
                    showAuthor: _showAuthor,
                    displayTitle: previewTitle,
                    sourceRect: srcRect,
                    aspectRatio: ratio,
                    needsBake: _needsBake,
                  ));
                },
                child: AppText(
                  _overlay
                      ? '生成并保存'
                      : (_needsBake ? '裁剪并保存' : '保存原图封面'),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
