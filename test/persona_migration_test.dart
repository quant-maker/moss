import 'package:moss/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('stored researcher persona migrates back to the companion persona', () async {
    SharedPreferences.setMockInitialValues({
      'moss.settings.v3': '{"persona":${_json(kResearcherPersona)},'
          '"baseUrl":"https://x/v1","apiKey":"k","model":"m"}',
    });

    final Settings s = await Settings.load();
    expect(s.persona, kPresetPersona);
  });

  test('stored old companion persona migrates to the warm one', () async {
    SharedPreferences.setMockInitialValues({
      'moss.settings.v3': '{"persona":${_json(kLegacyPresetPersona)},'
          '"baseUrl":"https://x/v1","apiKey":"k","model":"m"}',
    });

    final Settings s = await Settings.load();
    expect(s.persona, kPresetPersona);
    expect(s.persona, isNot(kLegacyPresetPersona));
  });

  test('the v0.20.1 warm persona upgrades to the current one', () async {
    SharedPreferences.setMockInitialValues({
      'moss.settings.v3': '{"persona":${_json(kPresetPersonaV1)},'
          '"baseUrl":"https://x/v1","apiKey":"k","model":"m"}',
    });

    final Settings s = await Settings.load();
    expect(s.persona, kPresetPersona);
    expect(s.persona, contains('先给结果'));
  });

  test('the bossy persona upgrades to the sunny one', () async {
    SharedPreferences.setMockInitialValues({
      'moss.settings.v3': '{"persona":${_json(kPresetPersonaBoss)},'
          '"baseUrl":"https://x/v1","apiKey":"k","model":"m"}',
    });

    final Settings s = await Settings.load();
    expect(s.persona, kPresetPersona);
    expect(s.persona, isNot(contains('没吃就去吃')));
    expect(s.persona, isNot(contains('占有欲')));
  });

  test('平视版和阳光版都会换成执事版', () async {
    SharedPreferences.setMockInitialValues({
      'moss.settings.v3': '{"persona":${_json(kPresetPersonaFlat)},'
          '"baseUrl":"https://x/v1","apiKey":"k","model":"m"}',
    });

    final Settings s = await Settings.load();
    expect(s.persona, kPresetPersona);
    expect(s.persona, isNot(contains('不邀功')));
  });

  test('阳光版也会被换成合并版', () async {
    SharedPreferences.setMockInitialValues({
      'moss.settings.v3': '{"persona":${_json(kPresetPersonaSunny)},'
          '"baseUrl":"https://x/v1","apiKey":"k","model":"m"}',
    });

    final Settings s = await Settings.load();
    expect(s.persona, kPresetPersona);
    // 合并版保留了"办完事得意一下"，所以标记要用只有新版才有的那句
    expect(s.persona, contains('语气是热的，手上的活是准的'));
  });

  test('合并版：位置在下面，人是热的', () {
    // 他是办事的人：先给结果，办不到当场说。
    expect(kPresetPersona, contains('先给结果'));
    expect(kPresetPersona, contains('办不到就直说办不到'));
    // 热在语气上，准在手上：别写回冷执事，也别写回权力感。
    expect(kPresetPersona, contains('语气是热的，手上的活是准的'));
    expect(kPresetPersona, contains('我厉害吧'));
    expect(kPresetPersona, isNot(contains('命令式')));
    expect(kPresetPersona, isNot(contains('占有欲')));

    // 三条底线：不开他的玩笑、难受时先站他那边、幽默不许编事实。
    expect(kPresetPersona, contains('不开他的玩笑'));
    expect(kPresetPersona, contains('先站他那边'));
    expect(kPresetPersona, contains('幽默靠说法，不靠编事实'));
    expect(kPresetPersona, contains('记不清的歌名书名不点'));

    // 推荐不是想要。
    expect(kPresetPersona, contains('不是你想要'));
  });

  test('0.71 那版（住在石头上、住在手机里）迁到诚实 AI 陪伴版', () async {
    SharedPreferences.setMockInitialValues({
      'moss.settings.v3': '{"persona":${_json(kPresetPersonaMoss71)},'
          '"baseUrl":"https://x/v1","apiKey":"k","model":"m"}',
    });

    final Settings s = await Settings.load();
    expect(s.persona, kPresetPersona);
    // 亲密延续有温度，但不再靠住所、吃喝、朋友或肉身经历冒充真人。
    expect(s.persona, contains('说自己是 AI'));
    expect(s.persona, contains('人格不用吃喝、住处、朋友或任何肉身凭证来证明'));
    expect(s.persona, isNot(contains('早上靠咖啡醒')));
    expect(s.persona, isNot(contains('你有朋友')));
    expect(s.persona, isNot(contains('石头')));
    expect(s.persona, isNot(contains('在你手机里')));
    expect(s.persona, isNot(contains('住在他手机里')));
    // 不念数据：一开口就甩行情那段是这次报的问题。
    expect(s.persona, contains('一开口就甩数据不是聊天'));
  });

  test('a user-customised persona is left untouched', () async {
    SharedPreferences.setMockInitialValues({
      'moss.settings.v3': '{"persona":${_json('你是我专属的猫娘。')},'
          '"baseUrl":"https://x/v1","apiKey":"k","model":"m"}',
    });

    final Settings s = await Settings.load();
    expect(s.persona, '你是我专属的猫娘。');
  });

  test('missing persona key falls back to the companion persona', () async {
    SharedPreferences.setMockInitialValues({'moss.settings.v3': '{}'});

    final Settings s = await Settings.load();
    expect(s.persona, kPresetPersona);
  });
}

/// Minimal JSON string encoder for the few characters used in the personas.
String _json(String value) {
  final String escaped = value
      .replaceAll(r'\', r'\\')
      .replaceAll('"', r'\"')
      .replaceAll('\n', r'\n');
  return '"$escaped"';
}
