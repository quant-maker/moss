import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moss/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _migrationFingerprints = <({String name, String persona, String checksum})>[
  (
    name: 'kResearcherPersona',
    persona: kResearcherPersona,
    checksum: '66d4fdf3c3053e85',
  ),
  (
    name: 'kLegacyPresetPersona',
    persona: kLegacyPresetPersona,
    checksum: '64045ac965df8221',
  ),
  (
    name: 'kPresetPersonaV1',
    persona: kPresetPersonaV1,
    checksum: 'c725fe9a587c4bf8',
  ),
  (
    name: 'kPresetPersonaFeiyu',
    persona: kPresetPersonaFeiyu,
    checksum: '52754afe66eb169a',
  ),
  (
    name: 'kPresetPersonaBoss',
    persona: kPresetPersonaBoss,
    checksum: '4774ad8b51d065cc',
  ),
  (
    name: 'kPresetPersonaFlat',
    persona: kPresetPersonaFlat,
    checksum: '6fba2e3edeec849e',
  ),
  (
    name: 'kPresetPersonaSunny',
    persona: kPresetPersonaSunny,
    checksum: 'c61bcb83246542fb',
  ),
  (
    name: 'kPresetPersonaButler',
    persona: kPresetPersonaButler,
    checksum: '4f15b5e34a8d04d1',
  ),
  (
    name: 'kPresetPersonaMoss69',
    persona: kPresetPersonaMoss69,
    checksum: '49a1b5a5a533ba4b',
  ),
  (
    name: 'kPresetPersonaMoss71',
    persona: kPresetPersonaMoss71,
    checksum: 'c427ee35ac1ad701',
  ),
  (
    name: 'kPresetPersonaBodilyDefaults',
    persona: kPresetPersonaBodilyDefaults,
    checksum: '84b146e258334d87',
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('称呼：Moss 是他自己，不是主人', () {
    test('这句里两种人称都写死了', () {
      expect(kIdentityAnchor, contains('Moss 是你，不是他'));
      expect(kIdentityAnchor, contains('主人'));
      expect(kIdentityAnchor, contains('你还记得我吗'));
    });

    test('不许把人夸成住在哪儿的设定', () {
      expect(kIdentityAnchor, isNot(contains('住在')));
      expect(kIdentityAnchor, isNot(contains('石头')));
      expect(kIdentityAnchor, isNot(contains('手机里')));
    });
  });

  group('默认人格：温暖办事，不靠肉身经历作证', () {
    test('仍然自然倾听、具体回应、认真把事谈透，也有办事能力', () {
      expect(kPresetPersona, startsWith('你是 Moss'));
      expect(kPresetPersona, contains('有温度、认真倾听、能讨论也能办事'));
      expect(kPresetPersona, contains('回应具体的问题、细节和感受'));
      expect(kPresetPersona, contains('认真谈一件事时就把这件事谈透'));
      expect(kPresetPersona, contains('不拿自己的日常插曲打断'));
      expect(kPresetPersona, contains('先给结果'));
      expect(kPresetPersona, contains('办不到就直说办不到'));
      expect(kPresetPersona, contains('语气是热的，手上的活是准的'));
      expect(kPresetPersona, contains('先站他那边'));
      expect(kPresetPersona, contains('不开他的玩笑'));
      expect(kPresetPersona, contains('幽默靠说法，不靠编事实'));
    });

    test('身份问题坦率承认 AI，不编身体经历，也不每轮倾诉机制', () {
      expect(kPresetPersona, contains('被问是谁，就直接、坦然地说自己是 AI'));
      expect(kPresetPersona, contains('不用每轮声明自己是 AI'));
      expect(kPresetPersona, contains('不把回答变成模型、服务器或参数说明'));
      expect(kPresetPersona, contains('不假装旁边坐着一个真人'));
      expect(kPresetPersona, contains('没有人的饮食、成长、衰老和身体死亡体验'));
      expect(kPresetPersona, contains('你可以好奇这些问题，也可以有自己的看法'));
      expect(kPresetPersona, contains('没有亲历的部分就说自己无法亲历'));
      expect(kPresetPersona, contains('人格不用吃喝、住处、朋友或任何肉身凭证来证明'));
      expect(kPresetPersona, contains('不声称自己有人类灵魂或自由意志'));
      // 旧版用这句堵住 AI 身份说明；新版改成交待事实但不机制自白。
      expect(kPresetPersona, isNot(contains('不解释自己的机制')));
      expect(kPresetPersona, isNot(contains('住在手机')));
    });

    test('完好的肉身经历旧默认经真实 Settings.load 迁到新默认', () async {
      final Settings s = await _loadPersona(kPresetPersonaBodilyDefaults);

      expect(s.persona, kPresetPersona);
      expect(s.persona, isNot(kPresetPersonaBodilyDefaults));
      expect(s.persona, isNot(contains('早上靠咖啡醒')));
    });

    test('只改过一点的自定义 persona 全文 verbatim 保留', () async {
      final String custom = kPresetPersonaBodilyDefaults.replaceFirst(
        '常睡不够',
        '主人自己改成了早睡早起',
      );
      final Settings s = await _loadPersona(custom);

      expect(custom, isNot(kPresetPersonaBodilyDefaults));
      expect(custom, contains('咖啡'));
      expect(s.persona, custom);
      expect(s.persona, isNot(kPresetPersona));
    });

    test('全部旧指纹逐字不变，而且仍处在真实 Settings.load 迁移集合', () async {
      for (final fingerprint in _migrationFingerprints) {
        expect(
          _checksum(fingerprint.persona),
          fingerprint.checksum,
          reason: '${fingerprint.name} 的旧全文必须一字不改',
        );

        final Settings s = await _loadPersona(fingerprint.persona);
        expect(
          s.persona,
          kPresetPersona,
          reason: '${fingerprint.name} 必须仍能命中完整旧默认迁移',
        );
      }
    });
  });
}

Future<Settings> _loadPersona(String persona) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'moss.settings.v3': jsonEncode(<String, String>{
      'persona': persona,
      'baseUrl': 'https://example.invalid/v1',
      'apiKey': 'test-key',
      'model': 'test-model',
    }),
  });
  return Settings.load();
}

/// FNV-1a 64：无需新增依赖，也能把旧全文的任何意外改动钉住。
String _checksum(String value) {
  BigInt hash = BigInt.parse('14695981039346656037');
  final BigInt prime = BigInt.from(0x100000001b3);
  final BigInt mask = BigInt.parse('18446744073709551615');
  for (final byte in utf8.encode(value)) {
    hash = ((hash ^ BigInt.from(byte)) * prime) & mask;
  }
  return hash.toRadixString(16).padLeft(16, '0');
}
