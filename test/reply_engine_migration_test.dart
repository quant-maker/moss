import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/reply_engine_preference.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('missing/new key 默认为仅有 online；明确接受后保存 online', () async {
    expect(await ReplyEnginePreference.read(), ReplyEngineKind.online);
    await ReplyEnginePreference.write(ReplyEngineKind.online);
    expect(await ReplyEnginePreference.read(), ReplyEngineKind.online);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(ReplyEnginePreference.key), 'online');
    expect(
      () => ReplyEnginePreference.write(ReplyEngineKind.legacyMnnRemoved),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'removed',
          kMnnRemovedMessage,
        ),
      ),
    );
  });

  test('旧 local_mnn 解码为隔离墓碑，不自动重写为 online 或 Qingyu', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      ReplyEnginePreference.key: 'local_mnn',
      'moss.reply.unrelated-private-token': 'preserved',
    });
    expect(
      await ReplyEnginePreference.read(),
      ReplyEngineKind.legacyMnnRemoved,
    );
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(ReplyEnginePreference.key), 'local_mnn');
    expect(prefs.getString('moss.reply.unrelated-private-token'), 'preserved');

    await ReplyEnginePreference.write(ReplyEngineKind.online);
    expect(prefs.getString(ReplyEnginePreference.key), 'online');
    expect(prefs.getString('moss.reply.unrelated-private-token'), 'preserved');
  });

  test('unknown 原样报错，既不成为 online 也不触发静默模型调用', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      ReplyEnginePreference.key: 'local_model_but_not_a_supported_name',
    });
    await expectLater(
      ReplyEnginePreference.read(),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'unknown-preserved',
          allOf(
            contains('local_model_but_not_a_supported_name'),
            contains('不会'),
          ),
        ),
      ),
    );
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString(ReplyEnginePreference.key),
      'local_model_but_not_a_supported_name',
    );
  });
}
