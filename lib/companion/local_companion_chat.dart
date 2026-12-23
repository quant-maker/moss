import 'dart:async';

import 'package:flutter/foundation.dart';

import '../device/local_llm.dart';
import '../device/local_llm_models.dart';

typedef LocalCompanionModelInspector = Future<LocalLlmInspection> Function();
typedef LocalCompanionModelGenerator =
    Future<String> Function({
      required String configPath,
      required List<LocalLlmMessage> messages,
      int maxNewTokens,
    });

/// Main-chat generation on this device. This is intentionally not a SOUL reply
/// persona and never silently delegates the user's message to an online model.
abstract final class LocalCompanionChat {
  @visibleForTesting
  static LocalCompanionModelInspector? inspectorForTesting;

  static LocalCompanionModelInspector get _inspect =>
      inspectorForTesting ?? LocalLlmModels.inspect;

  static Future<String> reply({
    required List<Map<String, dynamic>> conversation,
    LocalCompanionModelGenerator? generator,
  }) async {
    var hasUserText = false;
    var excludedCompoundMessages = 0;
    final messages = <LocalLlmMessage>[];
    for (final item in conversation) {
      final role = item['role'];
      final content = item['content'];
      if (content is! String) {
        // Old pictures must not become made-up observations in the local chat.
        excludedCompoundMessages++;
        continue;
      }
      if (content.trim().isEmpty) continue;
      if (role != 'system' && role != 'user' && role != 'assistant') {
        throw StateError('本机聊天不接受这种角色记录，不能把它编成工具或用户发言');
      }
      if (role == 'user') hasUserText = true;
      messages.add((role: role, text: content));
    }
    if (!hasUserText || messages.isEmpty) {
      throw StateError('没有新的文字可以让本机模型回答，不会改用在线模型');
    }

    final inspection = await _inspect();
    if (!inspection.supported) {
      throw StateError('主聊天的本机模型当前只支持 Android：${inspection.supportReason}');
    }
    if (inspection.model.id != qwen3_06BMnn.id) {
      throw StateError('当前主聊天只允许 Qwen3-0.6B-MNN 文字模型');
    }
    final native = inspection.androidNativeModel;
    if (!inspection.ready || native == null) {
      throw StateError(
        '先在设置 → 接口 → 本机主聊天中，亲手点「准备本机模型」。'
        '文件齐全后才可生成；这种情况不会改用在线模型。',
      );
    }
    if (native['type'] != kLocalLlmNativeType) {
      throw StateError('这份目录不是可接入主聊天的 MNN 文字模型，不能替你换到在线模型');
    }
    final config = inspection.nativeConfigPath ?? native['config'] ?? '';
    if (config.trim().isEmpty) {
      throw StateError('本机模型配置文件路径不可用，不能把这轮发给在线模型');
    }

    const offlineRule =
        '当前是手机本机 Qwen3 0.6B 纯文字对话，不是调用联网大模型。'
        '继续使用时，只能依据给出的人格、真实会话和已有记忆回答。'
        '没有联网搜索、看图、摄影、执行外部软件或联系他人的能力，'
        '不得声称本轮调用过这些工具或已经完成相应事情。'
        '缺少实时资料时直接说明，不编造新闻、人物资料、日常经历或发送结果。'
        '这段回答通常控制在两到四句自然中文，不要自称已经读了完整聊天历史。';
    // Keep the normal main-chat persona and local capability boundary together,
    // without attaching SOUL/Counterpart roles to the owner's ordinary chat.
    final systemText = messages
        .where((m) => m.role == 'system')
        .map((m) => m.text)
        .where((text) => text.trim().isNotEmpty)
        .join('\n\n');
    final request = <LocalLlmMessage>[
      (
        role: 'system',
        text:
            offlineRule +
            (systemText.isEmpty ? '' : '\n\n$systemText') +
            (excludedCompoundMessages > 0
                ? '\n其中 $excludedCompoundMessages 条图片或复合内容没有交给本机；这不代表已经理解它们。'
                : ''),
      ),
      for (final message in messages)
        if (message.role != 'system') message,
    ];
    // One system message, followed by the unchanged user/assistant sequence.

    final raw = (await (generator ?? LocalLlmEngine.generate)(
      configPath: config,
      messages: request,
      maxNewTokens: 160,
    )).trim();
    if (RegExp(r'<\|im_(?:start|end)\|>|\[IM_(?:START|END)\]').hasMatch(raw)) {
      throw StateError('本机回答混入对话控制标记，暂不显示；不会回退到在线模型');
    }
    if (raw.isEmpty) {
      throw StateError('本机模型没有返回可显示的文字；没有执行要在网上调取的结果');
    }
    return raw;
  }
}
