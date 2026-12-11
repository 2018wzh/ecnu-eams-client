import 'dart:convert';

import 'package:ecnu_eams_client/providers/auth_provider.dart';
import 'package:ecnu_eams_client/providers/course_provider.dart';
import 'package:ecnu_eams_client/screens/timetable_screen.dart';
import 'package:eams_core/eams_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> course({
  required int id,
  required String name,
  required int weekday,
  required int start,
  required int end,
  String? weekText,
}) {
  final weeks = weekText ?? '1~16周';
  final text = '$weeks 星期${_weekdayName(weekday)} 第$start-$end节';
  return {
    'id': id,
    'code': 'L$id',
    'course': {'nameZh': name, 'code': 'C$id', 'credits': 2.0},
    'dateTimePlace': {'textZh': text},
    'scheduleGroups': [
      {
        'id': 1,
        'default': true,
        'dateTimePlace': {'textZh': text},
        'schedules': [
          {'weekday': weekday, 'startUnit': start, 'endUnit': end},
        ],
      },
    ],
  };
}

String _weekdayName(int weekday) =>
    const ['一', '二', '三', '四', '五', '六', '日'][weekday - 1];

void main() {
  testWidgets(
    'renders selected, target and preview blocks and promotes preview',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final selected = [
        course(id: 101, name: '高数', weekday: 1, start: 1, end: 2),
        course(id: 102, name: '英语', weekday: 1, start: 1, end: 2),
      ];
      final api = ApiService(
        client: MockClient((request) async {
          if (request.url.path.contains('/selected-lessons/')) {
            return http.Response(
              jsonEncode({'result': 0, 'data': selected}),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          throw StateError('Unexpected request: ${request.url.path}');
        }),
      )..setAuthorization('test-token');
      final courses = CourseProvider(apiService: api);
      final auth = AuthProvider()..setCurrentTurn({'id': 2});
      addTearDown(courses.dispose);
      addTearDown(auth.dispose);
      await courses.bindContext(1, 2, 3);
      await courses.loadSelectedCourses(2, 1);
      courses.addRobTarget(
        course(id: 103, name: '体育', weekday: 1, start: 3, end: 4),
      );
      courses.addPreviewTarget(
        course(id: 104, name: '选修', weekday: 2, start: 5, end: 6),
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: auth),
            ChangeNotifierProvider.value(value: courses),
          ],
          child: const MaterialApp(home: Scaffold(body: TimetableScreen())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('高数'), findsOneWidget);
      expect(find.text('英语'), findsOneWidget);
      expect(find.text('体育'), findsOneWidget);
      expect(find.text('选修'), findsOneWidget);
      expect(find.textContaining('门课程存在冲突'), findsOneWidget);
      expect(find.byIcon(Icons.flash_on), findsOneWidget);
      expect(find.byIcon(Icons.visibility), findsOneWidget);

      await tester.tap(find.text('选修'));
      await tester.pumpAndSettle();
      expect(find.text('加入抢课目标'), findsOneWidget);
      await tester.tap(find.text('加入抢课目标'));
      await tester.pumpAndSettle();

      expect(courses.previewTargets, isEmpty);
      expect(courses.robTargets.any((item) => item['id'] == 104), isTrue);
      expect(find.textContaining('已加入抢课目标'), findsOneWidget);

      await tester.tap(find.text('列表'));
      await tester.pumpAndSettle();
      expect(find.text('高数'), findsOneWidget);
      expect(find.byIcon(Icons.delete), findsWidgets);
      expect(tester.takeException(), isNull);

      await courses.saveAutomationState();
    },
  );
}
