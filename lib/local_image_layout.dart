import 'dart:math' as math;
import 'package:flutter/painting.dart';

/// EPUB image sizing and corner radius travel beside the existing image marker.
/// Asset URLs, paragraph indices and old imported chapters keep their original
/// meaning.
class LocalImageLayout {
  const LocalImageLayout({
    this.width,
    this.height,
    this.maxWidth,
    this.maxHeight,
    this.radiusTopLeft,
    this.radiusTopRight,
    this.radiusBottomRight,
    this.radiusBottomLeft,
  });

  final String? width, height, maxWidth, maxHeight;
  final String? radiusTopLeft,
      radiusTopRight,
      radiusBottomRight,
      radiusBottomLeft;

  static const _prefix = '<!--epub-image:';
  static final _length = RegExp(r'^(\d+(?:\.\d+)?|\.\d+)(px|em|rem|%|pt)?$');

  static String? length(String? value) {
    final text = value?.trim().toLowerCase();
    if (text == null || !_length.hasMatch(text)) return null;
    final number = double.tryParse(_length.firstMatch(text)![1]!);
    return number != null && number.isFinite && number > 0 ? text : null;
  }

  /// Parses a single CSS corner radius token (non-negative; returns `null` for
  /// `0` or invalid tokens). Elliptical two-value corner tokens keep their
  /// first length.
  static String? radiusLength(String? value) {
    if (value == null) return null;
    final first = value
        .trim()
        .toLowerCase()
        .split(RegExp(r'[\s/]+'))
        .firstOrNull;
    return length(first);
  }

  factory LocalImageLayout.fromProperties(Map<String, String> values) {
    String? tl = radiusLength(values['border-top-left-radius']);
    String? tr = radiusLength(values['border-top-right-radius']);
    String? br = radiusLength(values['border-bottom-right-radius']);
    String? bl = radiusLength(values['border-bottom-left-radius']);
    final hasExplicitCorners =
        values.containsKey('border-top-left-radius') ||
        values.containsKey('border-top-right-radius') ||
        values.containsKey('border-bottom-right-radius') ||
        values.containsKey('border-bottom-left-radius');
    if (!hasExplicitCorners && values['border-radius'] != null) {
      final parts = values['border-radius']!
          .split('/')
          .first
          .trim()
          .toLowerCase()
          .split(RegExp(r'\s+'))
          .where((p) => p.isNotEmpty)
          .toList();
      if (parts.isNotEmpty && parts.length <= 4) {
        tl = radiusLength(parts[0]);
        tr = radiusLength(parts.length > 1 ? parts[1] : parts[0]);
        br = radiusLength(parts.length > 2 ? parts[2] : parts[0]);
        bl = radiusLength(
          parts.length > 3
              ? parts[3]
              : parts.length > 1
              ? parts[1]
              : parts[0],
        );
      }
    }
    return LocalImageLayout(
      width: length(values['width']),
      height: length(values['height']),
      maxWidth: length(values['max-width']),
      maxHeight: length(values['max-height']),
      radiusTopLeft: tl,
      radiusTopRight: tr,
      radiusBottomRight: br,
      radiusBottomLeft: bl,
    );
  }

  bool get hasBorderRadius =>
      radiusTopLeft != null ||
      radiusTopRight != null ||
      radiusBottomRight != null ||
      radiusBottomLeft != null;

  static bool _isConstrainingLength(String? value) {
    if (value == null) return false;
    final match = _length.firstMatch(value);
    if (match == null) return false;
    if (match[2] == '%') {
      final number = double.tryParse(match[1]!);
      return number != null && number < 100.0;
    }
    // Concrete units (`px`, `em`, `rem`, `pt`, or unitless HTML pixel
    // attributes) represent explicit author size constraints.
    return true;
  }

  /// Whether the EPUB author explicitly constrained this image's size via a
  /// concrete length (`px`/`em`/`rem`/`pt`/unitless pixels) or a narrowing
  /// percentage (`< 100%`). Bare images and `100%` full-bleed rules
  /// (`width: 100%`, `max-width: 100%`, `height: 100%`, `max-height: 100%`)
  /// remain overridable by reader-level image scaling.
  bool get hasExplicitSizeConstraint =>
      _isConstrainingLength(width) ||
      _isConstrainingLength(height) ||
      _isConstrainingLength(maxWidth) ||
      _isConstrainingLength(maxHeight);

  /// Returns the effective reader scale like a CSS fallback override:
  /// returns `1.0` when the book already constrains this image's size.
  double effectiveScale(double scale) {
    if (hasExplicitSizeConstraint || !scale.isFinite) return 1.0;
    return scale.clamp(0.1, 1.0);
  }

  bool get isEmpty =>
      width == null &&
      height == null &&
      maxWidth == null &&
      maxHeight == null &&
      !hasBorderRadius;

  String get suffix {
    if (isEmpty) return '';
    final uniformRadius =
        hasBorderRadius &&
        radiusTopLeft == radiusTopRight &&
        radiusTopRight == radiusBottomRight &&
        radiusBottomRight == radiusBottomLeft;
    final entries = [
      if (width != null) 'w=$width',
      if (height != null) 'h=$height',
      if (maxWidth != null) 'mw=$maxWidth',
      if (maxHeight != null) 'mh=$maxHeight',
      if (uniformRadius)
        'r=$radiusTopLeft'
      else ...[
        if (radiusTopLeft != null) 'rtl=$radiusTopLeft',
        if (radiusTopRight != null) 'rtr=$radiusTopRight',
        if (radiusBottomRight != null) 'rbr=$radiusBottomRight',
        if (radiusBottomLeft != null) 'rbl=$radiusBottomLeft',
      ],
    ];
    return '$_prefix${entries.join(';')}-->';
  }

  static LocalImageLayout? parseSuffix(String text) {
    if (text.isEmpty) return const LocalImageLayout();
    if (!text.startsWith(_prefix) || !text.endsWith('-->')) return null;
    final values = <String, String>{};
    const keys = {
      'w': 'width',
      'h': 'height',
      'mw': 'max-width',
      'mh': 'max-height',
      'r': 'border-radius',
      'rtl': 'border-top-left-radius',
      'rtr': 'border-top-right-radius',
      'rbr': 'border-bottom-right-radius',
      'rbl': 'border-bottom-left-radius',
    };
    for (final part
        in text.substring(_prefix.length, text.length - 3).split(';')) {
      final pair = part.split('=');
      if (pair.length != 2 ||
          !keys.containsKey(pair[0]) ||
          length(pair[1]) == null ||
          values.containsKey(keys[pair[0]])) {
        return null;
      }
      values[keys[pair[0]]!] = pair[1];
    }
    return LocalImageLayout.fromProperties(values);
  }

  static LocalImageLayout fromParagraph(String paragraph) {
    const marker = '<!--image-->';
    final end = paragraph.indexOf(marker, marker.length);
    return end < 0
        ? const LocalImageLayout()
        : parseSuffix(paragraph.substring(end + marker.length).trim()) ??
              const LocalImageLayout();
  }

  /// Resolves CSS `border-radius` (supporting `px`, `pt`, `em`, `rem`, and `%`
  /// elliptical/circular corners with CSS overlap clamping) for the rendered
  /// image [size].
  BorderRadius? resolveBorderRadius({
    required Size size,
    double fontSize = 19,
    double scale = 1.0,
  }) {
    if (!hasBorderRadius || size.width <= 0 || size.height <= 0) return null;
    final appliedScale = effectiveScale(scale);
    (double x, double y) corner(String? raw) {
      if (raw == null) return (0, 0);
      final match = _length.firstMatch(raw);
      if (match == null) return (0, 0);
      final value = double.parse(match[1]!);
      if (match[2] == '%') {
        final fraction = (value / 100).clamp(0.0, 0.5);
        return (size.width * fraction, size.height * fraction);
      }
      final px =
          value *
          switch (match[2]) {
            'em' || 'rem' => fontSize,
            'pt' => 96 / 72,
            _ => 1.0,
          } *
          appliedScale;
      return (px, px);
    }

    final tl = corner(radiusTopLeft);
    final tr = corner(radiusTopRight);
    final br = corner(radiusBottomRight);
    final bl = corner(radiusBottomLeft);
    var cornerScale = 1.0;
    void clampEdge(double a, double b, double limit) {
      final sum = a + b;
      if (sum > limit && sum > 0) {
        cornerScale = math.min(cornerScale, limit / sum);
      }
    }

    clampEdge(tl.$1, tr.$1, size.width);
    clampEdge(bl.$1, br.$1, size.width);
    clampEdge(tl.$2, bl.$2, size.height);
    clampEdge(tr.$2, br.$2, size.height);

    Radius toRadius((double, double) pair) => pair.$1 <= 0 || pair.$2 <= 0
        ? Radius.zero
        : Radius.elliptical(pair.$1 * cornerScale, pair.$2 * cornerScale);

    return BorderRadius.only(
      topLeft: toRadius(tl),
      topRight: toRadius(tr),
      bottomRight: toRadius(br),
      bottomLeft: toRadius(bl),
    );
  }

  Size resolve({
    required Size natural,
    required Size available,
    double fontSize = 19,
    double scale = 1.0,
  }) {
    double? pixels(String? text, double extent) {
      if (text == null) return null;
      final match = _length.firstMatch(text)!;
      final value = double.parse(match[1]!);
      if (match[2] == '%' && !extent.isFinite) return null;
      return value *
          switch (match[2]) {
            'em' || 'rem' => fontSize,
            '%' => extent / 100,
            'pt' => 96 / 72,
            _ => 1.0,
          };
    }

    final w = pixels(width, available.width),
        h = pixels(height, available.height);
    final ratio = natural.aspectRatio;
    final desired = Size(
      w ?? (h == null ? natural.width : h * ratio),
      h ?? (w == null ? natural.height : w / ratio),
    );
    final bound = Size(
      math.min(
        available.width,
        pixels(maxWidth, available.width) ?? available.width,
      ),
      math.min(
        available.height,
        pixels(maxHeight, available.height) ?? available.height,
      ),
    );
    final resolved = applyBoxFit(BoxFit.scaleDown, desired, bound).destination;
    final appliedScale = effectiveScale(scale);
    return appliedScale == 1.0
        ? resolved
        : Size(resolved.width * appliedScale, resolved.height * appliedScale);
  }
}
