import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'app_ui.dart';

final _asciiSpineRun = RegExp(r'^[\x20-\x7e]+$');

const _verticalOpeningBrackets = <String>{
  '︵',
  '︻',
  '︽',
  '︿',
  '﹁',
  '﹃',
  '︹',
  '︷',
};

String _verticalSpineGlyph(String glyph) => switch (glyph) {
  '（' || '(' => '︵',
  '）' || ')' => '︶',
  '【' || '[' || '［' => '︻',
  '】' || ']' || '］' => '︼',
  '《' => '︽',
  '》' => '︾',
  '〈' => '︿',
  '〉' => '﹀',
  '「' => '﹁',
  '」' => '﹂',
  '『' => '﹃',
  '』' => '﹄',
  '〔' => '︹',
  '〕' => '︺',
  '｛' || '{' => '︷',
  '｝' || '}' => '︸',
  '—' || '－' || '–' => '︱',
  _ => glyph,
};

/// Keep Latin words together instead of printing one letter on each line, and
/// map brackets/dashes to standard Unicode vertical presentation forms.
List<String> archiveSpineRuns(String title) {
  final runs = <String>[];
  var latin = '';
  void flush() {
    if (latin.trim().isNotEmpty) runs.add(latin.trim());
    latin = '';
  }

  for (final glyph in title.characters) {
    final mapped = _verticalSpineGlyph(glyph);
    if (mapped != glyph) {
      flush();
      runs.add(mapped);
    } else if (_asciiSpineRun.hasMatch(glyph)) {
      latin += glyph;
    } else {
      flush();
      runs.add(glyph);
    }
  }
  flush();
  return runs;
}

class ArchiveSpineTitle extends StatelessWidget {
  const ArchiveSpineTitle(
    this.title, {
    super.key,
    this.fontSize = 9.0,
    this.maxUnits = 12,
  });
  final String title;
  final double fontSize;
  final int maxUnits;

  static double _runUnits(String run, bool isAscii) =>
      isAscii ? math.max(1.0, run.characters.length * 0.58) : 1.0;

  @override
  Widget build(BuildContext context) {
    final runs = archiveSpineRuns(title);
    final inherited = DefaultTextStyle.of(context).style.fontFamily;
    final useDefaultSerif =
        inherited == null ||
        inherited == 'Roboto' ||
        inherited == '.SF UI Text' ||
        inherited == 'CupertinoSystemText';
    final style = TextStyle(
      fontSize: fontSize,
      height: 1.12,
      fontWeight: FontWeight.w600,
      fontFamily: useDefaultSerif ? 'serif' : null,
      fontFamilyFallback: useDefaultSerif
          ? const [
              'Noto Serif CJK SC',
              'Source Han Serif SC',
              'Songti SC',
              'STSong',
              'serif',
            ]
          : null,
    );
    var totalUnits = 0.0;
    for (final run in runs) {
      totalUnits += _runUnits(run, _asciiSpineRun.hasMatch(run));
    }
    final visible = <(String, bool)>[];
    var truncated = false;
    if (totalUnits <= maxUnits + 1e-6) {
      for (final run in runs) {
        visible.add((run, _asciiSpineRun.hasMatch(run)));
      }
    } else {
      truncated = true;
      final budget = math.max(1.0, (maxUnits - 1).toDouble());
      var used = 0.0;
      for (final run in runs) {
        final isAscii = _asciiSpineRun.hasMatch(run);
        final cost = _runUnits(run, isAscii);
        if (used + cost <= budget + 1e-6) {
          visible.add((run, isAscii));
          used += cost;
          continue;
        }
        if (isAscii) {
          final remaining = budget - used;
          final takeChars = (remaining / 0.58).floor();
          if (takeChars >= 2) {
            final clipped = run.characters.take(takeChars).toString().trimRight();
            if (clipped.isNotEmpty) {
              visible.add((clipped, true));
            }
          }
        }
        break;
      }
      while (visible.length > 1 &&
          _verticalOpeningBrackets.contains(visible.last.$1)) {
        visible.removeLast();
      }
    }
    final children = <Widget>[];
    final upright = StringBuffer();
    void flushUpright() {
      if (upright.isEmpty) return;
      children.add(
        AppText(
          upright.toString(),
          style: style,
          textAlign: TextAlign.center,
        ),
      );
      upright.clear();
    }

    for (final (run, isAscii) in visible) {
      if (isAscii) {
        flushUpright();
        children.add(
          RotatedBox(
            quarterTurns: 1,
            child: AppText(run, maxLines: 1, style: style),
          ),
        );
      } else {
        if (upright.isNotEmpty) upright.write('\n');
        upright.write(run);
      }
    }
    if (truncated) {
      if (upright.isNotEmpty) upright.write('\n');
      upright.write('…');
    }
    flushUpright();

    return FittedBox(
      fit: BoxFit.scaleDown,
      child: children.length == 1
          ? children.first
          : Column(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}
