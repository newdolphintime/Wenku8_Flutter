import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'reading_widget_design.dart';
import 'reading_widget_skin.dart';
import 'reading_widget_snapshot.dart';

enum ReadingDesktopSize {
  small(Size(170, 170)),
  medium(Size(364, 170)),
  large(Size(364, 382));

  const ReadingDesktopSize(this.size);
  final Size size;
}

/// Unified Liquid Glass home-screen widget face matching the app's monochrome
/// pure-white / pure-black aesthetic and specular frosted glass surfaces.
class ReadingDesktopCard extends StatelessWidget {
  const ReadingDesktopCard({
    super.key,
    required this.data,
    required this.size,
    this.brightness,
    this.quoteText,
    this.quoteSource = '',
    this.quoteCount = 0,
    this.paintQuote = true,
  });
  final Brightness? brightness;
  final String? quoteText;
  final String quoteSource;
  final int quoteCount;
  final bool paintQuote;
  final ReadingWidgetSnapshot data;
  final ReadingDesktopSize size;

  ReadingWidgetSkin get skin => data.skin;
  bool get small => size == ReadingDesktopSize.small;
  bool get large => size == ReadingDesktopSize.large;
  ReadingWidgetPalette get p =>
      ReadingWidgetPalette(skin, data.localDay, brightness);
  List<ReadingWidgetDay> get week => data.heatmap.window(1);
  int? get weekSeconds => week.every((day) => day.verifiedSeconds == null)
      ? null
      : week.fold<int>(0, (sum, day) => sum + (day.verifiedSeconds ?? 0));

  String get shortDate =>
      '${data.localDay.month.toString().padLeft(2, '0')}.${data.localDay.day.toString().padLeft(2, '0')}';

  String get badgeCode => switch (data.design) {
    ReadingWidgetDesign.week => 'WEEK · $shortDate',
    ReadingWidgetDesign.calendar => 'CALENDAR',
    ReadingWidgetDesign.memory => 'ARCHIVE',
    ReadingWidgetDesign.quote => 'EXCERPT',
    _ => 'TODAY · $shortDate',
  };

  String get line => data.generatedAt.hour >= 22 || data.generatedAt.hour < 5
      ? '关灯以后，才是正文时间。'
      : data.dailyGoalMinutes > 0 &&
            (data.verifiedTodaySeconds ?? -1) >= data.dailyGoalMinutes * 60
      ? '今日 ${data.dailyGoalMinutes} 分钟目标已达成。'
      : (data.qualifiedStreakDays ?? 0) >= 7
      ? '已连续阅读 ${data.qualifiedStreakDays} 天，保持节奏。'
      : data.showBookDetails && (data.currentBook?.chapter.isNotEmpty ?? false)
      ? '上次停在 ${data.currentBook!.chapter}'
      : '把时间留给喜欢的故事。';

  TextStyle textStyle(
    double fontSize, {
    Color? color,
    FontWeight weight = FontWeight.w400,
    double height = 1.25,
    double? letterSpacing,
  }) => TextStyle(
    fontSize: fontSize,
    color: color ?? p.ink,
    fontWeight: weight,
    height: height,
    letterSpacing: letterSpacing,
  );

  Widget text(
    String value,
    double fontSize, {
    Color? color,
    FontWeight weight = FontWeight.w400,
    int lines = 1,
    double height = 1.25,
    double? letterSpacing,
  }) => Text(
    value,
    maxLines: lines,
    overflow: TextOverflow.ellipsis,
    style: textStyle(
      fontSize,
      color: color,
      weight: weight,
      height: height,
      letterSpacing: letterSpacing,
    ),
  );

  Widget get gap => SizedBox(height: large ? 10 : 6);
  EdgeInsets get padding => EdgeInsets.all(large ? 18 : 15);

  Widget glassPanel({
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(12),
    double radius = 15,
  }) => Container(
    padding: padding,
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [p.panelStart, p.panelEnd],
      ),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: p.panelBorder, width: 0.8),
    ),
    child: child,
  );

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: size.size,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [p.bgStart, p.bgEnd],
          ),
        ),
        child: DefaultTextStyle(
          style: textStyle(
            12,
          ).copyWith(fontFamily: DefaultTextStyle.of(context).style.fontFamily),
          child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _LiquidGlassBackdropPainter(p),
                  ),
                ),
              ),
              Positioned.fill(
                child: switch (data.design) {
                  ReadingWidgetDesign.week => rhythm(),
                  ReadingWidgetDesign.calendar => calendar(),
                  ReadingWidgetDesign.memory => memory(),
                  ReadingWidgetDesign.quote => quote(),
                  _ => today(),
                },
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _LiquidGlassRimPainter(p),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget header(String label, {bool right = true}) => SizedBox(
    height: 18,
    child: Row(
      children: [
        Container(
          width: 17,
          height: 17,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: p.panelBorder, width: 0.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: Image.asset(
            'assets/branding/app-icon.png',
            width: 17,
            height: 17,
            cacheWidth: 48,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: text(
            label,
            12,
            weight: FontWeight.w600,
            letterSpacing: 0.2,
          ),
        ),
        if (right && !small) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: p.chipBg,
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: p.panelBorder, width: 0.65),
            ),
            child: Text(
              badgeCode,
              maxLines: 1,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 8.5,
                height: 1.2,
                letterSpacing: 0.7,
                fontWeight: FontWeight.w600,
                color: p.muted,
              ),
            ),
          ),
        ],
      ],
    ),
  );

  Widget number(String value, {String unit = '分钟', double? fontSize}) => Row(
    crossAxisAlignment: CrossAxisAlignment.baseline,
    textBaseline: TextBaseline.alphabetic,
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(
        child: Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.clip,
          style: TextStyle(
            fontFamily: 'ReadingDisplay',
            fontSize: fontSize ?? (large ? 48 : 42),
            fontWeight: FontWeight.w700,
            height: 1.0,
            letterSpacing: -0.6,
            color: p.ink,
          ),
        ),
      ),
      if (unit.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(left: 4, right: 4),
          child: text(unit, 11.5, color: p.muted, weight: FontWeight.w500),
        ),
    ],
  );

  Widget timeNumber(int seconds, {double? fontSize}) => seconds < 3600
      ? number(widgetMinutes(seconds), fontSize: fontSize)
      : Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          mainAxisSize: MainAxisSize.min,
          children: [
            number('${seconds ~/ 3600}', unit: 'h', fontSize: fontSize),
            number(
              '${seconds ~/ 60 % 60}'.padLeft(2, '0'),
              unit: 'm',
              fontSize: fontSize,
            ),
          ],
        );

  Widget goalBar() => ClipRRect(
    borderRadius: BorderRadius.circular(99),
    child: SizedBox(
      height: 5,
      child: LinearProgressIndicator(
        value: ((data.verifiedTodaySeconds ?? 0) / (data.dailyGoalMinutes * 60))
            .clamp(0.0, 1.0),
        minHeight: 5,
        color: p.accent,
        backgroundColor: p.track,
      ),
    ),
  );

  Widget streakPill() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
    decoration: BoxDecoration(
      color: p.accent,
      borderRadius: BorderRadius.circular(99),
    ),
    child: text(
      '连续 ${data.qualifiedStreakDays} 天',
      10.5,
      color: p.accentInk,
      weight: FontWeight.w600,
    ),
  );

  Widget quietChip(String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
    decoration: BoxDecoration(
      color: p.chipBg,
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: p.panelBorder, width: 0.7),
    ),
    child: text(label, 10.5, color: p.muted, weight: FontWeight.w500),
  );

  Widget goalRing({double diameter = 58, double stroke = 5.5}) {
    final ratio =
        ((data.verifiedTodaySeconds ?? 0) / (data.dailyGoalMinutes * 60)).clamp(
          0.0,
          1.0,
        );
    return SizedBox(
      width: diameter,
      height: diameter,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CircularProgressIndicator(
              value: ratio,
              strokeWidth: stroke,
              strokeCap: StrokeCap.round,
              color: p.accent,
              backgroundColor: p.track,
            ),
          ),
          Text(
            '${(ratio * 100).round()}%',
            style: TextStyle(
              fontFamily: 'ReadingDisplay',
              fontSize: diameter * 0.27,
              color: p.ink,
              fontWeight: FontWeight.w700,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }

  Widget metric(String value, String unit, String label, {double size = 20}) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          number(value, unit: unit, fontSize: size),
          const SizedBox(height: 1),
          text(label, 10, color: p.muted),
        ],
      );

  Widget today() {
    final measured = data.verifiedTodaySeconds != null;
    final goal = readingDailyGoal(data.dailyGoalMinutes) > 0;
    if (small) {
      return Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header('今日阅读', right: false),
            const SizedBox(height: 10),
            if (measured)
              number(widgetMinutes(data.verifiedTodaySeconds), fontSize: 44)
            else
              text('暂无记录', 16, color: p.muted, weight: FontWeight.w600),
            if (goal && measured) ...[
              const SizedBox(height: 10),
              goalBar(),
              const SizedBox(height: 6),
            ] else
              const SizedBox(height: 8),
            if (goal)
              text(
                readingGoalCaption(
                  data.dailyGoalMinutes,
                  data.verifiedTodaySeconds,
                ),
                11,
                color: p.muted,
              )
            else
              text(shortDate, 11, color: p.muted),
            const Spacer(),
            if ((data.qualifiedStreakDays ?? 0) > 0)
              streakPill()
            else
              quietChip('阅读留白'),
          ],
        ),
      );
    }
    if (!large) {
      return Padding(
        padding: padding,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  header('今日阅读', right: false),
                  const SizedBox(height: 10),
                  if (measured)
                    number(
                      widgetMinutes(data.verifiedTodaySeconds),
                      fontSize: 46,
                    )
                  else
                    text('暂无记录', 18, color: p.muted, weight: FontWeight.w600),
                  const SizedBox(height: 8),
                  if (goal && measured) ...[
                    goalBar(),
                    const SizedBox(height: 6),
                    text(
                      readingGoalCaption(
                        data.dailyGoalMinutes,
                        data.verifiedTodaySeconds,
                      ),
                      11,
                      color: p.muted,
                    ),
                  ] else
                    text(line, 11, color: p.muted, lines: 2),
                ],
              ),
            ),
            const SizedBox(width: 14),
            SizedBox(
              width: 142,
              child: glassPanel(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            shortDate,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 9.5,
                              letterSpacing: 0.8,
                              fontWeight: FontWeight.w600,
                              color: p.muted,
                            ),
                          ),
                        ),
                        if (goal && measured)
                          goalRing(diameter: 40, stroke: 4.2)
                        else
                          Icon(
                            Icons.auto_stories_rounded,
                            size: 16,
                            color: p.muted,
                          ),
                      ],
                    ),
                    const Spacer(),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (data.qualifiedStreakDays != null)
                          Expanded(
                            child: metric(
                              '${data.qualifiedStreakDays}',
                              '天',
                              '连续',
                              size: 20,
                            ),
                          ),
                        if (weekSeconds != null)
                          Expanded(
                            child: metric(
                              '${weekSeconds! ~/ 3600}:${(weekSeconds! ~/ 60 % 60).toString().padLeft(2, '0')}',
                              '',
                              '本周',
                              size: 19,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header('今日阅读'),
          const SizedBox(height: 12),
          glassPanel(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
            radius: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (measured)
                            number(
                              widgetMinutes(data.verifiedTodaySeconds),
                              fontSize: 50,
                            )
                          else
                            text(
                              '暂无记录',
                              20,
                              color: p.muted,
                              weight: FontWeight.w600,
                            ),
                          const SizedBox(height: 6),
                          text(
                            [
                              if (goal) '目标 ${data.dailyGoalMinutes} 分钟',
                              if ((data.qualifiedStreakDays ?? 0) > 0)
                                '连续 ${data.qualifiedStreakDays} 天',
                              if (!goal && (data.qualifiedStreakDays ?? 0) == 0)
                                '按自己的节奏阅读',
                            ].join(' · '),
                            11.5,
                            color: p.muted,
                          ),
                        ],
                      ),
                    ),
                    if (goal && measured)
                      goalRing(diameter: 62, stroke: 5.5)
                    else if ((data.qualifiedStreakDays ?? 0) > 0)
                      streakPill(),
                  ],
                ),
                const SizedBox(height: 10),
                Container(height: 0.6, color: p.divider),
                const SizedBox(height: 8),
                text(line, 11.5, color: p.muted, lines: 1),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: glassPanel(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              radius: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      text('本周节奏', 11, color: p.muted, weight: FontWeight.w600),
                      const Spacer(),
                      if (weekSeconds != null)
                        text(
                          '共 ${weekSeconds! ~/ 3600}h ${(weekSeconds! ~/ 60 % 60).toString().padLeft(2, '0')}m',
                          10.5,
                          color: p.muted,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: weekSeconds != null
                        ? bars(values: true)
                        : Center(
                            child: text('本周暂无阅读记录', 11.5, color: p.muted),
                          ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 44,
            child: data.showBookDetails && data.currentBook != null
                ? currentBook()
                : glassPanel(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    radius: 14,
                    child: Row(
                      children: [
                        Icon(
                          Icons.auto_stories_rounded,
                          size: 16,
                          color: p.muted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: text(
                            (data.qualifiedStreakDays ?? 0) > 0
                                ? '已坚持阅读 ${data.qualifiedStreakDays} 天'
                                : '打开文库继续今日阅读',
                            11.5,
                            color: p.muted,
                          ),
                        ),
                        Icon(
                          Icons.north_east_rounded,
                          size: 14,
                          color: p.muted,
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget currentBook() => glassPanel(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    radius: 14,
    child: Row(
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: p.chipBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: p.panelBorder, width: 0.6),
          ),
          child: Icon(Icons.menu_book_rounded, size: 15, color: p.ink),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              text(data.currentBook!.title, 12, weight: FontWeight.w600),
              if (data.currentBook!.chapter.isNotEmpty)
                text(data.currentBook!.chapter, 10, color: p.muted),
            ],
          ),
        ),
        Icon(Icons.north_east_rounded, size: 14, color: p.muted),
      ],
    ),
  );

  Widget bars({bool values = false}) => LayoutBuilder(
    builder: (context, constraints) {
      final maximum = week
          .map((day) => day.verifiedSeconds ?? 0)
          .fold(1, math.max);
      final height = math.max(
        4.0,
        constraints.maxHeight - 17 - (values ? 14 : 0),
      );
      return Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: i == 6 ? 0 : 5),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (values && week[i].verifiedSeconds != null)
                      text(
                        widgetMinutes(week[i].verifiedSeconds),
                        9.5,
                        color: i == data.localDay.weekday - 1 ? p.ink : p.muted,
                        weight: i == data.localDay.weekday - 1
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    const Spacer(),
                    Container(
                      width: 22,
                      height: week[i].verifiedSeconds == null
                          ? 4
                          : math.max(
                              4,
                              week[i].verifiedSeconds! / maximum * height,
                            ),
                      decoration: BoxDecoration(
                        color: week[i].verifiedSeconds == null
                            ? null
                            : i == data.localDay.weekday - 1
                            ? p.accent
                            : p.bar,
                        border: week[i].verifiedSeconds == null
                            ? Border.all(
                                color: p.muted.withValues(alpha: .35),
                                width: .6,
                              )
                            : null,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    const SizedBox(height: 4),
                    text(
                      ['一', '二', '三', '四', '五', '六', '日'][i],
                      9.5,
                      color: i == data.localDay.weekday - 1 ? p.ink : p.muted,
                      weight: i == data.localDay.weekday - 1
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );

  String? get comparison {
    final previous = data.heatmap.window(2).take(7).take(data.localDay.weekday);
    final current = week.take(data.localDay.weekday);
    if (previous.any((day) => day.verifiedSeconds == null) ||
        current.any((day) => day.verifiedSeconds == null)) {
      return null;
    }
    final before = previous.fold<int>(
      0,
      (sum, day) => sum + day.verifiedSeconds!,
    );
    if (before == 0) return null;
    final change = (((weekSeconds ?? 0) - before) * 100 / before).round();
    return '比上周同期 ${change > 0 ? '+' : ''}$change%';
  }

  String? get peakDay {
    final values = week.where((day) => (day.verifiedSeconds ?? 0) > 0).toList();
    if (values.isEmpty) return null;
    values.sort((a, b) => b.verifiedSeconds!.compareTo(a.verifiedSeconds!));
    final peak = values.first;
    return '周${['一', '二', '三', '四', '五', '六', '日'][peak.date.weekday - 1]}最多 · ${widgetMinutes(peak.verifiedSeconds)} 分';
  }

  Widget rhythm() {
    if (small) {
      return Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header('本周阅读', right: false),
            gap,
            if (weekSeconds != null) ...[
              timeNumber(weekSeconds!, fontSize: 34),
              const SizedBox(height: 8),
              Expanded(child: bars()),
            ] else ...[
              const Spacer(),
              text('暂无本周记录', 12, color: p.muted),
            ],
          ],
        ),
      );
    }
    if (!large) {
      return Padding(
        padding: padding,
        child: Row(
          children: [
            SizedBox(
              width: (size.size.width - 42) * .40,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  header('本周阅读', right: false),
                  const SizedBox(height: 10),
                  if (weekSeconds != null)
                    timeNumber(weekSeconds!, fontSize: 38),
                  const Spacer(),
                  if (comparison != null)
                    text(comparison!, 11, color: p.muted, lines: 1),
                  if (peakDay != null) ...[
                    const SizedBox(height: 4),
                    text(peakDay!, 11, color: p.muted, lines: 1),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: glassPanel(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
                child: weekSeconds != null
                    ? bars(values: true)
                    : Center(child: text('暂无记录', 11.5, color: p.muted)),
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header('本周阅读'),
          const SizedBox(height: 12),
          if (weekSeconds != null) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: timeNumber(weekSeconds!, fontSize: 44)),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (comparison != null)
                      text(comparison!, 11, color: p.muted),
                    if ((data.qualifiedStreakDays ?? 0) > 0) ...[
                      const SizedBox(height: 3),
                      text(
                        '连续 ${data.qualifiedStreakDays} 天',
                        11,
                        color: p.muted,
                      ),
                    ],
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 106,
              child: glassPanel(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                radius: 16,
                child: bars(values: true),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: glassPanel(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                radius: 16,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        text(
                          '近 5 周热力',
                          11,
                          color: p.muted,
                          weight: FontWeight.w600,
                        ),
                        const Spacer(),
                        legend(),
                      ],
                    ),
                    const Spacer(),
                    heatmap(),
                  ],
                ),
              ),
            ),
          ] else ...[
            const Spacer(),
            Center(child: text('本周暂无阅读记录', 13, color: p.muted)),
            const Spacer(),
          ],
        ],
      ),
    );
  }

  Widget calendar() => !small && !large
      ? Padding(
          padding: padding,
          child: Row(
            children: [
              SizedBox(
                width: 112,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    header('阅读日历', right: false),
                    const SizedBox(height: 12),
                    Text(
                      '${data.localDay.month} 月',
                      style: TextStyle(
                        fontFamily: 'ReadingDisplay',
                        fontSize: 32,
                        fontWeight: FontWeight.w700,
                        height: 1.05,
                        color: p.ink,
                      ),
                    ),
                    const Spacer(),
                    text(
                      '${data.localDay.year} · 截至 $shortDate',
                      10.5,
                      color: p.muted,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: glassPanel(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      heatmap(cellHeight: 11.5),
                      const SizedBox(height: 5),
                      legend(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        )
      : Padding(
          padding: padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header('阅读日历'),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    '${data.localDay.year} / ${data.localDay.month.toString().padLeft(2, '0')}',
                    style: TextStyle(
                      fontFamily: 'ReadingDisplay',
                      fontSize: small ? 21 : 30,
                      fontWeight: FontWeight.w700,
                      height: 1.05,
                      color: p.ink,
                    ),
                  ),
                  if (!small) ...[
                    const Spacer(),
                    text('截至 $shortDate', 11, color: p.muted),
                  ],
                ],
              ),
              SizedBox(height: small ? 8 : 14),
              Expanded(
                child: small
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (data.heatmap
                              .window(5)
                              .any((day) => day.verifiedSeconds != null))
                            heatmap(compact: true, cellHeight: 7.5),
                        ],
                      )
                    : glassPanel(
                        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                        radius: 16,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            if (data.heatmap
                                .window(5)
                                .any((day) => day.verifiedSeconds != null))
                              heatmap(cellHeight: 22),
                            legend(),
                          ],
                        ),
                      ),
              ),
              if (small) ...[
                const SizedBox(height: 4),
                text('截至 $shortDate', 10.5, color: p.muted),
              ],
            ],
          ),
        );

  Widget heatmap({bool compact = false, double? cellHeight}) {
    final days = data.heatmap.window(5);
    final h = cellHeight ?? (compact ? 6.5 : 13.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            for (final label in ['一', '二', '三', '四', '五', '六', '日'])
              Expanded(
                child: Center(child: text(label, 9, color: p.muted)),
              ),
          ],
        ),
        const SizedBox(height: 4),
        for (var row = 0; row < 5; row++)
          Padding(
            padding: EdgeInsets.only(bottom: row == 4 ? 0 : (compact ? 3 : 4)),
            child: Row(
              children: [
                for (var column = 0; column < 7; column++)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        right: column == 6 ? 0 : (compact ? 3 : 4),
                      ),
                      child: _HeatCell(
                        day: days[row * 7 + column],
                        p: p,
                        height: h,
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget legend() => Row(
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      text('少', 9.5, color: p.muted),
      const SizedBox(width: 2),
      for (var i = 0; i < 5; i++)
        Container(
          width: 11,
          height: 9,
          margin: const EdgeInsets.symmetric(horizontal: 1.8),
          decoration: BoxDecoration(
            color: p.level(i),
            borderRadius: BorderRadius.circular(2.5),
          ),
        ),
      const SizedBox(width: 2),
      text('多', 9.5, color: p.muted),
    ],
  );

  Widget memory() {
    final completion = data.latestCompletion;
    final hasTitle =
        completion != null &&
        data.showBookDetails &&
        (completion.title?.isNotEmpty ?? false);
    final headline = completion == null
        ? '在静谧里读完一本书。'
        : hasTitle
        ? completion.title!
        : completion.finished
        ? '每一页，都算数。'
        : '故事未完，阅读继续。';
    final dateText = completion == null
        ? shortDate
        : widgetDate(completion.completedAt).replaceAll('-', '.');
    final statusLabel = completion == null
        ? 'READING MOMENT'
        : completion.finished
        ? 'FINISHED'
        : 'IN PROGRESS';

    if (small) {
      return Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header('阅读纪念', right: false),
            const Spacer(),
            Text(
              headline,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: textStyle(17, weight: FontWeight.w700, height: 1.32)
                  .copyWith(
                    fontFamilyFallback: const [
                      'Noto Serif CJK SC',
                      'Songti SC',
                      'serif',
                    ],
                  ),
            ),
            const Spacer(),
            quietChip(dateText),
          ],
        ),
      );
    }
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header('阅读纪念'),
          SizedBox(height: large ? 14 : 10),
          Expanded(
            child: glassPanel(
              padding: EdgeInsets.all(large ? 18 : 14),
              radius: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        statusLabel,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 9,
                          letterSpacing: 1.1,
                          fontWeight: FontWeight.w600,
                          color: p.muted,
                        ),
                      ),
                      const Spacer(),
                      Icon(
                        Icons.bookmark_rounded,
                        size: large ? 18 : 15,
                        color: p.muted,
                      ),
                    ],
                  ),
                  if (large) ...[
                    const SizedBox(height: 16),
                    Text(
                      '“',
                      style: TextStyle(
                        fontFamily: 'ReadingSerifDisplay',
                        fontSize: 54,
                        height: 0.85,
                        color: p.quoteMark,
                      ),
                    ),
                  ],
                  const Spacer(),
                  Text(
                    headline,
                    maxLines: large ? 4 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: textStyle(
                      large ? 25 : 18,
                      weight: FontWeight.w700,
                      height: 1.35,
                    ).copyWith(
                      fontFamilyFallback: const [
                        'Noto Serif CJK SC',
                        'Songti SC',
                        'serif',
                      ],
                    ),
                  ),
                  if (large &&
                      data.showBookDetails &&
                      (completion?.author?.isNotEmpty ?? false)) ...[
                    const SizedBox(height: 8),
                    text(completion!.author!, 12.5, color: p.muted),
                  ],
                  const Spacer(),
                  Container(height: 0.6, color: p.divider),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      text(dateText, 11, color: p.muted),
                      const Spacer(),
                      text(
                        completion?.finished == true ? '已读完' : '阅读足迹',
                        11,
                        color: p.muted,
                        weight: FontWeight.w500,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget quote() {
    return Stack(
      children: [
        Positioned(
          left: large ? 18 : 15,
          right: large ? 18 : 15,
          top: large ? 16 : 14,
          child: header('今日摘录', right: !small),
        ),
        if (!small && !large)
          Positioned(
            left: 14,
            right: 14,
            top: 38,
            bottom: 14,
            child: glassPanel(
              padding: EdgeInsets.zero,
              radius: 15,
              child: const SizedBox.expand(),
            ),
          ),
        if (large)
          Positioned(
            left: 16,
            right: 16,
            top: 46,
            bottom: 52,
            child: glassPanel(
              padding: EdgeInsets.zero,
              radius: 18,
              child: const SizedBox.expand(),
            ),
          ),
        if (small || large)
          Positioned(
            left: large ? 26 : 16,
            top: large ? 58 : 34,
            child: Text(
              '“',
              style: TextStyle(
                fontFamily: 'ReadingSerifDisplay',
                fontSize: large ? 56 : 32,
                color: p.quoteMark,
                height: 1.0,
              ),
            ),
          ),
        if (!small && !large)
          Positioned(
            left: 24,
            top: 50,
            width: 2.5,
            height: 68,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        if (paintQuote) ...[
          Positioned(
            left: large
                ? 28
                : small
                ? 16
                : 36,
            right: large ? 28 : 18,
            top: large
                ? 112
                : small
                ? 58
                : 48,
            bottom: large ? 78 : 42,
            child: Text(
              quoteText ?? '在阅读中留下喜欢的句子',
              maxLines: large ? 6 : 3,
              overflow: TextOverflow.ellipsis,
              style:
                  textStyle(
                    large
                        ? 19
                        : small
                        ? 13.5
                        : 15.5,
                    height: 1.45,
                    weight: FontWeight.w600,
                  ).copyWith(
                    fontFamilyFallback: const [
                      'Noto Serif CJK SC',
                      'Songti SC',
                      'serif',
                    ],
                  ),
            ),
          ),
          if (quoteSource.isNotEmpty)
            Positioned(
              left: large
                  ? 28
                  : small
                  ? 16
                  : 36,
              right: large ? 28 : 96,
              bottom: large ? 62 : 20,
              child: text(quoteSource, 10, color: p.muted),
            ),
          if (large && quoteCount > 0)
            Positioned(
              left: 18,
              bottom: 18,
              child: text('共 $quoteCount 条摘录', 11, color: p.muted),
            ),
        ],
        if (paintQuote && quoteCount > 1)
          Positioned(
            right: 16,
            bottom: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: p.accent,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.refresh_rounded, size: 12, color: p.accentInk),
                  const SizedBox(width: 4),
                  text('换一条', 10.5, color: p.accentInk, weight: FontWeight.w600),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class ReadingWidgetPalette {
  ReadingWidgetPalette(this.skin, this.date, [this.brightness]);
  final Brightness? brightness;
  final ReadingWidgetSkin skin;
  final DateTime date;

  bool get dark =>
      skin == ReadingWidgetSkin.film || brightness == Brightness.dark;

  Color get bgStart => switch ((skin, dark)) {
    (ReadingWidgetSkin.archive, false) => const Color(0xFFFFFFFF),
    (ReadingWidgetSkin.archive, true) => const Color(0xFF000000),
    (ReadingWidgetSkin.night, false) => const Color(0xFFF6F8FC),
    (ReadingWidgetSkin.night, true) => const Color(0xFF141821),
    (ReadingWidgetSkin.film, _) => const Color(0xFF15161B),
    (ReadingWidgetSkin.paper, false) => const Color(0xFFF2F2F5),
    (ReadingWidgetSkin.paper, true) => const Color(0xFF18191E),
    (_, false) => const Color(0xFFFFFFFF),
    (_, true) => const Color(0xFF141519),
  };

  Color get bgEnd => switch ((skin, dark)) {
    (ReadingWidgetSkin.archive, false) => const Color(0xFFFFFFFF),
    (ReadingWidgetSkin.archive, true) => const Color(0xFF000000),
    (ReadingWidgetSkin.night, false) => const Color(0xFFECEFF6),
    (ReadingWidgetSkin.night, true) => const Color(0xFF080A0F),
    (ReadingWidgetSkin.film, _) => const Color(0xFF07080A),
    (ReadingWidgetSkin.paper, false) => const Color(0xFFFAFAFC),
    (ReadingWidgetSkin.paper, true) => const Color(0xFF0E0F12),
    (_, false) => const Color(0xFFF5F6F9),
    (_, true) => const Color(0xFF090A0D),
  };

  Color get bg => bgStart;

  Color get ink => dark ? const Color(0xFFF5F6F8) : const Color(0xFF171717);

  Color get muted => dark ? const Color(0xFF8E929B) : const Color(0xFF6E6E73);

  Color get accent => switch ((skin, dark)) {
    (ReadingWidgetSkin.night, false) => const Color(0xFF2B3442),
    (ReadingWidgetSkin.night, true) => const Color(0xFFDCE5F4),
    (_, true) => const Color(0xFFFFFFFF),
    (_, false) => const Color(0xFF171717),
  };

  Color get accentInk => dark ? const Color(0xFF111214) : Colors.white;

  Color get panelStart => switch ((skin, dark)) {
    (ReadingWidgetSkin.archive, false) => const Color(0xFFF8F8FA),
    (ReadingWidgetSkin.archive, true) => const Color(0xFF101114),
    (ReadingWidgetSkin.paper, false) => const Color(0xF5FFFFFF),
    (ReadingWidgetSkin.paper, true) => const Color(0x1CFFFFFF),
    (_, false) => const Color(0xCCFFFFFF),
    (_, true) => const Color(0x16FFFFFF),
  };

  Color get panelEnd => switch ((skin, dark)) {
    (ReadingWidgetSkin.archive, false) => const Color(0xFFF4F4F7),
    (ReadingWidgetSkin.archive, true) => const Color(0xFF0B0C0F),
    (ReadingWidgetSkin.paper, false) => const Color(0xE8FFFFFF),
    (ReadingWidgetSkin.paper, true) => const Color(0x0DFFFFFF),
    (_, false) => const Color(0x88F2F3F7),
    (_, true) => const Color(0x0AFFFFFF),
  };

  Color get panelBorder =>
      dark ? const Color(0x22FFFFFF) : const Color(0x14000000);

  Color get chipBg => dark ? const Color(0x16FFFFFF) : const Color(0x0D000000);

  Color get divider => dark ? const Color(0x1EFFFFFF) : const Color(0x12000000);

  Color get track => dark ? const Color(0xFF23252B) : const Color(0xFFEAEAEF);

  Color get bar => switch ((skin, dark)) {
    (ReadingWidgetSkin.night, false) => const Color(0xFFC4CDDB),
    (ReadingWidgetSkin.night, true) => const Color(0xFF3E4A5E),
    (_, true) => const Color(0xFF454852),
    (_, false) => const Color(0xFFC8C8CE),
  };

  Color get quoteMark =>
      dark ? const Color(0x28FFFFFF) : const Color(0x18171717);

  Color get rimTop => switch ((skin, dark)) {
    (ReadingWidgetSkin.archive, false) => const Color(0xFFEAEAEF),
    (ReadingWidgetSkin.archive, true) => const Color(0xFF26282E),
    (_, true) => const Color(0x3DFFFFFF),
    (_, false) => const Color(0xF0FFFFFF),
  };

  Color get rimBottom => switch ((skin, dark)) {
    (ReadingWidgetSkin.archive, false) => const Color(0xFFEAEAEF),
    (ReadingWidgetSkin.archive, true) => const Color(0xFF26282E),
    (_, true) => const Color(0x14FFFFFF),
    (_, false) => const Color(0x1A000000),
  };

  Color get sheen => switch ((skin, dark)) {
    (ReadingWidgetSkin.archive, _) => Colors.transparent,
    (ReadingWidgetSkin.night, false) => const Color(0x28DCE8FF),
    (ReadingWidgetSkin.night, true) => const Color(0x1AC8DEFF),
    (_, true) => const Color(0x18FFFFFF),
    (_, false) => const Color(0x88FFFFFF),
  };

  Color level(int level) => level == 0
      ? track
      : Color.lerp(track, accent, [0.0, .28, .52, .76, 1.0][level])!;
}

class _HeatCell extends StatelessWidget {
  const _HeatCell({required this.day, required this.p, required this.height});
  final ReadingWidgetDay day;
  final ReadingWidgetPalette p;
  final double height;
  @override
  Widget build(BuildContext context) {
    final level = readingWidgetHeatLevel(day.verifiedSeconds);
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: level == null ? null : p.level(level),
        border: level == null
            ? Border.all(color: p.muted.withValues(alpha: .32), width: .6)
            : null,
        borderRadius: BorderRadius.circular(3.5),
      ),
    );
  }
}

/// Paints soft liquid-glass refraction highlights beneath card content.
class _LiquidGlassBackdropPainter extends CustomPainter {
  const _LiquidGlassBackdropPainter(this.p);
  final ReadingWidgetPalette p;

  @override
  void paint(Canvas canvas, Size size) {
    if (p.sheen.a <= 0) return;
    final rect = Offset.zero & size;
    // Soft top-left luminous refraction pool.
    final halo = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.85, -1.05),
        radius: 1.35,
        colors: [p.sheen, p.sheen.withValues(alpha: 0)],
      ).createShader(rect);
    canvas.drawRect(rect, halo);

    // Subtle secondary diagonal glass reflection band.
    final sweep = Paint()
      ..shader = LinearGradient(
        begin: const Alignment(-0.9, -1.0),
        end: const Alignment(0.7, 0.9),
        colors: [
          Colors.transparent,
          p.sheen.withValues(alpha: p.dark ? 0.06 : 0.35),
          Colors.transparent,
        ],
        stops: const [0.18, 0.48, 0.82],
      ).createShader(rect);
    canvas.drawRect(rect, sweep);
  }

  @override
  bool shouldRepaint(_LiquidGlassBackdropPainter old) =>
      old.p.sheen != p.sheen || old.p.dark != p.dark;
}

/// Paints the crisp 1dp specular outer rim of the rounded liquid-glass widget.
class _LiquidGlassRimPainter extends CustomPainter {
  const _LiquidGlassRimPainter(this.p);
  final ReadingWidgetPalette p;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(22),
    ).deflate(0.5);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [p.rimTop, p.rimBottom],
      ).createShader(Offset.zero & size);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(_LiquidGlassRimPainter old) =>
      old.p.rimTop != p.rimTop || old.p.rimBottom != p.rimBottom;
}
