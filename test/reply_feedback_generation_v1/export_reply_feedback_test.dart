import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moss/companion/conversation_intent.dart';
import 'package:moss/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final exportPath = Platform.environment['MOSS_REPLY_FEEDBACK_OUT'] ?? '';
  test(
    'export actual current prompt for owner criticism after two real local turns',
    () {
      final smoke =
          jsonDecode(
                File(
                  '../tmp/meaningful_dialogue_eval/conversation_smoke_v3/status.json',
                ).readAsStringSync(encoding: utf8),
              )
              as Map<String, dynamic>;
      final turns = smoke['questions'] as List<dynamic>;
      const criticism = '感觉还是差点意思，无法深入灵魂的交流，只能聊很浅薄的话题，没有灵魂';
      String text(int index, String key) => turns[index][key] as String;
      final messages = <Message>[
        Message(
          'user',
          text(0, 'question'),
          at: DateTime(2026, 12, 21, 13, 23),
        ),
        Message(
          'assistant',
          text(0, 'response'),
          at: DateTime(2026, 12, 21, 13, 23, 10),
        ),
        Message(
          'user',
          text(1, 'question'),
          at: DateTime(2026, 12, 21, 13, 24),
        ),
        Message(
          'assistant',
          text(1, 'response'),
          at: DateTime(2026, 12, 21, 13, 24, 10),
        ),
        Message('user', criticism, at: DateTime(2026, 12, 21, 13, 24, 20)),
      ];
      final settings = Settings(
        baseUrl: 'http://offline.invalid/v1',
        apiKey: '',
        model: 'qwen3-1.7b',
        persona: kPresetPersona,
        memoryEnabled: false,
        proactiveEnabled: false,
        proactiveShareEnabled: false,
        sceneEnabled: false,
      );
      final analysis = latestOwnerIntentFromMessages(messages);
      final guidance = ownerConversationGuidance(analysis);
      final system = debugSystemPromptForEvaluation(settings, messages);
      expect(analysis.intent, OwnerTopicIntent.reflective);
      expect(analysis.isReplyCorrection, isTrue);
      expect(guidance, isNotEmpty);
      expect(system.endsWith(guidance), isTrue);
      expect(guidance.allMatches(system).length, 1);
      expect(system, startsWith(kPresetPersona));
      final outgoingHistory = debugOrdinaryChatHistoryWindowForEvaluation(
        <Message>[...messages, Message('assistant', '')],
      );
      expect(outgoingHistory, hasLength(messages.length));
      for (var i = 0; i < messages.length; i++) {
        expect(outgoingHistory[i], <String, dynamic>{
          'role': messages[i].role,
          'content': messages[i].content,
        });
      }
      final out = Platform.environment['MOSS_REPLY_FEEDBACK_OUT'] ?? '';
      if (out.isEmpty) {
        throw StateError('MOSS_REPLY_FEEDBACK_OUT required');
      }
      final target = File(out);
      if (target.existsSync()) {
        throw StateError('Refusing to overwrite export: $out');
      }
      target.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'case_id': 'current_owner_depth_complaint_after_actual_turns',
          'persona_variant': 'current_default',
          'owner_question': criticism,
          'question_source':
              'owner directly supplied criticism for this evaluation',
          'owner_intent': analysis.intent.name,
          'is_reply_correction': analysis.isReplyCorrection,
          'system_prompt': system,
          'correction_guidance_from_ownerConversationGuidance': guidance,
          'provided_messages': messages
              .map(
                (m) => {
                  'role': m.role,
                  'content': m.content,
                  'recorded_at': m.at.toIso8601String(),
                },
              )
              .toList(),
          'outgoing_history_messages': outgoingHistory,
          'history_source':
              'conversation_smoke_v3/status.json questions[0:2] question/response verbatim; third prior turn excluded',
          'timestamp_source':
              'Fixed synthetic fixture ordering times only; not observed owner/SOUL/message-source timestamps.',
          'export_method':
              'debugSystemPromptForEvaluation(current Settings(kPresetPersona, offline/non-memory), supplied messages)',
          'scope':
              'Current production export with public/synthetic evaluation history; not Android MNN or live-phone per-turn messages.',
        }),
        encoding: utf8,
      );
    },
    skip: exportPath.isEmpty
        ? 'Only an explicitly supplied fresh export path runs this export'
        : false,
  );
}
