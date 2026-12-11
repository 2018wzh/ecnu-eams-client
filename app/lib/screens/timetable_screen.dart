import 'dart:math' as math;

import 'package:eams_core/eams_core.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../providers/course_provider.dart';
import '../utils/error_dialog.dart';
import '../widgets/course_card.dart';

class TimetableScreen extends StatefulWidget {
  const TimetableScreen({super.key});

  @override
  State<TimetableScreen> createState() => _TimetableScreenState();
}

class _TimetableScreenState extends State<TimetableScreen> {
  int _mode = 0;

  @override
  Widget build(BuildContext context) {
    return Consumer2<AuthProvider, CourseProvider>(
      builder: (context, authProvider, courseProvider, _) {
        if (authProvider.currentTurn == null) {
          return const Center(child: Text('请先选择选课轮次'));
        }
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(
                    value: 0,
                    icon: Icon(Icons.grid_on),
                    label: Text('课表'),
                  ),
                  ButtonSegment(
                    value: 1,
                    icon: Icon(Icons.list),
                    label: Text('列表'),
                  ),
                ],
                selected: {_mode},
                showSelectedIcon: false,
                onSelectionChanged: (value) {
                  setState(() => _mode = value.first);
                },
              ),
            ),
            Expanded(
              child: _mode == 0
                  ? _TimetableView(
                      authProvider: authProvider,
                      courseProvider: courseProvider,
                    )
                  : _SelectedListView(
                      authProvider: authProvider,
                      courseProvider: courseProvider,
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _TimetableView extends StatelessWidget {
  final AuthProvider authProvider;
  final CourseProvider courseProvider;

  const _TimetableView({
    required this.authProvider,
    required this.courseProvider,
  });

  @override
  Widget build(BuildContext context) {
    final rawWeek = courseProvider.timetableWeek;
    Timetable timetable = _build(rawWeek);
    final week = rawWeek != null && rawWeek <= timetable.maxWeek
        ? rawWeek
        : null;
    if (week != rawWeek) timetable = _build(week);
    final names = {
      for (final entry in timetable.entries) entry.lessonId: entry.name,
    };
    final conflicts = timetable.entries
        .where((entry) => entry.conflicts.isNotEmpty)
        .length;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
          child: Row(
            children: [
              if (timetable.maxWeek > 0) ...[
                DropdownButton<int>(
                  value: week ?? 0,
                  underline: const SizedBox.shrink(),
                  items: [
                    const DropdownMenuItem(value: 0, child: Text('全部周次')),
                    for (var index = 1; index <= timetable.maxWeek; index++)
                      DropdownMenuItem(value: index, child: Text('第$index周')),
                  ],
                  onChanged: (value) {
                    courseProvider.setTimetableWeek(value == 0 ? null : value);
                  },
                ),
                const SizedBox(width: 8),
              ],
              if (conflicts > 0)
                Chip(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: Colors.red.shade50,
                  label: Text(
                    '$conflicts 门课程存在冲突',
                    style: TextStyle(fontSize: 11, color: Colors.red.shade700),
                  ),
                ),
              const Spacer(),
              IconButton(
                tooltip: '刷新已选课程',
                onPressed: () => _refresh(context),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        Expanded(
          child: timetable.entries.isEmpty && timetable.unparsed.isEmpty
              ? const Center(child: Text('暂无课程；在搜索页把课程加入抢课或试排后显示在课表'))
              : LayoutBuilder(
                  builder: (context, constraints) {
                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (timetable.entries.isNotEmpty)
                            _TimetableGrid(
                              timetable: timetable,
                              week: week,
                              availableWidth: constraints.maxWidth - 24,
                              onTap: (entry) =>
                                  _showDetail(context, entry, names),
                            ),
                          if (timetable.unparsed.isNotEmpty)
                            _UnparsedCard(timetable: timetable),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Timetable _build(int? week) => buildTimetable(
    selected: courseProvider.selectedCourses,
    targets: courseProvider.robTargets,
    previews: courseProvider.previewTargets,
    week: week,
  );

  Future<void> _refresh(BuildContext context) async {
    final studentId = authProvider.studentID;
    final turn = authProvider.currentTurn;
    if (studentId == null || turn == null) return;
    try {
      await courseProvider.loadSelectedCourses(
        turn['id'] as int,
        int.parse(studentId),
      );
    } catch (e) {
      if (context.mounted) {
        ErrorDialog.showError(context: context, error: e, title: '刷新失败');
      }
    }
  }

  void _showDetail(
    BuildContext context,
    TimetableEntry entry,
    Map<int, String> names,
  ) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _TimetableDetailSheet(entry: entry, names: names),
    );
  }
}

class _Block {
  final TimetableEntry entry;
  final TimetableSlot slot;

  const _Block(this.entry, this.slot);
}

class _PlacedBlock {
  final _Block block;
  final double inset;

  const _PlacedBlock(this.block, this.inset);
}

class _TimetableGrid extends StatelessWidget {
  final Timetable timetable;
  final int? week;
  final double availableWidth;
  final ValueChanged<TimetableEntry> onTap;

  static const double _labelWidth = 40;
  static const double _headerHeight = 28;
  static const double _rowHeight = 56;

  const _TimetableGrid({
    required this.timetable,
    required this.week,
    required this.availableWidth,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final blocks = <_Block>[];
    final seen = <String>{};
    for (final entry in timetable.entries) {
      for (final groupId in entry.displayGroupIds) {
        final group = entry.groups.firstWhere((item) => item.id == groupId);
        if (week != null &&
            group.weeks != null &&
            !group.weeks!.contains(week)) {
          continue;
        }
        for (final slot in group.slots) {
          final key =
              '${entry.lessonId}-${slot.weekday}-${slot.startUnit}-${slot.endUnit}';
          if (!seen.add(key)) continue;
          blocks.add(_Block(entry, slot));
        }
      }
    }

    final days = <int>{1, 2, 3, 4, 5};
    for (final block in blocks) {
      if (block.slot.weekday > 5) days.add(block.slot.weekday);
    }
    final dayList = days.toList()..sort();
    var rows = 12;
    for (final block in blocks) {
      if (block.slot.endUnit > rows) rows = block.slot.endUnit;
    }
    rows = math.min(30, math.max(12, rows));
    final columnWidth = math.max(
      52.0,
      (availableWidth - _labelWidth) / dayList.length,
    );
    final width = _labelWidth + columnWidth * dayList.length;
    final height = _headerHeight + rows * _rowHeight;
    final divider = Theme.of(context).dividerColor;

    final sorted = [...blocks]
      ..sort((left, right) {
        var result = left.slot.weekday.compareTo(right.slot.weekday);
        if (result != 0) return result;
        result = left.slot.startUnit.compareTo(right.slot.startUnit);
        if (result != 0) return result;
        return left.slot.endUnit.compareTo(right.slot.endUnit);
      });
    final occupied = <int, List<(int, int)>>{};
    final placed = <_PlacedBlock>[];
    for (final block in sorted) {
      final ranges = occupied.putIfAbsent(block.slot.weekday, () => []);
      var overlaps = 0;
      for (final range in ranges) {
        if (block.slot.startUnit <= range.$2 &&
            range.$1 <= block.slot.endUnit) {
          overlaps++;
        }
      }
      ranges.add((block.slot.startUnit, block.slot.endUnit));
      placed.add(_PlacedBlock(block, math.min(overlaps, 2) * 10.0));
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          children: [
            for (var index = 0; index < dayList.length; index++)
              Positioned(
                left: _labelWidth + index * columnWidth,
                top: 0,
                width: columnWidth,
                height: _headerHeight,
                child: Center(
                  child: Text(
                    _weekdayLabel(dayList[index]),
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ),
              ),
            for (var unit = 1; unit <= rows; unit++) ...[
              Positioned(
                left: 0,
                top: _headerHeight + (unit - 1) * _rowHeight,
                width: _labelWidth,
                height: _rowHeight,
                child: Center(
                  child: Text(
                    '第$unit节',
                    style: const TextStyle(fontSize: 9, color: Colors.grey),
                  ),
                ),
              ),
              for (var index = 0; index < dayList.length; index++)
                Positioned(
                  left: _labelWidth + index * columnWidth,
                  top: _headerHeight + (unit - 1) * _rowHeight,
                  width: columnWidth,
                  height: _rowHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(color: divider),
                        bottom: BorderSide(color: divider),
                      ),
                    ),
                  ),
                ),
            ],
            for (final item in placed)
              Positioned(
                left:
                    _labelWidth +
                    dayList.indexOf(item.block.slot.weekday) * columnWidth +
                    2 +
                    item.inset,
                top:
                    _headerHeight +
                    (item.block.slot.startUnit - 1) * _rowHeight +
                    2,
                width: columnWidth - 4 - item.inset,
                height:
                    (item.block.slot.endUnit - item.block.slot.startUnit + 1) *
                        _rowHeight -
                    4,
                child: _BlockTile(
                  entry: item.block.entry,
                  slot: item.block.slot,
                  onTap: () => onTap(item.block.entry),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BlockTile extends StatelessWidget {
  final TimetableEntry entry;
  final TimetableSlot slot;
  final VoidCallback onTap;

  const _BlockTile({
    required this.entry,
    required this.slot,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    late Color fill;
    late Color border;
    switch (entry.source) {
      case TimetableSource.selected:
        fill = scheme.primaryContainer;
        border = scheme.primary;
      case TimetableSource.target:
        fill = Colors.orange.shade50;
        border = Colors.orange;
      case TimetableSource.preview:
        fill = Colors.grey.shade200;
        border = Colors.grey;
    }
    if (entry.conflict == TimetableConflictSeverity.hard) {
      border = Colors.red;
    } else if (entry.conflict == TimetableConflictSeverity.partial) {
      border = Colors.deepOrange;
    }
    final borderWidth = entry.conflict == null ? 1.0 : 2.0;

    return Material(
      color: fill,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: border, width: borderWidth),
          ),
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Row(
                    children: [
                      Icon(_sourceIcon(entry.source), size: 10),
                      const SizedBox(width: 2),
                      Flexible(
                        child: Text(
                          '第${slot.startUnit}-${slot.endUnit}节',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 9),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (entry.conflict != null)
                Positioned(
                  top: 0,
                  right: 0,
                  child: Icon(
                    entry.conflict == TimetableConflictSeverity.hard
                        ? Icons.error
                        : Icons.warning_amber,
                    size: 12,
                    color: entry.conflict == TimetableConflictSeverity.hard
                        ? Colors.red
                        : Colors.deepOrange,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UnparsedCard extends StatelessWidget {
  final Timetable timetable;

  const _UnparsedCard({required this.timetable});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('时间无法识别', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            for (final item in timetable.unparsed)
              Text(_unparsedLabel(item), style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
    );
  }

  String _unparsedLabel(Map<String, dynamic> item) {
    final name = item['name'] ?? '未知课程';
    final location = (item['location'] as String? ?? '').trim();
    return location.isEmpty
        ? '$name：${item['reason'] ?? '时间组无法解析'}'
        : '$name：$location';
  }
}

class _TimetableDetailSheet extends StatelessWidget {
  final TimetableEntry entry;
  final Map<int, String> names;

  const _TimetableDetailSheet({required this.entry, required this.names});

  @override
  Widget build(BuildContext context) {
    final provider = context.read<CourseProvider>();
    final course = entry.lesson['course'];
    final courseInfo = course is Map ? course : null;
    final teachers = entry.lesson['teachers'];
    final teacherNames = teachers is List
        ? teachers
              .whereType<Map>()
              .map((teacher) => teacher['nameZh'] ?? teacher['nameEn'] ?? '')
              .where((name) => '$name'.trim().isNotEmpty)
              .join(', ')
        : '';

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              entry.name,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text('教学班: ${entry.code}'),
            if (courseInfo?['code'] != null)
              Text('课程代码: ${courseInfo!['code']}'),
            if (courseInfo?['credits'] != null)
              Text('学分: ${courseInfo!['credits']}'),
            if (teacherNames.isNotEmpty) Text('教师: $teacherNames'),
            Text('时间地点: ${entry.locationText}'),
            Text('来源: ${_sourceLabel(entry.source)}'),
            const Divider(),
            const Text('时间组', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            for (final group in entry.groups) ...[
              Text(
                '时间组 ${group.id}${group.isDefault ? '（默认）' : ''}',
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              for (final slot in group.slots)
                Text(
                  '周${_weekdayLabel(slot.weekday)} 第${slot.startUnit}-${slot.endUnit}节',
                  style: const TextStyle(fontSize: 13),
                ),
              Text(
                '周次: ${_weeksLabel(group.weeks)}',
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 4),
            ],
            if (entry.conflicts.isNotEmpty) ...[
              const Divider(),
              const Text('冲突', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              for (final conflict in entry.conflicts)
                Text(
                  '与 ${names[conflict.otherLessonId] ?? '未知课程'}：'
                  '${conflict.severity == TimetableConflictSeverity.hard ? '硬冲突' : '部分时间组冲突'}'
                  '（周${_weekdayLabel(conflict.weekday)} 第${conflict.startUnit}-${conflict.endUnit}节）',
                  style: TextStyle(
                    fontSize: 13,
                    color: conflict.severity == TimetableConflictSeverity.hard
                        ? Colors.red
                        : Colors.deepOrange,
                  ),
                ),
            ],
            const SizedBox(height: 16),
            ..._actions(context, provider),
          ],
        ),
      ),
    );
  }

  List<Widget> _actions(BuildContext context, CourseProvider provider) {
    switch (entry.source) {
      case TimetableSource.preview:
        return [
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () async {
                try {
                  final added = await provider.promotePreviewTarget(
                    entry.lessonId,
                  );
                  if (!context.mounted) return;
                  final messenger = ScaffoldMessenger.of(context);
                  Navigator.pop(context);
                  messenger.showSnackBar(
                    SnackBar(content: Text(added ? '已加入抢课目标' : '该课程已在抢课列表')),
                  );
                } catch (e) {
                  if (context.mounted) {
                    ErrorDialog.showError(context: context, error: e);
                  }
                }
              },
              icon: const Icon(Icons.flash_on),
              label: const Text('加入抢课目标'),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () {
                provider.removePreviewTarget(entry.lessonId);
                Navigator.pop(context);
              },
              icon: const Icon(Icons.delete_outline),
              label: const Text('移除试排'),
            ),
          ),
        ];
      case TimetableSource.target:
        return [
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () {
                provider.removeRobTarget(entry.lessonId);
                if (provider.robTargets.any(
                  (item) => item['id'] == entry.lessonId,
                )) {
                  ErrorDialog.showApiError(
                    context: context,
                    message: provider.automationError ?? '无法移除抢课目标',
                  );
                } else {
                  Navigator.pop(context);
                }
              },
              icon: const Icon(Icons.delete_outline),
              label: const Text('移除抢课目标'),
            ),
          ),
        ];
      case TimetableSource.selected:
        return const [
          Text(
            '退课请切换到列表视图',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ];
    }
  }
}

class _SelectedListView extends StatelessWidget {
  final AuthProvider authProvider;
  final CourseProvider courseProvider;

  const _SelectedListView({
    required this.authProvider,
    required this.courseProvider,
  });

  @override
  Widget build(BuildContext context) {
    if (courseProvider.selectedError != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(courseProvider.selectedError!, textAlign: TextAlign.center),
            TextButton(
              onPressed: () async {
                try {
                  await courseProvider.loadSelectedCourses(
                    authProvider.currentTurn!['id'],
                    int.parse(authProvider.studentID!),
                  );
                } catch (e) {
                  if (context.mounted) {
                    ErrorDialog.showError(context: context, error: e);
                  }
                }
              },
              child: const Text('重新加载'),
            ),
          ],
        ),
      );
    }

    if (courseProvider.selectedCourses.isEmpty && !courseProvider.isLoading) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.book_outlined, size: 64, color: Colors.grey),
            const SizedBox(height: 16),
            const Text('暂无已选课程'),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: () async {
                try {
                  await courseProvider.loadSelectedCourses(
                    authProvider.currentTurn!['id'],
                    int.parse(authProvider.studentID!),
                  );
                } catch (e) {
                  if (context.mounted) {
                    ErrorDialog.showError(
                      context: context,
                      error: e,
                      title: '加载失败',
                    );
                  }
                }
              },
              icon: const Icon(Icons.refresh),
              label: const Text('刷新'),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () async {
        if (authProvider.studentID != null) {
          try {
            await courseProvider.loadSelectedCourses(
              authProvider.currentTurn!['id'],
              int.parse(authProvider.studentID!),
            );
          } catch (e) {
            if (context.mounted) {
              ErrorDialog.showError(context: context, error: e, title: '刷新失败');
            }
          }
        }
      },
      child: courseProvider.isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: courseProvider.selectedCourses.length,
              itemBuilder: (context, index) {
                final course = courseProvider.selectedCourses[index];
                return CourseCard(
                  course: course,
                  showDropButton: true,
                  onDrop: courseProvider.isActing || courseProvider.isRobbing
                      ? null
                      : () async {
                          final confirmed = await showDialog<bool>(
                            context: context,
                            builder: (context) => AlertDialog(
                              title: const Text('确认退课'),
                              content: Text(
                                '确定要退选 ${course['course']['nameZh'] ?? course['course']['nameEn']} 吗？',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () =>
                                      Navigator.pop(context, false),
                                  child: const Text('取消'),
                                ),
                                TextButton(
                                  onPressed: () => Navigator.pop(context, true),
                                  child: const Text(
                                    '确认',
                                    style: TextStyle(color: Colors.red),
                                  ),
                                ),
                              ],
                            ),
                          );

                          if (confirmed == true &&
                              authProvider.studentID != null) {
                            final success = await courseProvider.dropCourse(
                              int.parse(authProvider.studentID!),
                              authProvider.currentTurn!['id'],
                              course['id'],
                            );

                            if (context.mounted) {
                              if (success) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('退课成功'),
                                    backgroundColor: Colors.green,
                                  ),
                                );
                              } else {
                                ErrorDialog.showApiError(
                                  context: context,
                                  message:
                                      courseProvider.errorMessage ?? '退课失败',
                                );
                              }
                            }
                          }
                        },
                );
              },
            ),
    );
  }
}

IconData _sourceIcon(TimetableSource source) => switch (source) {
  TimetableSource.selected => Icons.check_circle,
  TimetableSource.target => Icons.flash_on,
  TimetableSource.preview => Icons.visibility,
};

String _sourceLabel(TimetableSource source) => switch (source) {
  TimetableSource.selected => '已选课程',
  TimetableSource.target => '抢课目标',
  TimetableSource.preview => '试排',
};

String _weekdayLabel(int weekday) =>
    const ['一', '二', '三', '四', '五', '六', '日'][weekday - 1];

String _weeksLabel(Set<int>? weeks) {
  if (weeks == null) return '周次未识别';
  final sorted = weeks.toList()..sort();
  return sorted.join(',');
}
