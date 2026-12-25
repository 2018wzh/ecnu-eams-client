import 'dart:convert';
import 'package:eams_core/eams_core.dart';
import 'package:test/test.dart';
import '../bin/eams.dart';
import '../bin/passkey.dart';
import 'automation_runner_test.dart' show config;
import 'cli_read_test.dart' show QuerySchool;

void main() {
  final snapshot = {
    'origin': 'https://byyt.ecnu.edu.cn',
    'ready': 'complete',
    'token': 'test-token',
  };
  final result = {
    'snapshot': snapshot,
    'session': {'SESSION': 'session', 'cookie': 'gateway'},
  };
  test(
    'login keeps scoped targets, discards old sessions and rejects foreign origins',
    () {
      final fresh = mergePasskeyLogin(result, config().toBase64());
      final full = AutomationConfig.fromBase64(fresh);
      expect(full.targets.single.lessonId, 3);
      expect(full.studentId, 1);
      expect(full.portalSession?.session, 'session');
      expect(
        AutomationConfig.fromBase64(
          mergePasskeyLogin({'snapshot': snapshot}, fresh),
        ).portalSession,
        isNull,
      );
      expect(
        jsonDecode(utf8.decode(base64Decode(mergePasskeyLogin(result, null)))),
        {'version': 1, 'token': 'test-token'},
      );
      expect(
        () => mergePasskeyLogin({
          'snapshot': {
            ...snapshot,
            'origin': 'https://byyt.ecnu.edu.cn.invalid',
          },
        }, null),
        throwsFormatException,
      );
    },
  );
  test('conflicting browser modes fail before login', () async {
    expect(
      await runCli([
        '--mcp',
        '--interactive-login',
        '--passkey',
        'key',
      ], passkeyLogin: (_, _) async => fail('unexpected login')),
      1,
    );
  });
  for (final interactive in [true, false]) {
    for (final mcp in [false, true]) {
      test(
        'fresh ${interactive ? 'interactive' : 'key'} login replaces stale token for ${mcp ? 'MCP' : 'CLI'}',
        () async {
          final school = QuerySchool();
          final old = const ClientConfig(
            token: 'expired',
            studentId: 41001,
          ).toBase64();
          final replies = <dynamic>[];
          final code = await runCli(
            [
              if (interactive)
                '--interactive-login'
              else ...[
                '--passkey',
                'key',
              ],
              '--config',
              old,
              if (mcp) '--mcp' else ...['--action', 'selected'],
            ],
            apiFactory: school.api,
            passkeyLogin: (path, previous) async {
              expect(path, interactive ? null : 'key');
              return mergePasskeyLogin(result, previous);
            },
            readOutput: replies.add,
            mcpOutput: (s) => replies.add(jsonDecode(s)),
            mcpInput: Stream.fromIterable([
              '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}',
              '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"eams_selected"}}',
            ]),
          );
          expect(code, 0);
          final data = mcp
              ? replies.last['result']['structuredContent']
              : replies.last;
          expect(data['lessons'].single['id'], 3);
          expect(jsonEncode(replies), isNot(contains('test-token')));
        },
      );
    }
  }
  test('failed login never uses existing credentials', () async {
    final school = QuerySchool();
    expect(
      await runCli(
        [
          '--action',
          'account',
          '--passkey',
          'key',
          '--config',
          config().toBase64(),
        ],
        apiFactory: school.api,
        passkeyLogin: (path, previous) async =>
            throw const FormatException('cancelled'),
      ),
      1,
    );
    expect(school.requests, isEmpty);
  });
}
