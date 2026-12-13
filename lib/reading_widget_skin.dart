import 'package:flutter/material.dart';

/// Decoration is independent of content. Null/old snapshots retain their look.
/// Enum identifiers are preserved for persisted widget card compatibility.
enum ReadingWidgetSkin {
  original('晶透液态'),
  seasons('晶透液态'),
  archive('极简纯境'),
  night('冷光银玻'),
  film('深邃黑玻'),
  paper('柔雾磨砂');

  const ReadingWidgetSkin(this.label);
  final String label;
  static const available = [seasons, archive, night, film, paper];
  static ReadingWidgetSkin fromId(String? id) =>
      values.where((value) => value.name == id).firstOrNull ?? original;

  Color get background => switch (this) {
    film => const Color(0xFF0D0E12),
    paper => const Color(0xFFF2F2F5),
    night => const Color(0xFFF4F6FA),
    _ => const Color(0xFFFFFFFF),
  };
  Color get ink => switch (this) {
    film => const Color(0xFFF5F6F8),
    _ => const Color(0xFF171717),
  };
  Color accent(DateTime date) => switch (this) {
    film => const Color(0xFFFFFFFF),
    night => const Color(0xFF2B3442),
    _ => const Color(0xFF171717),
  };
}

const seasonColors = [
  Color(0xFF171717),
  Color(0xFF171717),
  Color(0xFF171717),
  Color(0xFF171717),
];
int seasonIndex(DateTime date) => switch (date.month) {
  >= 3 && <= 5 => 0,
  >= 6 && <= 8 => 1,
  >= 9 && <= 11 => 2,
  _ => 3,
};
String seasonName(DateTime date) => ['春', '夏', '秋', '冬'][seasonIndex(date)];

/// A goal is opt-in. Zero disables it; valid goals are 1..1440 minutes/day.
int readingDailyGoal(int? minutes) =>
    minutes != null && minutes >= 1 && minutes <= 1440 ? minutes : 0;
String readingGoalCaption(int goal, int? seconds) {
  if (goal == 0) return '';
  if (seconds == null) return '每日目标 $goal 分钟';
  final remaining = ((goal * 60 - seconds) / 60).ceil();
  return remaining <= 0 ? '今日目标已达成' : '目标 $goal 分 · 还差 $remaining 分';
}
