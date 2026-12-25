import 'dart:convert';
import 'dart:io';
import 'package:eams_core/eams_core.dart';
import 'package:http/testing.dart';
import 'package:test/test.dart';
import '../bin/eams.dart' show runCli;
import 'automation_runner_test.dart' show School, config;

void main() {
  for (final mode in ['complete', 'stop', 'disconnect']) {
    test('MCP selection: $mode', () async {
      final dir = await Directory.systemTemp.createTemp('eams-mcp-');
      addTearDown(() => dir.delete(recursive: true));
      final encoded = config().toBase64();
      final school = School();
      late Map<String, dynamic> plan;
      expect(
        await runCli([
          '--action',
          'plan',
          '--config',
          encoded,
        ], readOutput: (value) => plan = value),
        0,
      );
      expect(plan['targets'].single['lessonId'], 3);
      expect(jsonEncode(plan), isNot(contains('test-token')));
      final replies = <dynamic>[];
      String call(String action, [Map<String, dynamic> args = const {}]) =>
          jsonEncode({
            'jsonrpc': '2.0',
            'id': replies.length,
            'method': 'tools/call',
            'params': {'name': 'eams_selection_$action', 'arguments': args},
          });
      Stream<String> requests() async* {
        yield '{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}';
        yield call('start', {'confirmation': 'bad'});
        yield call('start', {
          'confirmation': plan['confirmation'],
          'continuous': mode != 'complete',
        });
        yield call('start', {'confirmation': plan['confirmation']});
        if (mode == 'disconnect') return;
        if (mode == 'stop') {
          yield call('stop');
          return;
        }
        while (true) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          yield call('status');
          if (replies.last['result']['structuredContent']['running'] == false)
            return;
        }
      }

      expect(
        await runCli(
          ['--mcp', '--allow-selection', '--config', encoded],
          apiFactory: () => school.api,
          stateDirectory: dir,
          mcpInput: requests(),
          mcpOutput: (line) => replies.add(jsonDecode(line)),
        ),
        0,
      );
      expect(replies[1]['error']['code'], -32602);
      expect(replies[2]['result']['structuredContent']['running'], true);
      expect(replies[3]['error']['code'], -32602);
      expect(jsonEncode(replies), isNot(contains('test-token')));
      if (mode == 'complete') {
        expect(school.writes, [3]);
        expect(replies.last['result']['structuredContent']['exitCode'], 0);
        expect(
          await runCli(
            ['--action', 'run', '--once', '--config', encoded],
            stateDirectory: dir,
            apiFactory: () => ApiService(client: MockClient(school.handle)),
          ),
          0,
        );
        expect(school.writes, [3]);
      } else {
        expect(school.writes, isEmpty);
        if (mode == 'stop')
          expect(replies.last['result']['structuredContent']['exitCode'], 130);
      }
    });
  }
  test(
    'CLI check is read-only and normal run writes a recoverable journal',
    () async {
      final dir = await Directory.systemTemp.createTemp('eams-cli-test-');
      addTearDown(() => dir.delete(recursive: true));
      final encoded = config().toBase64();
      final school = School();
      ApiService createApi() => ApiService(
        client: MockClient((request) {
          expect(request.headers['Authorization'], 'test-token');
          return school.handle(request);
        }),
      );
      final check = await runCli(
        ['--config', encoded, '--check'],
        apiFactory: createApi,
        stateDirectory: dir,
      );
      expect(check, 0);
      expect(school.writes, isEmpty);
      final journal = File('${dir.path}/1-2-4.state.json');
      expect(await journal.exists(), isFalse);
      final run = await runCli(
        ['--config', encoded],
        apiFactory: createApi,
        stateDirectory: dir,
      );
      expect(run, 0);
      expect(school.writes, [3]);
      final text = await journal.readAsString();
      expect(text, isNot(contains('test-token')));
      expect(jsonDecode(text)['states'][0]['phase'], 'succeeded');
      final restart = await runCli(
        ['--config', encoded],
        apiFactory: createApi,
        stateDirectory: dir,
      );
      expect(restart, 0);
      expect(school.writes, [3]);
    },
  );

  test('CLI restarts never repeat an uncertain submission', () async {
    final dir = await Directory.systemTemp.createTemp('eams-cli-test-');
    addTearDown(() => dir.delete(recursive: true));
    final encoded = config().toBase64();
    final school = School()..uncertain = true;
    for (var i = 0; i < 2; i++) {
      final result = await runCli(
        ['--config', encoded],
        apiFactory: () => ApiService(client: MockClient(school.handle)),
        stateDirectory: dir,
      );
      expect(result, 1);
    }
    expect(school.writes, [3]);
    final saved = jsonDecode(
      await File('${dir.path}/1-2-4.state.json').readAsString(),
    );
    expect(saved['states'][0]['phase'], 'uncertain');
  });
}
