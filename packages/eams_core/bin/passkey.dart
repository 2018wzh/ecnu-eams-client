import 'dart:convert';
import 'dart:io';
import 'package:eams_core/eams_core.dart';
import 'package:eams_core/src/config_codec.dart';

// Keep the private key and the authenticator counter in the Python SDK.
// Feed the bridge over a separate pipe, never the MCP client's stdin.
const _bridge = r'''
import json, sys, re
from contextlib import redirect_stdout

stage = 10
def open_browser():
    global stage
    from ecnu_sso_passkey import locked_keystore, SSOClient
    from ecnu_sso_passkey.selenium_bind import open_interactive_browser, open_logged_in_browser
    if len(sys.argv) == 1:
        stage = 16
        return open_interactive_browser(browser='edge')
    stage = 11
    with locked_keystore(sys.argv[1]) as key:
        client = SSOClient(key)
        stage = 12
        try:
            client.login()
        except Exception as exc:
            if re.fullmatch(r'finish authentication failed with HTTP 400', str(exc)):
                stage = 13
            raise
    stage = 14
    return open_logged_in_browser(client.session, client.config, browser='edge')

def login():
    global stage
    import selenium
    import tkinter as tk
    from tkinter import messagebox
    driver = open_browser()
    stage = 14
    try:
        driver.get('https://byyt.ecnu.edu.cn/')
        root = tk.Tk()
        root.withdraw()
        prompt = '请在 Edge 中进入选课服务，再点击确定。'
        while messagebox.askokcancel('ECNU EAMS', prompt, parent=root):
            for handle in reversed(driver.window_handles):
                driver.switch_to.window(handle)
                snapshot = driver.execute_script('return ' + SCRIPT.strip())
                if snapshot.get('origin') != 'https://byyt.ecnu.edu.cn' or not snapshot.get('token'):
                    continue
                cookies = driver.execute_cdp_cmd('Network.getCookies', {'urls': ['https://byyt.ecnu.edu.cn/portal-service/token/renew']})['cookies']
                session = {c['name']: c['value'] for c in cookies if c['name'] in ('SESSION','cookie')}
                return {'snapshot': snapshot, 'session': session if len(session)==2 else None}
            prompt = '尚未进入选课服务，请进入后重试。'
        stage = 15
        raise RuntimeError()
    finally:
        driver.quit()

try:
    with redirect_stdout(sys.stderr):
        result = login()
    print(json.dumps(result))
except Exception:
    sys.exit(stage)
''';

Future<String> loginWithBrowser(String? path, String? previous) async {
  final python = Platform.environment['EAMS_PASSKEY_PYTHON'] ?? 'python';
  final Process process;
  try {
    process = await Process.start(
      python,
      ['-I', '-X', 'utf8', '-', if (path != null) path],
      includeParentEnvironment: false,
      environment: {...Platform.environment}..remove('EAMS_CONFIG'),
    );
  } on ProcessException {
    throw const FormatException('无法启动 Python，请设置 EAMS_PASSKEY_PYTHON');
  }
  final output = process.stdout.transform(utf8.decoder).join();
  final errors = process.stderr.drain<void>();
  process.stdin.add(
    utf8.encode('SCRIPT = ${jsonEncode(browserLoginScript)}\n$_bridge'),
  );
  await process.stdin.close();
  final code = await process.exitCode;
  await errors;
  final text = await output;
  if (code != 0) {
    throw FormatException(switch (code) {
      10 => '请安装 ecnu-sso-passkey[selenium] 和 Tkinter',
      11 => '无法读取或锁定密钥，请检查文件路径和使用状态',
      12 => '学校 SSO 密钥登录失败，请检查绑定状态和网络',
      13 => '学校 WebAuthn 完成认证返回 HTTP 400，请核对密钥绑定或改用网页登录',
      14 => '无法完成门户登录，请检查 Edge、驱动和桌面环境',
      15 => '已取消网页登录',
      16 => '交互登录未完成，请检查 Edge 驱动、登录窗口或等待超时',
      _ => '网页登录进程异常退出',
    });
  }
  try {
    return mergePasskeyLogin(
      jsonDecode(text) as Map<String, dynamic>,
      previous,
    );
  } catch (_) {
    throw const FormatException('网页登录未取得有效选课凭据或配置无效');
  }
}

String mergePasskeyLogin(Map<String, dynamic> result, String? previous) {
  final snapshot = BrowserLoginSnapshot.parse(jsonEncode(result['snapshot']));
  final token = snapshot?.token;
  if (token == null) throw const FormatException('登录来源或凭据无效');
  final data = previous == null
      ? <String, dynamic>{'version': 1}
      : decodeClientConfiguration(previous);
  data['token'] = token;
  data.remove('portalSession');
  if (data['targets'] != null && result['session'] != null) {
    data['portalSession'] = PortalSession.fromJson(result['session']).toJson();
  }
  return base64Encode(utf8.encode(jsonEncode(data)));
}
