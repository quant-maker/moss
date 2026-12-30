import 'soul_draft_context.dart';

/// Pure prompt assembly only. The caller explicitly supplies the already
/// selected OpenAI-compatible API. No native inference or fallback lives here.
String soulDraftPrompt(SoulDraftContext context, {String instruction = ''}) {
  final List<SoulDraftMessage> messages = context.toDraftMessages(
    instruction: instruction,
  );
  return messages.map((SoulDraftMessage message) => message.text).join('\n\n');
}
