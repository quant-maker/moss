import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moss/device/qingyu_api.dart';
import 'package:moss/main.dart' show ChatPage, Message, Settings;
import 'package:moss/providers.dart';
import 'package:moss/ui/theme.dart';
import 'package:moss/ui/tokens.dart';
import 'package:shared_preferences/shared_preferences.dart';

Settings _qingyuSettings() => Settings(
  provider: 'qingyu',
  baseUrl: 'http://127.0.0.1:18080/v1',
  apiKey: 'synthetic-qingyu-key',
  model: 'qwen3-4b-2507',
  persona: '测试人格',
  memoryEnabled: false,
  proactiveEnabled: false,
  proactiveShareEnabled: false,
  sceneEnabled: false,
  comfyUrl: '',
  ttsEnabled: false,
);

Future<dynamic> _mountedChat(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(theme: AppTheme.dark(), home: const ChatPage()),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(find.byType(ChatPage), findsOneWidget);
  return tester.state(find.byType(ChatPage));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(AppPalette.resetSkin);
    await _qingyuSettings().save();
  });

  test('轻语是显式可选附加预设，不改变默认厂商或现有 endpoint 配置', () {
    final ProviderPreset qingyu = providerById('qingyu');
    expect(
      kProviders.where((ProviderPreset p) => p.id == 'qingyu'),
      hasLength(1),
    );
    expect(kProviders.first.id, isNot('qingyu'));
    expect(
      Settings(baseUrl: '', apiKey: '', model: '', persona: '').provider,
      isNot('qingyu'),
    );
    expect(qingyu.baseUrl, 'http://127.0.0.1:18080/v1');
    expect(qingyu.models, <String>['qwen3-4b-2507']);
    expect(providerById('future-unknown').id, 'custom');
  });

  test('health 按 service root 派生，models 保留 /v1；路径尾部不拼接错', () {
    final Uri base = Uri.parse('http://127.0.0.1:18080/v1');
    expect(qingyuHealthUri(base).toString(), 'http://127.0.0.1:18080/health');
    expect(
      qingyuHealthUri(Uri.parse('http://localhost:18080/v1/')).toString(),
      'http://localhost:18080/health',
    );
    expect(
      qingyuHealthUri(Uri.parse('https://[::1]:8443/prefix/v1')).toString(),
      'https://[::1]:8443/prefix/health',
    );
    expect(
      qingyuModelsUri(base).toString(),
      'http://127.0.0.1:18080/v1/models',
    );
  });

  test('明文 HTTP 只允许精确回环；HTTPS 与其他 provider 不被 Dart 全局改写', () {
    for (final String allowed in <String>[
      'http://127.0.0.1:18080/v1',
      'http://localhost:18080/v1',
      'https://[::1]:8443/v1',
      'https://qingyu.example/v1',
    ]) {
      expect(validateQingyuBaseUri(allowed).isAbsolute, isTrue);
    }
    for (final String rejected in <String>[
      'http://0.0.0.0:18080/v1',
      'http://192.168.1.7:18080/v1',
      'http://qingyu.example/v1',
      'http://[::1]:18080/v1',
      'file:///tmp/qingyu',
      'javascript:alert(1)',
      '127.0.0.1:18080/v1',
    ]) {
      expect(() => validateQingyuBaseUri(rejected), throwsArgumentError);
    }
    expect(
      validateSelectedChatBaseUrl(
        providerId: 'custom',
        baseUrl: 'http://192.168.1.7:8188/v1/',
      ),
      'http://192.168.1.7:8188/v1',
    );
  });

  test('health 与动态 models 真实走 mock 路径，Key 只在传入时形成 Bearer header', () async {
    final List<http.Request> requests = <http.Request>[];
    final MockClient client = MockClient((request) async {
      requests.add(request);
      if (request.url.path == '/health') {
        expect(request.headers.containsKey('authorization'), isFalse);
        return http.Response.bytes(
          utf8.encode('{"ok":true,"status":"ready"}'),
          200,
        );
      }
      expect(request.url.path, '/v1/models');
      expect(request.headers['authorization'], 'Bearer key-A');
      return http.Response.bytes(
        utf8.encode(
          '{"object":"list","data":[{"id":"qwen-custom-current"},{"id":"qwen3-4b-2507"}]}',
        ),
        200,
      );
    });
    final QingyuApi withoutKey = QingyuApi(
      baseUri: Uri.parse('http://127.0.0.1:18080/v1'),
      client: client,
    );
    expect(await withoutKey.health(), <String, Object?>{
      'ok': true,
      'status': 'ready',
    });
    final QingyuApi withKey = QingyuApi(
      baseUri: Uri.parse('http://127.0.0.1:18080/v1'),
      apiKey: 'key-A',
      client: client,
    );
    expect(await withKey.models(), <String>[
      'qwen-custom-current',
      'qwen3-4b-2507',
    ]);
    expect(requests.map((r) => r.url.toString()), <String>[
      'http://127.0.0.1:18080/health',
      'http://127.0.0.1:18080/v1/models',
    ]);
  });

  test('401/403/拒绝连接原样失败，不重选 provider、不改 Key 或伪造可用', () async {
    for (final int status in <int>[401, 403]) {
      var calls = 0;
      final QingyuApi api = QingyuApi(
        baseUri: Uri.parse('http://127.0.0.1:18080/v1'),
        apiKey: 'unchanged-key',
        client: MockClient((request) async {
          calls++;
          return http.Response.bytes(utf8.encode('{"error":"denied"}'), status);
        }),
      );
      await expectLater(
        api.models(),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'real HTTP error',
            allOf(contains('$status'), contains('denied')),
          ),
        ),
      );
      expect(calls, 1);
    }
    final Settings unchanged = _qingyuSettings();
    final String provider = unchanged.provider;
    final String base = unchanged.baseUrl;
    final String key = unchanged.apiKey;
    final String model = unchanged.model;
    final MockClient refused = MockClient((request) async {
      throw http.ClientException('Failed host lookup: 127.0.0.1', request.url);
    });
    final QingyuApi api = QingyuApi(baseUri: Uri.parse(base), client: refused);
    await expectLater(api.health(), throwsA(isA<http.ClientException>()));
    expect(unchanged.provider, provider);
    expect(unchanged.baseUrl, base);
    expect(unchanged.apiKey, key);
    expect(unchanged.model, model);
  });

  testWidgets('生产 non-stream 调用发送实际模型与角色并解析 UTF-8 多 choices', (tester) async {
    final state = await _mountedChat(tester);
    late http.Request captured;
    final MockClient client = MockClient((request) async {
      captured = request;
      return http.Response.bytes(
        utf8.encode(
          jsonEncode(<String, Object?>{
            'object': 'chat.completion',
            'choices': <Object>[
              <String, Object?>{
                'index': 0,
                'message': <String, String>{
                  'role': 'assistant',
                  'content': '第一段来自本机服务 🌙',
                },
              },
              <String, Object?>{
                'index': 1,
                'message': <String, String>{
                  'role': 'assistant',
                  'content': '不被拼接的其他候选',
                },
              },
            ],
          }),
        ),
        200,
        headers: const <String, String>{
          'content-type': 'application/json; charset=utf-8',
        },
      );
    });
    final String answer = (await tester.runAsync<String>(
      () => state.debugPlainChatForTesting(
        _qingyuSettings(),
        '只处理这条明确发出的文字',
        client: client,
        maxTokens: 32,
      ),
    ))!;
    expect(answer, '第一段来自本机服务 🌙');
    final Map<String, dynamic> body =
        jsonDecode(captured.body) as Map<String, dynamic>;
    expect(
      captured.url.toString(),
      'http://127.0.0.1:18080/v1/chat/completions',
    );
    expect(captured.headers['authorization'], 'Bearer synthetic-qingyu-key');
    expect(body['model'], 'qwen3-4b-2507');
    expect(body['stream'], isFalse);
    expect(body['max_tokens'], 32);
    expect(body['messages'], <Object?>[
      <String, String>{'role': 'user', 'content': '只处理这条明确发出的文字'},
    ]);
  });

  testWidgets('生产流式 generation 聚合真实 SSE delta，历史 role 顺序与 model 保持', (
    tester,
  ) async {
    final state = await _mountedChat(tester);
    late http.BaseRequest captured;
    late String capturedBody;
    String chunk(Object value) => 'data: ${jsonEncode(value)}\n\n';
    final String sse =
        '${chunk(<String, Object?>{
          'choices': <Object>[
            <String, Object?>{
              'delta': <String, String>{'content': '你好，'},
            },
          ],
        })}${chunk(<String, Object?>{
          'choices': <Object>[
            <String, Object?>{
              'delta': <String, String>{'content': '轻语只回答这次明确调用。'},
            },
          ],
        })}data: [DONE]\n\n';
    final MockClient client = MockClient.streaming((request, bodyStream) async {
      captured = request;
      capturedBody = await bodyStream.bytesToString();
      return http.StreamedResponse(
        Stream<List<int>>.fromIterable(<List<int>>[
          utf8.encode(sse.substring(0, 23)),
          utf8.encode(sse.substring(23)),
        ]),
        200,
        headers: const <String, String>{
          'content-type': 'text/event-stream; charset=utf-8',
        },
      );
    });
    final result = await tester.runAsync<dynamic>(
      () => state.debugRunAgentForTesting(
        settings: _qingyuSettings(),
        messages: <Message>[
          Message('user', '第一句'),
          Message('assistant', '旧回答'),
          Message('user', '明确要求'),
          Message('assistant', ''),
        ],
        clientFactory: () => client,
      ),
    );
    expect(result.reply, '你好，轻语只回答这次明确调用。');
    final Map<String, dynamic> body =
        jsonDecode(capturedBody) as Map<String, dynamic>;
    expect(body['model'], 'qwen3-4b-2507');
    expect(body['stream'], isTrue);
    expect(captured.headers['authorization'], 'Bearer synthetic-qingyu-key');
    final List<dynamic> sent = body['messages'] as List<dynamic>;
    final List<String> roles = sent.map((dynamic row) {
      return (row as Map)['role'].toString();
    }).toList();
    expect(roles, <String>['system', 'user', 'assistant', 'user']);
    expect(sent.last['content'], '明确要求');
  });

  testWidgets('生产流式入口也能读取服务端返回的普通 completion JSON', (tester) async {
    final state = await _mountedChat(tester);
    final MockClient client = MockClient((request) async {
      return http.Response.bytes(
        utf8.encode(
          jsonEncode(<String, Object?>{
            'choices': <Object>[
              <String, Object?>{
                'message': <String, String>{
                  'role': 'assistant',
                  'content': '非流式兼容也已解析',
                },
              },
            ],
          }),
        ),
        200,
        headers: const <String, String>{
          'content-type': 'application/json; charset=utf-8',
        },
      );
    });
    final result = await tester.runAsync<dynamic>(
      () => state.debugRunAgentForTesting(
        settings: _qingyuSettings(),
        messages: <Message>[Message('user', '测试'), Message('assistant', '')],
        clientFactory: () => client,
      ),
    );
    expect(result.reply, '非流式兼容也已解析');
  });
}
