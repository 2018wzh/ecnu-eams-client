import 'dart:convert';
import 'package:ecnu_eams_client/providers/course_provider.dart';
import 'package:eams_core/eams_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

ApiService _offlineApi() => ApiService(
  client: MockClient((_) async => throw StateError('Unexpected request')),
);

void main() {
  test(
    'GUI course loading uses the shared page and six-field count parser',
    () async {
      var counts = '59-2-3-4-null-null';
      final api = ApiService(
        client: MockClient((request) async {
          Object data;
          if (request.url.path.contains('/query-lesson/')) {
            data = {
              'lessons': [
                {'id': 3},
              ],
              'pageInfo': {'currentPage': 1, 'totalPages': 1, 'totalRows': 1},
            };
          } else if (request.url.path.endsWith('/std-count')) {
            data = {'3': counts};
          } else {
            throw StateError('Unexpected endpoint');
          }
          return http.Response(jsonEncode({'result': 0, 'data': data}), 200);
        }),
      )..setAuthorization('test-token');
      final provider = CourseProvider(apiService: api);
      addTearDown(provider.dispose);
      await provider.searchCourses(studentID: 1, turnID: 2, semesterID: 4);
      expect(provider.errorMessage, isNull);
      expect(provider.courses.single['id'], 3);
      expect(provider.courseCountInfo['3']!['stdCount'], 59);
      expect(provider.courseCountInfo['3']!['retakeCount'], 2);
      counts = 'broken';
      await provider.searchCourses(studentID: 1, turnID: 2, semesterID: 4);
      expect(provider.errorMessage, contains('std-count'));
    },
  );

  test('preview targets persist per student and turn', () async {
    SharedPreferences.setMockInitialValues({});
    final provider = CourseProvider(apiService: _offlineApi());
    addTearDown(provider.dispose);
    await provider.bindContext(1, 2, 3);
    provider.addPreviewTarget({
      'id': 7,
      'course': {'nameZh': '试排'},
    });
    await provider.saveAutomationState();

    final restored = CourseProvider(apiService: _offlineApi());
    addTearDown(restored.dispose);
    await restored.bindContext(1, 2, 3);
    expect(restored.previewTargets.single['id'], 7);
    await restored.bindContext(1, 99, 3);
    expect(restored.previewTargets, isEmpty);
  });

  test(
    'preview promotion appends a rob target with zero virtual cost',
    () async {
      SharedPreferences.setMockInitialValues({});
      final provider = CourseProvider(apiService: _offlineApi());
      addTearDown(provider.dispose);
      await provider.bindContext(1, 2, 3);
      provider.addPreviewTarget({
        'id': 8,
        'course': {'nameZh': '试排'},
      });
      expect(await provider.promotePreviewTarget(8), isTrue);
      expect(provider.previewTargets, isEmpty);
      expect(provider.robTargets.single['id'], 8);
      expect(provider.robTargets.single['virtualCost'], 0);
      expect(provider.robTargets.single['priority'], 1);
      expect(await provider.promotePreviewTarget(8), isFalse);
    },
  );

  test(
    'preview rejects selected courses, rob targets and invalid ids',
    () async {
      SharedPreferences.setMockInitialValues({});
      final api = ApiService(
        client: MockClient((request) async {
          if (request.url.path.contains('/selected-lessons/')) {
            return http.Response(
              jsonEncode({
                'result': 0,
                'data': [
                  {
                    'id': 9,
                    'course': {'nameZh': 'selected'},
                  },
                ],
              }),
              200,
            );
          }
          throw StateError('Unexpected endpoint');
        }),
      )..setAuthorization('test-token');
      final provider = CourseProvider(apiService: api);
      addTearDown(provider.dispose);
      await provider.bindContext(1, 2, 3);
      await provider.loadSelectedCourses(2, 1);
      expect(() => provider.addPreviewTarget({'id': 9}), throwsStateError);
      provider.addRobTarget({
        'id': 10,
        'course': {'nameZh': '抢课'},
      });
      expect(() => provider.addPreviewTarget({'id': 10}), throwsStateError);
      expect(() => provider.addPreviewTarget({'id': 0}), throwsFormatException);
    },
  );

  test('clearing automation targets clears previews', () async {
    SharedPreferences.setMockInitialValues({});
    final provider = CourseProvider(apiService: _offlineApi());
    addTearDown(provider.dispose);
    await provider.bindContext(1, 2, 3);
    provider.addPreviewTarget({
      'id': 11,
      'course': {'nameZh': '试排'},
    });
    await provider.clearAutomationTargets();
    expect(provider.previewTargets, isEmpty);
  });
  test('adding a rob target clears the matching preview', () async {
    SharedPreferences.setMockInitialValues({});
    final provider = CourseProvider(apiService: _offlineApi());
    addTearDown(provider.dispose);
    await provider.bindContext(1, 2, 3);
    provider.addPreviewTarget({'id': 12, 'course': {'nameZh': '试排'}});
    provider.addRobTarget({'id': 12, 'course': {'nameZh': '试排'}});
    expect(provider.previewTargets, isEmpty);
    expect(provider.robTargets.single['id'], 12);
  });

}
