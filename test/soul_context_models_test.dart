import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/soul_context_models.dart';

Map<String, Object?> readableCapture({List<Object?>? nodes}) =>
    <String, Object?>{
      'ok': true,
      'granted': true,
      'capturing': true,
      'active': true,
      'capturedAt': 1700000000000,
      'expectedSession': '小周',
      'nodes': nodes ?? <Object?>[],
      'skippedInputs': 0,
      'secretsSkipped': 0,
      'truncated': false,
      'error': '',
    };

void expectParseError(Object? raw, [String? messagePart]) {
  final exception = isA<SoulContextParseException>();
  expect(
    () => SoulContextSnapshot.fromMap(raw),
    throwsA(
      messagePart == null
          ? exception
          : exception.having(
              (SoulContextParseException e) => e.message,
              'message',
              contains(messagePart),
            ),
    ),
  );
}

void main() {
  test('典型文本与附件提示保留来源字段，附件不冒充图片内容', () {
    final SoulContextSnapshot snapshot = SoulContextSnapshot.fromMap(
      readableCapture(
        nodes: <Object?>[
          <String, Object?>{
            'text': '今晚一起吃饭吗？',
            'className': 'android.widget.TextView',
            'viewId': 'cn.soulapp.android:id/message_body',
            'kind': 'text',
            'left': 25,
            'top': 410,
            'right': 590,
            'bottom': 460,
            'path': 'root/3/0/1',
          },
          <String, Object?>{
            'text': '照片',
            'className': 'android.widget.ImageView',
            'viewId': 'cn.soulapp.android:id/photo',
            'kind': 'attachment_hint',
            'path': 'root/3/1/0',
          },
        ],
      ),
    );

    expect(snapshot.isReadable, isTrue);
    expect(snapshot.nodes, hasLength(2));
    final SoulVisibleNode text = snapshot.nodes[0];
    expect(text.text, '今晚一起吃饭吗？');
    expect(text.kind, SoulVisibleNode.kindText);
    expect(text.target, 'cn.soulapp.android:id/message_body');
    expect(text.direction, SoulVisibleNode.directionUnknown);
    expect(text.bounds?.width, 565);
    expect(text.bounds?.height, 50);

    final SoulVisibleNode attachment = snapshot.nodes[1];
    expect(attachment.kind, SoulVisibleNode.kindAttachmentHint);
    expect(attachment.text, '照片');
    expect(attachment.bounds, isNull);
    expect(snapshot.source, 'soul_accessibility');
    expect(snapshot.readLimitations, contains('not decoded image content'));
  });

  test('中文 emoji NUL 和连续重复正文逐字逐节点保留', () {
    const String special = '晚饭🍜\u0000明天见';
    final SoulContextSnapshot snapshot = SoulContextSnapshot.fromMap(
      readableCapture(
        nodes: <Object?>[
          <String, Object?>{'text': '嗯嗯', 'kind': 'text', 'path': 'root/0'},
          <String, Object?>{'text': '嗯嗯', 'kind': 'text', 'path': 'root/1'},
          <String, Object?>{'text': special, 'kind': 'text', 'path': 'root/2'},
        ],
      ),
    );

    expect(snapshot.nodes.map((SoulVisibleNode e) => e.text), <String>[
      '嗯嗯',
      '嗯嗯',
      special,
    ]);
    final Object? decoded = jsonDecode(jsonEncode(snapshot.toJson()));
    final SoulContextSnapshot restored = SoulContextSnapshot.fromJson(decoded);
    expect(restored.nodes, hasLength(3));
    expect(restored.nodes[0].text, restored.nodes[1].text);
    expect(restored.nodes[0].path, isNot(restored.nodes[1].path));
    expect(restored.nodes[2].text, special);
  });

  test('未知 kind 归为 ui，方向始终如一且缺失字段有非身份 target', () {
    final SoulContextSnapshot snapshot = SoulContextSnapshot.fromMap(
      readableCapture(
        nodes: <Object?>[
          <String, Object?>{
            'text': '方向不能猜',
            'kind': 'future_native_kind',
            'className': 'android.widget.Button',
            'viewId': '',
            'path': 'root/9',
            'direction': 'outgoing',
            'isFromMe': true,
            'timestamp': 123,
          },
          <String, Object?>{'text': '只有类名', 'className': 'TextView'},
          <String, Object?>{},
        ],
      ),
    );

    expect(
      snapshot.nodes.map((SoulVisibleNode e) => e.kind),
      everyElement(SoulVisibleNode.kindUi),
    );
    expect(
      snapshot.nodes.map((SoulVisibleNode e) => e.direction),
      everyElement(SoulVisibleNode.directionUnknown),
    );
    expect(snapshot.nodes[0].target, 'root/9');
    expect(snapshot.nodes[1].target, 'TextView');
    expect(snapshot.nodes[2].target, 'unknown');
    expect(snapshot.nodes[2].text, '');
    expect(snapshot.nodes[2].bounds, isNull);
    expect(snapshot.nodes[0].toMap().containsKey('timestamp'), isFalse);
    expect(snapshot.nodes[0].toMap().containsKey('isFromMe'), isFalse);
  });

  test('矩形 Map 和列表可读，JSON 往返保留真实来源及 width height', () {
    final SoulContextSnapshot before = SoulContextSnapshot.fromMap(
      readableCapture(
        nodes: <Object?>[
          <String, Object?>{
            'text': '甲',
            'bounds': <String, Object?>{
              'left': -5,
              'top': 10,
              'right': 105,
              'bottom': 70,
            },
          },
          <String, Object?>{
            'text': '乙',
            'bounds': <Object?>[1, 2, 11, 22],
          },
        ],
      ),
    );

    final String encoded = jsonEncode(before.toMap());
    final SoulContextSnapshot after = SoulContextSnapshot.fromJson(
      jsonDecode(encoded),
    );
    expect(after.sourceVersion, 1);
    expect(after.source, 'soul_accessibility');
    expect(after.readLimitations, contains('capturedAt is the read time'));
    expect(after.capturedAt, 1700000000000);
    expect(after.nodes[0].bounds?.width, 110);
    expect(after.nodes[0].bounds?.height, 60);
    expect(after.nodes[0].bounds?.left, -5);
    expect(after.nodes[1].bounds?.width, 10);
    expect(after.nodes[1].bounds?.height, 20);
    expect(jsonEncode(after.toJson()), encoded);
  });

  test('密码和可编辑节点即使被 query 误传也丢弃并累计安全计数', () {
    final Map<String, Object?> raw = readableCapture(
      nodes: <Object?>[
        <String, Object?>{'text': '正常可见'},
        <String, Object?>{
          'text': 'QUERY_PASSWORD_NEVER_SAVE',
          'isPassword': true,
        },
        <String, Object?>{'text': 'QUERY_DRAFT_NEVER_SAVE', 'isEditable': true},
        <String, Object?>{
          'text': 'QUERY_BOTH_NEVER_SAVE',
          'isPassword': true,
          'isEditable': true,
        },
        <String, Object?>{'text': '未标记字段保留', 'isPassword': false},
      ],
    );
    raw['skippedInputs'] = 2;
    raw['secretsSkipped'] = 1;

    final SoulContextSnapshot snapshot = SoulContextSnapshot.fromMap(raw);
    expect(snapshot.nodes.map((SoulVisibleNode e) => e.text), <String>[
      '正常可见',
      '未标记字段保留',
    ]);
    expect(snapshot.skippedInputs, 5);
    expect(snapshot.secretsSkipped, 3);
    final String archive = jsonEncode(snapshot.toJson());
    expect(archive, isNot(contains('QUERY_PASSWORD_NEVER_SAVE')));
    expect(archive, isNot(contains('QUERY_DRAFT_NEVER_SAVE')));
    expect(archive, isNot(contains('QUERY_BOTH_NEVER_SAVE')));
    expect(archive, isNot(contains('isPassword')));
    expect(archive, isNot(contains('isEditable')));
    expect(
      SoulVisibleNode.fromMap(<String, Object?>{
        'text': 'never',
        'isPassword': true,
      }),
      isNull,
    );
  });

  test('普通聊天里出现密码等词不靠关键词误删', () {
    final SoulContextSnapshot snapshot = SoulContextSnapshot.fromMap(
      readableCapture(
        nodes: <Object?>[
          <String, Object?>{'text': '密码这个词可以讨论', 'kind': 'text'},
          <String, Object?>{'text': '照片里拍了什么？', 'kind': 'text'},
        ],
      ),
    );
    expect(snapshot.nodes, hasLength(2));
    expect(snapshot.skippedInputs, 0);
    expect(snapshot.secretsSkipped, 0);
  });

  test('结构错误明确拒绝，不静默捏造成空快照', () {
    final List<Object?> invalid = <Object?>[
      null,
      42,
      <Object?>[],
      <String, Object?>{'nodes': <String, Object?>{}},
      <String, Object?>{
        'nodes': <Object?>[null],
      },
      readableCapture(
        nodes: <Object?>[
          <String, Object?>{'text': '不完整', 'left': 1, 'top': 2},
        ],
      ),
      readableCapture(
        nodes: <Object?>[
          <String, Object?>{
            'text': '坏矩形',
            'bounds': <Object?>[1, 2],
          },
        ],
      ),
    ];
    for (final Object? raw in invalid) {
      expectParseError(raw);
    }
  });

  test('坏字段类型给出真实字段路径，伪造来源版本也拒绝', () {
    final List<(Object?, String)> invalid = <(Object?, String)>[
      (readableCapture()..['granted'] = 'true', 'snapshot.granted'),
      (
        readableCapture()..['capturedAt'] = '1700000000000',
        'snapshot.capturedAt',
      ),
      (readableCapture()..['skippedInputs'] = 1.5, 'snapshot.skippedInputs'),
      (readableCapture()..['secretsSkipped'] = -1, 'snapshot.secretsSkipped'),
      (
        readableCapture(
          nodes: <Object?>[
            <String, Object?>{'text': 123},
          ],
        ),
        'snapshot.nodes[0].text',
      ),
      (
        readableCapture(
          nodes: <Object?>[
            <String, Object?>{'text': 'x', 'isPassword': 'true'},
          ],
        ),
        'snapshot.nodes[0].isPassword',
      ),
      (readableCapture()..['source'] = 'imagined_endpoint', 'snapshot.source'),
      (readableCapture()..['sourceVersion'] = 1.0, 'snapshot.sourceVersion'),
      (readableCapture()..['sourceVersion'] = 2, 'snapshot.sourceVersion'),
    ];
    for (final (Object?, String) item in invalid) {
      expectParseError(item.$1, item.$2);
    }
    expectParseError(<Object?, Object?>{1: '非字符串键'});
  });

  test('granted false active false 和错误快照都不会渲染成可读', () {
    final SoulContextSnapshot denied = SoulContextSnapshot.fromMap(
      readableCapture()..['granted'] = false,
    );
    expect(denied.granted, isFalse);
    expect(denied.isReadable, isFalse);

    final SoulContextSnapshot inactive = SoulContextSnapshot.fromMap(
      readableCapture()..['active'] = false,
    );
    expect(inactive.active, isFalse);
    expect(inactive.isReadable, isFalse);

    final SoulContextSnapshot mismatch = SoulContextSnapshot.fromMap(
      readableCapture()
        ..['error'] = 'session_mismatch'
        ..['expectedSession'] = null,
    );
    expect(mismatch.error, 'session_mismatch');
    expect(mismatch.expectedSession, isNull);
    expect(mismatch.isReadable, isFalse);
    expect(mismatch.toJson()['error'], 'session_mismatch');

    final SoulContextSnapshot failed = SoulContextSnapshot.fromMap(
      readableCapture()..['ok'] = false,
    );
    expect(failed.isReadable, isFalse);
  });

  test('缺失状态和时间不默认授权；truncated 只表示证据不完整', () {
    final SoulContextSnapshot empty = SoulContextSnapshot.fromMap(
      <String, Object?>{},
    );
    expect(empty.ok, isFalse);
    expect(empty.granted, isFalse);
    expect(empty.capturing, isFalse);
    expect(empty.active, isFalse);
    expect(empty.capturedAt, isNull);
    expect(empty.expectedSession, isNull);
    expect(empty.nodes, isEmpty);
    expect(empty.isReadable, isFalse);
    expect(empty.toJson()['capturedAt'], isNull);

    final SoulContextSnapshot partial = SoulContextSnapshot.fromMap(
      readableCapture()
        ..['truncated'] = true
        ..['capturedAt'] = null,
    );
    expect(partial.truncated, isTrue);
    expect(partial.capturedAt, isNull);
    expect(partial.isReadable, isTrue, reason: '截断的证据仍可读取，但绝不能当成完整上下文');
    expect(partial.toJson()['truncated'], isTrue);
    expect(partial.toJson()['capturedAt'], isNull);
  });
}
