import 'package:eams_core/eams_core.dart';
import 'package:test/test.dart';

Map<String, dynamic> lesson(
  int id, {
  String? name,
  List<Map<String, dynamic>>? groups,
  Map<String, dynamic>? assoc,
  String? text,
}) => {
  'id': id,
  'code': 'L$id',
  'course': {'nameZh': name ?? '课程$id'},
  if (groups != null) 'scheduleGroups': groups,
  if (assoc != null) 'scheduleGroupAssoc': assoc,
  if (text != null) 'dateTimePlace': {'textZh': text},
};

Map<String, dynamic> group({
  int id = 1,
  bool isDefault = true,
  String? text,
  List<Map<String, dynamic>> schedules = const [],
}) => {
  'id': id,
  'default': isDefault,
  if (text != null) 'dateTimePlace': {'textZh': text},
  'schedules': schedules,
};

Map<String, dynamic> slot({
  int weekday = 1,
  int start = 1,
  int end = 2,
  int? startTime,
  int? endTime,
  int? entTime,
}) => {
  'weekday': weekday,
  'startUnit': start,
  'endUnit': end,
  if (startTime != null) 'startTime': startTime,
  if (endTime != null) 'endTime': endTime,
  if (entTime != null) 'entTime': entTime,
};

Map<String, dynamic> twoGroupLesson(int id) => lesson(
  id,
  groups: [
    group(id: 1, text: '1~16周 星期一 1~2节', schedules: [slot()]),
    group(id: 2, text: '1~16周 星期二 1~2节', schedules: [slot(weekday: 2)]),
  ],
);

void main() {
  test('parses week ranges, parity markers and separators', () {
    expect(parseWeekText('4~9周 星期五 6~8节 普陀校区 文史楼107'), {4, 5, 6, 7, 8, 9});
    expect(parseWeekText('1-16周(单)'), {1, 3, 5, 7, 9, 11, 13, 15});
    expect(parseWeekText('1~16周（双）'), {2, 4, 6, 8, 10, 12, 14, 16});
    expect(parseWeekText('1～8周,10~16周'), {
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      10,
      11,
      12,
      13,
      14,
      15,
      16,
    });
    expect(parseWeekText('第4~9周'), {4, 5, 6, 7, 8, 9});
    expect(parseWeekText('第一周'), isNull);
    expect(parseWeekText('0~3周'), isNull);
  });

  test('builds slots, weeks and school time fields from schedule groups', () {
    final timetable = buildTimetable(
      selected: [
        lesson(
          1,
          groups: [
            group(
              text: '4~9周 星期五 6~8节 普陀校区 文史楼107',
              schedules: [
                slot(
                  weekday: 5,
                  start: 6,
                  end: 8,
                  startTime: 1300,
                  entTime: 1535,
                ),
              ],
            ),
          ],
        ),
      ],
    );
    final entry = timetable.entries.single;
    expect(entry.source, TimetableSource.selected);
    expect(entry.name, '课程1');
    expect(entry.groups.single.weeks, {4, 5, 6, 7, 8, 9});
    expect(entry.groups.single.isDefault, isTrue);
    final parsedSlot = entry.groups.single.slots.single;
    expect(parsedSlot.weekday, 5);
    expect(parsedSlot.startUnit, 6);
    expect(parsedSlot.endUnit, 8);
    expect(parsedSlot.startTime, 1300);
    expect(parsedSlot.endTime, 1535);
    expect(entry.weeksUnknown, isFalse);
    expect(timetable.maxWeek, 9);
  });

  test('prefers the associated group, then defaults, then the first group', () {
    final associated = buildTimetable(
      selected: [
        lesson(
          1,
          groups: [
            group(id: 1, text: '1~16周 星期一 1~2节', schedules: [slot()]),
            group(
              id: 2,
              isDefault: false,
              text: '1~16周 星期二 1~2节',
              schedules: [slot(weekday: 2)],
            ),
          ],
          assoc: {'scheduleGroupId': 2},
        ),
      ],
    );
    expect(associated.entries.single.displayGroupIds, [2]);

    final defaulted = buildTimetable(
      selected: [
        lesson(
          2,
          groups: [
            group(
              id: 1,
              isDefault: false,
              text: '1~16周 星期一 1~2节',
              schedules: [slot()],
            ),
            group(id: 2, text: '1~16周 星期二 1~2节', schedules: [slot(weekday: 2)]),
          ],
        ),
      ],
    );
    expect(defaulted.entries.single.displayGroupIds, [2]);

    final first = buildTimetable(
      selected: [
        lesson(
          3,
          groups: [
            group(
              id: 9,
              isDefault: false,
              text: '1~16周 星期一 1~2节',
              schedules: [slot()],
            ),
            group(
              id: 10,
              isDefault: false,
              text: '1~16周 星期二 1~2节',
              schedules: [slot(weekday: 2)],
            ),
          ],
        ),
      ],
    );
    expect(first.entries.single.displayGroupIds, [9]);
  });

  test('falls back to parsing dateTimePlace text when groups are absent', () {
    final timetable = buildTimetable(
      selected: [lesson(2, text: '4~9周 星期五 6~8节 普陀校区 文史楼107')],
    );
    final entry = timetable.entries.single;
    final parsedGroup = entry.groups.single;
    expect(parsedGroup.id, 0);
    expect(parsedGroup.isDefault, isTrue);
    expect(parsedGroup.weeks, {4, 5, 6, 7, 8, 9});
    expect(parsedGroup.slots.single.weekday, 5);
    expect(parsedGroup.slots.single.startUnit, 6);
    expect(parsedGroup.slots.single.endUnit, 8);
  });

  test(
    'records invalid schedules and missing ids without dropping the rest',
    () {
      final timetable = buildTimetable(
        selected: [
          lesson(
            3,
            groups: [
              group(schedules: [slot(weekday: 9), slot(start: 5, end: 3)]),
            ],
          ),
          {
            'course': {'nameZh': '无 ID'},
            'dateTimePlace': {'textZh': '1~2周 星期一 1~2节'},
          },
        ],
      );
      expect(timetable.entries, isEmpty);
      expect(timetable.unparsed, hasLength(2));
      expect(timetable.unparsed[0]['lessonId'], 3);
      expect(timetable.unparsed[0]['reason'], '时间组无法解析');
      expect(timetable.unparsed[1]['lessonId'], isNull);
      expect(timetable.unparsed[1]['name'], '无 ID');
      expect(timetable.unparsed[1]['reason'], '缺少有效教学班 ID');
    },
  );

  test('marks hard conflicts in both directions', () {
    final timetable = buildTimetable(
      selected: [
        lesson(
          1,
          groups: [
            group(text: '1~16周 星期一 1~2节', schedules: [slot()]),
          ],
        ),
        lesson(
          2,
          groups: [
            group(text: '1~16周 星期一 1~2节', schedules: [slot()]),
          ],
        ),
      ],
    );
    expect(timetable.entries[0].conflict, TimetableConflictSeverity.hard);
    expect(timetable.entries[1].conflict, TimetableConflictSeverity.hard);
    expect(timetable.entries[0].conflicts.single.otherLessonId, 2);
    expect(timetable.entries[1].conflicts.single.otherLessonId, 1);
    expect(timetable.entries[0].conflicts.single.weekday, 1);
    expect(timetable.entries[0].conflicts.single.startUnit, 1);
    expect(timetable.entries[0].conflicts.single.endUnit, 2);
  });

  test('filters conflicts and activity by week', () {
    final early = lesson(
      1,
      groups: [
        group(text: '4~9周 星期一 1~2节', schedules: [slot()]),
      ],
    );
    final late = lesson(
      2,
      groups: [
        group(text: '8~12周 星期一 1~2节', schedules: [slot()]),
      ],
    );
    final all = buildTimetable(selected: [early, late]);
    expect(all.entries[0].conflict, TimetableConflictSeverity.hard);
    expect(all.entries[0].activeThisWeek, isTrue);

    final overlapping = buildTimetable(selected: [early, late], week: 8);
    expect(overlapping.entries[0].conflict, TimetableConflictSeverity.hard);

    final onlyEarly = buildTimetable(selected: [early, late], week: 5);
    expect(onlyEarly.entries[0].conflicts, isEmpty);
    expect(onlyEarly.entries[0].activeThisWeek, isTrue);
    expect(onlyEarly.entries[1].activeThisWeek, isFalse);

    final onlyLate = buildTimetable(selected: [early, late], week: 10);
    expect(onlyLate.entries[0].conflicts, isEmpty);
    expect(onlyLate.entries[0].activeThisWeek, isFalse);
    expect(onlyLate.entries[1].activeThisWeek, isTrue);
    expect(onlyLate.maxWeek, 12);
  });

  test('reports partial conflicts unless every group clashes', () {
    final partial = buildTimetable(
      selected: [
        twoGroupLesson(1),
        lesson(
          2,
          groups: [
            group(text: '1~16周 星期一 1~2节', schedules: [slot()]),
          ],
        ),
      ],
    );
    expect(partial.entries[0].conflict, TimetableConflictSeverity.partial);
    expect(partial.entries[1].conflict, TimetableConflictSeverity.partial);

    final hard = buildTimetable(
      selected: [
        twoGroupLesson(3),
        lesson(
          4,
          groups: [
            group(
              text: '1~16周 星期一 1~2节 星期二 1~2节',
              schedules: [slot(), slot(weekday: 2)],
            ),
          ],
        ),
      ],
    );
    expect(hard.entries[0].conflict, TimetableConflictSeverity.hard);
    expect(hard.entries[1].conflict, TimetableConflictSeverity.hard);
  });

  test('treats unknown weeks as possibly overlapping', () {
    final unknown = lesson(
      1,
      groups: [
        group(text: '星期一 1~2节', schedules: [slot()]),
      ],
    );
    final known = lesson(
      2,
      groups: [
        group(text: '5周 星期一 1~2节', schedules: [slot()]),
      ],
    );
    final timetable = buildTimetable(selected: [unknown, known]);
    expect(timetable.entries[0].weeksUnknown, isTrue);
    expect(timetable.entries[0].conflict, TimetableConflictSeverity.hard);
    expect(timetable.maxWeek, 5);
  });

  test('deduplicates the same lesson with selected winning', () {
    final course = lesson(
      7,
      name: '去重课程',
      groups: [
        group(text: '1~16周 星期一 1~2节', schedules: [slot()]),
      ],
    );
    final timetable = buildTimetable(
      selected: [course],
      targets: [course],
      previews: [course],
    );
    expect(timetable.entries, hasLength(1));
    expect(timetable.entries.single.source, TimetableSource.selected);
  });

  test('handles empty input and rejects invalid weeks', () {
    final empty = buildTimetable(selected: const []);
    expect(empty.entries, isEmpty);
    expect(empty.unparsed, isEmpty);
    expect(empty.maxWeek, 0);
    expect(
      () => buildTimetable(selected: const [], week: 0),
      throwsArgumentError,
    );
  });
}
