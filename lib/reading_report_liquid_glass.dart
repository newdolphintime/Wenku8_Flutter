part of 'reading_report_layout.dart';

/// Unified Monochrome Liquid Glass editorial report composer for all 8
/// [ReadingReportTemplate] styles. Uses zero anime/cartoon illustration assets
/// and renders live reading metrics, charts, calendars, real book covers, and
/// excerpts inside frosted glass cards.
class _LiquidGlassReportComposer extends _ReferencePosterComposer {
  _LiquidGlassReportComposer(
    super.data,
    super.options,
    super.translate,
    super.components,
  );

  ReadingMomentStyle get _style => readingMomentStyle(options.template.theme);
  bool get _isSplit => options.template == ReadingReportTemplate.signal;
  bool get _isFilm => options.template == ReadingReportTemplate.score;
  bool get _isClock => options.template == ReadingReportTemplate.constellation;
  bool get _isObsidian => options.template == ReadingReportTemplate.shelf;
  bool get _isSilver => options.template == ReadingReportTemplate.ink;
  bool get _isPostcard => options.template == ReadingReportTemplate.festival;
  bool get _isPure => options.template == ReadingReportTemplate.editorial;

  double get _marginX => _isFilm ? 36.0 : 28.0;
  double get _cardWidth => ReadingReportLayout.width - _marginX * 2;
  double get _cardPadX => 22.0;
  double get _cardPadY => 20.0;
  double get _innerWidth => _cardWidth - _cardPadX * 2;

  late final ReadingReportColors _splitBodyColors = readingReportBodyColors(
    options,
  );

  late final ReadingMomentStyle _splitBodyStyle = readingMomentStyle(
    ReadingVisualTheme.archive,
  );

  ReadingMomentStyle get _activeStyle =>
      _isSplit && identical(_sectionColors, _splitBodyColors)
      ? _splitBodyStyle
      : _style;

  /// Paints arbitrary Chinese/Latin text using the full Source Han Serif SC
  /// font (`CoverSerifSC`) when [serif] is true, avoiding the subsetted
  /// `ReadingSerifDisplay` font that misses arbitrary user/title characters.
  double _printEditorial(
    String value,
    double x,
    double top, {
    required double width,
    double size = 14,
    double height = 1.4,
    FontWeight weight = FontWeight.normal,
    Color? color,
    bool serif = false,
    bool display = false,
    bool measure = false,
    TextAlign align = TextAlign.left,
  }) {
    final text = translate(value);
    if (!measure) labels.add(text);
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: display
              ? 'ReadingDisplay'
              : serif
              ? (components?.serifFamily ?? 'CoverSerifSC')
              : 'CupertinoSystemText',
          fontFamilyFallback: serif
              ? const ['CoverSerifSC', 'Noto Serif CJK SC', 'CupertinoSystemText']
              : const ['CupertinoSystemText'],
          fontSize: size,
          height: height,
          fontWeight: weight,
          color: color ?? colors.ink,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: align,
    )..layout(minWidth: align == TextAlign.left ? 0 : width, maxWidth: width);
    try {
      if (!measure) painter.paint(canvas, Offset(x, top));
      return painter.height;
    } finally {
      painter.dispose();
    }
  }

  double _measureIntrinsicWidth(
    String value, {
    required double size,
    bool display = false,
    FontWeight weight = FontWeight.normal,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: translate(value),
        style: TextStyle(
          fontFamily: display ? 'ReadingDisplay' : 'CupertinoSystemText',
          fontFamilyFallback: const ['CupertinoSystemText'],
          fontSize: size,
          fontWeight: weight,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    try {
      return painter.width;
    } finally {
      painter.dispose();
    }
  }

  @override
  ReadingReportLayout compose() {
    // Record foreground content onto a child picture so we know the exact total
    // height before painting the full-bleed Liquid Glass backdrop & rim beneath.
    final contentRecorder = ui.PictureRecorder();
    ui.Picture? contentPicture;
    canvas = Canvas(contentRecorder);
    try {
      y = _drawHero();
      final splitTop = y;
      final visible = readingReportVisibleModules(data, options);

      if (_isSplit) {
        // Paint the white rounded sheet below the dark obsidian hero.
        final sheetRecorder = ui.PictureRecorder();
        final savedCanvas = canvas;
        final savedColors = _sectionColors;
        ui.Picture? sheetPicture;
        canvas = Canvas(sheetRecorder);
        _sectionColors = _splitBodyColors;
        try {
          y = splitTop + 26;
          if (visible.isEmpty) {
            y = _drawEmptyCard(y);
          } else {
            _drawAllModules(visible);
          }
          y = _drawGlassFooter(y);
          sheetPicture = sheetRecorder.endRecording();
        } catch (_) {
          if (sheetRecorder.isRecording) sheetRecorder.endRecording().dispose();
          rethrow;
        } finally {
          canvas = savedCanvas;
          _sectionColors = savedColors;
        }
        try {
          final sheetRect = Rect.fromLTWH(0, splitTop, 600, y - splitTop + 24);
          final sheetRRect = RRect.fromRectAndCorners(
            sheetRect,
            topLeft: const Radius.circular(28),
            topRight: const Radius.circular(28),
          );
          canvas.drawRRect(sheetRRect, Paint()..color = const Color(0xFFFFFFFF));
          canvas.drawRRect(
            sheetRRect,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.0
              ..color = const Color(0x28FFFFFF),
          );
          canvas.drawPicture(sheetPicture);
        } finally {
          sheetPicture.dispose();
        }
        y += 24;
      } else {
        y += 20;
        if (visible.isEmpty) {
          y = _drawEmptyCard(y);
        } else {
          _drawAllModules(visible);
        }
        y = _drawGlassFooter(y);
        y += 28;
      }
      contentPicture = contentRecorder.endRecording();
    } catch (_) {
      if (contentRecorder.isRecording) contentRecorder.endRecording().dispose();
      rethrow;
    }

    final totalHeight = math.max(520.0, y);
    final finalRecorder = ui.PictureRecorder();
    canvas = Canvas(finalRecorder);
    try {
      _paintCanvasBackdrop(totalHeight);
      canvas.drawPicture(contentPicture);
      if (_isFilm) {
        _paintFilmSprockets(totalHeight);
      }
    } catch (_) {
      if (finalRecorder.isRecording) finalRecorder.endRecording().dispose();
      rethrow;
    } finally {
      contentPicture.dispose();
    }
    return finishPlate(finalRecorder, totalHeight);
  }

  void _paintCanvasBackdrop(double totalHeight) {
    final rect = Rect.fromLTWH(0, 0, ReadingReportLayout.width, totalHeight);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(ReadingReportLayout.width, totalHeight),
          [_style.bgStart, _style.bgEnd],
        ),
    );
    if (_style.sheen.a > 0) {
      // Soft top-left luminous refraction pool.
      canvas.drawRect(
        Rect.fromLTWH(0, 0, ReadingReportLayout.width, math.min(totalHeight, 900)),
        Paint()
          ..shader = ui.Gradient.radial(
            const Offset(90, 40),
            560,
            [_style.sheen, _style.sheen.withValues(alpha: 0)],
          ),
      );
      // Subtle diagonal liquid-glass light reflection sweep.
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.linear(
            const Offset(0, 0),
            Offset(ReadingReportLayout.width, math.min(totalHeight, 1200)),
            [
              Colors.transparent,
              _style.sheen.withValues(alpha: _style.isDark ? 0.06 : 0.28),
              Colors.transparent,
            ],
            const [0.14, 0.46, 0.80],
          ),
      );
    }
  }

  void _paintFilmSprockets(double totalHeight) {
    final paint = Paint()..color = _style.muted.withValues(alpha: 0.34);
    for (var sy = 24.0; sy < totalHeight - 24; sy += 26.0) {
      for (final sx in const [9.0, 583.0]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(sx, sy, 8, 12),
            const Radius.circular(1.5),
          ),
          paint,
        );
      }
    }
  }

  double _drawHero() {
    var top = 28.0;
    final left = _marginX;
    final width = _cardWidth;

    // Optional decorative geometric backdrop inside the hero (zero anime art).
    if (_isObsidian) {
      _paintObsidianHeroRings(const Offset(520, 145), 148);
    }

    // Top brand bar: app icon + 文库 + English style code + date range pill.
    final logo = components?.art;
    var brandX = left;
    if (logo != null) {
      const iconSize = 24.0;
      final iconRect = Rect.fromLTWH(brandX, top, iconSize, iconSize);
      canvas.save();
      canvas.clipRRect(
        RRect.fromRectAndRadius(iconRect, const Radius.circular(6)),
      );
      canvas.drawImageRect(
        logo,
        Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()),
        iconRect,
        Paint()..filterQuality = FilterQuality.medium,
      );
      canvas.restore();
      canvas.drawRRect(
        RRect.fromRectAndRadius(iconRect, const Radius.circular(6)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7
          ..color = _style.panelBorder,
      );
      brandX += iconSize + 10;
    }

    // Date range pill sized dynamically so it never wraps or overlaps style code.
    final rangeLabel = range;
    final rangeIntrinsic = _measureIntrinsicWidth(
      rangeLabel,
      size: 10.5,
      display: true,
    );
    final pillW = (rangeIntrinsic + 24).clamp(112.0, width * 0.48);
    final pillLeft = left + width - pillW;
    final pillRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(pillLeft, top, pillW, 24),
      const Radius.circular(12),
    );
    canvas.drawRRect(pillRect, Paint()..color = _style.chipBg);
    canvas.drawRRect(
      pillRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.75
        ..color = _style.panelBorder,
    );
    printText(
      rangeLabel,
      pillRect.left + 8,
      top + 5,
      width: pillW - 16,
      size: 10.5,
      display: true,
      color: colors.muted,
      align: TextAlign.center,
      height: 1.15,
    );

    printText(
      readingExportBrandName,
      brandX,
      top + 3,
      width: 44,
      size: 14,
      weight: FontWeight.w700,
      color: colors.ink,
      height: 1.2,
    );
    final codeLeft = brandX + 38;
    final codeMaxW = math.max(0.0, pillLeft - codeLeft - 10);
    if (codeMaxW >= 48) {
      printText(
        _style.code,
        codeLeft,
        top + 5,
        width: codeMaxW,
        size: 10.5,
        weight: FontWeight.w600,
        color: colors.muted,
        height: 1.2,
      );
    }

    top += 42;
    if (_isPure) {
      rule(left, top, width, color: colors.ink.withValues(alpha: 0.14));
      top += 20;
    }

    // Hero title + optional nickname + right emblem (clock / stamp).
    final hasRightEmblem = _isClock || _isPostcard;
    final titleWidth = hasRightEmblem ? width - 92 : width;
    final titleLeft = _isSilver ? left + 16 : left;
    final effectiveTitleWidth = _isSilver ? titleWidth - 16 : titleWidth;
    final titleTop = top;

    final titleH = _printEditorial(
      _displayTitle,
      titleLeft,
      top,
      width: effectiveTitleWidth,
      size: _displayTitle.length <= 6 ? 38 : 30,
      serif: _style.prefersSerif,
      weight: FontWeight.w800,
      color: colors.ink,
      height: 1.18,
    );
    top += titleH + 6;

    final nick = options.nickname.trim();
    if (nick.isNotEmpty) {
      top +=
          printText(
            nick,
            titleLeft,
            top,
            width: effectiveTitleWidth,
            size: 13.5,
            weight: FontWeight.w500,
            color: colors.muted,
            height: 1.35,
          ) +
          4;
    } else {
      top +=
          printText(
            '${data.period} 天阅读档案 · ${_style.label}',
            titleLeft,
            top,
            width: effectiveTitleWidth,
            size: 12.5,
            color: colors.muted,
            height: 1.35,
          ) +
          4;
    }

    if (_isSilver) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, titleTop + 4, 3, math.max(36, top - titleTop - 8)),
          const Radius.circular(1.5),
        ),
        Paint()..color = colors.accent,
      );
    }

    if (_isClock) {
      final dialCenter = Offset(left + width - 38, titleTop + 34);
      final peakHour = _peakReadingHour();
      _paintHeroClock(dialCenter, 32, peakHour, 0);
    } else if (_isPostcard) {
      _paintPostcardSeal(Rect.fromLTWH(left + width - 66, titleTop + 2, 64, 64));
    }

    top = math.max(top, titleTop + (hasRightEmblem ? 74 : 0)) + 16;

    // Frosted Hero Summary Strip (dynamically sized so long durations never collide).
    final duration = readingReportDuration(
      data.periodSeconds,
      observed: data.observedDays > 0,
    );
    final innerX = left + _cardPadX;
    final innerW = width - _cardPadX * 2;
    final durationText = duration.observed
        ? '${duration.value}${duration.unit}${duration.remainder == null ? '' : ' ${duration.remainder}${duration.remainderUnit}'}'
        : '尚未记录';
    final durationSize = !duration.observed
        ? 28.0
        : durationText.length > 10
        ? 28.0
        : 36.0;
    final durationH = printMeasure(
      durationText,
      innerW,
      size: durationSize,
      display: duration.observed,
      weight: FontWeight.w700,
      height: 1.15,
    );
    final tileTop = top + 38 + durationH + 14;
    const tileH = 48.0;
    final heroCardHeight = (tileTop - top) + tileH + 16;
    final heroCardRect = Rect.fromLTWH(left, top, width, heroCardHeight);
    _paintGlassPanel(heroCardRect, _style, radius: 20);

    printText(
      '本期累计阅读时长',
      innerX,
      top + 18,
      width: innerW,
      size: 11.5,
      weight: FontWeight.w500,
      color: colors.muted,
      height: 1.2,
    );

    printText(
      durationText,
      innerX,
      top + 38,
      width: innerW,
      size: durationSize,
      display: duration.observed,
      weight: FontWeight.w700,
      color: colors.ink,
      height: 1.15,
    );

    // Three compact metric tiles inside the hero glass card.
    const gap = 10.0;
    final tileW = (innerW - gap * 2) / 3;
    final metrics = [
      ('活跃天数', '$_activeDays 天'),
      ('相伴书目', '$_bookCount 本'),
      ('最长连续', '${data.longestStreak} 天'),
    ];
    for (var i = 0; i < metrics.length; i++) {
      final tx = innerX + i * (tileW + gap);
      final tileRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(tx, tileTop, tileW, tileH),
        const Radius.circular(12),
      );
      canvas.drawRRect(tileRect, Paint()..color = _style.chipBg);
      canvas.drawRRect(
        tileRect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7
          ..color = _style.panelBorder,
      );
      printText(
        metrics[i].$1,
        tx + 10,
        tileTop + 8,
        width: tileW - 20,
        size: 10,
        color: colors.muted,
        height: 1.2,
      );
      printText(
        metrics[i].$2,
        tx + 10,
        tileTop + 24,
        width: tileW - 20,
        size: 14.5,
        display: true,
        weight: FontWeight.w700,
        color: colors.ink,
        height: 1.2,
      );
    }

    return heroCardRect.bottom + (_isSplit ? 24 : 0);
  }

  int _peakReadingHour() {
    final matrix = data.analysis.weekHourMatrix;
    if (!matrix.hasData) return 21;
    var bestHour = 21;
    var bestMs = -1;
    for (var hour = 0; hour < 24; hour++) {
      var sum = 0;
      for (var day = 0; day < 7; day++) {
        sum += matrix.milliseconds[day][hour];
      }
      if (sum > bestMs) {
        bestMs = sum;
        bestHour = hour;
      }
    }
    return bestHour;
  }

  void _paintObsidianHeroRings(Offset center, double radius) {
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = ui.Gradient.radial(
          center,
          radius,
          [
            colors.ink.withValues(alpha: 0.09),
            colors.ink.withValues(alpha: 0.02),
            Colors.transparent,
          ],
          const [0, 0.58, 1],
        ),
    );
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = ui.Gradient.linear(
        center - Offset(radius, radius),
        center + Offset(radius, radius),
        [colors.ink.withValues(alpha: 0.24), colors.ink.withValues(alpha: 0.03)],
      );
    canvas.drawCircle(center, radius * 0.72, ring);
    canvas.drawCircle(center, radius * 0.46, ring);
  }

  void _paintHeroClock(Offset center, double radius, int hour, int minute) {
    canvas.drawCircle(center, radius, Paint()..color = _style.chipBg);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = _style.panelBorder,
    );
    final tickPaint = Paint()
      ..color = colors.muted.withValues(alpha: 0.55)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.0;
    for (var i = 0; i < 12; i++) {
      final a = i * math.pi / 6;
      final inner = i % 3 == 0 ? radius - 6.5 : radius - 3.5;
      canvas.drawLine(
        center + Offset(math.cos(a) * inner, math.sin(a) * inner),
        center + Offset(math.cos(a) * (radius - 1.5), math.sin(a) * (radius - 1.5)),
        tickPaint,
      );
    }
    final hAngle = ((hour % 12) + minute / 60) * math.pi / 6 - math.pi / 2;
    final mAngle = (minute / 60) * 2 * math.pi - math.pi / 2;
    canvas.drawLine(
      center,
      center + Offset(math.cos(hAngle) * radius * 0.46, math.sin(hAngle) * radius * 0.46),
      Paint()
        ..color = colors.ink
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2.0,
    );
    canvas.drawLine(
      center,
      center + Offset(math.cos(mAngle) * radius * 0.68, math.sin(mAngle) * radius * 0.68),
      Paint()
        ..color = colors.accent
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.4,
    );
    canvas.drawCircle(center, 2.2, Paint()..color = colors.ink);
  }

  void _paintPostcardSeal(Rect rect) {
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(12));
    canvas.drawRRect(rrect, Paint()..color = _style.chipBg);
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = colors.ink.withValues(alpha: 0.2),
    );
    printText(
      'EX LIBRIS',
      rect.left + 4,
      rect.top + 11,
      width: rect.width - 8,
      size: 7.5,
      weight: FontWeight.w600,
      color: colors.muted,
      align: TextAlign.center,
      height: 1.1,
    );
    printText(
      readingExportBrandName,
      rect.left + 4,
      rect.top + 24,
      width: rect.width - 8,
      size: 16,
      weight: FontWeight.w700,
      color: colors.ink,
      align: TextAlign.center,
      height: 1.1,
    );
    printText(
      '${data.today.year}',
      rect.left + 4,
      rect.top + 45,
      width: rect.width - 8,
      size: 9.5,
      display: true,
      color: colors.muted,
      align: TextAlign.center,
      height: 1.1,
    );
  }

  void _paintGlassPanel(
    Rect rect,
    ReadingMomentStyle s, {
    double radius = 20,
  }) {
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    if (!s.isDark && !_isPure) {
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

  double _drawEmptyCard(double top) {
    final s = _activeStyle;
    final rect = Rect.fromLTWH(_marginX, top, _cardWidth, 108);
    _paintGlassPanel(rect, s, radius: 20);
    printText(
      options.modules.isEmpty ? '这一页，只留给此刻的你。' : '这段时间，还没有可展开的阅读记录。',
      _marginX + _cardPadX,
      top + 38,
      width: _innerWidth,
      size: 18,
      color: colors.muted,
      align: TextAlign.center,
      height: 1.5,
    );
    return rect.bottom + 18;
  }

  void _drawAllModules(Set<ReadingReportModule> visible) {
    const order = [
      ReadingReportModule.rhythm,
      ReadingReportModule.days,
      ReadingReportModule.calendar,
      ReadingReportModule.books,
      ReadingReportModule.progress,
      ReadingReportModule.collection,
      ReadingReportModule.excerpts,
    ];
    for (final module in order) {
      if (!visible.contains(module)) continue;
      _emitGlassCard(module, (w) => _drawModuleContent(module, w));
    }
  }

  void _emitGlassCard(
    ReadingReportModule module,
    double Function(double width) drawBody,
  ) {
    final s = _activeStyle;
    final block = plate(module, _innerWidth, (w) {
      var cursor = _drawCardHeader(module, w);
      final bodyTop = cursor;
      final bodyH = _at(bodyTop, w, drawBody, gap: 0);
      cursor = math.max(cursor, bodyH);
      return cursor;
    });
    final cardHeight = block.height + _cardPadY * 2;
    final cardRect = Rect.fromLTWH(_marginX, y, _cardWidth, cardHeight);
    _paintGlassPanel(cardRect, s, radius: 20);
    // Draw the recorded content inside the card and register the full card Rect.
    canvas.save();
    canvas.translate(_marginX + _cardPadX, y + _cardPadY);
    canvas.drawPicture(block.picture);
    canvas.restore();
    block.picture.dispose();
    registerSection(module, cardRect);
    y += cardHeight + 18;
  }

  double _drawCardHeader(ReadingReportModule module, double width) {
    final number = '${++serial}'.padLeft(2, '0');
    final eyebrow = _isFilm
        ? 'FRAME · $number / ${module.name.toUpperCase()}'
        : '$number / ${module.name.toUpperCase()}';
    final left = _isSilver ? 12.0 : 0.0;
    final top = 0.0;
    printText(
      eyebrow,
      left,
      top,
      width: width - left,
      size: 9.5,
      weight: FontWeight.w600,
      color: colors.muted,
      height: 1.2,
    );
    final titleH = _printEditorial(
      module.label,
      left,
      top + 15,
      width: width - left,
      size: 20,
      serif: _activeStyle.prefersSerif,
      weight: FontWeight.w700,
      color: colors.ink,
      height: 1.25,
    );
    if (_isSilver) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, 2, 2.5, 15 + titleH - 4),
          const Radius.circular(1.25),
        ),
        Paint()..color = colors.accent,
      );
    }
    final dividerY = 15 + titleH + 12;
    if (_isPostcard) {
      _drawDashedRule(0, dividerY, width, colors.ink.withValues(alpha: 0.16));
    } else {
      rule(0, dividerY, width, color: _activeStyle.panelBorder);
    }
    return dividerY + 16;
  }

  void _drawDashedRule(double x, double yPos, double width, Color color) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.0;
    for (var cx = x; cx < x + width; cx += 11) {
      canvas.drawLine(
        Offset(cx, yPos),
        Offset(math.min(cx + 5.5, x + width), yPos),
        paint,
      );
    }
  }

  double _drawModuleContent(ReadingReportModule module, double width) =>
      switch (module) {
        ReadingReportModule.rhythm => _drawRhythmModule(width),
        ReadingReportModule.days => _drawDaysModule(width),
        ReadingReportModule.calendar => drawReadingCalendar(width, heading: false),
        ReadingReportModule.books => _drawBooksModule(width),
        ReadingReportModule.progress => _drawProgressModule(width),
        ReadingReportModule.collection => _drawCollectionModule(width),
        ReadingReportModule.excerpts => _drawExcerptsModule(width),
      };

  double _drawRhythmModule(double width) {
    var top = _drawRhythmBars(width);
    top = _at(top, width, _timeSummary, gap: 14);
    if (data.analysis.weekHourMatrix.hasData) {
      top = _at(
        top,
        width,
        (w) => printWeekHourHeatmap(w, dark: night),
        gap: 16,
      );
    }
    if (data.analysis.sessionLengths.hasData) {
      top = _at(
        top,
        width,
        (w) => printSessionLengths(w, dark: night),
        gap: 12,
      );
    }
    return top;
  }

  double _drawRhythmBars(double width) {
    final useMonths = data.months.length > 2;
    final values = useMonths
        ? [for (final m in data.months) (m.seconds ?? 0).toDouble()]
        : [for (final s in data.seconds) (s ?? 0).toDouble()];
    final labelsList = useMonths
        ? [for (final m in data.months) '${m.date.month}月']
        : [
            for (final d in data.dates)
              '${d.month}.${d.day}',
          ];
    if (values.isEmpty) return 0;
    final maxVal = values.fold<double>(0, math.max);
    if (maxVal <= 0) return 0;

    const chartH = 96.0;
    final count = values.length;
    final slotW = width / count;
    final barW = math.max(3.0, math.min(22.0, slotW * 0.56));
    final trackPaint = Paint()..color = _activeStyle.chipBg;

    for (var i = 0; i < count; i++) {
      final bx = i * slotW + (slotW - barW) / 2;
      final trackRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(bx, 0, barW, chartH),
        Radius.circular(math.min(5.0, barW / 2)),
      );
      canvas.drawRRect(trackRect, trackPaint);
      final ratio = values[i] / maxVal;
      if (ratio > 0) {
        final h = math.max(4.0, chartH * ratio);
        final barRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(bx, chartH - h, barW, h),
          Radius.circular(math.min(5.0, barW / 2)),
        );
        canvas.drawRRect(
          barRect,
          Paint()
            ..color = ratio >= 0.99
                ? colors.accent
                : colors.accent.withValues(alpha: 0.36 + 0.54 * ratio),
        );
      }
    }

    // Sparse clean axis labels (first, middle, last or every month if <= 8).
    final labelY = chartH + 8;
    if (useMonths && count <= 8) {
      for (var i = 0; i < count; i++) {
        printText(
          labelsList[i],
          i * slotW,
          labelY,
          width: slotW,
          size: 10,
          color: colors.muted,
          align: TextAlign.center,
          height: 1.1,
        );
      }
    } else {
      final indices = {0, count ~/ 2, count - 1};
      for (final i in indices) {
        final align = i == 0
            ? TextAlign.left
            : i == count - 1
            ? TextAlign.right
            : TextAlign.center;
        final lx = i == 0
            ? 0.0
            : i == count - 1
            ? width - 72
            : (i * slotW + slotW / 2 - 36).clamp(0.0, width - 72);
        printText(
          labelsList[i],
          lx,
          labelY,
          width: 72,
          size: 10,
          color: colors.muted,
          align: align,
          height: 1.1,
        );
      }
    }
    return labelY + 24;
  }

  double _drawDaysModule(double width) {
    var top = 0.0;
    const gap = 10.0;
    final tileW = (width - gap) / 2;
    final avgLabel = data.observedDays == 0
        ? '—'
        : statisticsDuration(data.averageSeconds);
    final peakLabel = data.peakDate == null
        ? '—'
        : '${data.peakDate!.month}.${data.peakDate!.day} · ${statisticsDuration(data.peakSeconds)}';
    final activeRatio = data.activeRatio;
    final ratioLabel = activeRatio == null
        ? '—'
        : '${(activeRatio * 100).round()}%';
    final rows = [
      ('已记录自然日', '${data.observedDays} 天', '活跃占比', ratioLabel),
      ('日均阅读时长', avgLabel, '单日最高', peakLabel),
    ];
    for (final row in rows) {
      final leftValH = printMeasure(
        row.$2,
        tileW - 24,
        size: row.$2.length > 12 ? 13.5 : 15.0,
        display: true,
        weight: FontWeight.w700,
        height: 1.25,
      );
      final rightValH = printMeasure(
        row.$4,
        tileW - 24,
        size: row.$4.length > 12 ? 13.5 : 15.0,
        display: true,
        weight: FontWeight.w700,
        height: 1.25,
      );
      final rowH = math.max<double>(
        58.0,
        26.0 + math.max<double>(leftValH, rightValH) + 12.0,
      );
      for (var col = 0; col < 2; col++) {
        final tx = col * (tileW + gap);
        final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(tx, top, tileW, rowH),
          const Radius.circular(12),
        );
        canvas.drawRRect(rect, Paint()..color = _activeStyle.chipBg);
        canvas.drawRRect(
          rect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.7
            ..color = _activeStyle.panelBorder,
        );
        final val = col == 0 ? row.$2 : row.$4;
        printText(
          col == 0 ? row.$1 : row.$3,
          tx + 12,
          top + 9,
          width: tileW - 24,
          size: 10.5,
          color: colors.muted,
          height: 1.2,
        );
        printText(
          val,
          tx + 12,
          top + 26,
          width: tileW - 24,
          size: val.length > 12 ? 13.5 : 15.0,
          display: true,
          weight: FontWeight.w700,
          color: colors.ink,
          height: 1.25,
        );
      }
      top += rowH + 10;
    }
    if (data.analysis.bookDayDistribution.hasData) {
      top = _at(
        top + 4,
        width,
        (w) => printBookDayDistribution(w, dark: night),
        gap: 8,
      );
    }
    return top;
  }

  double _drawBooksModule(double width) {
    var top = 0.0;
    final books = _rankedBooks;
    if (books.isEmpty) {
      return printText(
        '本期尚未留下相伴书目。',
        0,
        top,
        width: width,
        size: 14,
        color: colors.muted,
      );
    }
    final maxMs = books.map(_bookMilliseconds).fold<int>(0, math.max);
    final covers = components?.bookCovers ?? const <ui.Image>[];
    for (var i = 0; i < books.length; i++) {
      final book = books[i];
      final cover = i < covers.length ? covers[i] : null;
      const coverW = 46.0;
      const coverH = 65.0;
      final textX = cover != null ? coverW + 14.0 : 28.0;
      final textW = width - textX;

      if (cover != null) {
        final cRect = Rect.fromLTWH(0, top, coverW, coverH);
        final cRRect = RRect.fromRectAndRadius(cRect, const Radius.circular(6));
        canvas.save();
        canvas.clipRRect(cRRect);
        canvas.drawImageRect(
          cover,
          Rect.fromLTWH(0, 0, cover.width.toDouble(), cover.height.toDouble()),
          cRect,
          Paint()..filterQuality = FilterQuality.medium,
        );
        canvas.restore();
        canvas.drawRRect(
          cRRect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.75
            ..color = _activeStyle.panelBorder,
        );
      } else {
        printText(
          '${i + 1}'.padLeft(2, '0'),
          0,
          top + 2,
          width: 24,
          size: 13,
          display: true,
          weight: FontWeight.w700,
          color: colors.muted,
          height: 1.2,
        );
      }

      final displayTitle = options.hideBookTitles
          ? '书籍 ${(i + 1).toString().padLeft(2, '0')}'
          : _hasTitle(book.title)
          ? book.title
          : '书籍 ${(i + 1).toString().padLeft(2, '0')}';
      var rowY =
          top +
          printText(
            displayTitle,
            textX,
            top,
            width: textW,
            size: 15,
            weight: FontWeight.w700,
            color: colors.ink,
            height: 1.35,
          );
      final metaParts = <String>[
        if (!options.hideAuthorNames &&
            book.book != null &&
            readingReportHasAuthorText(book.book!.author))
          book.book!.author.trim(),
        if (_bookDuration(book).isNotEmpty) _bookDuration(book),
      ];
      if (metaParts.isNotEmpty) {
        rowY +=
            4 +
            printText(
              metaParts.join(' · '),
              textX,
              rowY + 4,
              width: textW,
              size: 11.5,
              color: colors.muted,
              height: 1.3,
            );
      }

      final ms = _bookMilliseconds(book);
      if (maxMs > 0 && ms > 0) {
        final barY = rowY + 9;
        final barTrack = RRect.fromRectAndRadius(
          Rect.fromLTWH(textX, barY, textW, 4),
          const Radius.circular(2),
        );
        canvas.drawRRect(barTrack, Paint()..color = _activeStyle.chipBg);
        final fillW = math.max(6.0, textW * (ms / maxMs));
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(textX, barY, fillW, 4),
            const Radius.circular(2),
          ),
          Paint()
            ..color = i == 0
                ? colors.accent
                : colors.accent.withValues(alpha: 0.55),
        );
        rowY = barY + 6;
      }

      top = math.max(rowY, cover != null ? top + coverH : rowY) + 14;
      if (i < books.length - 1) {
        rule(0, top - 7, width, color: _activeStyle.panelBorder);
      }
    }

    if (data.analysis.months.length > 1) {
      top = _at(top + 4, width, (w) => printBookJourney(w, dark: night), gap: 6);
    }
    return top;
  }

  double _drawProgressModule(double width) {
    final h = _progressContent(width, heading: false);
    if (h > 0) return h;
    return printText(
      '暂无可展示的阅读进度数据。',
      0,
      0,
      width: width,
      size: 13.5,
      color: colors.muted,
    );
  }

  double _drawCollectionModule(double width) {
    final h = _collectionContent(width, heading: false);
    if (h > 0) return h;
    return printText(
      '暂无可展示的藏书构成数据。',
      0,
      0,
      width: width,
      size: 13.5,
      color: colors.muted,
    );
  }

  double _drawExcerptsModule(double width) {
    final h = _echoContent(width, heading: false);
    if (h > 0) return h;
    return printText(
      '尚未留下摘录与书签。',
      0,
      0,
      width: width,
      size: 13.5,
      color: colors.muted,
    );
  }

  double _drawGlassFooter(double top) {
    final left = _marginX;
    final width = _cardWidth;
    var cursor = top + 6;
    if (_isPostcard) {
      _drawDashedRule(left, cursor, width, colors.ink.withValues(alpha: 0.18));
    } else {
      rule(left, cursor, width, color: _activeStyle.panelBorder);
    }
    cursor += 18;
    final note = options.note.trim();
    if (note.isNotEmpty) {
      cursor +=
          _printEditorial(
            note,
            left,
            cursor,
            width: width,
            size: 14,
            serif: _activeStyle.prefersSerif,
            color: colors.ink.withValues(alpha: 0.86),
            height: 1.5,
          ) +
          10;
    }
    if (options.signature) {
      final today = data.today;
      final stamp =
          '${today.year}.${today.month.toString().padLeft(2, '0')}.${today.day.toString().padLeft(2, '0')}';
      cursor +=
          printText(
            '$readingExportBrandName · READING ARCHIVE · $stamp',
            left,
            cursor,
            width: width,
            size: 10,
            display: true,
            color: colors.muted,
            height: 1.2,
          ) +
          4;
    }
    return cursor;
  }
}
