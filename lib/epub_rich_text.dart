import 'package:html/dom.dart';
import 'reader_heading_style.dart';
import 'reader_rich_content.dart';
import 'reader_languages.dart';

const epubPublisherLanguageVersion = 5;

String epubSemantic(Element node) =>
    '${node.attributes['epub:type'] ?? ''} ${node.attributes['role'] ?? ''}';
bool epubNoteElement(Element node) => epubSemantic(node)
    .split(RegExp(r'\s+'))
    .any(
      {
        'footnote',
        'endnote',
        'rearnote',
        'doc-footnote',
        'doc-endnote',
      }.contains,
    );

class EpubRichText {
  EpubRichText(
    this.styles,
    this.baseWriting, {
    this.baseLanguage = '',
    this.languageRoot,
  });
  final Map<Element, Map<String, String>> styles;
  final String baseWriting;
  final String baseLanguage;
  final Element? languageRoot;
  late final _documentLanguage = _defaultLanguage();
  final _text = StringBuffer();
  final _ruby = <ReaderRuby>[];
  final _refs = <ReaderNoteReference>[];
  final _emphasis = <ReaderEmphasis>[];
  bool _space = false;
  String _align = '', _writing = '';
  String _language = '';
  double _opacity = 1;
  ReaderHeadingStyle? _heading;
  Element? _headingNode;
  bool get isNotEmpty => _text.isNotEmpty;
  int get length => _text.length;
  String inherited(Element? node, String name) {
    for (var at = node; at != null; at = at.parent) {
      final value =
          styles[at]?[name] ??
          (name == 'text-align' ? at.attributes['align'] : null);
      if (value != null && value.isNotEmpty && value != 'inherit') return value;
    }
    return '';
  }

  String _defaultLanguage() {
    var language = readerLanguageCode(baseLanguage);
    final root = languageRoot;
    if (root == null) return language;
    for (Element? at = root; at != null; at = at.parent) {
      final declared = at.attributes['lang'] ?? at.attributes['xml:lang'];
      if (declared != null) {
        language = readerLanguageCode(declared);
        break;
      }
    }
    final chineseTranslation =
        language == 'ja' && readerLanguageCode(baseLanguage) == 'zh';
    if (language != 'en' && !chineseTranslation) return language;

    // Some EPUB generators stamp English on every XHTML document regardless
    // of its prose. Only reject that document-level default for substantial,
    // overwhelmingly CJK text. A local lang declaration remains authoritative.
    final text = StringBuffer();
    void collect(Node node) {
      if (node is Text) {
        text.write(node.text);
      } else if (node is Element) {
        if (!identical(node, root) &&
            (node.attributes.containsKey('lang') ||
                node.attributes.containsKey('xml:lang'))) {
          return;
        }
        if (const {
          'script',
          'style',
          'rt',
          'rp',
          'rtc',
        }.contains(node.localName)) {
          return;
        }
        for (final child in node.nodes) {
          collect(child);
        }
      }
    }

    collect(root);
    var letters = 0, cjk = 0, han = 0, kana = 0, hangul = 0;
    for (final match in RegExp(
      r'\p{L}',
      unicode: true,
    ).allMatches(text.toString())) {
      letters++;
      final rune = match.group(0)!.runes.single;
      final isHan =
          rune >= 0x3400 && rune <= 0x4dbf ||
          rune >= 0x4e00 && rune <= 0x9fff ||
          rune >= 0xf900 && rune <= 0xfaff ||
          rune >= 0x20000 && rune <= 0x323af;
      final isKana =
          rune >= 0x3040 && rune <= 0x30ff ||
          rune >= 0x31f0 && rune <= 0x31ff ||
          rune >= 0xff66 && rune <= 0xff9f;
      final isHangul =
          rune >= 0xac00 && rune <= 0xd7af || rune >= 0x1100 && rune <= 0x11ff;
      if (isHan) han++;
      if (isKana) kana++;
      if (isHangul) hangul++;
      if (isHan || isKana || isHangul) cjk++;
    }
    // Translated EPUBs may retain a Japanese XHTML template while declaring
    // Chinese in the package. Resolve only that contradiction, using the prose
    // rather than the book's title; locally tagged bilingual text is excluded
    // above. Short Han-only title/contents pages follow the Chinese package too.
    if (chineseTranslation &&
        han > 0 &&
        han * 2 >= letters &&
        kana * 100 <= han &&
        hangul == 0) {
      return 'zh';
    }
    if (chineseTranslation) return language;
    return cjk >= 32 && cjk * 10 >= letters * 9 ? '' : language;
  }

  void begin(Element node, {bool isLeadingTitle = false}) {
    _language = _documentLanguage;
    _opacity = 1;
    _heading = null;
    _headingNode = null;
    var languageFound = false;
    var documentDefault = false;
    for (Element? at = node; at != null; at = at.parent) {
      documentDefault |= identical(at, languageRoot);
      final language = at.attributes['lang'] ?? at.attributes['xml:lang'];
      if (!languageFound && !documentDefault && language != null) {
        _language = readerLanguageCode(language);
        languageFound = true;
      }
      final raw = styles[at]?['opacity'] ?? '';
      final amount = raw.endsWith('%')
          ? (double.tryParse(raw.substring(0, raw.length - 1)) ?? 100) / 100
          : double.tryParse(raw);
      if (amount != null && amount.isFinite) _opacity *= amount.clamp(0.0, 1.0);
    }
    _align = inherited(node, 'text-align');
    final writing = inherited(node, 'writing-mode').isNotEmpty
        ? inherited(node, 'writing-mode')
        : inherited(node, '-epub-writing-mode');
    _writing = writing.isEmpty || writing == baseWriting
        ? ''
        : writing.startsWith('vertical')
        ? 'vertical'
        : 'horizontal';
    final resolvedHeading = resolveHeadingStyle(
      node,
      isLeadingTitle: isLeadingTitle,
    );
    if (resolvedHeading != null) {
      _heading = resolvedHeading;
      _headingNode = node;
    }
  }

  static Element? _soleElementChild(Element node) {
    Element? found;
    for (final child in node.nodes) {
      if (child is Element) {
        if (found != null) return null;
        found = child;
      }
    }
    return found;
  }

  static bool _hasNonWhitespaceText(Node node) {
    if (node is Text) return node.text.trim().isNotEmpty;
    for (final child in node.nodes) {
      if (_hasNonWhitespaceText(child)) return true;
    }
    return false;
  }

  /// Exact match for `node.text.trim().length`, capped at [limit] so large
  /// container nodes (`<body>`, chapter `<div>`) never materialize a multi-MB string.
  static int _boundedTrimmedTextLength(Node node, int limit) {
    var started = false;
    var length = 0;
    var pendingSpace = 0;
    bool walk(Node current) {
      if (current is Text) {
        final raw = current.text;
        if (raw.isEmpty) return false;
        if (!started) {
          final trimmed = raw.trimLeft();
          if (trimmed.isEmpty) return false;
          started = true;
          final trimmedBoth = trimmed.trimRight();
          length += trimmedBoth.length;
          pendingSpace = trimmed.length - trimmedBoth.length;
          return length >= limit;
        }
        final trimmedRight = raw.trimRight();
        if (trimmedRight.isEmpty) {
          pendingSpace += raw.length;
          return false;
        }
        length += pendingSpace + trimmedRight.length;
        pendingSpace = raw.length - trimmedRight.length;
        return length >= limit;
      }
      for (final child in current.nodes) {
        if (walk(child)) return true;
      }
      return false;
    }

    walk(node);
    return length >= limit ? limit : length;
  }

  /// Resolves a [ReaderHeadingStyle] if [node] is a semantic heading (`h1`–`h6`)
  /// or a styled chapter-title block, including common single-child wrapper
  /// patterns such as `<div class="chapter-head"><h1>...</h1></div>` and
  /// `<h1><span class="accent">...</span></h1>`.
  ReaderHeadingStyle? resolveHeadingStyle(
    Element node, {
    bool isLeadingTitle = false,
  }) {
    final tag = node.localName ?? '';
    if (tag == 'body' || tag == 'html' || tag == 'br') return null;
    final level = ReaderHeadingStyle.headingLevelForTag(tag);
    final own = <String, String>{...?styles[node]};
    final parent = node.parent;
    final parentTag = parent?.localName ?? '';
    // Carry wrapper box styling (border/background/padding) when a heading is
    // the sole block child of a dedicated heading wrapper (`header`/`div`/`section`).
    if (parent != null &&
        styles[parent] != null &&
        const {'div', 'header', 'section'}.contains(parentTag) &&
        identical(_soleElementChild(parent), node)) {
      final parentStyles = styles[parent]!;
      final parentIsHeader =
          parentTag == 'header' ||
          ReaderHeadingStyle.isHeadingCandidate(
            tag: parentTag,
            className: parent.className,
            id: parent.id,
            semantic: epubSemantic(parent),
            ownStyles: parentStyles,
            isLeadingTitle: isLeadingTitle,
          );
      if (level > 0 || parentIsHeader) {
        for (final entry in parentStyles.entries) {
          own.putIfAbsent(entry.key, () => entry.value);
        }
      }
    }
    // Carry inline single-span typography when the entire heading text is
    // wrapped in a styled span (`<h1><span class="ch">...</span></h1>`).
    final soleChild = _soleElementChild(node);
    if (soleChild != null &&
        soleChild.localName == 'span' &&
        styles[soleChild] != null) {
      var hasSiblingText = false;
      for (final child in node.nodes) {
        if (identical(child, soleChild)) continue;
        if (_hasNonWhitespaceText(child)) {
          hasSiblingText = true;
          break;
        }
      }
      if (!hasSiblingText && _hasNonWhitespaceText(soleChild)) {
        final spanStyles = styles[soleChild]!;
        for (final entry in spanStyles.entries) {
          own[entry.key] = entry.value;
        }
      }
    }
    final textLength = _boundedTrimmedTextLength(node, 161);
    final candidate = ReaderHeadingStyle.isHeadingCandidate(
      tag: tag,
      className: node.className,
      id: node.id,
      semantic: epubSemantic(node),
      ownStyles: own,
      isLeadingTitle: isLeadingTitle && textLength > 0 && textLength <= 120,
    );
    if (!candidate) return null;
    // Avoid misclassifying long body prose inside a `<div class="chapter">`
    // wrapper when `node` itself is a generic `<p>` without heading class/id.
    if (level == 0 &&
        textLength > 160 &&
        !ReaderHeadingStyle.isHeadingCandidate(
          tag: tag,
          className: node.className,
          id: node.id,
          semantic: epubSemantic(node),
          ownStyles: const {},
          isLeadingTitle: false,
        )) {
      return null;
    }
    const inheritedKeys = [
      'font-size',
      'font-weight',
      'font-style',
      'line-height',
      'letter-spacing',
      'text-decoration',
      'text-transform',
      'text-indent',
      'color',
    ];
    final inheritedProps = <String, String>{};
    for (final key in inheritedKeys) {
      final value = inherited(node, key);
      if (value.isNotEmpty) inheritedProps[key] = value;
    }
    return ReaderHeadingStyle.fromProperties(
      own,
      inherited: inheritedProps,
      level: level,
    );
  }

  int _mask(Element? node) {
    var mask = 0;
    if (_heading == null) {
      final weight = inherited(node, 'font-weight');
      if (weight == 'bold' ||
          weight == 'bolder' ||
          (int.tryParse(weight) ?? 0) >= 600) {
        mask |= 1;
      }
      if (inherited(node, 'font-style').contains('italic') ||
          inherited(node, 'font-style') == 'oblique') {
        mask |= 2;
      }
      if (inherited(node, 'text-decoration').contains('underline')) mask |= 4;
    }
    for (var at = node; at != null; at = at.parent) {
      if (_heading != null && identical(at, _headingNode)) break;
      if (_heading != null) {
        final weight = styles[at]?['font-weight'] ?? '';
        if (weight == 'bold' ||
            weight == 'bolder' ||
            (int.tryParse(weight) ?? 0) >= 600) {
          mask |= 1;
        }
        final fontStyle = styles[at]?['font-style'] ?? '';
        if (fontStyle.contains('italic') || fontStyle == 'oblique') mask |= 2;
        if ((styles[at]?['text-decoration'] ?? '').contains('underline')) {
          mask |= 4;
        }
      }
      if ({'b', 'strong'}.contains(at.localName)) mask |= 1;
      if ({'i', 'em'}.contains(at.localName)) mask |= 2;
      if (at.localName == 'u') mask |= 4;
    }
    return mask;
  }

  void _mark(int start, int end, int mask) {
    if (end <= start || mask == 0) return;
    if (_emphasis.isNotEmpty &&
        _emphasis.last.end == start &&
        _emphasis.last.mask == mask) {
      final old = _emphasis.removeLast();
      _emphasis.add(ReaderEmphasis(old.start, end, mask));
    } else {
      _emphasis.add(ReaderEmphasis(start, end, mask));
    }
  }

  void appendStyled(String value, Element? node) {
    final range = append(value);
    _mark(range.start, range.end, _mask(node));
  }

  ({int start, int end}) append(String value) {
    var start = -1;
    for (final token in RegExp(r'\s+|\S+').allMatches(value)) {
      final text = token.group(0)!;
      if (text.trim().isEmpty) {
        _space = _text.isNotEmpty;
        continue;
      }
      if (_space && _text.isNotEmpty) _text.write(' ');
      _space = false;
      if (start < 0) start = _text.length;
      _text.write(text);
    }
    return (start: start < 0 ? _text.length : start, end: _text.length);
  }

  void ruby(Element node) {
    final start = _text.length;
    String baseText(Element element) {
      final copy = element.clone(true);
      for (final child in copy.querySelectorAll('rt, rp, rtc')) {
        child.remove();
      }
      return copy.text;
    }

    void annotate(({int start, int end}) range, String reading) {
      if (range.end > range.start && reading.trim().isNotEmpty) {
        _ruby.add(ReaderRuby(range.start, range.end, reading.trim()));
      }
    }

    final bases = node.children.where((e) => e.localName == 'rb').toList();
    final readings = node.children.where((e) => e.localName == 'rt').toList();
    if (bases.length > 1 && bases.length == readings.length) {
      // Grouped rb/rt preserves unequal readings such as 御/お + 主人/しゅじん.
      var index = 0;
      for (final child in node.nodes) {
        if (child is Element && child.localName == 'rb') {
          annotate(append(baseText(child)), readings[index++].text);
        } else if (child is Text) {
          append(child.text);
        }
      }
    } else if (readings.isNotEmpty) {
      ({int start, int end})? base;
      for (final child in node.nodes) {
        if (child is Element && child.localName == 'rt') {
          if (base != null) annotate(base, child.text);
          base = null;
        } else if (child is Text ||
            child is Element && !{'rp', 'rtc'}.contains(child.localName)) {
          final range = append(
            child is Text ? child.text : baseText(child as Element),
          );
          if (range.end > range.start) {
            base = (start: base?.start ?? range.start, end: range.end);
          }
        }
      }
    } else {
      // Use the first annotation layer; phonetics never enter copied/spoken prose.
      final layer = node.querySelector('rtc');
      annotate(append(baseText(node)), layer?.text ?? '');
    }
    _mark(start, _text.length, _mask(node));
  }

  void reference(Element node, String id) {
    final text = node.text.trim();
    final range = append(text.isEmpty ? '〔注〕' : text);
    _mark(range.start, range.end, _mask(node));
    if (range.end > range.start) {
      _refs.add(ReaderNoteReference(range.start, range.end, id));
    }
  }

  void markReference(int start, String id) {
    if (_text.length > start) {
      _refs.add(ReaderNoteReference(start, _text.length, id));
    }
  }

  ({String text, ReaderRichParagraph format})? take() {
    if (_text.isEmpty) return null;
    final result = (
      text: _text.toString(),
      format: ReaderRichParagraph(
        alignment: _align,
        writing: _writing,
        language: _language,
        opacity: _opacity,
        heading: _heading,
        ruby: List.unmodifiable(_ruby),
        references: List.unmodifiable(_refs),
        emphasis: List.unmodifiable(_emphasis),
      ),
    );
    _text.clear();
    _ruby.clear();
    _refs.clear();
    _emphasis.clear();
    _space = false;
    return result;
  }
}
