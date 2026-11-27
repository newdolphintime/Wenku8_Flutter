import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'reader_block_spacing.dart';

/// One CSS border edge on a chapter heading (e.g. `border-bottom: 2px double #8b1a1a`).
class ReaderHeadingBorderSide {
  const ReaderHeadingBorderSide({
    required this.width,
    this.style = 'solid',
    this.color,
  });

  /// Border stroke width in logical pixels (clamped to `0.5..12.0`).
  final double width;

  /// One of `solid`, `double`, `dashed`, `dotted`.
  final String style;

  /// Optional ARGB32 color; `null` inherits the resolved heading text color (`currentColor`).
  final int? color;

  Map<String, Object> toJson() => {
    'w': double.parse(width.toStringAsFixed(2)),
    if (style != 'solid') 's': style,
    'c': ?color,
  };

  static ReaderHeadingBorderSide? fromJson(Object? value) {
    if (value is! Map) return null;
    final rawW = value['w'];
    if (rawW is! num || !rawW.isFinite || rawW <= 0) return null;
    final width = rawW.toDouble().clamp(0.5, 12.0);
    final rawStyle = '${value['s'] ?? 'solid'}';
    final style = const {'solid', 'double', 'dashed', 'dotted'}.contains(
      rawStyle,
    )
        ? rawStyle
        : 'solid';
    final rawColor = value['c'];
    final color = rawColor is int ? rawColor & 0xFFFFFFFF : null;
    return ReaderHeadingBorderSide(width: width, style: style, color: color);
  }

  @override
  bool operator ==(Object other) =>
      other is ReaderHeadingBorderSide &&
      (other.width - width).abs() < 0.01 &&
      other.style == style &&
      other.color == color;

  @override
  int get hashCode => Object.hash(width.toStringAsFixed(2), style, color);
}

/// Authored EPUB CSS styling for chapter titles and section headings (`h1`–`h6`
/// or styled chapter-title blocks).
///
/// Only safe typography, color, border, background, and box-padding properties
/// are stored; external resources and scripts are never allowed.
class ReaderHeadingStyle {
  const ReaderHeadingStyle({
    this.level = 0,
    this.fontSize,
    this.fontWeight,
    this.fontStyle = '',
    this.lineHeight,
    this.letterSpacing,
    this.textDecoration = '',
    this.textTransform = '',
    this.color,
    this.backgroundColor,
    this.borderTop,
    this.borderRight,
    this.borderBottom,
    this.borderLeft,
    this.borderRadius,
    this.paddingTop,
    this.paddingRight,
    this.paddingBottom,
    this.paddingLeft,
    this.allowsIndent = false,
  });

  /// Semantic heading level: `1..6` for `h1`–`h6`, `0` for styled non-`hN` chapter titles.
  final int level;

  /// Normalized CSS font-size string (e.g. `1.5em`, `140%`, `24px`, `18pt`, `x-large`).
  final String? fontSize;

  /// CSS font-weight (`100`..`900`).
  final int? fontWeight;

  /// `italic`, `oblique`, `normal`, or `''`.
  final String fontStyle;

  /// Line-height multiplier (e.g. `1.35`).
  final double? lineHeight;

  /// Normalized CSS letter-spacing string (e.g. `0.15em`, `2px`).
  final String? letterSpacing;

  /// `underline`, `overline`, `line-through`, `none`, or `''`.
  final String textDecoration;

  /// `uppercase`, `lowercase`, `capitalize`, or `''` (display-only transform).
  final String textTransform;

  /// Authored text ARGB32 color, or `null` to use reader foreground.
  final int? color;

  /// Authored background ARGB32 color, or `null` for transparent.
  final int? backgroundColor;

  final ReaderHeadingBorderSide? borderTop, borderRight, borderBottom, borderLeft;

  /// Corner radius in logical pixels (clamped `0..24`).
  final double? borderRadius;

  /// Box padding lengths (used when border or background is present, or horizontal padding).
  final String? paddingTop, paddingRight, paddingBottom, paddingLeft;

  /// Headings default to no first-line indent unless CSS explicitly sets a positive `text-indent`.
  final bool allowsIndent;

  bool get hasBorders =>
      borderTop != null ||
      borderRight != null ||
      borderBottom != null ||
      borderLeft != null;

  bool get hasBoxDecoration =>
      hasBorders ||
      backgroundColor != null ||
      paddingTop != null ||
      paddingRight != null ||
      paddingBottom != null ||
      paddingLeft != null;

  bool get empty =>
      level == 0 &&
      fontSize == null &&
      fontWeight == null &&
      fontStyle.isEmpty &&
      lineHeight == null &&
      letterSpacing == null &&
      textDecoration.isEmpty &&
      textTransform.isEmpty &&
      color == null &&
      backgroundColor == null &&
      !hasBorders &&
      borderRadius == null &&
      paddingTop == null &&
      paddingRight == null &&
      paddingBottom == null &&
      paddingLeft == null &&
      !allowsIndent;

  /// Default visual scale for semantic HTML heading tags when CSS omits `font-size`.
  static double defaultScaleForLevel(int level) => switch (level) {
    1 => 1.42,
    2 => 1.28,
    3 => 1.16,
    4 => 1.08,
    5 => 1.0,
    6 => 0.94,
    _ => 1.0,
  };

  /// Default font weight for semantic HTML heading tags when CSS omits `font-weight`.
  static int? defaultWeightForLevel(int level) => switch (level) {
    1 || 2 || 3 => 700,
    4 || 5 || 6 => 600,
    _ => null,
  };

  double resolveFontSize(double baseFont) {
    final parsed = _resolveFontSizeRaw(fontSize, baseFont);
    final raw = parsed ?? (baseFont * defaultScaleForLevel(level));
    return raw.clamp(baseFont * 0.75, baseFont * 2.4);
  }

  double resolveFontScale(double baseFont) =>
      baseFont > 0 ? resolveFontSize(baseFont) / baseFont : 1.0;

  double? resolveLetterSpacing(double headingFontSize, double? baseSpacing) {
    final raw = letterSpacing;
    if (raw == null || raw.isEmpty) return baseSpacing;
    if (raw == 'normal') return 0.0;
    final parsed = _parseLength(raw, headingFontSize, headingFontSize);
    if (parsed == null) return baseSpacing;
    return parsed.clamp(-1.5, 12.0);
  }

  FontWeight? resolveFontWeight(FontWeight? fallback) {
    final weight = fontWeight ?? defaultWeightForLevel(level);
    if (weight == null) return fallback;
    return switch (weight) {
      <= 150 => FontWeight.w100,
      <= 250 => FontWeight.w200,
      <= 350 => FontWeight.w300,
      <= 450 => FontWeight.w400,
      <= 550 => FontWeight.w500,
      <= 650 => FontWeight.w600,
      <= 750 => FontWeight.w700,
      <= 850 => FontWeight.w800,
      _ => FontWeight.w900,
    };
  }

  Color? resolveBackgroundColor(Color? paperBg) {
    if (backgroundColor == null) return null;
    final raw = Color(backgroundColor!);
    if (raw.a <= 0.005) return null;
    if (paperBg == null) return raw;
    final darkPaper = paperBg.computeLuminance() < 0.25;
    if (!darkPaper) return raw;
    // Adapt light pastel/white heading boxes into tasteful dark-mode surfaces.
    final hsl = HSLColor.fromColor(raw);
    if (hsl.lightness > 0.45) {
      final adaptedLightness = (0.14 + (1.0 - hsl.lightness) * 0.14).clamp(
        0.14,
        0.24,
      );
      final adaptedSat = (hsl.saturation * 0.65).clamp(0.0, 0.55);
      return hsl
          .withLightness(adaptedLightness)
          .withSaturation(adaptedSat)
          .toColor()
          .withValues(alpha: raw.a);
    }
    return raw;
  }

  Color resolveTextColor(Color fallbackInk, Color? paperBg) {
    if (color == null) return fallbackInk;
    final raw = Color(color!);
    if (raw.a <= 0.005) return fallbackInk;
    if (paperBg == null) return raw;
    final resolvedBg = resolveBackgroundColor(paperBg);
    final effectiveBg = resolvedBg == null
        ? paperBg
        : Color.alphaBlend(resolvedBg, paperBg);
    return _adaptInkContrast(raw, effectiveBg, fallbackInk, minRatio: 3.4);
  }

  Color resolveBorderColor(
    ReaderHeadingBorderSide side,
    Color resolvedInk,
    Color? paperBg,
  ) {
    if (side.color == null) return resolvedInk.withValues(alpha: 0.72);
    final raw = Color(side.color!);
    if (raw.a <= 0.005) return Colors.transparent;
    if (paperBg == null) return raw;
    final resolvedBg = resolveBackgroundColor(paperBg);
    final effectiveBg = resolvedBg == null
        ? paperBg
        : Color.alphaBlend(resolvedBg, paperBg);
    return _adaptInkContrast(raw, effectiveBg, resolvedInk, minRatio: 2.2);
  }

  TextStyle applyTextStyle(
    TextStyle base, {
    Color? paperBackground,
    bool enabled = true,
  }) {
    if (!enabled || empty) return base;
    final baseSize = base.fontSize ?? 19.0;
    final headingSize = resolveFontSize(baseSize);
    final resolvedInk = resolveTextColor(
      base.color ?? const Color(0xFF30352F),
      paperBackground,
    );
    final weight = resolveFontWeight(base.fontWeight);
    final resolvedStyle = switch (fontStyle) {
      'italic' || 'oblique' => FontStyle.italic,
      'normal' => FontStyle.normal,
      _ => base.fontStyle,
    };
    final decoration = switch (textDecoration) {
      'underline' => TextDecoration.underline,
      'overline' => TextDecoration.overline,
      'line-through' => TextDecoration.lineThrough,
      'none' => TextDecoration.none,
      _ => base.decoration,
    };
    final effectiveLineHeight = lineHeight != null
        ? lineHeight!.clamp(1.1, 2.6)
        : (level > 0 || headingSize > baseSize * 1.1
              ? math.min(base.height ?? 1.72, 1.45)
              : base.height);
    return base.copyWith(
      fontSize: headingSize,
      fontWeight: weight,
      fontStyle: resolvedStyle,
      height: effectiveLineHeight,
      letterSpacing: resolveLetterSpacing(headingSize, base.letterSpacing),
      color: resolvedInk,
      decoration: decoration,
      decorationColor: decoration != null && decoration != TextDecoration.none
          ? resolvedInk
          : null,
    );
  }

  /// Display-only CSS `text-transform`. Never mutates stored UTF-16 prose.
  String transformText(String text, {bool enabled = true}) {
    if (!enabled || textTransform.isEmpty || text.isEmpty) return text;
    return switch (textTransform) {
      'uppercase' => text.toUpperCase(),
      'lowercase' => text.toLowerCase(),
      'capitalize' => text.replaceAllMapped(
        RegExp(r'(^|[\s\-_/(\[{「『（])([a-z])'),
        (m) => '${m.group(1)}${m.group(2)!.toUpperCase()}',
      ),
      _ => text,
    };
  }

  EdgeInsets boxPadding(double baseFont, double width) {
    final font = resolveFontSize(baseFont);
    double side(String? raw) {
      if (raw == null) return 0;
      return (_parseLength(raw, font, width) ?? 0).clamp(0.0, 48.0);
    }

    var top = side(paddingTop);
    var right = side(paddingRight);
    var bottom = side(paddingBottom);
    var left = side(paddingLeft);
    // Provide clean breathing room inside bordered/shaded boxes when author omitted padding.
    if (backgroundColor != null || hasBorders) {
      if (borderLeft != null && left == 0) left = math.max(8.0, font * 0.4);
      if (borderRight != null && right == 0) right = math.max(8.0, font * 0.4);
      if (borderTop != null && top == 0) top = math.max(6.0, font * 0.25);
      if (borderBottom != null && bottom == 0) bottom = math.max(6.0, font * 0.25);
      if (backgroundColor != null) {
        if (top == 0) top = math.max(6.0, font * 0.25);
        if (bottom == 0) bottom = math.max(6.0, font * 0.25);
        if (left == 0) left = math.max(10.0, font * 0.45);
        if (right == 0) right = math.max(10.0, font * 0.45);
      }
    }
    return EdgeInsets.fromLTRB(left, top, right, bottom);
  }

  EdgeInsets borderWidths() => EdgeInsets.fromLTRB(
    borderLeft?.width ?? 0,
    borderTop?.width ?? 0,
    borderRight?.width ?? 0,
    borderBottom?.width ?? 0,
  );

  EdgeInsets boxInsets(
    double baseFont,
    double width, {
    bool firstSlice = true,
    bool lastSlice = true,
  }) {
    if (!hasBoxDecoration) return EdgeInsets.zero;
    final pad = boxPadding(baseFont, width);
    final bw = borderWidths();
    return EdgeInsets.fromLTRB(
      pad.left + bw.left,
      firstSlice ? pad.top + bw.top : 0,
      pad.right + bw.right,
      lastSlice ? pad.bottom + bw.bottom : 0,
    );
  }

  Map<String, Object> toJson() => {
    if (level > 0) 'lvl': level,
    'fs': ?fontSize,
    'fw': ?fontWeight,
    if (fontStyle.isNotEmpty) 'fst': fontStyle,
    if (lineHeight != null) 'lh': double.parse(lineHeight!.toStringAsFixed(3)),
    'ls': ?letterSpacing,
    if (textDecoration.isNotEmpty) 'td': textDecoration,
    if (textTransform.isNotEmpty) 'tt': textTransform,
    'c': ?color,
    'bg': ?backgroundColor,
    if (borderTop != null) 'bt': borderTop!.toJson(),
    if (borderRight != null) 'br': borderRight!.toJson(),
    if (borderBottom != null) 'bb': borderBottom!.toJson(),
    if (borderLeft != null) 'bl': borderLeft!.toJson(),
    if (borderRadius != null)
      'rad': double.parse(borderRadius!.toStringAsFixed(2)),
    'pt': ?paddingTop,
    'pr': ?paddingRight,
    'pb': ?paddingBottom,
    'pl': ?paddingLeft,
    if (allowsIndent) 'ind': true,
  };

  static ReaderHeadingStyle? fromJson(Object? value) {
    if (value is! Map) return null;
    final level = value['lvl'] is int && value['lvl'] >= 0 && value['lvl'] <= 6
        ? value['lvl'] as int
        : 0;
    final fs = value['fs'] is String && (value['fs'] as String).length <= 24
        ? value['fs'] as String
        : null;
    final fw = value['fw'] is int && value['fw'] >= 100 && value['fw'] <= 900
        ? value['fw'] as int
        : null;
    final fst = const {'italic', 'oblique', 'normal'}.contains(value['fst'])
        ? value['fst'] as String
        : '';
    final lh = value['lh'] is num &&
            (value['lh'] as num).isFinite &&
            value['lh'] >= 0.8 &&
            value['lh'] <= 4.0
        ? (value['lh'] as num).toDouble()
        : null;
    final ls = value['ls'] is String && (value['ls'] as String).length <= 24
        ? value['ls'] as String
        : null;
    final td = const {
      'underline',
      'overline',
      'line-through',
      'none',
    }.contains(value['td'])
        ? value['td'] as String
        : '';
    final tt = const {
      'uppercase',
      'lowercase',
      'capitalize',
    }.contains(value['tt'])
        ? value['tt'] as String
        : '';
    final c = value['c'] is int ? (value['c'] as int) & 0xFFFFFFFF : null;
    final bg = value['bg'] is int ? (value['bg'] as int) & 0xFFFFFFFF : null;
    final rad = value['rad'] is num &&
            (value['rad'] as num).isFinite &&
            value['rad'] >= 0
        ? (value['rad'] as num).toDouble().clamp(0.0, 24.0)
        : null;
    String? pad(String key) =>
        value[key] is String ? ReaderBlockSpacing.length(value[key] as String) : null;
    final style = ReaderHeadingStyle(
      level: level,
      fontSize: fs,
      fontWeight: fw,
      fontStyle: fst,
      lineHeight: lh,
      letterSpacing: ls,
      textDecoration: td,
      textTransform: tt,
      color: c,
      backgroundColor: bg,
      borderTop: ReaderHeadingBorderSide.fromJson(value['bt']),
      borderRight: ReaderHeadingBorderSide.fromJson(value['br']),
      borderBottom: ReaderHeadingBorderSide.fromJson(value['bb']),
      borderLeft: ReaderHeadingBorderSide.fromJson(value['bl']),
      borderRadius: rad,
      paddingTop: pad('pt'),
      paddingRight: pad('pr'),
      paddingBottom: pad('pb'),
      paddingLeft: pad('pl'),
      allowsIndent: value['ind'] == true,
    );
    return style.empty ? null : style;
  }

  /// Parses EPUB CSS properties into a [ReaderHeadingStyle].
  ///
  /// [own] holds declarations directly on the heading block element (borders,
  /// background, padding, radius). [inherited] holds inherited properties
  /// resolved up the ancestor chain (`font-size`, `font-weight`, `color`, etc.).
  static ReaderHeadingStyle? fromProperties(
    Map<String, String> own, {
    Map<String, String>? inherited,
    int level = 0,
  }) {
    String? pickInherited(String key) {
      final v = own[key] ?? inherited?[key];
      if (v == null || v.isEmpty || v == 'inherit') return null;
      return v;
    }

    final fontSize = parseFontSize(pickInherited('font-size'));
    final fontWeight = parseFontWeight(pickInherited('font-weight'));
    final rawStyle = pickInherited('font-style') ?? '';
    final fontStyle = rawStyle.contains('italic')
        ? 'italic'
        : rawStyle == 'oblique'
        ? 'oblique'
        : rawStyle == 'normal'
        ? 'normal'
        : '';
    final lineHeight = parseLineHeight(pickInherited('line-height'));
    final letterSpacing = parseLetterSpacing(pickInherited('letter-spacing'));
    final rawDeco = pickInherited('text-decoration') ?? '';
    final textDecoration = rawDeco.contains('underline')
        ? 'underline'
        : rawDeco.contains('overline')
        ? 'overline'
        : rawDeco.contains('line-through')
        ? 'line-through'
        : rawDeco == 'none'
        ? 'none'
        : '';
    final rawTransform = pickInherited('text-transform') ?? '';
    final textTransform = const {
      'uppercase',
      'lowercase',
      'capitalize',
    }.contains(rawTransform)
        ? rawTransform
        : '';
    final color = parseCssColor(pickInherited('color'));
    final backgroundColor = parseCssColor(
      own['background-color'] ?? _extractBackgroundColor(own['background']),
    );
    final borderTop = _parseSide(own, 'top');
    final borderRight = _parseSide(own, 'right');
    final borderBottom = _parseSide(own, 'bottom');
    final borderLeft = _parseSide(own, 'left');
    final borderRadius = _parseRadius(own['border-radius']);
    final hasBox =
        backgroundColor != null ||
        borderTop != null ||
        borderRight != null ||
        borderBottom != null ||
        borderLeft != null;
    final pt = hasBox ? ReaderBlockSpacing.length(own['padding-top']) : null;
    final pb = hasBox ? ReaderBlockSpacing.length(own['padding-bottom']) : null;
    final pr = ReaderBlockSpacing.length(own['padding-right']);
    final pl = ReaderBlockSpacing.length(own['padding-left']);
    final indentRaw = pickInherited('text-indent');
    final indentVal = indentRaw == null ? null : _parseLength(indentRaw, 19, 300);
    final allowsIndent = indentVal != null && indentVal > 0.5;

    final result = ReaderHeadingStyle(
      level: level,
      fontSize: fontSize,
      fontWeight: fontWeight,
      fontStyle: fontStyle,
      lineHeight: lineHeight,
      letterSpacing: letterSpacing,
      textDecoration: textDecoration,
      textTransform: textTransform,
      color: color,
      backgroundColor: backgroundColor,
      borderTop: borderTop,
      borderRight: borderRight,
      borderBottom: borderBottom,
      borderLeft: borderLeft,
      borderRadius: borderRadius,
      paddingTop: pt,
      paddingRight: pr,
      paddingBottom: pb,
      paddingLeft: pl,
      allowsIndent: allowsIndent,
    );
    return result.empty ? null : result;
  }

  /// Whether a block element looks like a chapter/section title even if it uses
  /// `<p>` or `<div>` instead of `<h1>`–`<h6>`.
  static bool isHeadingCandidate({
    required String tag,
    required String className,
    required String id,
    required String semantic,
    required Map<String, String> ownStyles,
    required bool isLeadingTitle,
  }) {
    if (headingLevelForTag(tag) > 0) return true;
    final tokens = '$className $id $semantic'.toLowerCase();
    if (_headingClassPattern.hasMatch(tokens)) return true;
    if (isLeadingTitle && _hasExplicitHeadingCss(ownStyles)) return true;
    return false;
  }

  static int headingLevelForTag(String? tag) => switch (tag) {
    'h1' => 1,
    'h2' => 2,
    'h3' => 3,
    'h4' => 4,
    'h5' => 5,
    'h6' => 6,
    _ => 0,
  };

  static final _headingClassPattern = RegExp(
    r'(?:^|[\s_\-])(?:chapter|chap|title|heading|head|subtitle|sec|section|part|volume|vol|prologue|epilogue|biaoti|zhangjie|mulu)(?:[\s_\-0-9]|$)',
  );

  static bool _hasExplicitHeadingCss(Map<String, String> styles) {
    for (final key in styles.keys) {
      if (const {
        'font-size',
        'font-weight',
        'color',
        'background-color',
        'background',
        'border-top-style',
        'border-right-style',
        'border-bottom-style',
        'border-left-style',
        'letter-spacing',
        'text-transform',
        'text-decoration',
        'border-radius',
      }.contains(key)) {
        return true;
      }
    }
    return false;
  }

  static String? parseFontSize(String? raw) {
    if (raw == null) return null;
    final value = raw.trim().toLowerCase();
    if (value.isEmpty || value == 'inherit' || value == 'initial') return null;
    if (const {
      'xx-small',
      'x-small',
      'small',
      'medium',
      'large',
      'x-large',
      'xx-large',
      'larger',
      'smaller',
    }.contains(value)) {
      return value;
    }
    final match = RegExp(r'^(\d+(?:\.\d+)?|\.\d+)(em|rem|px|pt|%)$').firstMatch(
      value,
    );
    if (match == null) return null;
    final numVal = double.tryParse(match.group(1)!);
    if (numVal == null || !numVal.isFinite || numVal <= 0) return null;
    return value;
  }

  static int? parseFontWeight(String? raw) {
    if (raw == null) return null;
    final value = raw.trim().toLowerCase();
    if (value == 'bold' || value == 'bolder') return 700;
    if (value == 'normal') return 400;
    if (value == 'lighter') return 300;
    final numVal = int.tryParse(value);
    if (numVal != null && numVal >= 100 && numVal <= 900) return numVal;
    return null;
  }

  static double? parseLineHeight(String? raw) {
    if (raw == null) return null;
    final value = raw.trim().toLowerCase();
    if (value.isEmpty || value == 'normal' || value == 'inherit') return null;
    final plain = double.tryParse(value);
    if (plain != null && plain.isFinite && plain >= 0.8 && plain <= 4.0) {
      return plain;
    }
    final match = RegExp(r'^(\d+(?:\.\d+)?|\.\d+)(em|rem|%)$').firstMatch(value);
    if (match == null) return null;
    final amount = double.tryParse(match.group(1)!);
    if (amount == null || !amount.isFinite || amount <= 0) return null;
    final ratio = match.group(2) == '%' ? amount / 100 : amount;
    return ratio >= 0.8 && ratio <= 4.0 ? ratio : null;
  }

  static String? parseLetterSpacing(String? raw) {
    if (raw == null) return null;
    final value = raw.trim().toLowerCase();
    if (value == 'normal') return 'normal';
    final match = RegExp(
      r'^(-?(?:\d+(?:\.\d+)?|\.\d+))(em|rem|px|pt)$',
    ).firstMatch(value);
    if (match == null) return null;
    final amount = double.tryParse(match.group(1)!);
    if (amount == null || !amount.isFinite) return null;
    return value;
  }

  static double? _parseRadius(String? raw) {
    if (raw == null) return null;
    final first = raw.trim().toLowerCase().split(RegExp(r'[\s/]+')).first;
    final px = _parseLength(first, 19, 300);
    if (px == null || px <= 0) return null;
    return px.clamp(0.0, 24.0);
  }

  static ReaderHeadingBorderSide? _parseSide(
    Map<String, String> styles,
    String side,
  ) {
    final rawStyle = styles['border-$side-style']?.trim().toLowerCase();
    final rawWidth = styles['border-$side-width']?.trim().toLowerCase();
    final rawColor = styles['border-$side-color']?.trim().toLowerCase();
    if (rawStyle == null || rawStyle == 'none' || rawStyle == 'hidden') {
      return null;
    }
    final normalizedStyle = switch (rawStyle) {
      'solid' => 'solid',
      'double' => 'double',
      'dashed' => 'dashed',
      'dotted' => 'dotted',
      'groove' || 'ridge' || 'inset' || 'outset' => 'solid',
      _ => null,
    };
    if (normalizedStyle == null) return null;
    final width = switch (rawWidth) {
      null || '' || 'medium' => normalizedStyle == 'double' ? 3.0 : 1.5,
      'thin' => 1.0,
      'thick' => 3.5,
      _ => _parseLength(rawWidth, 19, 300),
    };
    if (width == null || width <= 0) return null;
    final color = rawColor == null || rawColor == 'currentcolor'
        ? null
        : parseCssColor(rawColor);
    if (rawColor == 'transparent') return null;
    return ReaderHeadingBorderSide(
      width: width.clamp(0.5, 12.0),
      style: normalizedStyle,
      color: color,
    );
  }

  static String? _extractBackgroundColor(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    // Scan tokens outside parentheses for a valid color (ignoring url/gradient/repeat/position).
    final tokens = _splitCssTokens(raw);
    for (final token in tokens) {
      final lower = token.trim().toLowerCase();
      if (lower.isEmpty ||
          lower.startsWith('url(') ||
          lower.contains('gradient(')) {
        continue;
      }
      if (parseCssColor(lower) != null) return lower;
    }
    return null;
  }

  /// Splits space-separated CSS tokens while keeping function arguments (`rgb(...)`) intact.
  static List<String> _splitCssTokens(String value) {
    final result = <String>[];
    final buf = StringBuffer();
    var depth = 0;
    for (var i = 0; i < value.length; i++) {
      final ch = value[i];
      if (ch == '(') {
        depth++;
        buf.write(ch);
      } else if (ch == ')') {
        if (depth > 0) depth--;
        buf.write(ch);
      } else if (depth == 0 && RegExp(r'\s').hasMatch(ch)) {
        if (buf.isNotEmpty) {
          result.add(buf.toString());
          buf.clear();
        }
      } else {
        buf.write(ch);
      }
    }
    if (buf.isNotEmpty) result.add(buf.toString());
    return result;
  }

  /// Parses CSS color values (`#hex`, `rgb()`, `rgba()`, `hsl()`, `hsla()`, named colors).
  static int? parseCssColor(String? raw) {
    if (raw == null) return null;
    final value = raw.trim().toLowerCase();
    if (value.isEmpty ||
        value == 'transparent' ||
        value == 'inherit' ||
        value == 'initial' ||
        value == 'currentcolor') {
      return null;
    }
    if (value.startsWith('#')) {
      final hex = value.substring(1);
      if (hex.length == 3 && RegExp(r'^[0-9a-f]{3}$').hasMatch(hex)) {
        final r = int.parse(hex[0] * 2, radix: 16);
        final g = int.parse(hex[1] * 2, radix: 16);
        final b = int.parse(hex[2] * 2, radix: 16);
        return (0xFF << 24) | (r << 16) | (g << 8) | b;
      }
      if (hex.length == 4 && RegExp(r'^[0-9a-f]{4}$').hasMatch(hex)) {
        final r = int.parse(hex[0] * 2, radix: 16);
        final g = int.parse(hex[1] * 2, radix: 16);
        final b = int.parse(hex[2] * 2, radix: 16);
        final a = int.parse(hex[3] * 2, radix: 16);
        return (a << 24) | (r << 16) | (g << 8) | b;
      }
      if (hex.length == 6 && RegExp(r'^[0-9a-f]{6}$').hasMatch(hex)) {
        return 0xFF000000 | int.parse(hex, radix: 16);
      }
      if (hex.length == 8 && RegExp(r'^[0-9a-f]{8}$').hasMatch(hex)) {
        final rgba = int.parse(hex, radix: 16);
        final r = (rgba >> 24) & 0xFF;
        final g = (rgba >> 16) & 0xFF;
        final b = (rgba >> 8) & 0xFF;
        final a = rgba & 0xFF;
        return (a << 24) | (r << 16) | (g << 8) | b;
      }
      return null;
    }
    final rgbMatch = RegExp(r'^rgba?\(([^)]+)\)$').firstMatch(value);
    if (rgbMatch != null) {
      final parts = rgbMatch
          .group(1)!
          .replaceAll('/', ' ')
          .split(RegExp(r'[\s,]+'))
          .where((p) => p.isNotEmpty)
          .toList();
      if (parts.length < 3 || parts.length > 4) return null;
      int? chan(String token) {
        if (token.endsWith('%')) {
          final p = double.tryParse(token.substring(0, token.length - 1));
          if (p == null || !p.isFinite) return null;
          return (p.clamp(0, 100) * 2.55).round();
        }
        final v = double.tryParse(token);
        if (v == null || !v.isFinite) return null;
        return v.round().clamp(0, 255);
      }

      final r = chan(parts[0]), g = chan(parts[1]), b = chan(parts[2]);
      if (r == null || g == null || b == null) return null;
      var a = 255;
      if (parts.length == 4) {
        final rawA = parts[3];
        final parsed = rawA.endsWith('%')
            ? (double.tryParse(rawA.substring(0, rawA.length - 1)) ?? 100) / 100
            : double.tryParse(rawA);
        if (parsed == null || !parsed.isFinite) return null;
        a = (parsed.clamp(0.0, 1.0) * 255).round();
      }
      return (a << 24) | (r << 16) | (g << 8) | b;
    }
    final hslMatch = RegExp(r'^hsla?\(([^)]+)\)$').firstMatch(value);
    if (hslMatch != null) {
      final parts = hslMatch
          .group(1)!
          .replaceAll('/', ' ')
          .split(RegExp(r'[\s,]+'))
          .where((p) => p.isNotEmpty)
          .toList();
      if (parts.length < 3 || parts.length > 4) return null;
      final hStr = parts[0].replaceAll(RegExp(r'deg$'), '');
      final h = double.tryParse(hStr);
      final s = parts[1].endsWith('%')
          ? double.tryParse(parts[1].substring(0, parts[1].length - 1))
          : null;
      final l = parts[2].endsWith('%')
          ? double.tryParse(parts[2].substring(0, parts[2].length - 1))
          : null;
      if (h == null || s == null || l == null) return null;
      var alpha = 1.0;
      if (parts.length == 4) {
        final rawA = parts[3];
        final parsed = rawA.endsWith('%')
            ? (double.tryParse(rawA.substring(0, rawA.length - 1)) ?? 100) / 100
            : double.tryParse(rawA);
        if (parsed == null || !parsed.isFinite) return null;
        alpha = parsed.clamp(0.0, 1.0);
      }
      final color = HSLColor.fromAHSL(
        alpha,
        ((h % 360) + 360) % 360,
        (s / 100).clamp(0.0, 1.0),
        (l / 100).clamp(0.0, 1.0),
      ).toColor();
      return color.toARGB32();
    }
    return _namedCssColors[value];
  }

  static double? _resolveFontSizeRaw(String? raw, double baseFont) {
    if (raw == null || raw.isEmpty) return null;
    switch (raw) {
      case 'xx-small':
        return baseFont * 0.75;
      case 'x-small':
        return baseFont * 0.82;
      case 'small' || 'smaller':
        return baseFont * 0.9;
      case 'medium':
        return baseFont;
      case 'large' || 'larger':
        return baseFont * 1.2;
      case 'x-large':
        return baseFont * 1.45;
      case 'xx-large':
        return baseFont * 1.75;
    }
    final match = RegExp(r'^(\d+(?:\.\d+)?|\.\d+)(em|rem|px|pt|%)$').firstMatch(
      raw,
    );
    if (match == null) return null;
    final value = double.tryParse(match.group(1)!);
    if (value == null || !value.isFinite) return null;
    return switch (match.group(2)) {
      'em' || 'rem' => value * baseFont,
      '%' => value / 100 * baseFont,
      'px' => value * (baseFont / 16.0),
      'pt' => value * (96.0 / 72.0) * (baseFont / 16.0),
      _ => null,
    };
  }

  static double? _parseLength(String raw, double font, double width) {
    final value = raw.trim().toLowerCase();
    if (value == '0') return 0;
    final match = RegExp(
      r'^(-?(?:\d+(?:\.\d+)?|\.\d+))(em|rem|px|pt|%|lh)$',
    ).firstMatch(value);
    if (match == null) return null;
    final amount = double.tryParse(match.group(1)!);
    if (amount == null || !amount.isFinite) return null;
    return switch (match.group(2)) {
      'em' || 'rem' => amount * font,
      'lh' => amount * font * 1.45,
      'px' => amount,
      'pt' => amount * (96.0 / 72.0),
      '%' => amount / 100 * width,
      _ => null,
    };
  }

  static double _contrastRatio(Color a, Color b) {
    final l1 = a.computeLuminance();
    final l2 = b.computeLuminance();
    final hi = math.max(l1, l2);
    final lo = math.min(l1, l2);
    return (hi + 0.05) / (lo + 0.05);
  }

  static Color _adaptInkContrast(
    Color raw,
    Color bg,
    Color fallbackInk, {
    required double minRatio,
  }) {
    final blended = raw.a < 1 ? Color.alphaBlend(raw, bg) : raw;
    if (_contrastRatio(blended, bg) >= minRatio) return raw;
    final darkBg = bg.computeLuminance() < 0.25;
    final hsl = HSLColor.fromColor(raw);
    if (hsl.saturation < 0.12) {
      // Achromatic text (black/gray/white): keep the paper's natural ink tone.
      return fallbackInk.withValues(alpha: raw.a);
    }
    // Chromatic accent: preserve hue & saturation while lifting/lowering lightness.
    var lo = darkBg ? hsl.lightness : 0.14;
    var hi = darkBg ? 0.88 : hsl.lightness;
    var best = hsl.withLightness(darkBg ? 0.82 : 0.22).toColor();
    for (var i = 0; i < 8; i++) {
      final mid = (lo + hi) / 2;
      final candidate = hsl
          .withLightness(mid)
          .withSaturation(math.min(hsl.saturation, darkBg ? 0.78 : hsl.saturation))
          .toColor();
      if (_contrastRatio(candidate, bg) >= minRatio) {
        best = candidate;
        if (darkBg) {
          hi = mid;
        } else {
          lo = mid;
        }
      } else {
        if (darkBg) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
    }
    return best.withValues(alpha: raw.a);
  }

  @override
  bool operator ==(Object other) =>
      other is ReaderHeadingStyle &&
      other.level == level &&
      other.fontSize == fontSize &&
      other.fontWeight == fontWeight &&
      other.fontStyle == fontStyle &&
      other.lineHeight == lineHeight &&
      other.letterSpacing == letterSpacing &&
      other.textDecoration == textDecoration &&
      other.textTransform == textTransform &&
      other.color == color &&
      other.backgroundColor == backgroundColor &&
      other.borderTop == borderTop &&
      other.borderRight == borderRight &&
      other.borderBottom == borderBottom &&
      other.borderLeft == borderLeft &&
      other.borderRadius == borderRadius &&
      other.paddingTop == paddingTop &&
      other.paddingRight == paddingRight &&
      other.paddingBottom == paddingBottom &&
      other.paddingLeft == paddingLeft &&
      other.allowsIndent == allowsIndent;

  @override
  int get hashCode => Object.hash(
    level,
    fontSize,
    fontWeight,
    fontStyle,
    lineHeight,
    letterSpacing,
    textDecoration,
    textTransform,
    color,
    backgroundColor,
    borderTop,
    borderRight,
    borderBottom,
    borderLeft,
    borderRadius,
    Object.hash(paddingTop, paddingRight, paddingBottom, paddingLeft, allowsIndent),
  );
}

/// Renders an EPUB chapter heading's CSS box model: background color, rounded
/// corners, padding, and per-side `solid` / `double` / `dashed` / `dotted` borders.
class ReaderHeadingBox extends StatelessWidget {
  const ReaderHeadingBox({
    super.key,
    required this.heading,
    required this.baseFont,
    required this.resolvedTextColor,
    this.paperBackground,
    this.firstSlice = true,
    this.lastSlice = true,
    required this.child,
  });

  final ReaderHeadingStyle heading;
  final double baseFont;
  final Color resolvedTextColor;
  final Color? paperBackground;
  final bool firstSlice;
  final bool lastSlice;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!heading.hasBoxDecoration) return child;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite ? constraints.maxWidth : 360.0;
        final insets = heading.boxInsets(
          baseFont,
          width,
          firstSlice: firstSlice,
          lastSlice: lastSlice,
        );
        final bg = heading.resolveBackgroundColor(paperBackground);
        final radius = heading.borderRadius ?? 0.0;
        return CustomPaint(
          painter: _ReaderHeadingBoxPainter(
            backgroundColor: bg,
            borderRadius: radius,
            top: firstSlice ? heading.borderTop : null,
            right: heading.borderRight,
            bottom: lastSlice ? heading.borderBottom : null,
            left: heading.borderLeft,
            resolveColor: (side) => heading.resolveBorderColor(
              side,
              resolvedTextColor,
              paperBackground,
            ),
          ),
          child: Padding(padding: insets, child: child),
        );
      },
    );
  }
}

class _ReaderHeadingBoxPainter extends CustomPainter {
  const _ReaderHeadingBoxPainter({
    required this.backgroundColor,
    required this.borderRadius,
    required this.top,
    required this.right,
    required this.bottom,
    required this.left,
    required this.resolveColor,
  });

  final Color? backgroundColor;
  final double borderRadius;
  final ReaderHeadingBorderSide? top, right, bottom, left;
  final Color Function(ReaderHeadingBorderSide side) resolveColor;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (backgroundColor != null) {
      final fill = Paint()..color = backgroundColor!;
      if (borderRadius > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(borderRadius)),
          fill,
        );
      } else {
        canvas.drawRect(rect, fill);
      }
    }
    if (top != null &&
        right != null &&
        bottom != null &&
        left != null &&
        top == right &&
        right == bottom &&
        bottom == left &&
        top!.style == 'solid') {
      final stroke = Paint()
        ..color = resolveColor(top!)
        ..style = PaintingStyle.stroke
        ..strokeWidth = top!.width;
      final inset = rect.deflate(top!.width / 2);
      if (borderRadius > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            inset,
            Radius.circular(math.max(0.0, borderRadius - top!.width / 2)),
          ),
          stroke,
        );
      } else {
        canvas.drawRect(inset, stroke);
      }
      return;
    }
    if (top != null) {
      _paintSide(
        canvas,
        top!,
        Offset(0, top!.width / 2),
        Offset(size.width, top!.width / 2),
        horizontal: true,
      );
    }
    if (bottom != null) {
      _paintSide(
        canvas,
        bottom!,
        Offset(0, size.height - bottom!.width / 2),
        Offset(size.width, size.height - bottom!.width / 2),
        horizontal: true,
      );
    }
    if (left != null) {
      _paintSide(
        canvas,
        left!,
        Offset(left!.width / 2, 0),
        Offset(left!.width / 2, size.height),
        horizontal: false,
      );
    }
    if (right != null) {
      _paintSide(
        canvas,
        right!,
        Offset(size.width - right!.width / 2, 0),
        Offset(size.width - right!.width / 2, size.height),
        horizontal: false,
      );
    }
  }

  void _paintSide(
    Canvas canvas,
    ReaderHeadingBorderSide side,
    Offset start,
    Offset end, {
    required bool horizontal,
  }) {
    final color = resolveColor(side);
    if (color.a <= 0.005) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = side.width
      ..style = PaintingStyle.stroke;
    if (side.style == 'solid') {
      canvas.drawLine(start, end, paint);
      return;
    }
    if (side.style == 'double') {
      final lineW = math.max(1.0, side.width / 3);
      final delta = (side.width - lineW) / 2;
      paint.strokeWidth = lineW;
      final shift = horizontal ? Offset(0, delta) : Offset(delta, 0);
      canvas.drawLine(start - shift, end - shift, paint);
      canvas.drawLine(start + shift, end + shift, paint);
      return;
    }
    final length = (end - start).distance;
    if (length <= 0) return;
    final unit = (end - start) / length;
    final dash = side.style == 'dotted'
        ? math.max(1.2, side.width)
        : math.max(4.0, side.width * 3.0);
    final gap = side.style == 'dotted'
        ? math.max(2.0, side.width * 1.6)
        : math.max(3.0, side.width * 2.0);
    if (side.style == 'dotted') paint.strokeCap = StrokeCap.round;
    var at = 0.0;
    while (at < length) {
      final to = math.min(length, at + dash);
      canvas.drawLine(start + unit * at, start + unit * to, paint);
      at += dash + gap;
    }
  }

  @override
  bool shouldRepaint(_ReaderHeadingBoxPainter oldDelegate) =>
      oldDelegate.backgroundColor != backgroundColor ||
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.top != top ||
      oldDelegate.right != right ||
      oldDelegate.bottom != bottom ||
      oldDelegate.left != left;
}

const _namedCssColors = <String, int>{
  'black': 0xFF000000,
  'silver': 0xFFC0C0C0,
  'gray': 0xFF808080,
  'grey': 0xFF808080,
  'white': 0xFFFFFFFF,
  'maroon': 0xFF800000,
  'red': 0xFFFF0000,
  'purple': 0xFF800080,
  'fuchsia': 0xFFFF00FF,
  'magenta': 0xFFFF00FF,
  'green': 0xFF008000,
  'lime': 0xFF00FF00,
  'olive': 0xFF808000,
  'yellow': 0xFFFFFF00,
  'navy': 0xFF000080,
  'blue': 0xFF0000FF,
  'teal': 0xFF008080,
  'aqua': 0xFF00FFFF,
  'cyan': 0xFF00FFFF,
  'orange': 0xFFFFA500,
  'aliceblue': 0xFFF0F8FF,
  'antiquewhite': 0xFFFAEBD7,
  'beige': 0xFFF5F5DC,
  'brown': 0xFFA52A2A,
  'burlywood': 0xFFDEB887,
  'cadetblue': 0xFF5F9EA0,
  'chocolate': 0xFFD2691E,
  'coral': 0xFFFF7F50,
  'cornflowerblue': 0xFF6495ED,
  'cornsilk': 0xFFFFF8DC,
  'crimson': 0xFFDC143C,
  'darkblue': 0xFF00008B,
  'darkcyan': 0xFF008B8B,
  'darkgoldenrod': 0xFFB8860B,
  'darkgray': 0xFFA9A9A9,
  'darkgrey': 0xFFA9A9A9,
  'darkgreen': 0xFF006400,
  'darkkhaki': 0xFFBDB76B,
  'darkmagenta': 0xFF8B008B,
  'darkolivegreen': 0xFF556B2F,
  'darkorange': 0xFFFF8C00,
  'darkorchid': 0xFF9932CC,
  'darkred': 0xFF8B0000,
  'darksalmon': 0xFFE9967A,
  'darkseagreen': 0xFF8FBC8F,
  'darkslateblue': 0xFF483D8B,
  'darkslategray': 0xFF2F4F4F,
  'darkslategrey': 0xFF2F4F4F,
  'darkturquoise': 0xFF00CED1,
  'darkviolet': 0xFF9400D3,
  'deeppink': 0xFFFF1493,
  'deepskyblue': 0xFF00BFFF,
  'dimgray': 0xFF696969,
  'dimgrey': 0xFF696969,
  'dodgerblue': 0xFF1E90FF,
  'firebrick': 0xFFB22222,
  'floralwhite': 0xFFFFFAF0,
  'forestgreen': 0xFF228B22,
  'gainsboro': 0xFFDCDCDC,
  'ghostwhite': 0xFFF8F8FF,
  'gold': 0xFFFFD700,
  'goldenrod': 0xFFDAA520,
  'indianred': 0xFFCD5C5C,
  'indigo': 0xFF4B0082,
  'ivory': 0xFFFFFFF0,
  'khaki': 0xFFF0E68C,
  'lavender': 0xFFE6E6FA,
  'lavenderblush': 0xFFFFF0F5,
  'lightblue': 0xFFADD8E6,
  'lightcoral': 0xFFF08080,
  'lightcyan': 0xFFE0FFFF,
  'lightgray': 0xFFD3D3D3,
  'lightgrey': 0xFFD3D3D3,
  'lightgreen': 0xFF90EE90,
  'lightpink': 0xFFFFB6C1,
  'lightsalmon': 0xFFFFA07A,
  'lightseagreen': 0xFF20B2AA,
  'lightskyblue': 0xFF87CEFA,
  'lightslategray': 0xFF778899,
  'lightslategrey': 0xFF778899,
  'lightsteelblue': 0xFFB0C4DE,
  'linen': 0xFFFAF0E6,
  'mediumblue': 0xFF0000CD,
  'mediumseagreen': 0xFF3CB371,
  'mediumslateblue': 0xFF7B68EE,
  'midnightblue': 0xFF191970,
  'mintcream': 0xFFF5FFFA,
  'mistyrose': 0xFFFFE4E1,
  'moccasin': 0xFFFFE4B5,
  'oldlace': 0xFFFDF5E6,
  'olivedrab': 0xFF6B8E23,
  'orangered': 0xFFFF4500,
  'orchid': 0xFFDA70D6,
  'palegoldenrod': 0xFFEEE8AA,
  'papayawhip': 0xFFFFEFD5,
  'peachpuff': 0xFFFFDAB9,
  'peru': 0xFFCD853F,
  'pink': 0xFFFFC0CB,
  'plum': 0xFFDDA0DD,
  'powderblue': 0xFFB0E0E6,
  'rebeccapurple': 0xFF663399,
  'rosybrown': 0xFFBC8F8F,
  'royalblue': 0xFF4169E1,
  'saddlebrown': 0xFF8B4513,
  'salmon': 0xFFFA8072,
  'sandybrown': 0xFFF4A460,
  'seagreen': 0xFF2E8B57,
  'seashell': 0xFFFFF5EE,
  'sienna': 0xFFA0522D,
  'skyblue': 0xFF87CEEB,
  'slateblue': 0xFF6A5ACD,
  'slategray': 0xFF708090,
  'slategrey': 0xFF708090,
  'snow': 0xFFFFFAFA,
  'steelblue': 0xFF4682B4,
  'tan': 0xFFD2B48C,
  'thistle': 0xFFD8BFD8,
  'tomato': 0xFFFF6347,
  'turquoise': 0xFF40E0D0,
  'violet': 0xFFEE82EE,
  'wheat': 0xFFF5DEB3,
  'whitesmoke': 0xFFF5F5F5,
};
