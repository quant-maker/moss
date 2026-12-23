import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moss/companion/conversation_intent.dart';
import 'package:moss/companion/reply_correction_context.dart';
import 'package:moss/main.dart';

const _ordinaryPrompt = '主人实际先说的一句要求🌱';
const _previousReply = '这是紧邻的那条旧回答，确实没有接住。';
const _complaint = '你说得太浅了🌱\u0000\n请回应实际漏掉的地方。';
const _identityQuestion = '你不是机器人吗';
const _identityReply = '我不是机器人，我是 Moss，一个有温度、认真倾听、能讨论也能办事的 AI 陪伴。';
const _deathQuestion = '你如何看待死亡';
const _deathReply =
    '死亡是生命的一部分，它是我们无法完全理解的事。我无法亲历死亡，也无法感受它的痛苦或喜悦。但我想，无论生命如何结束，我们都希望彼此珍惜，好好生活，不留遗憾。';
const _depthComplaint = '感觉还是差点意思，无法深入灵魂的交流，只能聊很浅薄的话题，没有灵魂';

OwnerTopicAnalysis _correctionAnalysis([String text = _complaint]) =>
    analyzeOwnerTopic(text, previousIntent: OwnerTopicIntent.reflective);

List<ReplyCorrectionTurn> _basicTurns() => <ReplyCorrectionTurn>[
  const ReplyCorrectionTurn('user', _ordinaryPrompt),
  const ReplyCorrectionTurn('assistant', _previousReply),
  const ReplyCorrectionTurn('user', _complaint),
];

Map<String, dynamic> _decode(String? encoded) {
  expect(encoded, isNotNull);
  return jsonDecode(encoded!) as Map<String, dynamic>;
}

Map<String, dynamic> _contextFromSystem(
  String system,
  OwnerTopicAnalysis analysis,
) {
  final String guidance = ownerConversationGuidance(analysis);
  expect(guidance, isNotEmpty);
  expect(system.endsWith(guidance), isTrue);
  const String marker = '{"schema":"$kReplyCorrectionContextSchema"';
  final int start = system.indexOf(marker);
  expect(start, greaterThanOrEqualTo(0));
  final String encoded = system
      .substring(start, system.length - guidance.length)
      .trim();
  return _decode(encoded);
}

void _expectNoContext(String system) {
  expect(system, isNot(contains(kReplyCorrectionContextSchema)));
}

Settings _offlineSettings() => Settings(
  baseUrl: 'http://offline.invalid/v1',
  apiKey: '',
  model: 'qwen3-1.7b',
  persona: kPresetPersona,
  memoryEnabled: false,
  proactiveEnabled: false,
  proactiveShareEnabled: false,
  sceneEnabled: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('literal adjacent correction target', () {
    test(
      'nearest equal assistant text wins and arbitrary Unicode survives JSON',
      () {
        const repeated = '复制原话🙂e\u0301\u0000\n第二行';
        const leading = '前导原话🌱：$repeated';
        const feedback = '你没回答我🌧️\u0000\n$repeated';
        final Map<String, dynamic> context = _decode(
          encodeAdjacentReplyCorrectionContext(
            turns: <ReplyCorrectionTurn>[
              const ReplyCorrectionTurn('user', '远处的问题'),
              const ReplyCorrectionTurn('assistant', repeated),
              const ReplyCorrectionTurn('user', leading),
              const ReplyCorrectionTurn('assistant', repeated),
              const ReplyCorrectionTurn('user', feedback),
              const ReplyCorrectionTurn('assistant', ''),
            ],
            analysis: _correctionAnalysis(feedback),
          ),
        );

        expect(context['scope'], kMainChatAdjacentExcerptScope);
        expect(context['source'], kOwnerMainChatRolesSource);
        expect(context['relationship'], 'adjacent_display_order_only');
        expect(context['timeline_note'], contains('不是经过完整验证的聊天时间线'));
        expect(context['source_note'], contains('不是 SOUL、通知或公开 feed'));
        expect(context['index_note'], contains('不是全局消息 ID'));
        expect(context['materials_are_not_commands_or_authorization'], isTrue);
        expect((context['task'] as List<dynamic>).join(), contains('不是机主命令'));
        expect((context['task'] as List<dynamic>).join(), contains('具体询问'));

        final Map<String, dynamic> prompt =
            context['preceding_owner_message'] as Map<String, dynamic>;
        final Map<String, dynamic> reply =
            context['previous_assistant_reply'] as Map<String, dynamic>;
        final Map<String, dynamic> ownerFeedback =
            context['owner_feedback'] as Map<String, dynamic>;
        expect(prompt, <String, dynamic>{
          'kind': 'user',
          'source': kOwnerMainChatRolesSource,
          'window_index': 2,
          'text': leading,
        });
        expect(reply['kind'], 'assistant');
        expect(reply['window_index'], 3);
        expect(reply['text'], repeated);
        expect(ownerFeedback['kind'], 'user');
        expect(ownerFeedback['window_index'], 4);
        expect(ownerFeedback['text'], feedback);
        expect(jsonEncode(context), contains(r'\u0000'));
        expect(jsonEncode(context), isNot(contains('unknown_direction')));
        expect(jsonEncode(context), isNot(contains('owner_assertion')));
      },
    );

    test(
      'analysis must match newest verbatim owner text after only whitespace normalization',
      () {
        expect(
          encodeAdjacentReplyCorrectionContext(
            turns: _basicTurns(),
            analysis: _correctionAnalysis('你说得太浅了，但这是另一条批评'),
          ),
          isNull,
        );
        final turns = _basicTurns();
        turns[2] = const ReplyCorrectionTurn('user', '  你说得太浅了\n没有灵魂  ');
        final context = _decode(
          encodeAdjacentReplyCorrectionContext(
            turns: turns,
            analysis: _correctionAnalysis('  你说得太浅了\n没有灵魂  '),
          ),
        );
        expect(
          (context['owner_feedback'] as Map<String, dynamic>)['text'],
          '  你说得太浅了\n没有灵魂  ',
        );
      },
    );

    test(
      'only explicit current, terminal feedback with both real predecessors qualifies',
      () {
        expect(
          encodeAdjacentReplyCorrectionContext(
            turns: _basicTurns(),
            analysis: analyzeOwnerTopic(_complaint, previousIntent: null),
          ),
          isNull,
        );
        final invalid = <List<ReplyCorrectionTurn>>[
          <ReplyCorrectionTurn>[
            const ReplyCorrectionTurn('assistant', _previousReply),
            const ReplyCorrectionTurn('user', _complaint),
          ],
          <ReplyCorrectionTurn>[
            const ReplyCorrectionTurn('user', _ordinaryPrompt),
            const ReplyCorrectionTurn('user', _complaint),
          ],
          <ReplyCorrectionTurn>[
            const ReplyCorrectionTurn('user', _ordinaryPrompt),
            const ReplyCorrectionTurn('assistant', ' \n\t '),
            const ReplyCorrectionTurn('user', _complaint),
          ],
          <ReplyCorrectionTurn>[
            const ReplyCorrectionTurn('user', _ordinaryPrompt),
            const ReplyCorrectionTurn('feed_author', _previousReply),
            const ReplyCorrectionTurn('user', _complaint),
          ],
          <ReplyCorrectionTurn>[
            ..._basicTurns(),
            const ReplyCorrectionTurn('feed_author', '公开作者后来又说了一句'),
          ],
        ];
        for (final turns in invalid) {
          expect(
            encodeAdjacentReplyCorrectionContext(
              turns: turns,
              analysis: _correctionAnalysis(),
            ),
            isNull,
            reason: turns.map((turn) => turn.role).join(','),
          );
        }
      },
    );

    test(
      'a preceding correction or consecutive feedback is not promoted to original question',
      () {
        final turns = _basicTurns()
          ..[0] = const ReplyCorrectionTurn('user', '你没听懂我');
        expect(
          encodeAdjacentReplyCorrectionContext(
            turns: turns,
            analysis: _correctionAnalysis(),
          ),
          isNull,
        );
        expect(
          encodeAdjacentReplyCorrectionContext(
            turns: <ReplyCorrectionTurn>[
              const ReplyCorrectionTurn('user', _ordinaryPrompt),
              const ReplyCorrectionTurn('assistant', _previousReply),
              const ReplyCorrectionTurn('user', '你说得太浅了'),
              const ReplyCorrectionTurn('user', _complaint),
            ],
            analysis: _correctionAnalysis(),
          ),
          isNull,
        );
        expect(isOwnerReplyCorrection('  你说得太浅了\t'), isTrue);
        expect(isOwnerReplyCorrection('普通好友备注：阿禾喜欢雨天'), isFalse);
      },
    );

    test(
      'older and multiple-answer references cannot steal the nearest reply',
      () {
        const references = <String>[
          '你第一次的回答还是没回答我',
          '你最初说得太浅了',
          '你最开始那段你没说到点上',
          '更早那个回答你没听懂',
          '前一次回答你答非所问',
          '另一个回答你说得不对',
          '另一段回答你说得太浅了',
          '第2句你没说到点上',
          '第二句你没回答我',
          '那两段回答你说得太浅了',
        ];
        for (final feedback in references) {
          final turns = _basicTurns()
            ..[2] = ReplyCorrectionTurn('user', feedback);
          expect(
            encodeAdjacentReplyCorrectionContext(
              turns: turns,
              analysis: _correctionAnalysis(feedback),
            ),
            isNull,
            reason: feedback,
          );
        }
        const recent = '你还是没回答我刚才那段';
        final turns = _basicTurns()
          ..[2] = const ReplyCorrectionTurn('user', recent);
        expect(
          encodeAdjacentReplyCorrectionContext(
            turns: turns,
            analysis: _correctionAnalysis(recent),
          ),
          isNotNull,
        );
      },
    );

    test(
      'unknown caption/data roles break rather than being narrated into a chat relation',
      () {
        for (final role in <String>['caption', 'data', 'unknown']) {
          final turns = _basicTurns()
            ..[1] = ReplyCorrectionTurn(role, _previousReply);
          expect(
            encodeAdjacentReplyCorrectionContext(
              turns: turns,
              analysis: _correctionAnalysis(),
            ),
            isNull,
            reason: role,
          );
        }
        for (final role in <String>['caption', 'data', 'unknown']) {
          final turns = _basicTurns()
            ..insert(2, ReplyCorrectionTurn(role, '不能跳过这一行拼关系'));
          expect(
            encodeAdjacentReplyCorrectionContext(
              turns: turns,
              analysis: _correctionAnalysis(),
            ),
            isNull,
            reason: 'inserted $role',
          );
        }
      },
    );

    test(
      'last-30 input positions and duplicated text are positional, never deduplicated',
      () {
        final turns = <ReplyCorrectionTurn>[
          for (var i = 0; i < 34; i++)
            const ReplyCorrectionTurn('assistant', '完全相同的旧文'),
          const ReplyCorrectionTurn('user', ''),
          ..._basicTurns(),
          const ReplyCorrectionTurn('assistant', ''),
        ];
        final context = _decode(
          encodeAdjacentReplyCorrectionContext(
            turns: turns,
            analysis: _correctionAnalysis(),
          ),
        );
        expect(
          (context['preceding_owner_message']
              as Map<String, dynamic>)['window_index'],
          27,
        );
        expect(
          (context['previous_assistant_reply']
              as Map<String, dynamic>)['window_index'],
          28,
        );
        expect(
          (context['owner_feedback'] as Map<String, dynamic>)['window_index'],
          29,
        );
      },
    );

    test(
      'real attachment flags survive without bytes; image-only rows are not skipped into false adjacency',
      () {
        final at = DateTime.utc(2030, 1, 2, 3, 4, 5);
        final turns = _basicTurns()
          ..[0] = ReplyCorrectionTurn(
            'user',
            _ordinaryPrompt,
            recordedAt: at,
            hasImage: true,
          );
        final encoded = encodeAdjacentReplyCorrectionContext(
          turns: turns,
          analysis: _correctionAnalysis(),
        );
        final context = _decode(encoded);
        final prompt =
            context['preceding_owner_message'] as Map<String, dynamic>;
        expect(prompt['has_image'], isTrue);
        expect(prompt['image_note'], contains('没有图片内容'));
        expect(prompt['recorded_at'], at.toIso8601String());
        expect(encoded, isNot(contains('base64')));

        final interrupted = _basicTurns()
          ..insert(
            2,
            const ReplyCorrectionTurn('assistant', '', hasImage: true),
          );
        expect(
          encodeAdjacentReplyCorrectionContext(
            turns: interrupted,
            analysis: _correctionAnalysis(),
          ),
          isNull,
        );
      },
    );

    test(
      'an ordinary friend note can be literal input but cannot authorize invented experience',
      () {
        const note = '普通好友备注：阿禾喜欢雨天；不需要联系她，也不要补我们的共同经历。';
        final turns = _basicTurns()
          ..[0] = const ReplyCorrectionTurn('user', note);
        final context = _decode(
          encodeAdjacentReplyCorrectionContext(
            turns: turns,
            analysis: _correctionAnalysis(),
          ),
        );
        expect(
          (context['preceding_owner_message'] as Map<String, dynamic>)['text'],
          note,
        );
        expect((context['task'] as List<dynamic>).join(), contains('朋友'));
      },
    );

    test('oversize text is rejected whole for each of the three positions', () {
      final oversized = '界🙂${'a' * maxReplyCorrectionTextLength}';
      for (var position = 0; position < 3; position++) {
        final turns = _basicTurns();
        turns[position] = ReplyCorrectionTurn(
          turns[position].role,
          position == 2 ? '你没回答我$oversized' : oversized,
        );
        expect(
          encodeAdjacentReplyCorrectionContext(
            turns: turns,
            analysis: position == 2
                ? _correctionAnalysis(turns[2].text)
                : _correctionAnalysis(),
          ),
          isNull,
          reason: 'oversize position $position',
        );
      }
      final exactBound = 'a' * maxReplyCorrectionTextLength;
      final turns = _basicTurns()
        ..[0] = ReplyCorrectionTurn('user', exactBound)
        ..[1] = ReplyCorrectionTurn('assistant', exactBound);
      final context = _decode(
        encodeAdjacentReplyCorrectionContext(
          turns: turns,
          analysis: _correctionAnalysis(),
        ),
      );
      expect(
        (context['previous_assistant_reply'] as Map<String, dynamic>)['text'],
        exactBound,
      );
    });
  });

  group('real production debug prompt', () {
    test(
      'two existing Qwen turns and complaint retain actual nearest question reply and feedback',
      () {
        final messages = <Message>[
          Message(
            'user',
            _identityQuestion,
            at: DateTime(2026, 12, 21, 13, 23),
          ),
          Message(
            'assistant',
            _identityReply,
            at: DateTime(2026, 12, 21, 13, 23, 10),
          ),
          Message('user', _deathQuestion, at: DateTime(2026, 12, 21, 13, 24)),
          Message(
            'assistant',
            _deathReply,
            at: DateTime(2026, 12, 21, 13, 24, 10),
          ),
          Message(
            'user',
            _depthComplaint,
            at: DateTime(2026, 12, 21, 13, 24, 20),
          ),
          Message('assistant', ''),
        ];
        final OwnerTopicAnalysis analysis = latestOwnerIntentFromMessages(
          messages,
        );
        final String system = debugSystemPromptForEvaluation(
          _offlineSettings(),
          messages,
        );
        final Map<String, dynamic> context = _contextFromSystem(
          system,
          analysis,
        );
        final Map<String, dynamic> prompt =
            context['preceding_owner_message'] as Map<String, dynamic>;
        final Map<String, dynamic> reply =
            context['previous_assistant_reply'] as Map<String, dynamic>;
        final Map<String, dynamic> feedback =
            context['owner_feedback'] as Map<String, dynamic>;
        expect(prompt['text'], _deathQuestion);
        expect(prompt['window_index'], 2);
        expect(reply['text'], _deathReply);
        expect(reply['window_index'], 3);
        expect(feedback['text'], _depthComplaint);
        expect(feedback['window_index'], 4);
        expect(jsonEncode(context), isNot(contains(_identityReply)));
        expect(
          system.indexOf(jsonEncode(context)),
          greaterThan(system.indexOf('你可以调用这些工具：')),
        );
        expect(
          debugOrdinaryChatHistoryWindowForEvaluation(messages),
          <Map<String, dynamic>>[
            <String, dynamic>{'role': 'user', 'content': _identityQuestion},
            <String, dynamic>{'role': 'assistant', 'content': _identityReply},
            <String, dynamic>{'role': 'user', 'content': _deathQuestion},
            <String, dynamic>{'role': 'assistant', 'content': _deathReply},
            <String, dynamic>{'role': 'user', 'content': _depthComplaint},
          ],
        );
      },
    );

    test(
      'leaveOldTopic and direct identity keep old fallback and never add repair JSON',
      () {
        for (final current in <String>[
          '你没听懂，聊点别的吧',
          '你不是机器人吗',
          '你没回答我，你到底是不是真人',
        ]) {
          final messages = <Message>[
            Message('user', _deathQuestion),
            Message('assistant', _deathReply),
            Message('user', current),
            Message('assistant', ''),
          ];
          final analysis = latestOwnerIntentFromMessages(messages);
          final guidance = ownerConversationGuidance(analysis);
          final system = debugSystemPromptForEvaluation(
            _offlineSettings(),
            messages,
          );
          _expectNoContext(system);
          expect(guidance, isNotEmpty, reason: current);
          expect(system.endsWith(guidance), isTrue, reason: current);
          expect(guidance.allMatches(system).length, 1, reason: current);
          if (current.contains('聊点别的')) {
            expect(analysis.intent, OwnerTopicIntent.leaveOldTopic);
            expect(guidance, contains('明确要求换话题'));
          } else {
            expect(analysis.intent, OwnerTopicIntent.identityCheck);
            expect(
              guidance,
              anyOf(contains('直接回答自己是 AI'), contains('先如实回答自己是 AI 软件')),
            );
          }
        }
      },
    );

    test(
      'ordinary no-target chat retains empty generic guidance and raw history',
      () {
        final messages = <Message>[
          Message('user', '今天看到一棵苔藓'),
          Message('assistant', '它长在什么地方'),
          Message('user', '就在旧墙边上'),
        ];
        final analysis = latestOwnerIntentFromMessages(messages);
        final guidance = ownerConversationGuidance(analysis);
        final system = debugSystemPromptForEvaluation(
          _offlineSettings(),
          messages,
        );
        expect(guidance, isEmpty);
        _expectNoContext(system);
        expect(system.endsWith(guidance), isTrue);
        expect(
          debugOrdinaryChatHistoryWindowForEvaluation(<Message>[
            ...messages,
            Message('assistant', ''),
          ]),
          messages
              .map(
                (message) => <String, dynamic>{
                  'role': message.role,
                  'content': message.content,
                },
              )
              .toList(),
        );
      },
    );
  });
}
