import 'dart:math' show max, min;

/// Where a timetable entry came from. Selected courses win over targets and
/// targets win over previews when the same lesson appears more than once.
enum TimetableSource { selected, target, preview }

/// A lesson conflicts hard only when every time group clashes; a clash in some
/// groups means the school may still assign a free group.
enum TimetableConflictSeverity { hard, partial }

class TimetableSlot {
  final int weekday; // 1 = Monday ... 7 = Sunday
  final int startUnit;
  final int endUnit;
  final int? startTime; // school HHmm, e.g. 1300
  final int? endTime; // accepts both endTime and the school's entTime
  const TimetableSlot({
    required this.weekday,
    required this.startUnit,
    required this.endUnit,
    this.startTime,
    this.endTime,
  });

  Map<String, dynamic> toJson() => {
    'weekday': weekday,
    'startUnit': startUnit,
    'endUnit': endUnit,
    'startTime': startTime,
    'endTime': endTime,
  };
}

class TimetableGroup {
  final int id;
  final bool isDefault;
  final Set<int>? weeks; // null means the week text was not recognized
  final List<TimetableSlot> slots;
  const TimetableGroup({
    required this.id,
    required this.isDefault,
    required this.weeks,
    required this.slots,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'default': isDefault,
    'weeks': weeks == null ? null : (weeks!.toList()..sort()),
    'slots': slots.map((slot) => slot.toJson()).toList(),
  };
}

class TimetableConflict {
  final int otherLessonId;
  final TimetableConflictSeverity severity;
  final int weekday;
  final int startUnit;
  final int endUnit;
  const TimetableConflict(
    this.otherLessonId,
    this.severity,
    this.weekday,
    this.startUnit,
    this.endUnit,
  );

  Map<String, dynamic> toJson() => {
    'lessonId': otherLessonId,
    'severity': severity.name,
    'weekday': weekday,
    'startUnit': startUnit,
    'endUnit': endUnit,
  };
}

class TimetableEntry {
  final Map<String, dynamic> lesson;
  final TimetableSource source;
  final List<TimetableGroup> groups;
  final List<int> displayGroupIds;
  final List<TimetableConflict> conflicts;
  final bool weeksUnknown;
  final bool activeThisWeek;

  const TimetableEntry({
    required this.lesson,
    required this.source,
    required this.groups,
    required this.displayGroupIds,
    this.conflicts = const [],
    required this.weeksUnknown,
    required this.activeThisWeek,
  });

  int get lessonId => lesson['id'] as int;

  String get name => _displayName(lesson);

  String get code {
    final value = lesson['code'];
    return value is String ? value : '';
  }

  String get locationText => _textOf(lesson['dateTimePlace']) ?? '';

  TimetableConflictSeverity? get conflict => conflicts.isEmpty
      ? null
      : conflicts.any((item) => item.severity == TimetableConflictSeverity.hard)
      ? TimetableConflictSeverity.hard
      : TimetableConflictSeverity.partial;

  Map<String, dynamic> toJson() => {
    'lessonId': lessonId,
    'name': name,
    'code': code,
    'source': source.name,
    'location': locationText,
    'groups': groups.map((group) => group.toJson()).toList(),
    'displayGroupIds': displayGroupIds,
    'conflict': conflict?.name,
    'conflicts': conflicts.map((item) => item.toJson()).toList(),
    'weeksUnknown': weeksUnknown,
    'activeThisWeek': activeThisWeek,
  };
}

class Timetable {
  final int? week;
  final int maxWeek;
  final List<TimetableEntry> entries;
  final List<Map<String, dynamic>> unparsed;
  const Timetable({
    required this.week,
    required this.maxWeek,
    required this.entries,
    required this.unparsed,
  });

  Map<String, dynamic> toJson() => {
    'week': week,
    'maxWeek': maxWeek,
    'entries': entries.map((entry) => entry.toJson()).toList(),
    'unparsed': unparsed,
  };
}

/// Parses "4~9周", "1-16周(单)", "1~8周,10~16周" and similar text.
/// Returns null when no week range is recognized, including Chinese numerals.
Set<int>? parseWeekText(String text) {
  final weeks = <int>{};
  final pattern = RegExp(r'(\d{1,2})\s*(?:[~\-–～至]\s*(\d{1,2}))?\s*(单|双)?\s*周');
  for (final match in pattern.allMatches(text)) {
    final start = int.parse(match[1]!);
    final rawEnd = match[2];
    final end = rawEnd == null ? start : int.parse(rawEnd);
    if (start < 1 || start > 30 || end < start) continue;
    final cappedEnd = end > 30 ? 30 : end;
    var parity = match[3];
    if (parity == null) {
      final after = text.substring(
        match.end,
        match.end + 3 > text.length ? text.length : match.end + 3,
      );
      if (after.contains('单')) {
        parity = '单';
      } else if (after.contains('双')) {
        parity = '双';
      }
    }
    for (var week = start; week <= cappedEnd; week++) {
      if (parity == '单' && week.isEven) continue;
      if (parity == '双' && week.isOdd) continue;
      weeks.add(week);
    }
  }
  return weeks.isEmpty ? null : weeks;
}

/// Builds the weekly timetable from selected lessons, automation targets and
/// preview lessons. [week] filters active slots and conflicts (null = all).
Timetable buildTimetable({
  required List<Map<String, dynamic>> selected,
  List<Map<String, dynamic>> targets = const [],
  List<Map<String, dynamic>> previews = const [],
  int? week,
}) {
  if (week != null && week < 1) {
    throw ArgumentError.value(week, 'week', '必须为正整数');
  }
  final unparsed = <Map<String, dynamic>>[];
  final seen = <int>{};
  final parsed = <_ParsedEntry>[];

  void addSource(List<Map<String, dynamic>> lessons, TimetableSource source) {
    for (final lesson in lessons) {
      final id = lesson['id'];
      if (id is! int || id <= 0) {
        unparsed.add({
          'lessonId': null,
          'name': _displayName(lesson),
          'location': _textOf(lesson['dateTimePlace']) ?? '',
          'reason': '缺少有效教学班 ID',
        });
        continue;
      }
      if (!seen.add(id)) continue;
      final groups = _readGroups(lesson);
      if (groups.isEmpty) {
        unparsed.add({
          'lessonId': id,
          'name': _displayName(lesson),
          'location': _textOf(lesson['dateTimePlace']) ?? '',
          'reason': '时间组无法解析',
        });
        continue;
      }
      parsed.add(
        _ParsedEntry(
          lesson: lesson,
          source: source,
          groups: groups,
          displayGroupIds: _displayGroupIds(lesson, groups),
        ),
      );
    }
  }

  addSource(selected, TimetableSource.selected);
  addSource(targets, TimetableSource.target);
  addSource(previews, TimetableSource.preview);

  for (var i = 0; i < parsed.length; i++) {
    for (var j = i + 1; j < parsed.length; j++) {
      final clash = _compareGroups(parsed[i].groups, parsed[j].groups, week);
      if (clash == null) continue;
      parsed[i].conflicts.add(
        TimetableConflict(
          parsed[j].lessonId,
          clash.severity,
          clash.weekday,
          clash.startUnit,
          clash.endUnit,
        ),
      );
      parsed[j].conflicts.add(
        TimetableConflict(
          parsed[i].lessonId,
          clash.severity,
          clash.weekday,
          clash.startUnit,
          clash.endUnit,
        ),
      );
    }
  }

  var maxWeek = 0;
  for (final entry in parsed) {
    for (final group in entry.groups) {
      final weeks = group.weeks;
      if (weeks == null) continue;
      for (final value in weeks) {
        if (value > maxWeek) maxWeek = value;
      }
    }
  }

  return Timetable(
    week: week,
    maxWeek: maxWeek,
    entries: [
      for (final entry in parsed)
        TimetableEntry(
          lesson: entry.lesson,
          source: entry.source,
          groups: entry.groups,
          displayGroupIds: entry.displayGroupIds,
          conflicts: List.unmodifiable(entry.conflicts),
          weeksUnknown: entry.groups.any((group) => group.weeks == null),
          activeThisWeek: _activeThisWeek(entry.groups, week),
        ),
    ],
    unparsed: List.unmodifiable(unparsed),
  );
}

class _ParsedEntry {
  final Map<String, dynamic> lesson;
  final TimetableSource source;
  final List<TimetableGroup> groups;
  final List<int> displayGroupIds;
  final List<TimetableConflict> conflicts = [];

  _ParsedEntry({
    required this.lesson,
    required this.source,
    required this.groups,
    required this.displayGroupIds,
  });

  int get lessonId => lesson['id'] as int;
}

class _Clash {
  final TimetableConflictSeverity severity;
  final int weekday;
  final int startUnit;
  final int endUnit;
  const _Clash(this.severity, this.weekday, this.startUnit, this.endUnit);
}

List<TimetableGroup> _readGroups(Map<String, dynamic> lesson) {
  final groups = <TimetableGroup>[];
  final lessonText = _textOf(lesson['dateTimePlace']);
  final rawGroups = lesson['scheduleGroups'];
  if (rawGroups is List) {
    for (final raw in rawGroups) {
      if (raw is! Map) continue;
      final text = _textOf(raw['dateTimePlace']) ?? lessonText;
      final slots = _readSlots(raw['schedules']);
      if (slots.isEmpty) continue;
      final id = raw['id'];
      groups.add(
        TimetableGroup(
          id: id is int && id > 0 ? id : 0,
          isDefault: raw['default'] == true || raw['default_'] == true,
          weeks: text == null ? null : parseWeekText(text),
          slots: slots,
        ),
      );
    }
  }
  if (groups.isEmpty && lessonText != null) {
    final slots = _parseScheduleText(lessonText);
    if (slots.isNotEmpty) {
      groups.add(
        TimetableGroup(
          id: 0,
          isDefault: true,
          weeks: parseWeekText(lessonText),
          slots: slots,
        ),
      );
    }
  }
  return groups;
}

List<TimetableSlot> _readSlots(dynamic raw) {
  if (raw is! List) return const [];
  final slots = <TimetableSlot>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final weekday = item['weekday'];
    final startUnit = item['startUnit'];
    final endUnit = item['endUnit'];
    if (weekday is! int || weekday < 1 || weekday > 7) continue;
    if (startUnit is! int || startUnit < 1 || startUnit > 30) continue;
    if (endUnit is! int || endUnit < startUnit || endUnit > 30) continue;
    final rawStart = item['startTime'];
    final rawEnd = item['endTime'] ?? item['entTime'];
    slots.add(
      TimetableSlot(
        weekday: weekday,
        startUnit: startUnit,
        endUnit: endUnit,
        startTime: rawStart is int ? rawStart : null,
        endTime: rawEnd is int ? rawEnd : null,
      ),
    );
  }
  return slots;
}

/// Fallback for lessons without scheduleGroups but with text like
/// "4~9周 星期五 6~8节 普陀校区 文史楼107".
List<TimetableSlot> _parseScheduleText(String text) {
  final slots = <TimetableSlot>[];
  final pattern = RegExp(
    r'(?:星期|周)([一二三四五六日天])\s*(\d{1,2})\s*(?:[~\-–～至]\s*(\d{1,2}))?\s*节',
  );
  for (final match in pattern.allMatches(text)) {
    final weekday = _weekday(match[1]!);
    final startUnit = int.parse(match[2]!);
    final rawEnd = match[3];
    final endUnit = rawEnd == null ? startUnit : int.parse(rawEnd);
    if (startUnit < 1 || startUnit > 30) continue;
    if (endUnit < startUnit || endUnit > 30) continue;
    slots.add(
      TimetableSlot(weekday: weekday, startUnit: startUnit, endUnit: endUnit),
    );
  }
  return slots;
}

int _weekday(String value) => switch (value) {
  '一' => 1,
  '二' => 2,
  '三' => 3,
  '四' => 4,
  '五' => 5,
  '六' => 6,
  _ => 7,
};

List<int> _displayGroupIds(
  Map<String, dynamic> lesson,
  List<TimetableGroup> groups,
) {
  final assoc = lesson['scheduleGroupAssoc'];
  if (assoc is Map) {
    for (final key in ['scheduleGroupId', 'id']) {
      final value = assoc[key];
      if (value is int && groups.any((group) => group.id == value)) {
        return [value];
      }
    }
  }
  final defaults = <int>{
    for (final group in groups)
      if (group.isDefault) group.id,
  }.toList();
  if (defaults.isNotEmpty) return defaults;
  return [groups.first.id];
}

_Clash? _compareGroups(
  List<TimetableGroup> left,
  List<TimetableGroup> right,
  int? week,
) {
  if (left.isEmpty || right.isEmpty) return null;
  var allClash = true;
  var anyClash = false;
  ({int weekday, int startUnit, int endUnit})? first;
  for (final a in left) {
    for (final b in right) {
      final clash = _firstClash(a, b, week);
      if (clash == null) {
        allClash = false;
      } else {
        anyClash = true;
        first ??= clash;
      }
    }
  }
  if (!anyClash) return null;
  return _Clash(
    allClash
        ? TimetableConflictSeverity.hard
        : TimetableConflictSeverity.partial,
    first!.weekday,
    first.startUnit,
    first.endUnit,
  );
}

({int weekday, int startUnit, int endUnit})? _firstClash(
  TimetableGroup left,
  TimetableGroup right,
  int? week,
) {
  if (!_groupActive(left, week) || !_groupActive(right, week)) return null;
  if (week == null &&
      left.weeks != null &&
      right.weeks != null &&
      left.weeks!.intersection(right.weeks!).isEmpty) {
    return null;
  }
  for (final a in left.slots) {
    for (final b in right.slots) {
      if (a.weekday != b.weekday) continue;
      if (a.startUnit > b.endUnit || b.startUnit > a.endUnit) continue;
      return (
        weekday: a.weekday,
        startUnit: max(a.startUnit, b.startUnit),
        endUnit: min(a.endUnit, b.endUnit),
      );
    }
  }
  return null;
}

bool _groupActive(TimetableGroup group, int? week) =>
    week == null || group.weeks == null || group.weeks!.contains(week);

bool _activeThisWeek(List<TimetableGroup> groups, int? week) {
  if (week == null) return true;
  return groups.any(
    (group) => group.weeks == null || group.weeks!.contains(week),
  );
}

String _displayName(Map<String, dynamic> lesson) {
  final course = lesson['course'];
  if (course is Map) {
    final zh = course['nameZh'];
    if (zh is String && zh.trim().isNotEmpty) return zh;
    final en = course['nameEn'];
    if (en is String && en.trim().isNotEmpty) return en;
  }
  for (final key in ['nameZh', 'nameEn', 'code']) {
    final value = lesson[key];
    if (value is String && value.trim().isNotEmpty) return value;
  }
  return '未知课程';
}

String? _textOf(dynamic value) {
  if (value is! Map) return null;
  for (final key in ['textZh', 'text']) {
    final text = value[key];
    if (text is String && text.trim().isNotEmpty) return text;
  }
  return null;
}
