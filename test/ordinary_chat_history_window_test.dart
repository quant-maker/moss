import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moss/main.dart'
    show Message, debugOrdinaryChatHistoryWindowForEvaluation;

// Pure in-memory inputs only: these tests inspect request-history data, not
// stored conversations, notifications, SOUL, MNN/OPPO generation, or depth.
void main() {
  test('roles and literal text survive inside the recent-message window', () {
    const question = '你怎么理解死亡？';
    const previousBadResponse = '死亡是生命的一部分…珍惜…不留遗憾';
    const ownerCorrection = '别用“珍惜”绕开，直接回应我刚才说的话。';
    final longUnicodeText =
        '${List<String>.filled(900, '界🙂e\u0301').join()}\nNUL:\u0000END';
    expect(longUnicodeText.length, greaterThan(4000));

    final window = debugOrdinaryChatHistoryWindowForEvaluation(<Message>[
      Message('user', question),
      Message('assistant', previousBadResponse),
      Message('user', ownerCorrection),
      Message('user', longUnicodeText),
    ]);

    expect(window, <Map<String, dynamic>>[
      <String, dynamic>{'role': 'user', 'content': question},
      <String, dynamic>{'role': 'assistant', 'content': previousBadResponse},
      <String, dynamic>{'role': 'user', 'content': ownerCorrection},
      <String, dynamic>{'role': 'user', 'content': longUnicodeText},
    ]);
    expect(jsonDecode(jsonEncode(window)), window);
  });

  test('only the last 30 nonempty supplied messages enter the window', () {
    const staleSummary = 'STALE-SUMMARY-NOT-A-CURRENT-MESSAGE';
    const staleCustomerLabel = 'STALE-CUSTOMER-LABEL-NOT-A-CURRENT-MESSAGE';
    final messages = <Message>[
      Message('summary', staleSummary),
      Message('customer', staleCustomerLabel),
    ];
    for (var i = 0; i < 34; i++) {
      if (i == 3) messages.add(Message('user', ''));
      if (i == 4) messages.add(Message('assistant', '  \n\t  '));
      messages.add(Message(i.isEven ? 'user' : 'assistant', 'current-$i'));
    }

    final window = debugOrdinaryChatHistoryWindowForEvaluation(messages);

    expect(window, hasLength(30));
    expect(window, <Map<String, dynamic>>[
      for (var i = 4; i < 34; i++)
        <String, dynamic>{
          'role': i.isEven ? 'user' : 'assistant',
          'content': 'current-$i',
        },
    ]);
    final encoded = jsonEncode(window);
    expect(encoded, isNot(contains(staleSummary)));
    expect(encoded, isNot(contains(staleCustomerLabel)));
  });
}
