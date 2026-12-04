import 'package:flutter/material.dart';
import 'app_ui.dart';

/// Keep Latin words together instead of printing one letter on each line.
List<String> archiveSpineRuns(String title) {
  final runs = <String>[];
  var latin = '';
  void flush() {
    if (latin.trim().isNotEmpty) runs.add(latin.trim());
    latin = '';
  }

  for (final glyph in title.characters) {
    if (RegExp(r'^[\x20-\x7e]+$').hasMatch(glyph)) {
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
  const ArchiveSpineTitle(this.title, {super.key, this.fontSize = 10.5});
  final String title;
  final double fontSize;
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
      height: 1.14,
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
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final run in runs.take(7))
            RegExp(r'^[\x20-\x7e]+$').hasMatch(run)
                ? RotatedBox(
                    quarterTurns: 1,
                    child: AppText(
                      run.characters.length > 24
                          ? '${run.characters.take(23)}…'
                          : run,
                      maxLines: 1,
                      style: style,
                    ),
                  )
                : AppText(run, style: style, textAlign: TextAlign.center),
          if (runs.length > 7) AppText('…', style: style),
        ],
      ),
    );
  }
}
