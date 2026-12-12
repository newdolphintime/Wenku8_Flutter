import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:tategaki/tategaki.dart'
    show CharacterClassifier, RotationRules, KinsokuProcessor;
import 'reader_content.dart';
import 'reader_chapter_heading.dart';
import 'reader_text.dart';
import 'reader_preferences.dart';
import 'local_image_layout.dart';
import 'reader_rich_content.dart';

// A vertical typographic substitution only. Source text, selection offsets,
// copied quotations and bookmarks retain the original characters.
String _verticalCluster(String source) => switch (source) {
  '“' => '「',
  '”' => '」',
  '‘' => '『',
  '’' => '』',
  _ => source,
};

class ReaderTextAnchor {
  const ReaderTextAnchor(this.paragraph, this.offset);
  final int paragraph, offset;
}

class ReaderPageFragment {
  const ReaderPageFragment({
    required this.paragraph,
    required this.start,
    required this.end,
    required this.text,
    required this.rect,
    this.indent = false,
    this.image = false,
    this.rule = false,
    this.lineMetrics,
  });
  final int paragraph, start, end;
  final String text;
  final Rect rect;
  final bool indent, image;
  final bool rule;
  final ReaderFragmentLines? lineMetrics;
  int get lineCount => lineMetrics?.count ?? 1;
  Iterable<ReaderPageLine> get lines =>
      lineMetrics?.values ?? [ReaderPageLine(start, end, 0, rect.height)];
}

/// Source boundaries and local line boxes reuse the compact shaping metrics.
/// Only visible reflow builds line objects; pagination does not retain a widget
/// or a native LineMetrics object for every line in a chapter.
class ReaderPageLine {
  const ReaderPageLine(this.start, this.end, this.top, this.height);
  final int start, end;
  final double top, height;
}

class ReaderFragmentLines {
  const ReaderFragmentLines._(
    this._metrics,
    this._first,
    this._end,
    this._prefix,
    this._sourceLength,
  );
  final _HorizontalMetrics _metrics;
  final int _first, _end, _prefix, _sourceLength;
  int get count => _end - _first;
  Iterable<ReaderPageLine> get values sync* {
    var top = 0.0;
    for (var i = _first; i < _end; i++) {
      final start = (_metrics.starts[i] - _prefix).clamp(0, _sourceLength);
      final end = (_metrics.starts[i + 1] - _prefix).clamp(
        start,
        _sourceLength,
      );
      final height = _metrics.heights[i];
      yield ReaderPageLine(start, end, top, height);
      top += height;
    }
  }
}

class ReaderPageHeading {
  const ReaderPageHeading({
    required this.title,
    required this.format,
    required this.rect,
  });
  final String title;
  final ReaderRichParagraph format;
  final Rect rect;
}

class ReaderVerticalGlyph {
  const ReaderVerticalGlyph({
    required this.text,
    required this.start,
    required this.end,
    required this.paragraph,
    required this.sourceStart,
    required this.sourceEnd,
    required this.rect,
    required this.rotation,
    this.ruby = '',
    this.note,
    this.emphasis = 0,
    this.opacity = 1,
    this.fontSize,
    this.fontWeight,
    this.color,
  });
  final String text;
  final int start, end, paragraph, sourceStart, sourceEnd;
  final Rect rect;
  final double rotation;
  final String ruby;
  final String? note;
  final int emphasis;
  final double opacity;
  final double? fontSize;
  final FontWeight? fontWeight;
  final int? color;
}

class ReaderLeaf {
  ReaderLeaf(
    List<ReaderPageFragment> fragments, {
    this.text = '',
    List<ReaderVerticalGlyph> glyphs = const [],
    this.vertical = false,
    this.heading,
  }) : fragments = List.unmodifiable(fragments),
       _glyphs = List.unmodifiable(glyphs),
       _columns = const [],
       _glyphCache = null;
  ReaderLeaf._vertical(
    List<ReaderPageFragment> fragments,
    this.text,
    List<_VerticalColumn> columns,
    this._glyphCache, {
    this.heading,
  }) : vertical = true,
       fragments = List.unmodifiable(fragments),
       _columns = List.unmodifiable(columns),
       _glyphs = const [];
  final List<ReaderPageFragment> fragments;
  final bool vertical;
  final String text;
  final ReaderPageHeading? heading;
  final List<ReaderVerticalGlyph> _glyphs;
  final List<_VerticalColumn> _columns;
  final _ReaderVerticalPageCache? _glyphCache;
  List<ReaderVerticalGlyph> get glyphs => _glyphCache?.forPage(this) ?? _glyphs;
  ReaderTextAnchor get anchor => fragments.isEmpty
      ? const ReaderTextAnchor(0, 0)
      : ReaderTextAnchor(fragments.first.paragraph, fragments.first.start);
}

class ReaderPagination {
  ReaderPagination(this.pages, this.size) : _glyphCache = null;
  ReaderPagination._measured(this.pages, this.size, this._glyphCache);
  final List<ReaderLeaf> pages;
  final Size size;
  final _ReaderVerticalPageCache? _glyphCache;
  @visibleForTesting
  int get debugGlyphPageBuilds => _glyphCache?.pageBuilds ?? 0;
  @visibleForTesting
  int get debugResidentGlyphPages => _glyphCache?._pages.length ?? 0;
  @visibleForTesting
  int get debugResidentGlyphCount =>
      _glyphCache?._pages.values.fold<int>(
        0,
        (count, glyphs) => count + glyphs.length,
      ) ??
      0;
  int pageFor(ReaderTextAnchor anchor) {
    var nearest = 0;
    for (var p = 0; p < pages.length; p++) {
      for (final f in pages[p].fragments) {
        if (f.paragraph == anchor.paragraph &&
            (f.image || anchor.offset >= f.start && anchor.offset < f.end)) {
          return p;
        }
        if (f.paragraph < anchor.paragraph ||
            f.paragraph == anchor.paragraph && f.start <= anchor.offset) {
          nearest = p;
        }
      }
    }
    return nearest;
  }
}

class _HorizontalMetrics {
  _HorizontalMetrics(
    List<ui.LineMetrics> lines,
    List<int> starts,
    double? paragraphHeight,
  ) : heights = Float64List(lines.length),
      starts = Uint32List.fromList(starts) {
    var cursor = 0.0;
    for (var i = 0; i < lines.length; i++) {
      final lineBottom = lines[i].baseline + lines[i].descent;
      final nextTop = i + 1 < lines.length
          ? lines[i + 1].baseline - lines[i + 1].ascent
          : (paragraphHeight ?? lineBottom);
      final bottom = math.max(
        lineBottom,
        math.max(cursor + lines[i].height, nextTop),
      );
      final span = math.max(lines[i].height, bottom - cursor);
      heights[i] = span;
      cursor += span;
    }
  }
  // Repacking only needs exact line heights and source boundaries. Do not keep
  // every native line descriptor's baseline, width, ascent and other fields.
  final Float64List heights;
  final Uint32List starts;
}

_HorizontalMetrics _measureHorizontalBlock({
  required String source,
  required int sourceOffset,
  required ReaderRichParagraph format,
  required TextStyle paragraphStyle,
  required bool indent,
  required double indentFontSize,
  required TextAlign textAlign,
  required double contentWidth,
  required TextScaler scaler,
  required ui.TextHeightBehavior? textHeightBehavior,
  required bool continuation,
}) {
  final prefixLen = indent ? readerIndentLength : 0;
  final span = readerParagraphSpan(
    children: format.spans(source),
    style: paragraphStyle,
    indent: indent,
    continuationWidth: continuation ? contentWidth : null,
  );
  final builder = ui.ParagraphBuilder(
    paragraphStyle.getParagraphStyle(
      textDirection: TextDirection.ltr,
      textAlign: textAlign,
      textScaler: scaler,
      locale: paragraphStyle.locale,
      textHeightBehavior: textHeightBehavior,
    ),
  );
  span.build(
    builder,
    textScaler: scaler,
    dimensions: [
      ...readerIndentDimensions(indent, indentFontSize),
      if (continuation) ...[
        const PlaceholderDimensions(
          size: Size.zero,
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          baselineOffset: 0,
        ),
        PlaceholderDimensions(
          size: Size(contentWidth, 0),
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          baselineOffset: 0,
        ),
      ],
    ],
  );
  final paragraph = builder.build();
  try {
    paragraph.layout(ui.ParagraphConstraints(width: contentWidth));
    final allLines = paragraph.computeLineMetrics();
    final textEnd = prefixLen + source.length;
    final visibleLineCount = continuation && source.isNotEmpty
        ? ((paragraph.getLineNumberAt(textEnd - 1) ?? (allLines.length - 1)) + 1)
              .clamp(1, allLines.length)
        : allLines.length;
    final visibleLines = visibleLineCount == allLines.length
        ? allLines
        : allLines.sublist(0, visibleLineCount);
    final starts = <int>[sourceOffset];
    for (var line = 1; line < visibleLines.length; line++) {
      var low = starts.last - sourceOffset, high = textEnd;
      while (low < high) {
        final middle = (low + high) ~/ 2;
        final at = paragraph.getLineNumberAt(middle);
        if (at != null && at < line) {
          low = middle + 1;
        } else {
          high = middle;
        }
      }
      starts.add(sourceOffset + low);
    }
    starts.add(sourceOffset + textEnd);
    return _HorizontalMetrics(
      visibleLines,
      starts,
      continuation ? null : paragraph.height,
    );
  } finally {
    paragraph.dispose();
  }
}

class _VerticalMetrics {
  _VerticalMetrics(
    this.clusters,
    this.offsets,
    this.advances,
    this.rotations,
    this.annotations,
  );
  final List<String> clusters;
  final Uint32List offsets;
  // Repeated glyphs share their boxed advances/rotations from the metric map.
  // Tight reference lists are smaller than duplicating a double per position
  // on pointer-compressed Android runtimes, and retain the same exact values.
  final List<double> advances, rotations;
  final ReaderRichParagraphIndex? annotations;
}

class _VerticalColumn {
  const _VerticalColumn({
    required this.metrics,
    required this.paragraph,
    required this.first,
    required this.end,
    required this.pageStart,
    required this.left,
    required this.indent,
    required this.font,
    required this.extra,
    required this.format,
    this.headingFont,
    this.headingWeight,
    this.headingColor,
  });
  final _VerticalMetrics metrics;
  final int paragraph, first, end, pageStart;
  final double left, indent, font, extra;
  final ReaderRichParagraph format;
  final double? headingFont;
  final FontWeight? headingWeight;
  final int? headingColor;
}

/// Keep complete page boundaries for progress, seeking and bookmarks, but build
/// per-character drawing objects only when a leaf is used. Six leaves cover the
/// current and neighbouring two-page spreads; reading a long chapter does not
/// accumulate every visited page's glyph rectangles.
class _ReaderVerticalPageCache {
  final _pages = <ReaderLeaf, List<ReaderVerticalGlyph>>{};
  int pageBuilds = 0;

  List<ReaderVerticalGlyph> forPage(ReaderLeaf page) {
    final cached = _pages.remove(page);
    if (cached != null) {
      _pages[page] = cached;
      return cached;
    }
    final glyphs = <ReaderVerticalGlyph>[];
    for (final column in page._columns) {
      final metrics = column.metrics;
      final annotations = metrics.annotations;
      final sourceStart = metrics.offsets[column.first];
      var y = column.indent;
      for (var c = column.first; c < column.end; c++) {
        if (metrics.clusters[c] == '\n') continue;
        glyphs.add(
          ReaderVerticalGlyph(
            text: _verticalCluster(metrics.clusters[c]),
            start: column.pageStart + metrics.offsets[c] - sourceStart,
            end: column.pageStart + metrics.offsets[c + 1] - sourceStart,
            paragraph: column.paragraph,
            sourceStart: metrics.offsets[c],
            sourceEnd: metrics.offsets[c + 1],
            rect: Rect.fromLTWH(
              column.left,
              y,
              column.font,
              metrics.advances[c],
            ),
            rotation: metrics.rotations[c],
            emphasis: annotations?.emphasisAt(metrics.offsets[c]) ?? 0,
            opacity: column.format.opacity,
            fontSize: column.headingFont,
            fontWeight: column.headingWeight,
            color: column.headingColor,
            ruby:
                annotations?.rubyAt(
                  metrics.offsets[c],
                  metrics.offsets[c + 1],
                ) ??
                '',
            note: annotations?.noteAt(
              metrics.offsets[c],
              metrics.offsets[c + 1],
            ),
          ),
        );
        y += metrics.advances[c] + column.extra;
      }
    }
    final result = List<ReaderVerticalGlyph>.unmodifiable(glyphs);
    _pages[page] = result;
    if (_pages.length > 6) _pages.remove(_pages.keys.first);
    pageBuilds++;
    return result;
  }
}

class _ReaderMeasurements {
  final horizontal = <int, _HorizontalMetrics>{};
  final vertical = <int, _VerticalMetrics>{};
  final glyphs = <(String, int), ({double advance, double rotation})>{};
  final complexGraphemes = <String, String>{};
}

/// A height change re-packs measured lines/columns; it must not shape an entire
/// chapter again. Two typography/width configurations are retained per reader.
class ReaderTextLayoutCache {
  final _layouts = <Object, _ReaderMeasurements>{};
  int paragraphMeasurements = 0;
  _ReaderMeasurements _for(Object key) {
    final cached = _layouts.remove(key);
    if (cached != null) {
      _layouts[key] = cached;
      return cached;
    }
    if (_layouts.length == 2) _layouts.remove(_layouts.keys.first);
    return _layouts[key] = _ReaderMeasurements();
  }
}

/// Actual line/glyph boundaries, not viewport-sized scroll jumps. Only the
/// current chapter is measured, yielding between bounded chunks of work.
Future<ReaderPagination?> paginateReader({
  required ReaderContent content,
  required Size size,
  required TextStyle style,
  required ReaderPreferences preferences,
  required TextScaler scaler,
  required bool Function() current,
  ReaderTextAnchor? pageBreak,
  ReaderTextLayoutCache? cache,
  Map<String, Size> localImageSizes = const {},
  Future<Size?> Function(String)? measureImage,
  void Function(ReaderLeaf leaf)? onLeaf,
  String? headingTitle,
  Color? paperBackground,
  double? maxImageHeight,
  TextHeightBehavior? textHeightBehavior,
}) async {
  final pages = <ReaderLeaf>[];
  var fragments = <ReaderPageFragment>[];
  var columns = <_VerticalColumn>[];
  ReaderPageHeading? pageHeading;
  var pageText = StringBuffer();
  var previousParagraph = -1;
  var y = 0.0;
  var right = size.width;
  final clock = Stopwatch()..start();
  final painter = TextPainter(
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    textAlign: preferences.justify ? TextAlign.justify : TextAlign.start,
  );
  final baseVertical = preferences.mode == ReaderMode.vertical;
  final latinOrientation = baseVertical
      ? preferences.verticalLatinOrientation
      : ReaderVerticalLatinOrientation.rotated;
  var vertical = baseVertical;
  var forcePageBreak = false;
  ReaderRichParagraph? previousFormat;
  final glyphCache =
      baseVertical || content.formats.values.any((f) => f.writing == 'vertical')
      ? _ReaderVerticalPageCache()
      : null;
  final font = scaler.scale(style.fontSize ?? 19);
  final columnWidth = font * (style.height ?? 1.72);
  final verticalStyle = style.copyWith(
    fontSize: font,
    height: 1,
    letterSpacing: 0,
  );
  final measured =
      cache?._for((
        content,
        !baseVertical ||
                content.formats.values.any((f) => f.writing == 'horizontal')
            ? size.width
            : null,
        vertical ? verticalStyle : style,
        preferences.mode,
        baseVertical ? latinOrientation : null,
        vertical ? null : preferences.indent,
        vertical ? null : preferences.justify,
        vertical ? preferences.letterSpacing : null,
        preferences.epubHeadingStyles,
        textHeightBehavior,
        scaler,
        scaler.scale(style.fontSize ?? 19),
      )) ??
      _ReaderMeasurements();
  final glyphMetrics = measured.glyphs;
  void flush() {
    if (fragments.isEmpty && pageHeading == null) return;
    final text = pageText.toString();
    pages.add(
      columns.isEmpty
          ? ReaderLeaf(
              fragments,
              text: text,
              vertical: vertical,
              heading: pageHeading,
            )
          : ReaderLeaf._vertical(
              fragments,
              text,
              columns,
              glyphCache,
              heading: pageHeading,
            ),
    );
    onLeaf?.call(pages.last);
    fragments = [];
    columns = [];
    pageHeading = null;
    pageText = StringBuffer();
    previousParagraph = -1;
    y = 0;
    right = size.width;
  }

  try {
    if (preferences.epubHeadingStyles &&
        content.heading != null &&
        headingTitle != null &&
        headingTitle.trim().isNotEmpty &&
        !readerHasLeadingChapterTitle(content, headingTitle)) {
      final headingFormat = content.heading!;
      final headingStyle = headingFormat.heading;
      final leadGap = headingFormat.gapBefore(
        null,
        font: font,
        lineHeight: style.height ?? 1.72,
        width: vertical ? size.height : size.width,
        defaultGap: 0,
        overrideGap: preferences.paragraphGapOverride,
      );
      if (!vertical) {
        y += math.min(leadGap, size.height * 0.25);
        final boxInsets =
            headingStyle?.boxInsets(font, size.width) ?? EdgeInsets.zero;
        final headingTextStyle = headingStyle != null
            ? headingFormat.textStyle(
                style,
                epubHeadingStyles: true,
                paperBackground: paperBackground,
              )
            : headingFormat.textStyle(
                style.copyWith(fontSize: 23, fontWeight: FontWeight.w700),
              );
        final displayTitle =
            headingStyle?.transformText(headingTitle) ?? headingTitle;
        final titleBuilder = ui.ParagraphBuilder(
          headingTextStyle.getParagraphStyle(
            textDirection: TextDirection.ltr,
            textAlign: headingFormat.textAlign(TextAlign.start),
            textScaler: scaler,
            locale: headingTextStyle.locale,
            textHeightBehavior: textHeightBehavior,
          ),
        );
        readerParagraphSpan(
          children: headingFormat.spans(displayTitle),
          style: headingTextStyle,
          indent: false,
        ).build(titleBuilder, textScaler: scaler);
        final titleParagraph = titleBuilder.build();
        try {
          titleParagraph.layout(
            ui.ParagraphConstraints(
              width: math.max(1.0, size.width - boxInsets.horizontal),
            ),
          );
          final boxHeight = math.min(
            size.height * 0.65,
            titleParagraph.height + boxInsets.vertical,
          );
          pageHeading = ReaderPageHeading(
            title: headingTitle,
            format: headingFormat,
            rect: Rect.fromLTWH(0, y, size.width, boxHeight),
          );
          y += boxHeight;
        } finally {
          titleParagraph.dispose();
        }
      } else {
        right -= math.min(leadGap, size.width * 0.25);
        final headingFont = headingStyle != null
            ? headingStyle.resolveFontSize(font)
            : font * 1.25;
        final boxInsets =
            headingStyle?.boxInsets(font, size.height) ?? EdgeInsets.zero;
        final colExtent = math.min(
          size.width * 0.45,
          headingFont * (headingStyle?.lineHeight ?? 1.5) +
              boxInsets.horizontal +
              8,
        );
        right = math.max(0.0, right - colExtent);
        pageHeading = ReaderPageHeading(
          title: headingTitle,
          format: headingFormat,
          rect: Rect.fromLTWH(right, 0, colExtent, size.height),
        );
      }
      previousFormat = headingFormat;
    }
    for (final index in content.order) {
      if (!current()) return null;
      final text = content.paragraphs[index];
      final format = content.formats[index] ?? const ReaderRichParagraph();
      if (forcePageBreak || format.breakBefore) {
        flush();
        previousFormat = null;
      }
      forcePageBreak = format.breakAfter;
      final nextVertical = switch (format.writing) {
        'vertical' => true,
        'horizontal' => false,
        _ => baseVertical,
      };
      if (nextVertical != vertical) {
        flush();
        vertical = nextVertical;
        previousFormat = null;
      }
      final gap = format.gapBefore(
        previousFormat,
        font: font,
        lineHeight: style.height ?? 1.72,
        width: vertical ? size.height : size.width,
        defaultGap: preferences.paragraphGap,
        overrideGap: preferences.paragraphGapOverride,
      );
      previousFormat = format;
      if (vertical) {
        right -= math.min(gap, math.max(0.0, size.width - columnWidth));
      } else {
        y += math.min(
          gap,
          math.max(
            0.0,
            size.height - font * math.max(style.height ?? 1.72, 2.15),
          ),
        );
      }
      if (format.rule) {
        final extent = font * 1.25;
        if ((!vertical && y + extent > size.height ||
                vertical && right < extent) &&
            fragments.isNotEmpty) {
          flush();
        }
        fragments.add(
          ReaderPageFragment(
            paragraph: index,
            start: 0,
            end: text.length,
            text: text,
            rect: vertical
                ? Rect.fromLTWH(right - extent, 0, extent, size.height)
                : Rect.fromLTWH(0, y, size.width, extent),
            rule: true,
          ),
        );
        if (vertical) {
          right -= extent;
        } else {
          y += extent;
        }
        continue;
      }
      final imageUrl = readerIllustrationUrl(text);
      Size? natural;
      if (imageUrl != null && imageUrl.startsWith('wenku-local:')) {
        natural =
            localImageSizes[imageUrl] ?? await measureImage?.call(imageUrl);
        if (!current()) return null;
      }
      if (natural != null) {
        final imageAvailable = maxImageHeight == null
            ? size
            : Size(size.width, math.min(size.height, maxImageHeight));
        final imageSize = LocalImageLayout.fromParagraph(text).resolve(
          natural: natural,
          available: imageAvailable,
          fontSize: font,
          scale: preferences.epubImageScale.factor,
        );
        if (!vertical) {
          if (y + imageSize.height > size.height + .1 &&
              (fragments.isNotEmpty || pageHeading != null)) {
            flush();
          }
          fragments.add(
            ReaderPageFragment(
              paragraph: index,
              start: 0,
              end: text.length,
              text: text,
              rect: Rect.fromLTWH(
                switch (format.alignment) {
                  'left' || 'start' => 0,
                  'right' || 'end' => size.width - imageSize.width,
                  _ => (size.width - imageSize.width) / 2,
                },
                y,
                imageSize.width,
                imageSize.height,
              ),
              image: true,
            ),
          );
          y += imageSize.height;
        } else {
          final width = math.max(
            math.min(columnWidth, size.width),
            imageSize.width,
          );
          if (right < width - .1 &&
              (fragments.isNotEmpty || pageHeading != null)) {
            flush();
          }
          fragments.add(
            ReaderPageFragment(
              paragraph: index,
              start: 0,
              end: text.length,
              text: text,
              rect: Rect.fromLTWH(
                right - width + (width - imageSize.width) / 2,
                0,
                imageSize.width,
                imageSize.height,
              ),
              image: true,
            ),
          );
          right -= width;
        }
        continue;
      }
      if (imageUrl != null || text.trim() == '[插图]') {
        flush();
        final imageRect =
            maxImageHeight != null && size.height > maxImageHeight
            ? Rect.fromLTWH(
                0,
                (size.height - maxImageHeight) / 2,
                size.width,
                maxImageHeight,
              )
            : Offset.zero & size;
        fragments.add(
          ReaderPageFragment(
            paragraph: index,
            start: 0,
            end: text.length,
            text: text,
            rect: imageRect,
            image: true,
          ),
        );
        flush();
        continue;
      }
      if (text.isEmpty) continue;
      if (!vertical) {
        final activeHeading = preferences.epubHeadingStyles
            ? format.heading
            : null;
        final indent =
            preferences.indent &&
            format.allowsIndentFor(
              epubHeadingStyles: preferences.epubHeadingStyles,
            );
        final prefix = indent ? readerIndentPlaceholder : '';
        final displaySource = activeHeading?.transformText(text) ?? text;
        final display = '$prefix$displaySource';
        final boxInsets =
            activeHeading?.boxInsets(font, size.width) ?? EdgeInsets.zero;
        final contentWidth = math.max(1.0, size.width - boxInsets.horizontal);
        final paragraphStyle = format.textStyle(
          style,
          epubHeadingStyles: preferences.epubHeadingStyles,
          paperBackground: paperBackground,
        );
        final alignment = format.textAlign(
          preferences.justify ? TextAlign.justify : TextAlign.start,
        );
        final indentFontSize = scaler.scale(paragraphStyle.fontSize ?? 19);
        var metrics = measured.horizontal[index];
        if (metrics == null) {
          if (cache != null) cache.paragraphMeasurements++;
          final span = readerParagraphSpan(
            children: format.spans(displaySource),
            style: paragraphStyle,
            indent: indent,
          );
          final builder = ui.ParagraphBuilder(
            paragraphStyle.getParagraphStyle(
              textDirection: TextDirection.ltr,
              textAlign: alignment,
              textScaler: scaler,
              locale: paragraphStyle.locale,
              textHeightBehavior: textHeightBehavior,
            ),
          );
          span.build(
            builder,
            textScaler: scaler,
            dimensions: readerIndentDimensions(indent, indentFontSize),
          );
          final paragraph = builder.build();
          try {
            paragraph.layout(ui.ParagraphConstraints(width: contentWidth));
            final lines = paragraph.computeLineMetrics();
            final starts = <int>[0];
            // getLineBoundary copies the whole native line-metrics vector on
            // every query. Search the native logical line index instead: this
            // also handles bidi text and oversized graphemes without a visual
            // left-edge hit being mistaken for a source-text boundary.
            for (var line = 1; line < lines.length; line++) {
              var low = starts.last, high = display.length;
              while (low < high) {
                final middle = (low + high) ~/ 2;
                final at = paragraph.getLineNumberAt(middle);
                if (at != null && at < line) {
                  low = middle + 1;
                } else {
                  high = middle;
                }
              }
              starts.add(low);
              if (clock.elapsedMilliseconds >= 4) {
                await Future<void>.delayed(Duration.zero);
                if (!current()) return null;
                clock.reset();
              }
            }
            starts.add(display.length);
            metrics = measured.horizontal[index] = _HorizontalMetrics(
              lines,
              starts,
              paragraph.height,
            );
          } finally {
            paragraph.dispose();
          }
        }
        int resolveBreakLine(
          _HorizontalMetrics m,
          int mPrefix,
          bool hasLeadingIndentOnly,
        ) {
          if (pageBreak?.paragraph != index) return -1;
          final target = pageBreak!.offset + mPrefix;
          if (target < m.starts.first) return -1;
          var low = 0, high = m.heights.length;
          while (low < high) {
            final middle = (low + high) ~/ 2;
            if (m.starts[middle] <= target) {
              low = middle + 1;
            } else {
              high = middle;
            }
          }
          var resolved = (low - 1).clamp(0, m.heights.length - 1);
          if (hasLeadingIndentOnly && resolved == 1) resolved = 0;
          return resolved;
        }

        var paragraphIndent = indent;
        var activeMetrics = metrics;
        var activePrefix = prefix.length;
        var isParagraphHead = true;
        var heights = activeMetrics.heights, starts = activeMetrics.starts;
        var leadingIndentOnlyLine =
            activePrefix > 0 &&
            heights.length > 1 &&
            starts[1] <= activePrefix;
        if (leadingIndentOnlyLine &&
            boxInsets.top +
                    heights[0] +
                    heights[1] +
                    (heights.length == 2 ? boxInsets.bottom : 0.0) >
                size.height + .1) {
          // Even an empty page cannot fit an indent-only line 0 plus the first
          // line of body text; drop indentation for this paragraph only so the
          // first visible line is never clipped on ultra-short viewports.
          paragraphIndent = false;
          activeMetrics = _measureHorizontalBlock(
            source: displaySource,
            sourceOffset: 0,
            format: format,
            paragraphStyle: paragraphStyle,
            indent: false,
            indentFontSize: indentFontSize,
            textAlign: alignment,
            contentWidth: contentWidth,
            scaler: scaler,
            textHeightBehavior: textHeightBehavior,
            continuation: false,
          );
          activePrefix = 0;
          heights = activeMetrics.heights;
          starts = activeMetrics.starts;
          leadingIndentOnlyLine = false;
        }
        // A typography change can move the source anchor into the middle of
        // a newly shaped line. Keep that line at top, rather than silently
        // ignoring the break and jumping back an entire page.
        var breakLine = resolveBreakLine(
          activeMetrics,
          activePrefix,
          leadingIndentOnlyLine,
        );
        var line = 0;
        while (line < heights.length) {
          if (line == breakLine) flush();
          final topInset = isParagraphHead && line == 0 ? boxInsets.top : 0.0;
          final minEnd = line == 0 && leadingIndentOnlyLine ? 2 : line + 1;
          var minHeight = 0.0;
          for (var i = line; i < minEnd; i++) {
            minHeight += heights[i];
          }
          final singleLineBottom =
              minEnd == heights.length ? boxInsets.bottom : 0.0;
          if (y + topInset + minHeight + singleLineBottom > size.height + .1 &&
              (fragments.isNotEmpty || pageHeading != null)) {
            flush();
          }
          final first = line;
          var height = 0.0;
          while (line < heights.length &&
              (line == first || line != breakLine)) {
            final extraBottom =
                line + 1 == heights.length ? boxInsets.bottom : 0.0;
            final hasVisibleLine = first > 0 || starts[line] > activePrefix;
            if (height > 0 &&
                hasVisibleLine &&
                y + topInset + height + heights[line] + extraBottom >
                    size.height + .1) {
              break;
            }
            height += heights[line++];
          }
          final bottomInset = line == heights.length ? boxInsets.bottom : 0.0;
          final start = (starts[first] - activePrefix).clamp(0, text.length);
          var end = (starts[line] - activePrefix).clamp(start, text.length);
          if (end > start) {
            final fragIndent = start == 0 && paragraphIndent;
            var fragHeight = topInset + height + bottomInset;
            var fragMetrics = activeMetrics;
            var fragFirst = first;
            var fragEndLine = line;
            var fragPrefix = activePrefix;
            var remeasureTailFrom = -1;

            // Only split fragments can diverge from full-paragraph shaping due
            // to lost cross-page ICU break context or justified continuation.
            if (start > 0 || end < text.length) {
              final rawSlice = text.substring(start, end);
              final sliceDisplay =
                  activeHeading?.transformText(rawSlice) ?? rawSlice;
              final slicePrefix = fragIndent ? readerIndentLength : 0;
              final sliceMetrics = _measureHorizontalBlock(
                source: sliceDisplay,
                sourceOffset: start,
                format: format.slice(start, end),
                paragraphStyle: paragraphStyle,
                indent: fragIndent,
                indentFontSize: indentFontSize,
                textAlign: alignment,
                contentWidth: contentWidth,
                scaler: scaler,
                textHeightBehavior: textHeightBehavior,
                continuation:
                    end < text.length && alignment == TextAlign.justify,
              );
              var sliceHeight = 0.0;
              for (var i = 0; i < sliceMetrics.heights.length; i++) {
                sliceHeight += sliceMetrics.heights[i];
              }
              final allowed = size.height - y - topInset - bottomInset;
              if (sliceHeight <= allowed + .1) {
                if (sliceHeight > height + .01) {
                  fragHeight = topInset + sliceHeight + bottomInset;
                  fragMetrics = sliceMetrics;
                  fragFirst = 0;
                  fragEndLine = sliceMetrics.heights.length;
                  fragPrefix = slicePrefix;
                }
              } else {
                // Standalone slice wrapped taller than the remaining space:
                // trim back to the exact lines that actually fit on this page.
                final sliceLeadingIndentOnly =
                    slicePrefix > 0 &&
                    sliceMetrics.heights.length > 1 &&
                    sliceMetrics.starts[1] <= start + slicePrefix;
                var fitLines = 0;
                var fitHeight = 0.0;
                for (var i = 0; i < sliceMetrics.heights.length; i++) {
                  final nextHeight = fitHeight + sliceMetrics.heights[i];
                  final hasVisible =
                      fitLines > 0 &&
                      (!sliceLeadingIndentOnly || fitLines >= 2);
                  if (hasVisible && nextHeight > allowed + .1) break;
                  fitHeight = nextHeight;
                  fitLines = i + 1;
                  if (sliceLeadingIndentOnly && fitLines == 1) continue;
                  if (fitHeight > allowed + .1 &&
                      (fragments.isNotEmpty || pageHeading != null)) {
                    fitLines = 0;
                    break;
                  }
                }
                if (fitLines == 0 &&
                    (fragments.isNotEmpty || pageHeading != null)) {
                  flush();
                  line = first;
                  continue;
                }
                if (fitLines == 0) {
                  fitLines = sliceLeadingIndentOnly ? 2 : 1;
                }
                final trimmedEnd =
                    (sliceMetrics.starts[fitLines] - slicePrefix).clamp(
                      start + 1,
                      end,
                    );
                final trimmedRaw = text.substring(start, trimmedEnd);
                final trimmedDisplay =
                    activeHeading?.transformText(trimmedRaw) ?? trimmedRaw;
                final finalMetrics = _measureHorizontalBlock(
                  source: trimmedDisplay,
                  sourceOffset: start,
                  format: format.slice(start, trimmedEnd),
                  paragraphStyle: paragraphStyle,
                  indent: fragIndent,
                  indentFontSize: indentFontSize,
                  textAlign: alignment,
                  contentWidth: contentWidth,
                  scaler: scaler,
                  textHeightBehavior: textHeightBehavior,
                  continuation:
                      trimmedEnd < text.length &&
                      alignment == TextAlign.justify,
                );
                var finalHeight = 0.0;
                for (var i = 0; i < finalMetrics.heights.length; i++) {
                  finalHeight += finalMetrics.heights[i];
                }
                end = trimmedEnd;
                fragHeight =
                    topInset +
                    finalHeight +
                    (end == text.length ? boxInsets.bottom : 0.0);
                fragMetrics = finalMetrics;
                fragFirst = 0;
                fragEndLine = finalMetrics.heights.length;
                fragPrefix = slicePrefix;
                remeasureTailFrom = end < text.length ? end : -1;
              }
            }

            fragments.add(
              ReaderPageFragment(
                paragraph: index,
                start: start,
                end: end,
                text: text.substring(start, end),
                rect: Rect.fromLTWH(0, y, size.width, fragHeight),
                indent: fragIndent,
                lineMetrics: ReaderFragmentLines._(
                  fragMetrics,
                  fragFirst,
                  fragEndLine,
                  fragPrefix,
                  text.length,
                ),
              ),
            );
            y += fragHeight;
            if (remeasureTailFrom >= 0) {
              flush();
              final tailRaw = text.substring(remeasureTailFrom);
              final tailDisplay =
                  activeHeading?.transformText(tailRaw) ?? tailRaw;
              activeMetrics = _measureHorizontalBlock(
                source: tailDisplay,
                sourceOffset: remeasureTailFrom,
                format: format.slice(remeasureTailFrom, text.length),
                paragraphStyle: paragraphStyle,
                indent: false,
                indentFontSize: indentFontSize,
                textAlign: alignment,
                contentWidth: contentWidth,
                scaler: scaler,
                textHeightBehavior: textHeightBehavior,
                continuation: false,
              );
              activePrefix = 0;
              isParagraphHead = false;
              heights = activeMetrics.heights;
              starts = activeMetrics.starts;
              leadingIndentOnlyLine = false;
              breakLine = resolveBreakLine(activeMetrics, 0, false);
              line = 0;
              continue;
            }
          }
          if (line < heights.length) flush();
        }
      } else {
        final activeHeading = preferences.epubHeadingStyles
            ? format.heading
            : null;
        final colFont = activeHeading != null
            ? activeHeading.resolveFontSize(font)
            : font;
        final colWeight = activeHeading?.resolveFontWeight(style.fontWeight);
        final colColor = activeHeading?.color != null
            ? activeHeading!
                .resolveTextColor(
                  style.color ?? const Color(0xFF30352F),
                  paperBackground,
                )
                .toARGB32()
            : null;
        final colSpacing = activeHeading != null
            ? (activeHeading.resolveLetterSpacing(
                    colFont,
                    preferences.letterSpacing,
                  ) ??
                  preferences.letterSpacing)
            : preferences.letterSpacing;
        final baseColWidth = activeHeading != null
            ? colFont *
                  (activeHeading.lineHeight ??
                      math.min(style.height ?? 1.72, 1.55))
            : columnWidth;
        var metrics = measured.vertical[index];
        final paragraphColumnWidth = format.ruby.isEmpty
            ? baseColWidth
            : math.max(baseColWidth, colFont * 1.6);
        if (metrics == null) {
          if (cache != null) cache.paragraphMeasurements++;
          // Simple characters already use the runtime's single-character
          // strings. Share only complex graphemes, within this layout cache.
          final verticalText = activeHeading?.transformText(text) ?? text;
          final clusters = verticalText.characters
              .map(
                (cluster) => cluster.length == 1
                    ? cluster
                    : measured.complexGraphemes.putIfAbsent(
                        cluster,
                        () => cluster,
                      ),
              )
              .toList(growable: false);
          final offsets = Uint32List(clusters.length + 1);
          final advances = List<double>.filled(clusters.length, 0);
          final rotations = List<double>.filled(clusters.length, 0);
          final annotations =
              format.emphasis.isEmpty &&
                  format.ruby.isEmpty &&
                  format.references.isEmpty
              ? null
              : ReaderRichParagraphIndex(format);
          final headingVerticalStyle = activeHeading == null
              ? verticalStyle
              : verticalStyle.copyWith(
                  fontSize: colFont,
                  fontWeight: colWeight,
                );
          painter.textScaler = TextScaler.noScaling;
          var c = 0;
          for (final cluster in clusters) {
            offsets[c + 1] = offsets[c] + cluster.length;
            final emphasis = annotations?.emphasisAt(offsets[c]) ?? 0;
            final metric = activeHeading == null
                ? glyphMetrics.putIfAbsent((cluster, emphasis), () {
                    final display = _verticalCluster(cluster);
                    final rotation = RotationRules.getRotationAngle(
                      display,
                      CharacterClassifier.classify(display),
                      latinOrientation ==
                          ReaderVerticalLatinOrientation.rotated,
                    );
                    if (rotation == 0) {
                      return (
                        advance:
                            font +
                            1 +
                            scaler.scale(preferences.letterSpacing - .1),
                        rotation: rotation,
                      );
                    }
                    painter.text = TextSpan(
                      text: display,
                      style: ReaderRichParagraph.emphasized(
                        verticalStyle,
                        emphasis,
                      ),
                    );
                    painter.layout();
                    return (
                      advance:
                          painter.width +
                          1 +
                          scaler.scale(preferences.letterSpacing - .1),
                      rotation: rotation,
                    );
                  })
                : () {
                    final display = _verticalCluster(cluster);
                    final rotation = RotationRules.getRotationAngle(
                      display,
                      CharacterClassifier.classify(display),
                      latinOrientation ==
                          ReaderVerticalLatinOrientation.rotated,
                    );
                    if (rotation == 0) {
                      return (
                        advance: colFont + 1 + scaler.scale(colSpacing - .1),
                        rotation: rotation,
                      );
                    }
                    painter.text = TextSpan(
                      text: display,
                      style: ReaderRichParagraph.emphasized(
                        headingVerticalStyle,
                        emphasis,
                      ),
                    );
                    painter.layout();
                    return (
                      advance:
                          painter.width + 1 + scaler.scale(colSpacing - .1),
                      rotation: rotation,
                    );
                  }();
            rotations[c] = metric.rotation;
            advances[c] = metric.advance;
            c++;
            if (c % 128 == 0 && clock.elapsedMilliseconds >= 4) {
              await Future<void>.delayed(Duration.zero);
              if (!current()) return null;
              clock.reset();
            }
          }
          metrics = measured.vertical[index] = _VerticalMetrics(
            clusters,
            offsets,
            advances,
            rotations,
            annotations,
          );
        }
        final clusters = metrics.clusters, offsets = metrics.offsets;
        final advances = metrics.advances;
        var first = 0;
        final breakCluster = pageBreak?.paragraph == index
            ? offsets.indexOf(pageBreak!.offset)
            : -1;
        while (first < clusters.length) {
          if (first == breakCluster) flush();
          if (right < paragraphColumnWidth - .1 &&
              (fragments.isNotEmpty || pageHeading != null)) {
            flush();
          }
          final indent =
              first == 0 &&
                  preferences.indent &&
                  format.allowsIndentFor(
                    epubHeadingStyles: preferences.epubHeadingStyles,
                  )
              ? colFont * 2
              : 0.0;
          var height = indent;
          var end = first;
          while (end < clusters.length &&
              (end == first || end != breakCluster) &&
              (end == first || height + advances[end] <= size.height)) {
            if (clusters[end] == '\n') {
              end++;
              break;
            }
            height += advances[end++];
          }
          // Backtrack on grapheme boundaries. Never split emoji/combining text.
          if (end < clusters.length &&
              end != breakCluster &&
              clusters[end - 1] != '\n') {
            var adjusted = end;
            while (adjusted > first + 1 &&
                !_canBreakVertical(
                  clusters[adjusted - 1],
                  clusters[adjusted],
                )) {
              adjusted--;
            }
            end = adjusted;
          }
          final sourceStart = offsets[first].clamp(0, text.length),
              sourceEnd = offsets[end].clamp(sourceStart, text.length);
          if (previousParagraph != -1 && previousParagraph != index) {
            pageText.write('\n\n');
          }
          final pageStart = pageText.length;
          pageText.write(text.substring(sourceStart, sourceEnd));
          previousParagraph = index;
          final width = math.min(paragraphColumnWidth, size.width);
          final left = right - width;
          final used = advances
              .getRange(first, end)
              .fold(0.0, (sum, value) => sum + value);
          final extra =
              format.textAlign(
                        preferences.justify
                            ? TextAlign.justify
                            : TextAlign.start,
                      ) ==
                      TextAlign.justify &&
                  end < clusters.length &&
                  end - first > 1 &&
                  clusters[end - 1] != '\n'
              ? math.max(0.0, (size.height - indent - used) / (end - first - 1))
              : 0.0;
          final alignmentOffset = switch (format.alignment) {
            'right' || 'end' => math.max(0.0, size.height - indent - used),
            'center' => math.max(0.0, size.height - indent - used) / 2,
            _ => 0.0,
          };
          var glyphY = indent + alignmentOffset;
          for (var c = first; c < end; c++) {
            if (clusters[c] == '\n') continue;
            glyphY += advances[c] + extra;
          }
          columns.add(
            _VerticalColumn(
              metrics: metrics,
              paragraph: index,
              first: first,
              end: end,
              pageStart: pageStart,
              left:
                  left +
                  (width - colFont - (format.ruby.isEmpty ? 0 : colFont * .52)) /
                      2,
              indent: indent + alignmentOffset,
              font: colFont,
              extra: extra,
              format: format,
              headingFont: activeHeading != null ? colFont : null,
              headingWeight: colWeight,
              headingColor: colColor,
            ),
          );
          fragments.add(
            ReaderPageFragment(
              paragraph: index,
              start: sourceStart,
              end: sourceEnd,
              text: text.substring(sourceStart, sourceEnd),
              rect: Rect.fromLTWH(left, 0, width, glyphY - extra),
            ),
          );
          right -= width;
          first = end;
          if (clock.elapsedMilliseconds >= 4) {
            await Future<void>.delayed(Duration.zero);
            if (!current()) return null;
            clock.reset();
          }
        }
        painter.textScaler = scaler;
      }
      if (clock.elapsedMilliseconds >= 4) {
        await Future<void>.delayed(Duration.zero);
        clock.reset();
      }
    }
    flush();
    if (pages.isEmpty) pages.add(ReaderLeaf(const []));
    return current()
        ? ReaderPagination._measured(List.unmodifiable(pages), size, glyphCache)
        : null;
  } finally {
    painter.dispose();
  }
}

bool _canBreakVertical(String before, String after) {
  const closing = '，。！？、；：）》」』】〕］｝’”';
  const opening = '（《「『【〔［｛‘“';
  return !closing.contains(after) &&
      !opening.contains(before) &&
      KinsokuProcessor.canBreakAt('$before$after', before.length);
}
