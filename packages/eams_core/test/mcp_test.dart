import 'dart:convert';
import 'package:eams_core/eams_core.dart';
import 'package:test/test.dart';
import '../bin/eams.dart';
import 'cli_read_test.dart' show QuerySchool;

void main() {
  final config = const ClientConfig(
    token: 'test-token',
    studentId: 41001,
  ).toBase64();
  test(
    'MCP discovers and calls only read tools and recovers after errors',
    () async {
      final school = QuerySchool();
      final replies = <dynamic>[];
      String rpc(
        int id,
        String method, [
        Map<String, dynamic> params = const {},
      ]) => jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      });
      String call(
        int id,
        String action, [
        Map<String, dynamic> args = const {},
      ]) => rpc(id, 'tools/call', {'name': 'eams_$action', 'arguments': args});
      final code = await runCli(
        ['--mcp', '--config', config],
        apiFactory: school.api,
        mcpOutput: (line) => replies.add(jsonDecode(line)),
        mcpInput: Stream.fromIterable([
          '{',
          rpc(1, 'initialize', {'protocolVersion': '2025-06-18'}),
          '{"jsonrpc":"2.0","method":"notifications/initialized"}',
          rpc(2, 'tools/list'),
          call(3, 'run'),
          call(4, 'account', {'config': 'override'}),
          call(5, 'count'),
          call(6, 'timetable', {'week': 31}),
          call(7, 'courses', {'page-size': 101}),
          call(8, 'account'),
          call(9, 'courses', {'course': '测试', 'available': true}),
          call(10, 'selected'),
          call(11, 'timetable', {'week': 6}),
          call(12, 'count', {'lesson': 3}),
          call(13, 'verify'),
          call(14, 'selected', {'turn': 999}),
          rpc(15, 'ping'),
        ]),
      );
      expect(code, 0);
      expect(replies.length, 16);
      expect(replies.first['error']['code'], -32700);
      expect(replies[1]['result']['protocolVersion'], '2025-06-18');
      expect(replies[2]['result']['tools'], hasLength(6));
      for (var i = 3; i <= 7; i++) {
        expect(replies[i]['error']['code'], -32602);
      }
      for (var i = 8; i <= 13; i++) {
        final result = replies[i]['result'];
        expect(result['structuredContent'], isA<Map>());
        expect(
          jsonDecode(result['content'][0]['text']),
          result['structuredContent'],
        );
      }
      expect(
        replies[9]['result']['structuredContent']['counts']['3']['stdCount'],
        12,
      );
      expect(replies[13]['result']['structuredContent']['ok'], true);
      expect(replies[14]['result']['isError'], true);
      expect(replies[15]['result'], isEmpty);
      expect(jsonEncode(replies), isNot(contains('test-token')));
      expect(jsonEncode(replies), isNot(contains(config)));
    },
  );
}
