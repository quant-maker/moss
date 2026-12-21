import 'chat_reply_page.dart' show cleanReplyDraft;
import 'local_llm.dart';
import 'local_llm_models.dart';
import 'soul_draft_context.dart';

/// Only drafts an editable candidate on this device; it never sends it or
/// substitutes an online model when local generation is unavailable.
Future<String> composeLocalSoulDraft(
  SoulDraftContext context, {
  String instruction = '',
  LocalLlmInspection? inspectionOverride,
}) async {
  final LocalLlmInspection inspection =
      inspectionOverride ?? await LocalLlmModels.inspect();
  if (!inspection.supported) {
    throw StateError('本机起草不可用：${inspection.supportReason}');
  }
  if (!inspection.ready) {
    final String detail = inspection.problems.isNotEmpty
        ? inspection.problems.join('；')
        : '模型还没有下载完整，请先补齐';
    throw StateError('本机模型还没准备好：$detail。不会改用在线模型。');
  }
  final nativeModel = inspection.androidNativeModel;
  if (nativeModel == null || nativeModel['type'] != kLocalLlmNativeType) {
    throw StateError('这份目录不是受支持的 MNN 文字模型，不能交给原生推理接口');
  }
  final String config = inspection.nativeConfigPath ?? '';
  if (config.trim().isEmpty) throw StateError('本地模型 config.json 的路径为空');

  final String raw = await LocalLlmEngine.generate(
    configPath: config,
    messages: context.toLocalLlmMessages(instruction: instruction),
    maxNewTokens: 96,
  );
  if (RegExp(r'<\|im_(?:start|end)\|>|\[IM_(?:START|END)\]').hasMatch(raw)) {
    throw StateError('本地生成混入了对话控制标记，这条先别发；请重试或换当前模型。');
  }
  final String draft = cleanReplyDraft(raw);
  if (draft.isEmpty) throw StateError('本机模型这段没有写出可发送的话，请再试一次。');
  return draft;
}
