import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/chat_reply_page.dart' show cleanReplyDraft;
import 'package:moss/device/local_llm.dart';
import 'package:moss/device/local_llm_models.dart';
import 'package:moss/device/soul_context_models.dart';
import 'package:moss/device/soul_draft_composer.dart';
import 'package:moss/device/soul_draft_context.dart';

// Synthetic mocks only: no real SOUL capture/user, model file or native call.
const String mockModelDir = '/mock/models/llm_qwen_06';
const String mockConfigPath = '$mockModelDir/config.json';

SoulContextSnapshot mockSnapshot() => SoulContextSnapshot(
  ok: true,
  granted: true,
  capturing: true,
  active: true,
  capturedAt: 1700000000000,
  expectedSession: 'MOCK 显示名（未核实身份）',
  nodes: const <SoulVisibleNode>[
    SoulVisibleNode(text: 'MOCK 未选中的干扰原话', kind: SoulVisibleNode.kindText),
    SoulVisibleNode(text: '今晚一起去看河边的灯吗？🌙', kind: SoulVisibleNode.kindText),
    SoulVisibleNode(text: '我一般会说：好呀，慢慢来 ☕', kind: SoulVisibleNode.kindText),
    SoulVisibleNode(
      text: 'MOCK_ATTACHMENT_HINT_NOT_CONTENT',
      kind: SoulVisibleNode.kindAttachmentHint,
    ),
  ],
);

SoulDraftContext mockContext({bool withOwnerStyle = true}) =>
    SoulDraftContext.fromSnapshot(
      mockSnapshot(),
      counterpartIndex: 1,
      ownerStyleExampleIndex: withOwnerStyle ? 2 : null,
    );

LocalLlmInspection mockInspection({
  bool supported = true,
  bool ready = true,
  String supportReason = '',
  String? modelDir = mockModelDir,
  String? configPath = mockConfigPath,
  List<String> problems = const <String>[],
}) {
  return LocalLlmInspection(
    model: qwen3_06BMnn,
    supported: supported,
    supportReason: supportReason,
    modelDir: modelDir,
    configPath: configPath,
    files: const <LocalLlmFileInspection>[],
    ready: ready,
    problems: problems,
    warnings: const <String>[],
  );
}

Map<String, Object?> objectValue(Object? value) =>
    (value! as Map).cast<String, Object?>();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => LocalLlmEngine.invokerForTesting = null);

  test('端到端 capture 真实 generate 参数与中文 emoji 选中证据，仅返回清理后的候选', () async {
    const instruction = '简短自然地回应🌱，但不要替我许诺';
    const counterpart = '今晚一起去看河边的灯吗？🌙';
    const ownerStyle = '我一般会说：好呀，慢慢来 ☕';
    final calls = <String>[];
    Map<String, dynamic>? captured;
    LocalLlmEngine.invokerForTesting = (method, args) async {
      calls.add(method);
      captured = args;
      return '草稿：我先看看安排，晚点认真回复你。🌙';
    };
    try {
      final result = await composeLocalSoulDraft(
        mockContext(),
        instruction: instruction,
        inspectionOverride: mockInspection(),
      );

      expect(result, '我先看看安排，晚点认真回复你。🌙');
      expect(result, isNot(contains('草稿：')));
      expect(calls, <String>['generate']);
      expect(captured!['configPath'], mockConfigPath);
      expect(captured!['maxNewTokens'], 96);

      final messages = (captured!['messages'] as List)
          .map((message) => objectValue(message))
          .toList(growable: false);
      expect(messages, hasLength(2));
      expect(messages.map((message) => message['role']), <Object?>[
        'system',
        'user',
      ]);
      final system = messages[0]['text']! as String;
      expect(system, contains('capture visible fragment'));
      expect(system, contains('不是 full history'));
      expect(system, contains('owner_assertion'));
      expect(system, contains('不自动发送'));
      expect(system, contains('不调用工具'));

      final user = objectValue(jsonDecode(messages[1]['text']! as String));
      expect(user['task'], 'draft_one_local_reply_only');
      expect(user['owner_instruction'], instruction);
      final capture = objectValue(user['capture']);
      expect(capture['source'], SoulContextSnapshot.sourceName);
      expect(capture['scope'], SoulDraftContext.captureScope);
      expect(capture['roleSource'], 'owner_assertion');
      expect(capture['capturedAtReadTimeMs'], 1700000000000);

      final selected = objectValue(capture['counterpart']);
      expect(selected['nodeIndex'], 1);
      expect(selected['text'], counterpart);
      expect(selected['role'], 'counterpart');
      expect(selected['roleSource'], 'owner_assertion');
      expect(selected['capturedNodeDirection'], 'unknown');

      final style = objectValue(capture['ownerStyleExampleNotToResend']);
      expect(style['nodeIndex'], 2);
      expect(style['text'], ownerStyle);
      expect(style['role'], 'owner');
      expect(style['roleSource'], 'owner_assertion');
      expect(style['capturedNodeDirection'], 'unknown');

      final allText = jsonEncode(messages);
      expect(allText, contains('今晚一起去看河边的灯吗？🌙'));
      expect(allText, contains(instruction));
      expect(allText, isNot(contains('MOCK 未选中的干扰原话')));
      expect(allText, isNot(contains('MOCK_ATTACHMENT_HINT_NOT_CONTENT')));
      expect(allText, isNot(contains('originalMessageTime')));
      expect(allText, isNot(contains('messageAuthoredAt')));
      expect(allText, isNot(contains('sentAt')));
    } finally {
      LocalLlmEngine.invokerForTesting = null;
    }
  });

  test('Markdown 与可选草稿包装复用 cleanReplyDraft 且不裁掉内部换行', () async {
    const cases = <String, String>{
      '```text\n草稿：第一行保留 🌿\n第二行也保留\n```': '第一行保留 🌿\n第二行也保留',
      '草稿：只去掉这一处包装': '只去掉这一处包装',
      '"完整保留里面的话 📌"': '完整保留里面的话 📌',
      '没有包装的正文原样保留': '没有包装的正文原样保留',
    };
    var index = 0;
    LocalLlmEngine.invokerForTesting = (method, args) async {
      expect(method, 'generate');
      return cases.keys.elementAt(index++);
    };
    try {
      for (final entry in cases.entries) {
        final actual = await composeLocalSoulDraft(
          mockContext(withOwnerStyle: false),
          inspectionOverride: mockInspection(),
        );
        expect(actual, entry.value);
        expect(actual, cleanReplyDraft(entry.key));
      }
      expect(index, cases.length);
    } finally {
      LocalLlmEngine.invokerForTesting = null;
    }
  });

  test('两种控制 token 泄漏都在 clean 之前被拦截', () async {
    const outputs = <String>[
      '<|im_start|>assistant\n这是泄漏正文<|im_end|>',
      '[IM_START]assistant\n另一条泄漏[IM_END]',
    ];
    var index = 0;
    LocalLlmEngine.invokerForTesting = (_, _) async => outputs[index++];
    try {
      for (var i = 0; i < outputs.length; i++) {
        await expectLater(
          composeLocalSoulDraft(
            mockContext(),
            inspectionOverride: mockInspection(),
          ),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              contains('控制标记'),
            ),
          ),
        );
      }
      expect(index, outputs.length);
    } finally {
      LocalLlmEngine.invokerForTesting = null;
    }
  });

  test('null、空、纯空白及清理后为空的结果都不能冒充可靠草稿', () async {
    final outputs = <Object?>[null, '', ' \n\t ', '草稿：', '```text\n\n```'];
    var index = 0;
    LocalLlmEngine.invokerForTesting = (_, _) async => outputs[index++];
    try {
      for (var i = 0; i < outputs.length; i++) {
        await expectLater(
          composeLocalSoulDraft(
            mockContext(),
            inspectionOverride: mockInspection(),
          ),
          throwsStateError,
        );
      }
      expect(index, outputs.length);
    } finally {
      LocalLlmEngine.invokerForTesting = null;
    }
  });

  test('未支持、未就绪、空 config 与缺 native 描述均不触发生成或云回退', () async {
    final inspections = <LocalLlmInspection>[
      mockInspection(
        supported: false,
        ready: false,
        supportReason: 'MOCK 浏览器不支持',
      ),
      mockInspection(ready: false, problems: const ['MOCK 权重未准备完整']),
      mockInspection(configPath: ''),
      mockInspection(configPath: ' \t '),
      mockInspection(modelDir: null),
    ];
    var generateCalls = 0;
    LocalLlmEngine.invokerForTesting = (_, _) async {
      generateCalls++;
      return '不应被伪造的正文';
    };
    try {
      final errors = <StateError>[];
      for (final inspection in inspections) {
        try {
          await composeLocalSoulDraft(
            mockContext(),
            inspectionOverride: inspection,
          );
          fail('不可用 fixture 不应返回成功正文');
        } on StateError catch (error) {
          errors.add(error);
        }
      }
      expect(generateCalls, 0);
      expect(errors[0].message, contains('MOCK 浏览器不支持'));
      expect(errors[1].message, contains('不会改用在线模型'));
      expect(errors[2].message, contains('config.json'));
      expect(errors[3].message, contains('config.json'));
      expect(errors[4].message, contains('MNN'));
    } finally {
      LocalLlmEngine.invokerForTesting = null;
    }
  });

  test('missing native lib 异常保持本机失败而不是伪造成功正文', () async {
    var calls = 0;
    LocalLlmEngine.invokerForTesting = (method, args) async {
      calls++;
      expect(method, 'generate');
      throw PlatformException(
        code: 'missing_native_lib',
        message: 'MOCK dlopen failed: libmnn_mock.so not found',
      );
    };
    try {
      await expectLater(
        composeLocalSoulDraft(
          mockContext(),
          inspectionOverride: mockInspection(),
        ),
        throwsA(
          isA<StateError>()
              .having((error) => error.message, 'message', contains('本机起草失败'))
              .having(
                (error) => error.message,
                'native cause',
                contains('libmnn_mock.so'),
              ),
        ),
      );
      expect(calls, 1);
    } finally {
      LocalLlmEngine.invokerForTesting = null;
    }
  });

  test('engine 使用者错误原样透传而不伪造成功', () async {
    final failure = StateError('MOCK 使用者错误：请求被拒绝');
    LocalLlmEngine.invokerForTesting = (_, _) async => throw failure;
    try {
      await expectLater(
        composeLocalSoulDraft(
          mockContext(),
          inspectionOverride: mockInspection(),
        ),
        throwsA(same(failure)),
      );
    } finally {
      LocalLlmEngine.invokerForTesting = null;
    }
  });

  test('attachment_hint 即使文本非空也不能被选中进入模型调用', () async {
    final snapshot = SoulContextSnapshot(
      ok: true,
      granted: true,
      capturing: true,
      active: true,
      capturedAt: 1700000000000,
      expectedSession: 'MOCK 附件选择',
      nodes: const <SoulVisibleNode>[
        SoulVisibleNode(
          text: 'MOCK 附件提示并非真实图片内容',
          kind: SoulVisibleNode.kindAttachmentHint,
        ),
        SoulVisibleNode(text: 'MOCK 另一条正常文字', kind: SoulVisibleNode.kindText),
      ],
    );
    var calls = 0;
    LocalLlmEngine.invokerForTesting = (_, _) async {
      calls++;
      return '不应生成';
    };
    try {
      await expectLater(() async {
        final context = SoulDraftContext.fromSnapshot(
          snapshot,
          counterpartIndex: 0,
        );
        await composeLocalSoulDraft(
          context,
          inspectionOverride: mockInspection(),
        );
      }(), throwsA(isA<SoulDraftContextException>()));
      expect(calls, 0);
    } finally {
      LocalLlmEngine.invokerForTesting = null;
    }
  });
}
