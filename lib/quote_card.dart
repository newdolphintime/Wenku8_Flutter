import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Colors, Theme;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_interactions.dart';
import 'app_ui.dart';
import 'feature_pages.dart';
import 'gallery_save_button.dart';
import 'local_platform.dart';
import 'reading_export_theme.dart' show readingExportBrandName;
import 'reading_moment_content.dart'
    show ReadingMomentStyle, readingMomentStyle, readingMomentThemePresentation;
import 'reading_visual_theme.dart';
import 'reading_visual_theme_picker.dart';

enum QuoteCardStyle { paper, night }

class QuoteCardData {
  const QuoteCardData({
    required this.text,
    required this.book,
    required this.chapter,
    this.author = '',
    this.recordedAt,
  });
  final String text, book, author, chapter;

  /// Recording-zone civil clock. Legacy excerpts may not have a known date.
  final DateTime? recordedAt;
}

/// The preview and PNG use the same laid-out drawing, not a screen capture.
/// Long excerpts paginate into complete cards; neither text nor attribution is
/// silently cropped to fit an arbitrary phone viewport.
class QuoteCardLayout {
  QuoteCardLayout._(
    this.data,
    this.style,
    this.theme,
    this.artAt,
    this.serifFamily,
    this._geometry,
    this.body,
    this.title,
    this.source,
  );
  static const width = 480.0;
  final QuoteCardData data;
  final QuoteCardStyle style;
  final ReadingVisualTheme theme;

  /// Kept for API compatibility; never fabricates a recording date.
  final DateTime artAt;
  final String? serifFamily;
  final _QuoteGeometry _geometry;
  final TextPainter body, title, source;

  ReadingMomentStyle get momentStyle => readingMomentStyle(theme);
  Color get background => momentStyle.bgStart;
  Color get ink => theme == ReadingVisualTheme.signal
      ? const Color(0xFF171717)
      : momentStyle.foreground;
  Color get muted => theme == ReadingVisualTheme.signal
      ? const Color(0xFF6E6E73)
      : momentStyle.muted;

  bool get _hasTitle => data.book.trim().isNotEmpty;
  bool get _hasSource =>
      data.author.trim().isNotEmpty || data.chapter.trim().isNotEmpty;
  bool get _hasAttribution => _hasTitle || _hasSource;

  double get _attributionHeight => !_hasAttribution
      ? 0.0
      : (_hasTitle ? title.height : 0.0) +
            (_hasSource ? source.height + (_hasTitle ? 6.0 : 0.0) : 0.0);

  double get height => math.max(
    _geometry.minimumHeight,
    _geometry.top +
        body.height +
        (_hasAttribution ? 82.0 + _attributionHeight : 44.0) +
        94.0,
  );

  Rect get bodyBounds => Rect.fromLTWH(
    _geometry.left,
    _geometry.top,
    _geometry.bodyWidth,
    body.height,
  );

  double get _footerTop => height - 94.0 - _attributionHeight;

  static List<QuoteCardLayout> prepare(
    QuoteCardData data,
    QuoteCardStyle style, {
    ReadingVisualTheme? theme,
    String? serifFamily,
    DateTime? artAt,
  }) {
    final artworkDate = data.recordedAt ?? artAt ?? DateTime.now();
    final visual =
        theme ??
        (style == QuoteCardStyle.paper
            ? ReadingVisualTheme.archive
            : ReadingVisualTheme.constellation);
    final spec = _QuoteGeometry.forTheme(visual);
    final appearance = readingMomentStyle(visual);
    final ink = visual == ReadingVisualTheme.signal
        ? const Color(0xFF171717)
        : appearance.foreground;
    final muted = visual == ReadingVisualTheme.signal
        ? const Color(0xFF6E6E73)
        : appearance.muted;
    final centered = visual == ReadingVisualTheme.score;

    TextPainter text(
      String value,
      double size,
      Color color, {
      double height = 1.7,
      FontWeight weight = FontWeight.w400,
    }) =>
        TextPainter(
          text: TextSpan(
            text: value,
            style: TextStyle(
              fontFamily: appearance.prefersSerif
                  ? (serifFamily ?? 'CoverSerifSC')
                  : 'CupertinoSystemText',
              fontFamilyFallback: appearance.prefersSerif
                  ? const [
                      'CoverSerifSC',
                      'Noto Serif CJK SC',
                      'Songti SC',
                      'CupertinoSystemText',
                    ]
                  : const ['CupertinoSystemText'],
              fontSize: size,
              height: height,
              color: color,
              fontWeight: weight,
            ),
          ),
          textAlign: centered ? TextAlign.center : TextAlign.left,
          textDirection: TextDirection.ltr,
        )..layout(
          minWidth: centered ? spec.bodyWidth : 0,
          maxWidth: spec.bodyWidth,
        );

    var remaining = data.text.trim();
    final result = <QuoteCardLayout>[];
    while (remaining.isNotEmpty) {
      var body = text(remaining, spec.fontSize, ink, height: 1.85);
      if (body.height > 880) {
        final last = body.computeLineMetrics().lastWhere(
          (line) => line.baseline + line.descent <= 880,
        );
        final boundary = body.getLineBoundary(
          body.getPositionForOffset(Offset(0, last.baseline)),
        );
        final end = boundary.end.clamp(1, remaining.length);
        body.dispose();
        body = text(
          remaining.substring(0, end).trimRight(),
          spec.fontSize,
          ink,
          height: 1.85,
        );
        remaining = remaining.substring(end).trimLeft();
      } else {
        remaining = '';
      }
      result.add(
        QuoteCardLayout._(
          data,
          style,
          visual,
          artworkDate,
          serifFamily,
          spec,
          body,
          text(
            data.book.trim().isEmpty ? '' : '《${data.book.trim()}》',
            15,
            ink,
            height: 1.55,
            weight: FontWeight.w700,
          ),
          text(
            [
              if (data.author.trim().isNotEmpty) data.author.trim(),
              if (data.chapter.trim().isNotEmpty) data.chapter.trim(),
            ].where((v) => v.isNotEmpty).join(' · '),
            11.5,
            muted,
            height: 1.45,
          ),
        ),
      );
    }
    return result;
  }

  void paint(
    Canvas canvas,
    Size size, {
    ui.Image? icon,
    ui.Image? artwork,
    bool watermark = true,
    int page = 0,
    int pages = 1,
  }) {
    canvas.save();
    canvas.scale(size.width / width, size.height / height);
    _paintComposition(canvas, icon: icon, watermark: watermark);
    body.paint(canvas, Offset(_geometry.left, _geometry.top));

    final footer = _footerTop;
    if (_hasAttribution) {
      if (theme == ReadingVisualTheme.festival) {
        _drawDashedLine(
          canvas,
          _geometry.left,
          footer - 22,
          _geometry.bodyWidth,
          muted.withValues(alpha: 0.32),
        );
      } else {
        final ruleLeft = theme == ReadingVisualTheme.score
            ? (width - 36) / 2
            : _geometry.left;
        canvas.drawLine(
          Offset(ruleLeft, footer - 22),
          Offset(ruleLeft + 36, footer - 22),
          Paint()
            ..color = ink.withValues(alpha: 0.24)
            ..strokeWidth = 1.2,
        );
      }
      if (_hasTitle) {
        title.paint(canvas, Offset(_geometry.left, footer));
      }
      if (_hasSource) {
        source.paint(
          canvas,
          Offset(
            _geometry.left,
            footer + (_hasTitle ? title.height + 6 : 0),
          ),
        );
      }
    }

    // Bottom brand bar: subtle watermark icon + brand text + optional page counter.
    final barY = height - 48;
    if (watermark && icon != null) {
      final iconRect = Rect.fromLTWH(width - _geometry.left - 24, barY - 4, 24, 24);
      final iconRRect = RRect.fromRectAndRadius(iconRect, const Radius.circular(6));
      canvas.save();
      canvas.clipRRect(iconRRect);
      canvas.drawImageRect(
        icon,
        Rect.fromLTWH(0, 0, icon.width.toDouble(), icon.height.toDouble()),
        iconRect,
        Paint()..filterQuality = FilterQuality.high,
      );
      canvas.restore();
      canvas.drawRRect(
        iconRRect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7
          ..color = ink.withValues(alpha: 0.14),
      );
    }

    final footerText = pages > 1
        ? '$readingExportBrandName · ${page + 1} / $pages'
        : '$readingExportBrandName · EXCERPT';
    _label(
      canvas,
      footerText,
      Offset(_geometry.left, barY + 2),
      size: 9.5,
      color: muted.withValues(alpha: 0.85),
      maxWidth: 260,
      spacing: 1.0,
    );

    canvas.restore();
  }

  void _label(
    Canvas canvas,
    String value,
    Offset offset, {
    double size = 10,
    Color? color,
    double maxWidth = 380,
    bool serif = false,
    FontWeight weight = FontWeight.w500,
    double spacing = 0,
    TextAlign align = TextAlign.left,
  }) {
    final text =
        TextPainter(
          text: TextSpan(
            text: value,
            style: TextStyle(
              color: color ?? muted,
              fontSize: size,
              height: 1.25,
              fontFamily: serif ? 'ReadingSerifDisplay' : 'ReadingDisplay',
              fontFamilyFallback: const ['CupertinoSystemText'],
              fontWeight: weight,
              letterSpacing: spacing,
            ),
          ),
          textAlign: align,
          textDirection: TextDirection.ltr,
        )..layout(
          minWidth: align == TextAlign.center ? maxWidth : 0,
          maxWidth: maxWidth,
        );
    text.paint(canvas, offset);
    text.dispose();
  }

  void _paintGlassPanel(
    Canvas canvas,
    Rect rect,
    ReadingMomentStyle s, {
    double radius = 20,
    bool shadow = true,
  }) {
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    if (shadow && !s.isDark && theme != ReadingVisualTheme.editorial) {
      canvas.drawRRect(
        rrect.shift(const Offset(0, 6)),
        Paint()
          ..color = const Color(0x0D000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
      );
    }
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          [s.panelStart, s.panelEnd],
        ),
    );
    canvas.drawRRect(
      rrect.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..shader = ui.Gradient.linear(
          rect.topCenter,
          rect.bottomCenter,
          [s.rimTop, s.rimBottom],
        ),
    );
  }

  void _drawDashedLine(
    Canvas canvas,
    double x,
    double y,
    double length,
    Color color,
  ) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.0;
    for (var cx = x; cx < x + length; cx += 11) {
      canvas.drawLine(
        Offset(cx, y),
        Offset(math.min(cx + 5.5, x + length), y),
        paint,
      );
    }
  }

  void _paintClockEmblem(
    Canvas canvas,
    Offset center,
    double radius,
    int hour,
    int minute,
    ReadingMomentStyle s,
  ) {
    canvas.drawCircle(center, radius, Paint()..color = s.chipBg);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = s.panelBorder,
    );
    final tick = Paint()
      ..color = s.muted.withValues(alpha: 0.52)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.0;
    for (var i = 0; i < 12; i++) {
      final a = i * math.pi / 6;
      final inner = i % 3 == 0 ? radius - 5.5 : radius - 3.0;
      canvas.drawLine(
        center + Offset(math.cos(a) * inner, math.sin(a) * inner),
        center +
            Offset(math.cos(a) * (radius - 1.5), math.sin(a) * (radius - 1.5)),
        tick,
      );
    }
    final hAngle = ((hour % 12) + minute / 60) * math.pi / 6 - math.pi / 2;
    final mAngle = (minute / 60) * 2 * math.pi - math.pi / 2;
    canvas.drawLine(
      center,
      center +
          Offset(
            math.cos(hAngle) * radius * 0.46,
            math.sin(hAngle) * radius * 0.46,
          ),
      Paint()
        ..color = s.foreground
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.8,
    );
    canvas.drawLine(
      center,
      center +
          Offset(
            math.cos(mAngle) * radius * 0.68,
            math.sin(mAngle) * radius * 0.68,
          ),
      Paint()
        ..color = s.accent
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.2,
    );
    canvas.drawCircle(center, 2.0, Paint()..color = s.foreground);
  }

  void _paintComposition(
    Canvas canvas, {
    ui.Image? icon,
    required bool watermark,
  }) {
    final s = momentStyle;
    final fullRect = Rect.fromLTWH(0, 0, width, height);

    // 1. Full-bleed Monochrome Liquid Glass gradient backdrop.
    canvas.drawRect(
      fullRect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(width, height),
          [s.bgStart, s.bgEnd],
        ),
    );
    if (s.sheen.a > 0) {
      canvas.drawRect(
        fullRect,
        Paint()
          ..shader = ui.Gradient.radial(
            const Offset(70, 30),
            460,
            [s.sheen, s.sheen.withValues(alpha: 0)],
          ),
      );
      canvas.drawRect(
        fullRect,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset.zero,
            Offset(width, height),
            [
              Colors.transparent,
              s.sheen.withValues(alpha: s.isDark ? 0.06 : 0.28),
              Colors.transparent,
            ],
            const [0.16, 0.48, 0.82],
          ),
      );
    }

    String? dateLabel() {
      final at = data.recordedAt;
      if (at == null) return null;
      return '${at.year}.${at.month.toString().padLeft(2, '0')}.${at.day.toString().padLeft(2, '0')}';
    }

    void drawDatePill(double rightX, double top, {Color? bg, Color? border, Color? textColor}) {
      final text = dateLabel();
      if (text == null) return;
      const pillW = 94.0;
      const pillH = 22.0;
      final rrect = RRect.fromRectAndRadius(
        Rect.fromLTWH(rightX - pillW, top, pillW, pillH),
        const Radius.circular(11),
      );
      canvas.drawRRect(rrect, Paint()..color = bg ?? s.chipBg);
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7
          ..color = border ?? s.panelBorder,
      );
      _label(
        canvas,
        text,
        Offset(rrect.left + 6, top + 4.5),
        size: 9.5,
        color: textColor ?? s.muted,
        maxWidth: pillW - 12,
        align: TextAlign.center,
        spacing: 0.5,
      );
    }

    void drawQuoteMark(Offset offset, Color color, {double size = 56}) {
      final mark = TextPainter(
        text: TextSpan(
          text: '“',
          style: TextStyle(
            fontFamily: 'CoverSerifSC',
            fontFamilyFallback: const ['Georgia', 'serif'],
            fontSize: size,
            height: 0.9,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      mark.paint(canvas, offset);
      mark.dispose();
    }

    switch (theme) {
      case ReadingVisualTheme.archive:
        // 晶透液态 — Pure white Liquid Glass with translucent inner quote card.
        _label(
          canvas,
          'EXCERPT · ${s.code}',
          const Offset(34, 34),
          size: 9.5,
          color: s.muted,
          weight: FontWeight.w600,
          spacing: 1.2,
        );
        drawDatePill(width - 34, 30);
        final cardRect = Rect.fromLTWH(28, 72, width - 56, height - 138);
        _paintGlassPanel(canvas, cardRect, s, radius: 22);
        drawQuoteMark(
          const Offset(46, 94),
          s.foreground.withValues(alpha: 0.14),
        );

      case ReadingVisualTheme.shelf:
        // 深邃黑玻 — Obsidian Liquid Glass with atmospheric concentric rings.
        final ringCenter = Offset(width - 44, 96);
        canvas.drawCircle(
          ringCenter,
          128,
          Paint()
            ..shader = ui.Gradient.radial(
              ringCenter,
              128,
              [
                s.foreground.withValues(alpha: 0.10),
                s.foreground.withValues(alpha: 0.02),
                Colors.transparent,
              ],
              const [0, 0.55, 1],
            ),
        );
        final ringPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..shader = ui.Gradient.linear(
            ringCenter - const Offset(110, 110),
            ringCenter + const Offset(110, 110),
            [
              s.foreground.withValues(alpha: 0.28),
              s.foreground.withValues(alpha: 0.03),
            ],
          );
        canvas.drawCircle(ringCenter, 92, ringPaint);
        canvas.drawCircle(ringCenter, 60, ringPaint);
        _label(
          canvas,
          'EXCERPT · ${s.code}',
          const Offset(34, 34),
          size: 9.5,
          color: s.muted,
          weight: FontWeight.w600,
          spacing: 1.2,
        );
        drawDatePill(width - 34, 30);
        final cardRect = Rect.fromLTWH(28, 72, width - 56, height - 138);
        _paintGlassPanel(canvas, cardRect, s, radius: 22, shadow: false);
        drawQuoteMark(
          const Offset(46, 94),
          s.foreground.withValues(alpha: 0.18),
        );

      case ReadingVisualTheme.editorial:
        // 极简纯境 — Pure white museum placard with hairline frame & serif text.
        _label(
          canvas,
          'EXCERPT · ${s.code}',
          const Offset(44, 36),
          size: 9.5,
          color: s.muted,
          weight: FontWeight.w600,
          spacing: 1.2,
        );
        drawDatePill(width - 44, 32);
        canvas.drawLine(
          const Offset(44, 68),
          Offset(width - 44, 68),
          Paint()
            ..color = s.foreground.withValues(alpha: 0.14)
            ..strokeWidth = 1.0,
        );
        drawQuoteMark(
          const Offset(42, 90),
          s.foreground.withValues(alpha: 0.13),
          size: 52,
        );
        canvas.drawLine(
          Offset(44, height - 68),
          Offset(width - 44, height - 68),
          Paint()
            ..color = s.foreground.withValues(alpha: 0.12)
            ..strokeWidth = 0.8,
        );

      case ReadingVisualTheme.constellation:
        // 静夜时刻 — OLED black midnight reading clock & frosted card.
        _label(
          canvas,
          'MIDNIGHT EXCERPT',
          const Offset(34, 34),
          size: 9.5,
          color: s.muted,
          weight: FontWeight.w600,
          spacing: 1.2,
        );
        final at = data.recordedAt;
        final hour = at?.hour ?? 22;
        final minute = at?.minute ?? 15;
        final clockLabel = at != null
            ? '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}'
            : 'NIGHT';
        _label(
          canvas,
          clockLabel,
          const Offset(34, 56),
          size: 32,
          color: s.foreground,
          weight: FontWeight.w700,
        );
        if (dateLabel() case final d?) {
          _label(
            canvas,
            d,
            const Offset(34, 96),
            size: 10.5,
            color: s.muted,
            spacing: 0.6,
          );
        }
        _paintClockEmblem(
          canvas,
          Offset(width - 62, 74),
          28,
          hour,
          minute,
          s,
        );
        final cardRect = Rect.fromLTWH(28, 128, width - 56, height - 194);
        _paintGlassPanel(canvas, cardRect, s, radius: 22, shadow: false);
        drawQuoteMark(
          const Offset(46, 146),
          s.foreground.withValues(alpha: 0.18),
        );

      case ReadingVisualTheme.signal:
        // 双色分界 — Obsidian glass header + pure white rounded sheet.
        _label(
          canvas,
          'EXCERPT · ${s.code}',
          const Offset(34, 34),
          size: 9.5,
          color: s.muted,
          weight: FontWeight.w600,
          spacing: 1.2,
        );
        drawDatePill(width - 34, 30);
        _label(
          canvas,
          '书页摘录',
          const Offset(34, 62),
          size: 26,
          color: s.foreground,
          weight: FontWeight.w700,
        );
        final sheetRRect = RRect.fromRectAndCorners(
          Rect.fromLTWH(0, 120, width, height - 120),
          topLeft: const Radius.circular(28),
          topRight: const Radius.circular(28),
        );
        canvas.drawRRect(
          sheetRRect,
          Paint()..color = const Color(0xFFFFFFFF),
        );
        canvas.drawRRect(
          sheetRRect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0
            ..color = const Color(0x22FFFFFF),
        );
        drawQuoteMark(
          const Offset(44, 142),
          const Color(0xFF171717).withValues(alpha: 0.12),
        );

      case ReadingVisualTheme.score:
        // 黑白银幕 — Matte dark monochrome cinema frame with film sprockets.
        final holePaint = Paint()..color = s.muted.withValues(alpha: 0.36);
        for (var y = 24.0; y < height - 24; y += 26) {
          for (final x in const [10.0, 462.0]) {
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromLTWH(x, y, 8, 12),
                const Radius.circular(1.5),
              ),
              holePaint,
            );
          }
        }
        _label(
          canvas,
          'FRAME · 01',
          const Offset(38, 32),
          size: 9.5,
          color: s.muted,
          weight: FontWeight.w600,
          spacing: 1.3,
        );
        drawDatePill(width - 38, 28);
        final cardRect = Rect.fromLTWH(34, 68, width - 68, height - 134);
        _paintGlassPanel(canvas, cardRect, s, radius: 16, shadow: false);
        drawQuoteMark(
          Offset(width / 2 - 14, 88),
          s.foreground.withValues(alpha: 0.18),
          size: 48,
        );

      case ReadingVisualTheme.ink:
        // 冷光银玻 — Cool silver-frosted glass with left vertical hairline accent.
        _label(
          canvas,
          'EXCERPT · ${s.code}',
          const Offset(34, 34),
          size: 9.5,
          color: s.muted,
          weight: FontWeight.w600,
          spacing: 1.2,
        );
        drawDatePill(width - 34, 30);
        final cardRect = Rect.fromLTWH(28, 72, width - 56, height - 138);
        _paintGlassPanel(canvas, cardRect, s, radius: 22);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(46, _geometry.top + 4, 2.5, math.max(40, body.height - 8)),
            const Radius.circular(1.25),
          ),
          Paint()..color = s.accent,
        );
        drawQuoteMark(
          const Offset(58, 92),
          s.accent.withValues(alpha: 0.15),
        );

      case ReadingVisualTheme.festival:
        // 柔雾明信片 — Elevated white frosted postcard mat with monochrome seal.
        _label(
          canvas,
          'EXCERPT · ${s.code}',
          const Offset(34, 32),
          size: 9.5,
          color: s.muted,
          weight: FontWeight.w600,
          spacing: 1.2,
        );
        drawDatePill(width - 34, 28);
        final cardRect = Rect.fromLTWH(26, 68, width - 52, height - 132);
        _paintGlassPanel(canvas, cardRect, s, radius: 22);
        // Monochrome EX LIBRIS stamp in top-right of the postcard mat.
        final sealRect = Rect.fromLTWH(cardRect.right - 66, cardRect.top + 18, 46, 46);
        final sealRRect = RRect.fromRectAndRadius(sealRect, const Radius.circular(10));
        canvas.drawRRect(sealRRect, Paint()..color = s.chipBg);
        canvas.drawRRect(
          sealRRect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.9
            ..color = s.foreground.withValues(alpha: 0.18),
        );
        _label(
          canvas,
          readingExportBrandName,
          Offset(sealRect.left + 4, sealRect.top + 10),
          size: 12,
          color: s.foreground,
          weight: FontWeight.w700,
          maxWidth: sealRect.width - 8,
          align: TextAlign.center,
        );
        _label(
          canvas,
          '摘录',
          Offset(sealRect.left + 4, sealRect.top + 27),
          size: 8.5,
          color: s.muted,
          maxWidth: sealRect.width - 8,
          align: TextAlign.center,
        );
        drawQuoteMark(
          const Offset(46, 90),
          s.foreground.withValues(alpha: 0.13),
        );
    }
  }

  Future<Uint8List> png({
    ui.Image? icon,
    ui.Image? artwork,
    bool watermark = true,
    int page = 0,
    int pages = 1,
  }) async {
    final ratio = [
      1080 / width,
      8192 / height,
      math.sqrt(12000000 / (width * height)),
    ].reduce(math.min);
    final pixels = (width * ratio).floor();
    final pixelHeight = (height * ratio).floor();
    final recorder = ui.PictureRecorder();
    paint(
      Canvas(recorder),
      Size(pixels.toDouble(), pixelHeight.toDouble()),
      icon: icon,
      artwork: artwork,
      watermark: watermark,
      page: page,
      pages: pages,
    );
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(pixels, pixelHeight);
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes == null) throw const FormatException('图片生成失败，请重试');
        final png = bytes.buffer.asUint8List();
        if (png.length > 12 * 1024 * 1024) {
          throw const FormatException('摘录内容过长，图片超过保存上限');
        }
        return png;
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  void dispose() {
    body.dispose();
    title.dispose();
    source.dispose();
  }
}

class _QuoteGeometry {
  const _QuoteGeometry(
    this.left,
    this.top,
    this.bodyWidth,
    this.minimumHeight, {
    this.fontSize = 22,
  });
  final double left, top, bodyWidth, minimumHeight, fontSize;

  static _QuoteGeometry forTheme(ReadingVisualTheme theme) => switch (theme) {
    ReadingVisualTheme.archive => const _QuoteGeometry(50, 152, 380, 560),
    ReadingVisualTheme.shelf => const _QuoteGeometry(50, 152, 380, 560),
    ReadingVisualTheme.editorial => const _QuoteGeometry(46, 148, 388, 560),
    ReadingVisualTheme.constellation => const _QuoteGeometry(50, 204, 380, 610),
    ReadingVisualTheme.signal => const _QuoteGeometry(48, 198, 384, 590),
    ReadingVisualTheme.score => const _QuoteGeometry(56, 146, 368, 560, fontSize: 21),
    ReadingVisualTheme.ink => const _QuoteGeometry(62, 152, 364, 560),
    ReadingVisualTheme.festival => const _QuoteGeometry(50, 152, 380, 560),
  };
}

class QuoteCardPage extends StatefulWidget {
  const QuoteCardPage({super.key, required this.data, this.serifFamily});
  final QuoteCardData data;
  final String? serifFamily;
  @override
  State<QuoteCardPage> createState() => _QuoteCardPageState();
}

class _QuoteCardPageState extends State<QuoteCardPage> {
  late final DateTime _artAt = widget.data.recordedAt ?? DateTime.now();
  ReadingVisualTheme _theme = ReadingVisualTheme.archive;
  bool _choosingTheme = false;
  late List<QuoteCardLayout> _cards = _buildCards(_theme);
  int _page = 0;
  bool _watermark = true, _busy = false, _showBookDetails = true;
  ui.Image? _icon;
  String? _error;

  ReadingMomentStyle get _appearance => readingMomentStyle(_theme);

  QuoteCardData get _effectiveData => _showBookDetails
      ? widget.data
      : QuoteCardData(
          text: widget.data.text,
          book: '',
          chapter: '',
          recordedAt: widget.data.recordedAt,
        );

  List<QuoteCardLayout> _buildCards(ReadingVisualTheme theme) =>
      QuoteCardLayout.prepare(
        _effectiveData,
        readingMomentStyle(theme).isDark
            ? QuoteCardStyle.night
            : QuoteCardStyle.paper,
        theme: theme,
        serifFamily: widget.serifFamily,
        artAt: _artAt,
      );

  @override
  void initState() {
    super.initState();
    _loadIcon();
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final preferences = await SharedPreferences.getInstance();
    if (!mounted) return;
    final selected = ReadingVisualTheme.fromId(
      preferences.getString('reading_quote_theme_v1'),
    );
    if (selected != _theme) {
      _changeTheme(selected, save: false);
    }
  }

  Future<void> _loadIcon() async {
    try {
      final bytes = await rootBundle.load('assets/branding/app-icon.png');
      final codec = await ui.instantiateImageCodec(
        bytes.buffer.asUint8List(),
        targetWidth: 96,
      );
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _icon = frame.image);
    } catch (_) {
      if (mounted) setState(() => _error = '图标读取失败，请重新打开分享卡片');
    }
  }

  void _changeTheme(ReadingVisualTheme value, {bool save = true}) {
    if (_theme == value || _busy) return;
    final previous = _cards;
    final next = _buildCards(value);
    setState(() {
      _theme = value;
      _cards = next;
      _page = _cards.isEmpty ? 0 : math.min(_page, _cards.length - 1);
    });
    for (final card in previous) {
      card.dispose();
    }
    if (save) _saveTheme(value);
  }

  void _changeBookDetails(bool value) {
    if (_busy || value == _showBookDetails) return;
    final previous = _cards;
    _showBookDetails = value;
    final next = _buildCards(_theme);
    setState(() {
      _cards = next;
      _page = _cards.isEmpty ? 0 : math.min(_page, _cards.length - 1);
    });
    for (final card in previous) {
      card.dispose();
    }
  }

  Future<void> _saveTheme(ReadingVisualTheme value) async {
    try {
      await (await SharedPreferences.getInstance()).setString(
        'reading_quote_theme_v1',
        value.id,
      );
    } catch (_) {
      if (mounted) showNovelFeedback(context, '主题未能保存，下次可重新选择');
    }
  }

  Future<void> _export(bool share, {String? authorizationToken}) async {
    if (_busy || _cards.isEmpty || (_watermark && _icon == null)) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await _cards[_page].png(
        icon: _icon,
        watermark: _watermark,
        page: _page,
        pages: _cards.length,
      );
      if (!mounted) return;
      final name =
          '文库摘录-${DateTime.now().millisecondsSinceEpoch}-${_page + 1}.png';
      if (share) {
        await LocalPlatform.shareImage(bytes, name);
      } else {
        await LocalPlatform.saveImageToGallery(
          bytes,
          name,
          authorizationToken: authorizationToken,
        );
        if (mounted) showNovelFeedback(context, '已保存到相册');
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is FormatException
              ? error.message
              : share
              ? '图片未能分享，请重试'
              : gallerySaveFailureMessage(error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _icon?.dispose();
    for (final card in _cards) {
      card.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    return ArchiveFeaturePage(
      title: '分享摘录',
      code: 'EXCERPT / EDITION',
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: ListView(
            padding: featurePadding(context),
            children: [
              if (_cards.isEmpty) const AppText('选取一段原文后，即可制作摘录图片。'),
              if (_cards.isNotEmpty)
                SizedBox(
                  height: math.min(
                    540,
                    MediaQuery.sizeOf(context).height * .52,
                  ),
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: QuoteCardLayout.width / _cards[_page].height,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: _appearance.isDark
                                ? const Color(0x26FFFFFF)
                                : const Color(0x16000000),
                            width: 0.9,
                          ),
                          boxShadow: isDarkMode
                              ? const []
                              : const [
                                  BoxShadow(
                                    color: Color(0x14000000),
                                    blurRadius: 20,
                                    offset: Offset(0, 8),
                                  ),
                                ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: InteractiveViewer(
                            key: ValueKey(('quote-zoom', _theme)),
                            minScale: 1,
                            maxScale: 3,
                            child: RepaintBoundary(
                              child: CustomPaint(
                                key: const ValueKey('quote-card-preview'),
                                painter: _QuotePainter(
                                  _cards[_page],
                                  _icon,
                                  _watermark,
                                  _page,
                                  _cards.length,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 18),
              GlassTextButton(
                key: const ValueKey('quote-theme-picker'),
                onPressed: _busy
                    ? null
                    : () => setState(() => _choosingTheme = !_choosingTheme),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppText('主题 · ${_appearance.label}'),
                    const SizedBox(width: 10),
                    Icon(
                      _choosingTheme
                          ? CupertinoIcons.chevron_up
                          : CupertinoIcons.chevron_down,
                      size: 13,
                    ),
                  ],
                ),
              ),
              TweenAnimationBuilder<double>(
                tween: Tween(end: _choosingTheme ? 1 : 0),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : NovelMotion.enter,
                curve: NovelMotion.ease,
                builder: (context, value, _) => ClipRect(
                  child: Align(
                    alignment: Alignment.topCenter,
                    heightFactor: value,
                    child: value == 0
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.only(top: 14),
                            child: ReadingVisualThemePicker(
                              value: _theme,
                              presentationFor: readingMomentThemePresentation,
                              onChanged: _busy
                                  ? null
                                  : (value) => _changeTheme(value),
                            ),
                          ),
                  ),
                ),
              ),
              if (_cards.length > 1) ...[
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    GlassIconButton(
                      icon: CupertinoIcons.chevron_left,
                      label: '上一张摘录',
                      onPressed: _busy || _page == 0
                          ? null
                          : () => setState(() => _page--),
                    ),
                    const SizedBox(width: 12),
                    AppText('${_page + 1} / ${_cards.length}'),
                    const SizedBox(width: 12),
                    GlassIconButton(
                      icon: CupertinoIcons.chevron_right,
                      label: '下一张摘录',
                      onPressed: _busy || _page + 1 == _cards.length
                          ? null
                          : () => setState(() => _page++),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              ContentPanel(
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Expanded(child: AppText('显示书籍信息')),
                        AppControls.toggle(
                          context,
                          key: const ValueKey('quote-book-details'),
                          value: _showBookDetails,
                          onChanged: _busy ? null : _changeBookDetails,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Expanded(child: AppText('图标水印')),
                        AppControls.toggle(
                          context,
                          key: const ValueKey('quote-watermark'),
                          value: _watermark,
                          onChanged: _busy
                              ? null
                              : (value) => setState(() => _watermark = value),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: GallerySaveButton(
                      enabled:
                          !_busy &&
                          _cards.isNotEmpty &&
                          (!_watermark || _icon != null),
                      foreground: Theme.of(context).colorScheme.surface,
                      background: Theme.of(context).colorScheme.onSurface,
                      onSave: (token) =>
                          _export(false, authorizationToken: token),
                      onError: (error) => setState(
                        () => _error = gallerySaveFailureMessage(error),
                      ),
                      builder: (onPressed) => GlassTextButton(
                        key: const ValueKey('quote-save-image'),
                        onPressed: onPressed,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const ArchiveIcon(
                              CupertinoIcons.arrow_down_to_line,
                              size: 17,
                            ),
                            const SizedBox(width: 6),
                            AppText(
                              _busy
                                  ? '正在生成…'
                                  : _cards.length > 1
                                  ? '保存此页'
                                  : '保存图片',
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GlassTextButton(
                      key: const ValueKey('quote-share-image'),
                      onPressed:
                          _busy ||
                              _cards.isEmpty ||
                              (_watermark && _icon == null)
                          ? null
                          : () => _export(true),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const ArchiveIcon(
                            CupertinoIcons.square_arrow_up,
                            size: 17,
                          ),
                          const SizedBox(width: 6),
                          AppText(_cards.length > 1 ? '分享此页' : '分享图片'),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              FeatureError(_error),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuotePainter extends CustomPainter {
  const _QuotePainter(
    this.card,
    this.icon,
    this.watermark,
    this.page,
    this.pages,
  );
  final QuoteCardLayout card;
  final ui.Image? icon;
  final bool watermark;
  final int page, pages;

  @override
  void paint(Canvas canvas, Size size) => card.paint(
    canvas,
    size,
    icon: icon,
    watermark: watermark,
    page: page,
    pages: pages,
  );

  @override
  bool shouldRepaint(_QuotePainter old) =>
      card != old.card ||
      icon != old.icon ||
      watermark != old.watermark ||
      page != old.page ||
      pages != old.pages;
}
