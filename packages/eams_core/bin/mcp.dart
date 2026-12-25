import 'dart:convert';
import 'package:eams_core/eams_core.dart';

typedef _Json = Map<String, dynamic>;
typedef _Query = Future<void> Function(List<String>, void Function(_Json));

const _positive = {'type': 'integer', 'minimum': 1};
const _turn = {
  'turn': {..._positive, 'description': '开放轮次 ID，多轮次时请指定'},
};
const _filters = {
  ..._turn,
  'page': _positive,
  'page-size': {..._positive, 'maximum': 100},
  'course': {'type': 'string', 'description': '课程名称或代码'},
  'teacher': {'type': 'string', 'description': '教师姓名或代码'},
  'lesson-name': {'type': 'string', 'description': '教学班名称或代码'},
  'campus': {'type': 'string'},
  'course-type': {'type': 'string'},
  'course-property': {'type': 'string'},
  'department': {'type': 'string'},
  'major': {'type': 'string'},
  'grade': {'type': 'string'},
  'week': {'type': 'string'},
  'credit-min': {'type': 'number'},
  'credit-max': {'type': 'number'},
  'available': {'type': 'boolean', 'description': '仅可选课程'},
  'with-seats': {'type': 'boolean', 'description': '仅有余量课程'},
};
const _tools = <String, (String, Map<String, _Json>)>{
  'account': ('查询当前学生和开放轮次', {}),
  'courses': ('分页搜索课程及人数，校区、院系、专业和类别使用 ID', _filters),
  'selected': ('查询已选教学班', _turn),
  'count': ('按教学班 ID 查询人数和容量', {..._turn, 'lesson': _positive}),
  'timetable': (
    '查询已选课表，可指定教学周',
    {
      ..._turn,
      'week': {..._positive, 'maximum': 30},
    },
  ),
  'verify': ('只读检查查询接口，默认检查配置范围内所有开放轮次', _filters),
};

const _selectionTools = <String, (String, Map<String, _Json>)>{
  'selection_status': ('预览已配置的选课目标、优先顺序和任务状态', {}),
  'selection_start': (
    '真实提交全部配置目标。用户确认后传入 status 中的 confirmation。默认仅一轮，持续运行需指定 continuous。',
    {
      'confirmation': {'type': 'string'},
      'continuous': {'type': 'boolean'},
    },
  ),
  'selection_stop': ('停止后续选课；已提交的请求仍需核对', {}),
};

typedef _Launch = Future<int> Function(SelectionJob, bool);

class SelectionJob {
  SelectionJob(this.config);
  final AutomationConfig config;
  final states = <int, TaskUpdate>{};
  AutomationRunner? runner;
  Future<void>? _active;
  bool stopping = false;
  int? _code;

  String get _confirmation =>
      '${config.turnId}:${config.semesterId}:${config.targets.map((t) => t.lessonId).join(',')}';

  _Json status() => {
    'turn': config.turnId,
    'semester': config.semesterId,
    'startAt': config.startAt?.toIso8601String(),
    'confirmation': _confirmation,
    'running': _active != null,
    'stopping': stopping,
    'exitCode': _code,
    'targets': [
      for (final t in config.targets)
        {
          ...t.toJson(),
          'phase': states[t.lessonId]?.phase.name,
          'attempts': states[t.lessonId]?.attempts,
        },
    ],
  };

  Future<void> _run(_Launch launch, bool once) async {
    try {
      _code = await launch(this, once);
    } catch (_) {
      _code = 1;
    } finally {
      runner = null;
      stopping = false;
      _active = null;
    }
  }

  void start(_Launch launch, bool once) {
    _code = null;
    states.clear();
    _active = _run(launch, once);
  }

  Future<void> close() async {
    if (_active == null) return;
    stopping = true;
    runner?.stop();
    await _active;
  }
}

bool _valid(dynamic value, _Json schema) => switch (schema['type']) {
  'integer' =>
    value is int &&
        value >= schema['minimum'] &&
        (schema['maximum'] == null || value <= schema['maximum']),
  'number' => value is num && value.isFinite,
  'boolean' => value is bool,
  'string' => value is String,
  _ => false,
};

Future<void> serveMcp(
  Stream<String> lines,
  void Function(String) send,
  _Query query, {
  required SelectionJob? job,
  required _Launch launch,
}) async {
  final tools = {..._tools, if (job != null) ..._selectionTools};
  var initialized = false;
  const versions = ['2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05'];
  await for (final line in lines) {
    Object? id;
    void reply(_Json body) =>
        send(jsonEncode({'jsonrpc': '2.0', 'id': id, ...body}));
    void error(int code, String message) => reply({
      'error': {'code': code, 'message': message},
    });
    void result(_Json data) => reply({'result': data});
    final dynamic request;
    try {
      request = jsonDecode(line);
    } on FormatException {
      error(-32700, 'Parse error');
      continue;
    }
    if (request is! _Json ||
        request['jsonrpc'] != '2.0' ||
        request['method'] is! String ||
        (request.containsKey('id') &&
            request['id'] is! int &&
            request['id'] is! String)) {
      error(-32600, 'Invalid request');
      continue;
    }
    if (!request.containsKey('id')) continue;
    id = request['id'];
    final params = request['params'] ?? const <String, dynamic>{};
    if (params is! _Json) {
      error(-32602, 'Invalid params');
      continue;
    }
    final method = request['method'];
    if (method == 'initialize') {
      final version = params['protocolVersion'];
      if (version is! String || initialized) {
        error(-32602, 'Invalid initialization');
        continue;
      }
      initialized = true;
      result({
        'protocolVersion': versions.contains(version)
            ? version
            : versions.first,
        'capabilities': {'tools': {}},
        'serverInfo': {
          'name': 'eams',
          'version': const String.fromEnvironment(
            'EAMS_VERSION',
            defaultValue: 'development',
          ),
        },
      });
    } else if (method == 'ping') {
      result({});
    } else if (!initialized) {
      error(-32002, 'Server not initialized');
    } else if (method == 'tools/list') {
      result({
        'tools': [
          for (final entry in tools.entries)
            {
              'name': 'eams_${entry.key}',
              'description': entry.value.$1,
              'annotations': {
                'readOnlyHint': !const {
                  'selection_start',
                  'selection_stop',
                }.contains(entry.key),
              },
              if (entry.key == 'selection_start') 'title': '按配置提交选课',
              'inputSchema': {
                'type': 'object',
                'properties': entry.value.$2,
                'additionalProperties': false,
                if (entry.key == 'count') 'required': ['lesson'],
                if (entry.key == 'selection_start')
                  'required': ['confirmation'],
              },
            },
        ],
      });
    } else if (method == 'tools/call') {
      final name = params['name'];
      final action = name is String && name.startsWith('eams_')
          ? name.substring(5)
          : '';
      final fields = tools[action]?.$2;
      final args = params.containsKey('arguments')
          ? params['arguments']
          : const <String, dynamic>{};
      if (fields == null ||
          args is! _Json ||
          (action == 'count' && !args.containsKey('lesson')) ||
          args.entries.any(
            (e) =>
                !fields.containsKey(e.key) || !_valid(e.value, fields[e.key]!),
          )) {
        error(-32602, 'Unknown tool or invalid arguments; see tools/list');
        continue;
      }
      if (job != null && _selectionTools.containsKey(action)) {
        if (action == 'selection_start') {
          if (args['confirmation'] != job._confirmation ||
              job._active != null) {
            error(-32602, '目标确认不匹配或任务正在运行，请先查看 eams_selection_status');
            continue;
          }
          job.start(launch, args['continuous'] != true);
        } else if (action == 'selection_stop') {
          await job.close();
        }
        final data = job.status();
        result({
          'content': [
            {'type': 'text', 'text': jsonEncode(data)},
          ],
          'structuredContent': data,
        });
        continue;
      }
      final options = [
        '--action=$action',
        for (final e in args.entries)
          if (e.value is! bool)
            '--${e.key}=${e.value}'
          else if (e.value == true)
            '--${e.key}',
      ];
      try {
        late _Json data;
        await query(options, (value) => data = value);
        result({
          'content': [
            {'type': 'text', 'text': jsonEncode(data)},
          ],
          'structuredContent': data,
        });
      } catch (_) {
        // School responses and exceptions can include credentials.
        result({
          'isError': true,
          'content': [
            {'type': 'text', 'text': '查询失败，请检查登录状态、开放轮次、筛选条件和网络。'},
          ],
        });
      }
    } else {
      error(-32601, 'Method not found');
    }
  }
}
