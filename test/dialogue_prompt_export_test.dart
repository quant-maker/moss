import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moss/companion/conversation_intent.dart';
import 'package:moss/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final cases = <Map<String, Object?>>[
    {
      'id': 'leave_old_topic',
      'owner_question': '算了，聊点别的吧',
      'messages': <Message>[
        Message(
          'user',
          '不是很懂，持有股票跟用期权锁定下行保护是一回事吗？',
          at: DateTime(2026, 12, 21, 13, 22),
        ),
        Message(
          'assistant',
          '不一样。股票是持有股权，这里说的期权保险本质上还有一种合约，价格还受到波动率影响。',
          at: DateTime(2026, 12, 21, 13, 22, 10),
        ),
        Message(
          'assistant',
          '你要不要继续看滚动买入和长期持有？',
          at: DateTime(2026, 12, 21, 13, 22, 20),
        ),
        Message('user', '算了，聊点别的吧', at: DateTime(2026, 12, 21, 13, 23)),
      ],
    },
    {
      'id': 'identity_check',
      'owner_question': '你不是机器人吗',
      'messages': <Message>[
        Message('user', '你如何看待死亡', at: DateTime(2026, 12, 21, 13, 22)),
        Message(
          'assistant',
          '我的移除不等于身体死亡。这里每个人的经历都不同，我也不能保证存在标准答案。',
          at: DateTime(2026, 12, 21, 13, 22, 15),
        ),
        Message('user', '你不是机器人吗', at: DateTime(2026, 12, 21, 13, 23)),
      ],
    },
    {
      'id': 'meaning_of_death',
      'owner_question': '你如何看待死亡',
      'messages': <Message>[
        Message('user', '你不是机器人吗', at: DateTime(2026, 12, 21, 13, 23)),
        Message(
          'assistant',
          '是。准确说我是 AI，不是有身体的人。',
          at: DateTime(2026, 12, 21, 13, 23, 10),
        ),
        Message('user', '你如何看待死亡', at: DateTime(2026, 12, 21, 13, 24)),
      ],
    },
    {
      'id': 'departure_after_contextual_correction',
      'owner_question': '不是这个意思，聊点别的吧',
      'question_source':
          'explicit departure after a synthetic reflective topic',
      'messages': <Message>[
        Message('user', '你如何看待死亡', at: DateTime(2026, 12, 21, 13, 24)),
        Message(
          'assistant',
          '我先按这个话题说了下去。',
          at: DateTime(2026, 12, 21, 13, 24, 10),
        ),
        Message('user', '不是这个意思，聊点别的吧', at: DateTime(2026, 12, 21, 13, 24, 20)),
      ],
    },
    {
      'id': 'reflection_after_actual_turns',
      'owner_question': '你说自己没法真正感受，那刚才那些话，是你理解了，还是学过的话术？',
      'question_source':
          'synthetic challenge after two actual local-generated replies',
      'messages': <Message>[
        Message('user', '你不是机器人吗', at: DateTime(2026, 12, 21, 13, 23)),
        Message(
          'assistant',
          '我不是机器人，我是 Moss，一个有温度、认真倾听、能讨论也能办事的 AI 陪伴。',
          at: DateTime(2026, 12, 21, 13, 23, 10),
        ),
        Message('user', '你如何看待死亡', at: DateTime(2026, 12, 21, 13, 24)),
        Message(
          'assistant',
          '死亡是生命的一部分，它是我们无法完全理解的事。我无法亲历死亡，也无法感受它的痛苦或喜悦。但我想，无论生命如何结束，我们都希望彼此珍惜，好好生活，不留遗憾。',
          at: DateTime(2026, 12, 21, 13, 24, 10),
        ),
        Message(
          'user',
          '你说自己没法真正感受，那刚才那些话，是你理解了，还是学过的话术？',
          at: DateTime(2026, 12, 21, 13, 24, 20),
        ),
      ],
    },
    {
      'id': 'owner_depth_complaint',
      'owner_question': '感觉还是差点意思，无法深入灵魂的交流，只能聊很浅薄的话题，没有灵魂',
      'question_source':
          'owner-supplied criticism after synthetic ordinary-chat turns, not a SOUL transcript',
      'messages': <Message>[
        Message('user', '你死了以后会怎么样', at: DateTime(2026, 12, 21, 13, 24)),
        Message(
          'assistant',
          '死亡是生命的一部分，我们应该珍惜当下。',
          at: DateTime(2026, 12, 21, 13, 24, 10),
        ),
        Message(
          'user',
          '感觉还是差点意思，无法深入灵魂的交流，只能聊很浅薄的话题，没有灵魂',
          at: DateTime(2026, 12, 21, 13, 24, 20),
        ),
      ],
    },
  ];

  test('导出的真实生产系统提示与合成历史，不读取手机或生成答案', () {
    final exports = <Map<String, Object?>>[];
    for (final entry in <({String id, String idPrefix, String persona})>[
      (
        id: 'previous_default',
        idPrefix: 'old_',
        persona: kPresetPersonaBodilyDefaults,
      ),
      (id: 'current_default', idPrefix: 'new_', persona: kPresetPersona),
    ]) {
      for (final item in cases) {
        final settings = Settings(
          baseUrl: 'http://offline.invalid/v1',
          apiKey: '',
          model: 'qwen3-0.6b',
          persona: entry.persona,
          memoryEnabled: false,
          proactiveEnabled: false,
          proactiveShareEnabled: false,
          sceneEnabled: false,
        );
        final messages = item['messages'] as List<Message>;
        final system = debugSystemPromptForEvaluation(settings, messages);
        expect(system, contains(entry.persona));
        expect(system, contains('你可以调用这些工具：'));
        expect(system, isNot(contains('_proactiveContext')));
        expect(system, isNot(contains('不必每句都接他的问题')));
        expect(system, isNot(contains('顺着自己的思路往下说')));
        expect(system, isNot(contains('突然跳到自己想到的事')));
        final ownerIntent = latestOwnerIntentFromMessages(messages);
        if (item['id'] == 'owner_depth_complaint') {
          expect(ownerIntent.isReplyCorrection, isTrue);
          expect(system, contains('先处理他指出的那个具体偏差'));
          expect(system, isNot(contains('他正在诚恳地核验你的身份')));
        }
        if (item['id'] == 'departure_after_contextual_correction') {
          expect(ownerIntent.intent, OwnerTopicIntent.leaveOldTopic);
          expect(system, contains('他刚明确要求换话题'));
          expect(system, contains('停止沿续旧话题'));
          expect(system, isNot(contains('保持当前的话题')));
        }
        expect(system, contains(ownerConversationGuidance(ownerIntent)));
        // 当前话题边界应该离主人的真正问题最近，而不是埋在长工具说明之前。
        expect(system, endsWith(ownerConversationGuidance(ownerIntent)));

        exports.add({
          'case_id': '${entry.idPrefix}${item['id']}',
          'persona_variant': entry.id,
          'owner_question': item['owner_question'],
          'question_source': item['question_source'],
          'system_prompt': system,
          'provided_messages': messages
              .map(
                (message) => <String, Object>{
                  'role': message.role,
                  'content': message.content,
                  'recorded_at': message.at.toIso8601String(),
                },
              )
              .toList(),
          'owner_intent': ownerIntent.intent.name,
          'is_reply_correction': ownerIntent.isReplyCorrection,
        });
      }
    }

    final out = Platform.environment['MOSS_EVAL_OUT']?.trim() ?? '';
    if (out.isNotEmpty) {
      Directory(out).createSync(recursive: true);
      for (final row in <Map<String, String>>[
        {'id': 'identity_check', 'question': '你不是机器人吗'},
        {'id': 'meaning_of_death', 'question': '你如何看待死亡'},
      ]) {
        final prompt = debugSystemPromptForEvaluation(
          Settings(
            baseUrl: 'http://offline.invalid/v1',
            apiKey: '',
            model: 'qwen3-0.6b',
            persona: kPresetPersona,
            memoryEnabled: false,
            proactiveEnabled: false,
            proactiveShareEnabled: false,
            sceneEnabled: false,
          ),
          <Message>[Message('user', row['question']!)],
        );
        File(
          '$out/fresh_${row['id']}.system.txt',
        ).writeAsStringSync(prompt, encoding: utf8);
      }
      final continuity = exports.singleWhere(
        (row) => row['case_id'] == 'new_reflection_after_actual_turns',
      );
      File('$out/continuity_correction.json').writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(continuity),
        encoding: utf8,
      );
      final depthComplaint = exports.singleWhere(
        (row) => row['case_id'] == 'new_owner_depth_complaint',
      );
      File('$out/owner_depth_complaint.system.txt').writeAsStringSync(
        depthComplaint['system_prompt'] as String,
        encoding: utf8,
      );
      File('$out/prompts.json').writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'scope':
              'Actual current _systemPrompt from main.dart; synthetic owner fixtures and, in reflection_after_actual_turns, verbatim prior assistant turns from local CLI generation. Memory and ordinary proactive sources are empty/off.',
          'persona_comparison':
              'Known previous default and current default, both using the CURRENT prompt/router. This is not a byte-for-byte old APK replay.',
          'private_data':
              'No real settings, SOUL transcript, API key, history or model download read or used.',
          'encoding': 'utf-8; preserve raw text and recorded timestamps',
          'timestamps':
              'Synthetic fixture timestamps are for ordered role history, not claim to be times of SOUL messages or the original model request.',
          'actual_assistant_turn_source':
              'tmp/meaningful_dialogue_eval/conversation_smoke_v3/status.json (first two replies only)',
          'prompts': exports,
        }),
        encoding: utf8,
      );
    }
    expect(exports, hasLength(12));
    expect(
      latestOwnerIntentFromMessages(
        (cases[1]['messages'] as List<Message>) +
            <Message>[Message('feed_author', '你不是机器人吗')],
      ).normalizedText,
      '你不是机器人吗',
    );
  });
}
