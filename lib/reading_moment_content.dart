import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'app_ui.dart';
import 'reading_export_theme.dart';
import 'reading_moments.dart';
import 'reading_visual_theme.dart';
import 'reading_visual_theme_picker.dart';

/// Shared resized logo provider so offscreen export prewarming and on-screen
/// painting hit the exact same [ImageCache] entry on cold start.
const ImageProvider readingMomentLogoProvider = ResizeImage(
  AssetImage('assets/branding/app-icon.png'),
  width: 48,
);

/// Monochrome Liquid Glass visual style for Reading Moments (`阅读纪念`).
/// Maps 1-to-1 onto persisted [ReadingVisualTheme] IDs without altering storage.
@immutable
class ReadingMomentStyle {
  const ReadingMomentStyle({
    required this.identity,
    required this.label,
    required this.code,
    required this.description,
    required this.bgStart,
    required this.bgEnd,
    required this.foreground,
    required this.muted,
    required this.accent,
    required this.panelStart,
    required this.panelEnd,
    required this.panelBorder,
    required this.chipBg,
    required this.rimTop,
    required this.rimBottom,
    required this.sheen,
    required this.revealAccent,
    required this.isDark,
    this.prefersSerif = false,
  });

  final ReadingVisualTheme identity;
  final String label;
  final String code;
  final String description;
  final Color bgStart;
  final Color bgEnd;
  final Color foreground;
  final Color muted;
  final Color accent;
  final Color panelStart;
  final Color panelEnd;
  final Color panelBorder;
  final Color chipBg;
  final Color rimTop;
  final Color rimBottom;
  final Color sheen;
  final Color revealAccent;
  final bool isDark;
  final bool prefersSerif;
}

ReadingMomentStyle readingMomentStyle(ReadingVisualTheme theme) =>
    switch (theme) {
      ReadingVisualTheme.archive => const ReadingMomentStyle(
        identity: ReadingVisualTheme.archive,
        label: '晶透液态',
        code: 'LIQUID GLASS',
        description: '纯白通透 · 液态玻璃质感',
        bgStart: Color(0xFFFFFFFF),
        bgEnd: Color(0xFFF3F5F9),
        foreground: Color(0xFF171717),
        muted: Color(0xFF6E6E73),
        accent: Color(0xFF171717),
        panelStart: Color(0xD9FFFFFF),
        panelEnd: Color(0x8CF2F4F8),
        panelBorder: Color(0x16000000),
        chipBg: Color(0x0C000000),
        rimTop: Color(0xF0FFFFFF),
        rimBottom: Color(0x18000000),
        sheen: Color(0x90FFFFFF),
        revealAccent: Color(0xFF2C2E33),
        isDark: false,
      ),
      ReadingVisualTheme.shelf => const ReadingMomentStyle(
        identity: ReadingVisualTheme.shelf,
        label: '深邃黑玻',
        code: 'OBSIDIAN',
        description: '曜石暗色 · 镜面液态光晕',
        bgStart: Color(0xFF17181E),
        bgEnd: Color(0xFF07080B),
        foreground: Color(0xFFF5F6F8),
        muted: Color(0xFF8E929B),
        accent: Color(0xFFFFFFFF),
        panelStart: Color(0x1EFFFFFF),
        panelEnd: Color(0x0BFFFFFF),
        panelBorder: Color(0x26FFFFFF),
        chipBg: Color(0x18FFFFFF),
        rimTop: Color(0x42FFFFFF),
        rimBottom: Color(0x14FFFFFF),
        sheen: Color(0x22FFFFFF),
        revealAccent: Color(0xFFD8DCE6),
        isDark: true,
      ),
      ReadingVisualTheme.editorial => const ReadingMomentStyle(
        identity: ReadingVisualTheme.editorial,
        label: '极简纯境',
        code: 'PURE ARCHIVE',
        description: '纯白留白 · 衬线书页索引',
        bgStart: Color(0xFFFFFFFF),
        bgEnd: Color(0xFFFFFFFF),
        foreground: Color(0xFF171717),
        muted: Color(0xFF6E6E73),
        accent: Color(0xFF171717),
        panelStart: Color(0xFFF8F8FA),
        panelEnd: Color(0xFFF4F4F7),
        panelBorder: Color(0x14000000),
        chipBg: Color(0x0B000000),
        rimTop: Color(0xFFEAEAEF),
        rimBottom: Color(0xFFE2E2E8),
        sheen: Color(0x00FFFFFF),
        revealAccent: Color(0xFF171717),
        isDark: false,
        prefersSerif: true,
      ),
      ReadingVisualTheme.constellation => const ReadingMomentStyle(
        identity: ReadingVisualTheme.constellation,
        label: '静夜时刻',
        code: 'MIDNIGHT',
        description: '极黑夜读 · 时钟刻度留念',
        bgStart: Color(0xFF0E0F13),
        bgEnd: Color(0xFF000000),
        foreground: Color(0xFFF5F6F8),
        muted: Color(0xFF8A8E98),
        accent: Color(0xFFE6E8EE),
        panelStart: Color(0x18FFFFFF),
        panelEnd: Color(0x08FFFFFF),
        panelBorder: Color(0x22FFFFFF),
        chipBg: Color(0x14FFFFFF),
        rimTop: Color(0x38FFFFFF),
        rimBottom: Color(0x12FFFFFF),
        sheen: Color(0x18FFFFFF),
        revealAccent: Color(0xFFDCE1EC),
        isDark: true,
      ),
      ReadingVisualTheme.signal => const ReadingMomentStyle(
        identity: ReadingVisualTheme.signal,
        label: '双色分界',
        code: 'SPLIT GLASS',
        description: '黑白撞色 · 磨砂玻璃折层',
        bgStart: Color(0xFF141519),
        bgEnd: Color(0xFF0B0C0F),
        foreground: Color(0xFFF5F6F8),
        muted: Color(0xFF90949E),
        accent: Color(0xFFFFFFFF),
        panelStart: Color(0x1CFFFFFF),
        panelEnd: Color(0x0AFFFFFF),
        panelBorder: Color(0x24FFFFFF),
        chipBg: Color(0x18FFFFFF),
        rimTop: Color(0x3CFFFFFF),
        rimBottom: Color(0x18000000),
        sheen: Color(0x1CFFFFFF),
        revealAccent: Color(0xFF26282E),
        isDark: true,
      ),
      ReadingVisualTheme.score => const ReadingMomentStyle(
        identity: ReadingVisualTheme.score,
        label: '黑白银幕',
        code: 'MONO FILM',
        description: '暗调画幅 · 极简胶片刻度',
        bgStart: Color(0xFF121317),
        bgEnd: Color(0xFF060709),
        foreground: Color(0xFFF5F6F8),
        muted: Color(0xFF8B8F99),
        accent: Color(0xFFDCDFE6),
        panelStart: Color(0x1AFFFFFF),
        panelEnd: Color(0x08FFFFFF),
        panelBorder: Color(0x22FFFFFF),
        chipBg: Color(0x16FFFFFF),
        rimTop: Color(0x36FFFFFF),
        rimBottom: Color(0x12FFFFFF),
        sheen: Color(0x18FFFFFF),
        revealAccent: Color(0xFFC8CCD6),
        isDark: true,
      ),
      ReadingVisualTheme.ink => const ReadingMomentStyle(
        identity: ReadingVisualTheme.ink,
        label: '冷光银玻',
        code: 'SILVER FROST',
        description: '冷银微透 · 细线竖栏排版',
        bgStart: Color(0xFFF6F8FC),
        bgEnd: Color(0xFFECEFF6),
        foreground: Color(0xFF171717),
        muted: Color(0xFF646B78),
        accent: Color(0xFF2B3442),
        panelStart: Color(0xD8FFFFFF),
        panelEnd: Color(0x96EDF1F8),
        panelBorder: Color(0x16000000),
        chipBg: Color(0x0E1B2432),
        rimTop: Color(0xF5FFFFFF),
        rimBottom: Color(0x1A1B2432),
        sheen: Color(0x38DCE8FF),
        revealAccent: Color(0xFF2B3442),
        isDark: false,
        prefersSerif: true,
      ),
      ReadingVisualTheme.festival => const ReadingMomentStyle(
        identity: ReadingVisualTheme.festival,
        label: '柔雾明信片',
        code: 'FROSTED CARD',
        description: '柔雾磨砂 · 邮戳留念卡片',
        bgStart: Color(0xFFF1F2F6),
        bgEnd: Color(0xFFFAFAFC),
        foreground: Color(0xFF171717),
        muted: Color(0xFF6E6E73),
        accent: Color(0xFF171717),
        panelStart: Color(0xF2FFFFFF),
        panelEnd: Color(0xE0FFFFFF),
        panelBorder: Color(0x16000000),
        chipBg: Color(0x0B000000),
        rimTop: Color(0xF5FFFFFF),
        rimBottom: Color(0x16000000),
        sheen: Color(0x70FFFFFF),
        revealAccent: Color(0xFF24262B),
        isDark: false,
      ),
    };

/// Presentation adapter for [ReadingVisualThemePicker] inside Reading Moments.
ReadingVisualThemePresentation readingMomentThemePresentation(
  ReadingVisualTheme theme,
) {
  final style = readingMomentStyle(theme);
  return ReadingVisualThemePresentation(
    label: style.label,
    description: style.description,
    artAsset: '',
    background: style.bgStart,
    foreground: style.foreground,
    secondary: style.panelStart,
    prefersSerif: style.prefersSerif,
    previewBuilder: (_) => ReadingMomentStyleThumbnail(theme: theme),
  );
}

/// Miniature live Liquid Glass preview card shown inside the theme gallery.
class ReadingMomentStyleThumbnail extends StatelessWidget {
  const ReadingMomentStyleThumbnail({super.key, required this.theme});
  final ReadingVisualTheme theme;

  @override
  Widget build(BuildContext context) {
    final s = readingMomentStyle(theme);
    final isSplit = theme == ReadingVisualTheme.signal;
    final isFilm = theme == ReadingVisualTheme.score;
    final isClock = theme == ReadingVisualTheme.constellation;
    final isInk = theme == ReadingVisualTheme.ink;
    final isCard = theme == ReadingVisualTheme.festival;

    return MediaQuery.withNoTextScaling(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [s.bgStart, s.bgEnd],
          ),
        ),
        child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: _MomentGlassBackdropPainter(s)),
          if (isFilm)
            CustomPaint(
              painter: _MomentFilmEdges(s.muted.withValues(alpha: .55), mini: true),
            ),
          if (isSplit)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 52,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(9, 9, 9, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _miniChip(s),
                        Text(
                          '读完',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            height: 1.05,
                            color: s.foreground,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  flex: 48,
                  child: Container(
                    decoration: const BoxDecoration(
                      color: Color(0xFFFFFFFF),
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(10),
                      ),
                    ),
                    padding: const EdgeInsets.fromLTRB(9, 8, 9, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          height: 4,
                          width: 48,
                          decoration: BoxDecoration(
                            color: const Color(0xFF171717),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        Container(
                          height: 3,
                          width: 34,
                          decoration: BoxDecoration(
                            color: const Color(0xFFB8BCC4),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        Row(
                          children: [
                            Container(
                              height: 11,
                              width: 24,
                              decoration: BoxDecoration(
                                color: const Color(0xFFF2F3F7),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Container(
                              height: 11,
                              width: 20,
                              decoration: BoxDecoration(
                                color: const Color(0xFFF2F3F7),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            )
          else
            Padding(
              padding: EdgeInsets.fromLTRB(
                isFilm ? 13 : 9,
                9,
                isFilm ? 13 : 9,
                9,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _miniChip(s),
                      if (isClock)
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CustomPaint(
                            painter: _MomentClockPainter(
                              hour: 20,
                              minute: 18,
                              stroke: s.foreground.withValues(alpha: .78),
                              muted: s.muted.withValues(alpha: .42),
                            ),
                          ),
                        )
                      else if (isCard)
                        Container(
                          width: 15,
                          height: 15,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: s.muted.withValues(alpha: .45),
                              width: 0.7,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '文',
                            style: TextStyle(
                              fontSize: 7.5,
                              height: 1,
                              fontWeight: FontWeight.w700,
                              color: s.foreground,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const Spacer(),
                  if (isInk)
                    Container(
                      padding: const EdgeInsets.only(left: 6),
                      decoration: BoxDecoration(
                        border: Border(
                          left: BorderSide(color: s.accent, width: 1.6),
                        ),
                      ),
                      child: _miniTitle(s),
                    )
                  else
                    _miniTitle(s),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [s.panelStart, s.panelEnd],
                      ),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: s.panelBorder, width: 0.7),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 4,
                          width: 42,
                          decoration: BoxDecoration(
                            color: s.foreground.withValues(alpha: .82),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          height: 3,
                          width: 28,
                          decoration: BoxDecoration(
                            color: s.muted.withValues(alpha: .52),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          CustomPaint(painter: _MomentGlassRimPainter(s, radius: 11)),
        ],
      ),
      ),
    );
  }

  Widget _miniChip(ReadingMomentStyle s) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    decoration: BoxDecoration(
      color: s.chipBg,
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: s.panelBorder, width: 0.5),
    ),
    child: Text(
      readingExportBrandName,
      style: TextStyle(
        fontSize: 7.5,
        height: 1.1,
        fontWeight: FontWeight.w600,
        color: s.muted,
      ),
    ),
  );

  Widget _miniTitle(ReadingMomentStyle s) => Text(
    theme == ReadingVisualTheme.constellation ? '20:18' : '01',
    style: TextStyle(
      fontFamily: theme == ReadingVisualTheme.constellation
          ? 'ReadingDisplay'
          : s.prefersSerif
          ? 'ReadingSerifDisplay'
          : 'ReadingDisplay',
      fontSize: theme == ReadingVisualTheme.constellation ? 18 : 22,
      fontWeight: FontWeight.w700,
      height: 1.0,
      color: s.foreground,
    ),
  );
}

/// Complete input for popup and export. No live ledger, library lookup or
/// presentation-queue mutation belongs in this surface.
@immutable
class ReadingMomentPresentation {
  const ReadingMomentPresentation({
    required this.moment,
    this.theme = ReadingVisualTheme.archive,
    this.isPreview = false,
    this.showBookDetails = true,
    this.coverBytes,
  });
  final ReadingMoment moment;
  final ReadingVisualTheme theme;
  final bool isPreview;
  final bool showBookDetails;
  final Uint8List? coverBytes;

  factory ReadingMomentPresentation.preview(ReadingVisualTheme theme) =>
      ReadingMomentPresentation(
        theme: theme,
        isPreview: true,
        moment: ReadingMoment(
          id: 'preview:completion',
          kind: ReadingMomentKind.completion,
          earnedAt: DateTime(2026, 1, 18, 20),
          completion: ReadingCompletionSnapshot(
            bookId: 1,
            title: '春日来信（示例书籍）',
            author: '示例作者',
            completedAt: DateTime(2026, 1, 18, 20),
            finished: true,
            verifiedSeconds: 9000,
            readingDays: 4,
            firstReadAt: DateTime(2026, 1, 15),
            lastReadAt: DateTime(2026, 1, 18),
          ),
        ),
      );
}

/// The popup and exported image share the same immutable event and visual family.
class ReadingMomentContent extends StatelessWidget {
  const ReadingMomentContent({
    super.key,
    required this.presentation,
    this.compact = false,
  });
  final ReadingMomentPresentation presentation;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return LayoutBuilder(
      builder: (_, constraints) => _MomentComposition(
        presentation,
        constraints.maxWidth,
        compact,
        textScale,
      ).build(),
    );
  }
}

class _MomentComposition {
  _MomentComposition(
    this.presentation,
    this.width,
    this.compact,
    this.textScale,
  );
  final ReadingMomentPresentation presentation;
  final double width;
  final bool compact;
  final double textScale;

  ReadingMoment get moment => presentation.moment;
  ReadingCompletionSnapshot? get completion => moment.completion;
  ReadingVisualTheme get theme => presentation.theme;
  ReadingMomentStyle get style => readingMomentStyle(theme);
  double get gutter => width * .068;
  String get marker => presentation.isPreview ? '效果预览 · 示例内容' : '阅读纪念';
  bool get hasCover =>
      presentation.showBookDetails && presentation.coverBytes != null;
  bool get hasMeasurements =>
      completion != null &&
      (completion!.verifiedSeconds != null ||
          completion!.readingDays > 0 ||
          completion!.firstReadAt != null ||
          completion!.lastReadAt != null);

  Widget text(
    String value, {
    double size = 14,
    Color? color,
    bool display = false,
    bool serif = false,
    FontWeight weight = FontWeight.w400,
    double height = 1.45,
    double? letterSpacing,
    TextAlign align = TextAlign.start,
  }) => AppText(
    value,
    textAlign: align,
    style: TextStyle(
      fontSize: size,
      color: color ?? style.foreground,
      fontFamily: display
          ? 'ReadingDisplay'
          : serif
          ? 'ReadingSerifDisplay'
          : null,
      fontFamilyFallback: const ['CupertinoSystemText'],
      fontWeight: display || serif ? FontWeight.w700 : weight,
      height: height,
      letterSpacing: letterSpacing,
    ),
  );

  Widget glassPanel({
    required Widget child,
    EdgeInsetsGeometry? padding,
    double radius = 16,
    Color? start,
    Color? end,
    Color? border,
  }) => Container(
    padding: padding ?? EdgeInsets.all(compact ? 14 : 18),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [start ?? style.panelStart, end ?? style.panelEnd],
      ),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: border ?? style.panelBorder, width: 0.85),
    ),
    child: child,
  );

  Widget build() => DecoratedBox(
    key: ValueKey('reading-moment-composition-${theme.id}'),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [style.bgStart, style.bgEnd],
      ),
    ),
    child: Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(painter: _MomentGlassBackdropPainter(style)),
          ),
        ),
        switch (theme) {
          ReadingVisualTheme.archive => liquidGlass(),
          ReadingVisualTheme.shelf => obsidianGlass(),
          ReadingVisualTheme.editorial => pureArchive(),
          ReadingVisualTheme.constellation => midnightClock(),
          ReadingVisualTheme.signal => splitGlass(),
          ReadingVisualTheme.score => monoFilm(),
          ReadingVisualTheme.ink => silverFrost(),
          ReadingVisualTheme.festival => frostedCard(),
        },
      ],
    ),
  );

  Widget header({Color? color, Color? muted, bool showCode = true}) {
    final primaryInk = color ?? style.foreground;
    final secondaryInk = muted ?? style.muted;
    final datePill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: style.chipBg,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: style.panelBorder, width: 0.65),
      ),
      child: text(
        readingMomentDate(moment.earnedAt),
        size: 10,
        color: secondaryInk,
        display: true,
        height: 1.1,
        letterSpacing: 0.5,
      ),
    );
    final brand = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: style.panelBorder, width: 0.6),
          ),
          clipBehavior: Clip.antiAlias,
          child: const Image(
            image: readingMomentLogoProvider,
            width: 18,
            height: 18,
            fit: BoxFit.cover,
            excludeFromSemantics: true,
          ),
        ),
        const SizedBox(width: 7),
        text(
          readingExportBrandName,
          size: 12,
          color: primaryInk,
          weight: FontWeight.w600,
          height: 1.2,
        ),
      ],
    );
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 6,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            brand,
            text(marker, size: 10.5, color: secondaryInk, height: 1.2),
          ],
        ),
        if (showCode) FittedBox(fit: BoxFit.scaleDown, child: datePill),
      ],
    );
  }

  Widget eyebrow(String label, {Color? color}) => text(
    label,
    size: 10,
    color: color ?? style.muted,
    weight: FontWeight.w600,
    height: 1.2,
    letterSpacing: 1.2,
  );

  Widget headline({Color? color, double? size, bool? serif}) {
    final ink = color ?? style.foreground;
    final useSerif = serif ?? style.prefersSerif;
    if (completion != null) {
      return text(
        completion!.finished ? '读完留念' : '读到此刻',
        size: size ?? (compact ? 28 : 38),
        color: ink,
        serif: useSerif,
        weight: FontWeight.w800,
        height: 1.14,
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: text(
              moment.kind == ReadingMomentKind.firstDay
                  ? '01'
                  : '${moment.value}',
              size: size ?? (compact ? 58 : 88),
              color: ink,
              display: true,
              height: .96,
              letterSpacing: -1.0,
            ),
          ),
        ),
        const SizedBox(width: 8),
        text(
          moment.kind == ReadingMomentKind.duration ? '小时' : '天',
          size: compact ? 14 : 16,
          color: ink.withValues(alpha: .72),
          weight: FontWeight.w600,
          height: 1.2,
        ),
      ],
    );
  }

  Widget rule({Color? color, double height = 1}) => SizedBox(
    height: height,
    width: double.infinity,
    child: ColoredBox(color: color ?? style.panelBorder),
  );

  Widget cover(double size) => Container(
    key: const ValueKey('reading-moment-book-cover'),
    width: size,
    height: size * 1.44,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(7),
      border: Border.all(
        color: style.isDark ? const Color(0x2EFFFFFF) : const Color(0x16000000),
        width: 0.75,
      ),
      boxShadow: [
        BoxShadow(
          color: style.isDark
              ? const Color(0x55000000)
              : const Color(0x18000000),
          blurRadius: 12,
          offset: const Offset(0, 4),
        ),
      ],
    ),
    clipBehavior: Clip.antiAlias,
    child: Image.memory(
      presentation.coverBytes!,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      semanticLabel: completion!.title.isEmpty
          ? '书籍封面'
          : '${completion!.title} 封面',
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    ),
  );

  Widget recordIdentity(Color ink, Color muted) {
    final name = presentation.showBookDetails
        ? completion!.title.trim()
        : '珍藏这一段阅读';
    final author = presentation.showBookDetails
        ? completion!.author.trim()
        : '';
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (name.isNotEmpty)
          text(
            name,
            size: compact ? 18 : 23,
            color: ink,
            serif: style.prefersSerif,
            weight: FontWeight.w700,
            height: 1.38,
          ),
        if (author.isNotEmpty) ...[
          const SizedBox(height: 5),
          text(author, size: 12.5, color: muted, height: 1.35),
        ],
      ],
    );
    if (!hasCover) return words;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        cover(width * (compact ? .18 : .21)),
        const SizedBox(width: 14),
        Expanded(child: words),
      ],
    );
  }

  Widget statsBlock({
    required Color ink,
    required Color muted,
    required Color cellBg,
    required Color cellBorder,
  }) {
    if (!hasMeasurements) return const SizedBox.shrink();
    final showDays =
        completion!.readingDays > 0 ||
        completion!.verifiedSeconds != null ||
        completion!.firstReadAt != null ||
        completion!.lastReadAt != null;
    final hasDuration = completion!.verifiedSeconds != null;
    final stackStats = textScale > 1.35 || width < 260;
    final durationTile = hasDuration
        ? Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 11 : 13,
              vertical: compact ? 10 : 12,
            ),
            decoration: BoxDecoration(
              color: cellBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: cellBorder, width: 0.75),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                text('有效阅读', size: 10.5, color: muted, height: 1.2),
                const SizedBox(height: 5),
                text(
                  readingMomentDuration(completion!.verifiedSeconds!),
                  size: compact ? 15.5 : 18.5,
                  color: ink,
                  weight: FontWeight.w700,
                  height: 1.2,
                ),
              ],
            ),
          )
        : null;
    final daysTile = showDays
        ? Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 11 : 13,
              vertical: compact ? 10 : 12,
            ),
            decoration: BoxDecoration(
              color: cellBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: cellBorder, width: 0.75),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                text('累计阅读日', size: 10.5, color: muted, height: 1.2),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      text(
                        '${completion!.readingDays}',
                        size: compact ? 22 : 28,
                        color: ink,
                        display: true,
                        height: 1.0,
                      ),
                      const SizedBox(width: 4),
                      text('天', size: 11, color: muted, height: 1.2),
                    ],
                  ),
                ),
              ],
            ),
          )
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (stackStats) ...[
          ?durationTile,
          if (durationTile != null && daysTile != null)
            const SizedBox(height: 8),
          ?daysTile,
        ] else
          Row(
            children: [
              if (durationTile != null) Expanded(child: durationTile),
              if (durationTile != null && daysTile != null)
                const SizedBox(width: 10),
              if (daysTile != null) Expanded(child: daysTile),
            ],
          ),
        if (completion!.firstReadAt != null ||
            completion!.lastReadAt != null) ...[
          const SizedBox(height: 12),
          text(
            completion!.firstReadAt != null && completion!.lastReadAt != null
                ? '${readingMomentDate(completion!.firstReadAt!)} — ${readingMomentDate(completion!.lastReadAt!)}'
                : completion!.firstReadAt != null
                ? '初次已记录阅读 ${readingMomentDate(completion!.firstReadAt!)}'
                : '最后已记录阅读 ${readingMomentDate(completion!.lastReadAt!)}',
            size: 11,
            color: muted,
            height: 1.35,
          ),
        ],
      ],
    );
  }

  Widget bodyContent({
    Color? foreground,
    Color? muted,
    Color? cellBg,
    Color? cellBorder,
  }) {
    final ink = foreground ?? style.foreground;
    final secondary = muted ?? style.muted;
    final tileBg = cellBg ?? style.chipBg;
    final tileBorder = cellBorder ?? style.panelBorder;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: completion == null
          ? [
              text(
                moment.title,
                size: compact ? 18 : 22,
                color: ink,
                serif: style.prefersSerif,
                weight: FontWeight.w700,
                height: 1.38,
              ),
              const SizedBox(height: 8),
              text(moment.subtitle, size: 13, color: secondary, height: 1.6),
            ]
          : [
              recordIdentity(ink, secondary),
              if (hasMeasurements) ...[
                const SizedBox(height: 16),
                statsBlock(
                  ink: ink,
                  muted: secondary,
                  cellBg: tileBg,
                  cellBorder: tileBorder,
                ),
              ],
            ],
    );
  }

  /// 1. 晶透液态 — Pure white Liquid Glass with luminous refraction & frosted cards.
  Widget liquidGlass() => Padding(
    padding: EdgeInsets.fromLTRB(
      gutter,
      compact ? 16 : 24,
      gutter,
      compact ? 18 : 26,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        header(),
        SizedBox(height: compact ? 18 : 26),
        glassPanel(
          padding: EdgeInsets.fromLTRB(
            compact ? 16 : 20,
            compact ? 18 : 24,
            compact ? 16 : 20,
            compact ? 18 : 24,
          ),
          radius: 18,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: eyebrow(style.code)),
                  const SizedBox(width: 8),
                  _glassLensBadge(style),
                ],
              ),
              SizedBox(height: compact ? 12 : 16),
              headline(),
            ],
          ),
        ),
        SizedBox(height: compact ? 12 : 16),
        glassPanel(
          radius: 18,
          child: bodyContent(),
        ),
      ],
    ),
  );

  /// 2. 深邃黑玻 — Deep obsidian Liquid Glass with atmospheric glass orb sheen.
  Widget obsidianGlass() => Stack(
    children: [
      Positioned(
        right: -width * 0.14,
        top: compact ? 32 : 44,
        child: IgnorePointer(
          child: SizedBox(
            width: width * 0.56,
            height: width * 0.56,
            child: CustomPaint(painter: _ObsidianRingPainter(style.foreground)),
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(
          gutter,
          compact ? 16 : 24,
          gutter,
          compact ? 18 : 26,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            header(),
            SizedBox(height: compact ? 28 : 42),
            eyebrow(style.code),
            const SizedBox(height: 10),
            headline(
              size: completion == null
                  ? (compact ? 60 : 88)
                  : (compact ? 30 : 40),
            ),
            SizedBox(height: compact ? 20 : 28),
            glassPanel(
              radius: 18,
              child: bodyContent(),
            ),
          ],
        ),
      ),
    ],
  );

  /// 3. 极简纯境 — Pure white gallery placard with refined serif typography.
  Widget pureArchive() => Padding(
    padding: EdgeInsets.fromLTRB(
      gutter,
      compact ? 16 : 24,
      gutter,
      compact ? 18 : 26,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        header(),
        SizedBox(height: compact ? 16 : 22),
        rule(color: style.foreground.withValues(alpha: .14)),
        SizedBox(height: compact ? 20 : 28),
        eyebrow(style.code),
        const SizedBox(height: 10),
        headline(serif: true),
        SizedBox(height: compact ? 18 : 26),
        Container(
          padding: EdgeInsets.all(compact ? 14 : 18),
          decoration: BoxDecoration(
            color: style.panelStart,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: style.panelBorder, width: 0.8),
          ),
          child: bodyContent(),
        ),
      ],
    ),
  );

  /// 4. 静夜时刻 — OLED black midnight reading clock with minimalist glass dial.
  Widget midnightClock() {
    final hour = moment.earnedAt.hour;
    final minute = moment.earnedAt.minute;
    final clockText =
        '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
    return Padding(
      padding: EdgeInsets.fromLTRB(
        gutter,
        compact ? 16 : 24,
        gutter,
        compact ? 18 : 26,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          header(),
          SizedBox(height: compact ? 18 : 26),
          glassPanel(
            radius: 18,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      eyebrow('MOMENT TIME'),
                      const SizedBox(height: 6),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: text(
                          clockText,
                          size: compact ? 30 : 42,
                          display: true,
                          height: 1.04,
                        ),
                      ),
                      const SizedBox(height: 4),
                      text('留念时刻', size: 11, color: style.muted, height: 1.2),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                SizedBox(
                  width: compact ? 64 : 78,
                  height: compact ? 64 : 78,
                  child: CustomPaint(
                    painter: _MomentClockPainter(
                      hour: hour,
                      minute: minute,
                      stroke: style.foreground,
                      muted: style.muted.withValues(alpha: .42),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: compact ? 18 : 24),
          headline(
            size: completion != null
                ? (compact ? 26 : 34)
                : (compact ? 54 : 78),
          ),
          SizedBox(height: compact ? 14 : 20),
          glassPanel(
            radius: 18,
            child: bodyContent(),
          ),
        ],
      ),
    );
  }

  /// 5. 双色分界 — High-contrast obsidian glass top & pure white frosted bottom.
  Widget splitGlass() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Padding(
        padding: EdgeInsets.fromLTRB(
          gutter,
          compact ? 16 : 24,
          gutter,
          compact ? 20 : 28,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header(),
            SizedBox(height: compact ? 22 : 30),
            eyebrow(style.code),
            const SizedBox(height: 10),
            headline(
              size: completion != null
                  ? (compact ? 28 : 38)
                  : (compact ? 58 : 86),
            ),
          ],
        ),
      ),
      Container(
        decoration: const BoxDecoration(
          color: Color(0xFFFFFFFF),
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          border: Border(top: BorderSide(color: Color(0x22FFFFFF), width: 1)),
        ),
        padding: EdgeInsets.fromLTRB(
          gutter,
          compact ? 18 : 26,
          gutter,
          compact ? 20 : 28,
        ),
        child: bodyContent(
          foreground: const Color(0xFF171717),
          muted: const Color(0xFF6E6E73),
          cellBg: const Color(0xFFF5F6F9),
          cellBorder: const Color(0x14000000),
        ),
      ),
    ],
  );

  /// 6. 黑白银幕 — Monochrome dark cinema frame with subtle sprocket edges.
  Widget monoFilm() => CustomPaint(
    foregroundPainter: _MomentFilmEdges(style.muted),
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        gutter + 10,
        compact ? 16 : 24,
        gutter + 10,
        compact ? 20 : 28,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          header(),
          SizedBox(height: compact ? 16 : 22),
          glassPanel(
            radius: 14,
            padding: EdgeInsets.fromLTRB(
              compact ? 14 : 18,
              compact ? 16 : 22,
              compact ? 14 : 18,
              compact ? 16 : 22,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    eyebrow('FRAME · 01'),
                    text(
                      '${moment.earnedAt.hour.toString().padLeft(2, '0')}:'
                      '${moment.earnedAt.minute.toString().padLeft(2, '0')}',
                      size: 10.5,
                      color: style.muted,
                      display: true,
                      height: 1.1,
                    ),
                  ],
                ),
                SizedBox(height: compact ? 12 : 16),
                headline(
                  size: completion == null
                      ? (compact ? 54 : 80)
                      : (compact ? 26 : 36),
                ),
              ],
            ),
          ),
          SizedBox(height: compact ? 14 : 18),
          glassPanel(
            radius: 14,
            child: bodyContent(),
          ),
        ],
      ),
    ),
  );

  /// 7. 冷光银玻 — Cool silver-frosted glass with crisp vertical hairline accent.
  Widget silverFrost() => Padding(
    padding: EdgeInsets.fromLTRB(
      gutter,
      compact ? 16 : 24,
      gutter,
      compact ? 18 : 26,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        header(),
        SizedBox(height: compact ? 20 : 28),
        Container(
          padding: const EdgeInsets.only(left: 16),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: style.accent, width: 2.2)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              eyebrow(style.code),
              const SizedBox(height: 8),
              headline(
                serif: true,
                size: completion == null
                    ? (compact ? 56 : 86)
                    : (compact ? 28 : 40),
              ),
            ],
          ),
        ),
        SizedBox(height: compact ? 18 : 26),
        glassPanel(
          radius: 18,
          child: bodyContent(),
        ),
      ],
    ),
  );

  /// 8. 柔雾明信片 — Soft frosted mist postcard mat with monochrome stamp & postmark.
  Widget frostedCard() => Padding(
    padding: EdgeInsets.fromLTRB(
      gutter,
      compact ? 16 : 24,
      gutter,
      compact ? 18 : 26,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        header(),
        SizedBox(height: compact ? 16 : 22),
        Container(
          padding: EdgeInsets.all(compact ? 16 : 22),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [style.panelStart, style.panelEnd],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: style.panelBorder, width: 0.85),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0D000000),
                blurRadius: 14,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        eyebrow('EX LIBRIS'),
                        const SizedBox(height: 8),
                        headline(
                          size: completion == null
                              ? (compact ? 52 : 76)
                              : (compact ? 26 : 36),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: compact ? 42 : 48,
                    height: compact ? 42 : 48,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: style.chipBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: style.foreground.withValues(alpha: .16),
                          width: 0.9,
                        ),
                      ),
                      child: Center(
                        child: MediaQuery.withNoTextScaling(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                text(
                                  '文库',
                                  size: compact ? 11 : 12,
                                  weight: FontWeight.w700,
                                  height: 1.1,
                                ),
                                const SizedBox(height: 2),
                                text(
                                  '${moment.earnedAt.month.toString().padLeft(2, '0')}.${moment.earnedAt.day.toString().padLeft(2, '0')}',
                                  size: 8.5,
                                  color: style.muted,
                                  display: true,
                                  height: 1.0,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: compact ? 16 : 20),
              CustomPaint(
                painter: _MomentPostmark(style.foreground.withValues(alpha: .28)),
                size: const Size(double.infinity, 5),
              ),
              SizedBox(height: compact ? 16 : 20),
              bodyContent(),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _glassLensBadge(ReadingMomentStyle s) => Container(
    width: 24,
    height: 24,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          s.foreground.withValues(alpha: s.isDark ? .22 : .08),
          s.foreground.withValues(alpha: s.isDark ? .06 : .02),
        ],
      ),
      border: Border.all(color: s.panelBorder, width: 0.8),
    ),
    alignment: Alignment.center,
    child: Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: s.foreground.withValues(alpha: .72),
      ),
    ),
  );
}

class _MomentGlassBackdropPainter extends CustomPainter {
  const _MomentGlassBackdropPainter(this.style);
  final ReadingMomentStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    if (style.sheen.a <= 0) return;
    final rect = Offset.zero & size;
    final halo = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.82, -0.95),
        radius: 1.25,
        colors: [style.sheen, style.sheen.withValues(alpha: 0)],
      ).createShader(rect);
    canvas.drawRect(rect, halo);

    final sweep = Paint()
      ..shader = LinearGradient(
        begin: const Alignment(-0.9, -1.0),
        end: const Alignment(0.75, 0.9),
        colors: [
          Colors.transparent,
          style.sheen.withValues(alpha: style.isDark ? 0.08 : 0.34),
          Colors.transparent,
        ],
        stops: const [0.16, 0.48, 0.84],
      ).createShader(rect);
    canvas.drawRect(rect, sweep);
  }

  @override
  bool shouldRepaint(_MomentGlassBackdropPainter old) =>
      old.style.sheen != style.sheen || old.style.isDark != style.isDark;
}

class _MomentGlassRimPainter extends CustomPainter {
  const _MomentGlassRimPainter(this.style, {required this.radius});
  final ReadingMomentStyle style;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    ).deflate(0.5);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [style.rimTop, style.rimBottom],
      ).createShader(Offset.zero & size);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(_MomentGlassRimPainter old) =>
      old.style.rimTop != style.rimTop ||
      old.style.rimBottom != style.rimBottom ||
      old.radius != radius;
}

class _ObsidianRingPainter extends CustomPainter {
  const _ObsidianRingPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    final halo = Paint()
      ..shader = RadialGradient(
        colors: [
          color.withValues(alpha: .10),
          color.withValues(alpha: .02),
          Colors.transparent,
        ],
        stops: const [0, .55, 1],
      ).createShader(Offset.zero & size);
    canvas.drawCircle(center, radius, halo);

    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [color.withValues(alpha: .28), color.withValues(alpha: .03)],
      ).createShader(Offset.zero & size);
    canvas.drawCircle(center, radius * 0.72, ring);
    canvas.drawCircle(center, radius * 0.48, ring);
  }

  @override
  bool shouldRepaint(_ObsidianRingPainter old) => old.color != color;
}

class _MomentClockPainter extends CustomPainter {
  const _MomentClockPainter({
    required this.hour,
    required this.minute,
    required this.stroke,
    required this.muted,
  });
  final int hour;
  final int minute;
  final Color stroke;
  final Color muted;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 1;
    final ring = Paint()
      ..color = muted
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width < 24 ? 0.9 : 1.1;
    canvas.drawCircle(center, radius, ring);

    if (size.width >= 32) {
      final tick = Paint()
        ..color = muted
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.0;
      for (var i = 0; i < 12; i++) {
        final angle = i * math.pi / 6;
        final inner = i % 3 == 0 ? radius - 5.5 : radius - 3.2;
        canvas.drawLine(
          center + Offset(math.cos(angle) * inner, math.sin(angle) * inner),
          center +
              Offset(
                math.cos(angle) * (radius - 1.2),
                math.sin(angle) * (radius - 1.2),
              ),
          tick,
        );
      }
    }

    final hourAngle = ((hour % 12) + minute / 60) * math.pi / 6 - math.pi / 2;
    final minuteAngle = (minute / 60) * 2 * math.pi - math.pi / 2;
    final hand = Paint()
      ..color = stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = size.width < 24 ? 1.1 : 1.6;
    canvas.drawLine(
      center,
      center +
          Offset(
            math.cos(hourAngle) * radius * 0.46,
            math.sin(hourAngle) * radius * 0.46,
          ),
      hand,
    );
    hand.strokeWidth = size.width < 24 ? 0.9 : 1.2;
    canvas.drawLine(
      center,
      center +
          Offset(
            math.cos(minuteAngle) * radius * 0.68,
            math.sin(minuteAngle) * radius * 0.68,
          ),
      hand,
    );
    canvas.drawCircle(
      center,
      size.width < 24 ? 1.0 : 2.0,
      Paint()..color = stroke,
    );
  }

  @override
  bool shouldRepaint(_MomentClockPainter old) =>
      old.hour != hour ||
      old.minute != minute ||
      old.stroke != stroke ||
      old.muted != muted;
}

class _MomentFilmEdges extends CustomPainter {
  const _MomentFilmEdges(this.color, {this.mini = false});
  final Color color;
  final bool mini;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color.withValues(alpha: mini ? .32 : .38);
    final step = mini ? 14.0 : 23.0;
    final w = mini ? 4.0 : 6.5;
    final h = mini ? 6.0 : 10.5;
    final left = mini ? 3.0 : 5.0;
    final right = size.width - left - w;
    for (var y = mini ? 8.0 : 18.0; y < size.height - h - 6; y += step) {
      for (final x in [left, right]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h),
            Radius.circular(mini ? 1 : 1.5),
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_MomentFilmEdges old) =>
      color != old.color || mini != old.mini;
}

class _MomentPostmark extends CustomPainter {
  const _MomentPostmark(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 12) {
      canvas.drawLine(
        Offset(x, 2),
        Offset(math.min(x + 6, size.width), 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_MomentPostmark old) => color != old.color;
}

String readingMomentDate(DateTime value) =>
    '${value.year}.${value.month.toString().padLeft(2, '0')}.${value.day.toString().padLeft(2, '0')}';

String readingMomentDuration(int seconds) => seconds < 60
    ? '$seconds 秒'
    : seconds < 3600
    ? '${seconds ~/ 60} 分钟'
    : '${seconds ~/ 3600} 小时 ${seconds % 3600 ~/ 60} 分钟';
