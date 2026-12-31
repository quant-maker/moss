import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moss/main.dart';
import 'package:moss/voice/asr_audio.dart';
import 'package:moss/voice/asr_models.dart';
import 'package:moss/voice/local_asr_io.dart' as native;
import 'package:moss/voice/local_asr_web.dart' as web;
import 'package:moss/voice/tiny_asr_download.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _wav({int rate = 16000, int channels = 1}) {
  final bytes = Uint8List(50);
  final view = ByteData.sublistView(bytes);
  void tag(int at, String s) => bytes.setRange(at, at + 4, ascii.encode(s));
  tag(0, 'RIFF');
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  tag(36, 'data');
  view.setUint32(4, 42, Endian.little);
  view.setUint32(16, 16, Endian.little);
  view.setUint16(20, 1, Endian.little);
  view.setUint16(22, channels, Endian.little);
  view.setUint32(24, rate, Endian.little);
  view.setUint32(28, rate * 2, Endian.little);
  view.setUint16(32, 2, Endian.little);
  view.setUint16(34, 16, Endian.little);
  view.setUint32(40, 6, Endian.little);
  view.setInt16(44, -32768, Endian.little);
  view.setInt16(46, 0, Endian.little);
  view.setInt16(48, 16384, Endian.little);
  return bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Dolphin 仅迁移为 TinyASR；Web/手机菜单与实际下载体积一致', () {
    expect(normalizeAsrModel('dolphin'), 'tinyasr');
    expect(normalizeAsrModel('unknown'), 'tinyasr');
    expect(normalizeAsrModel('sensevoice'), 'sensevoice');
    expect(native.LocalAsrImpl.models, web.LocalAsrImpl.models);
    expect(native.LocalAsrImpl.models, isNot(contains('dolphin')));
    expect(native.LocalAsrImpl.downloadBytes('tinyasr'), 39185289);
    expect(
      kTinyAsrFiles.fold<int>(0, (sum, f) => sum + f.installedBytes),
      52056506,
    );
  });

  test('旧离线设置重启后迁移，在线厂商和 Key 保持原样', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'moss.settings.v3': jsonEncode(<String, dynamic>{
        'asrLocalModel': 'dolphin',
        'asrPreset': 'local',
        'apiKey': 'synthetic-chat',
        'asrApiKey': 'synthetic-asr',
        'baseUrl': 'https://synthetic.invalid/v1',
      }),
    });
    final settings = await Settings.load();
    expect(settings.asrLocalModel, 'tinyasr');
    expect(settings.asrPreset, 'local');
    expect(settings.asrApiKey, 'synthetic-asr');
    expect(settings.apiKey, 'synthetic-chat');
    await settings.save();
    expect((await Settings.load()).asrLocalModel, 'tinyasr');
  });

  test('测试不探插件或创建真实模型目录；Web 不伪造本机识别', () async {
    expect(await (await native.LocalAsrImpl.create()).ready, isFalse);
    expect(await (await web.LocalAsrImpl.create()).ready, isFalse);
    expect(
      await (await web.LocalAsrImpl.create()).transcribe('missing'),
      isNull,
    );
  });

  test('PCM16 解码保留符号；错误采样率/声道/截断拒绝', () {
    expect(decodeAsrWav(_wav()), <double>[-1, 0, 0.5]);
    expect(() => decodeAsrWav(_wav(rate: 48000)), throwsFormatException);
    expect(() => decodeAsrWav(_wav(channels: 2)), throwsFormatException);
    expect(
      () => decodeAsrWav(Uint8List.sublistView(_wav(), 0, 49)),
      throwsFormatException,
    );
    expect(() => decodeAsrWav(Uint8List(80)), throwsFormatException);
  });

  test('中文 join 与英文空格正确，重复词不被去重', () {
    expect(
      tinyAsrWordsText(<String>[
        '[{"text":"你"},{"text":"好","join":true},{"text":"，","join":true}]',
        '[{"text":"Moss"},{"text":"Moss"},{"text":"。","join":true}]',
      ]),
      '你好， Moss Moss。',
    );
    expect(() => tinyAsrWordsText(<String>['{}']), throwsFormatException);
    expect(() => tinyAsrWordsText(<String>['[1]']), throwsFormatException);
  });

  group('原子下载（只用 MockClient 与临时目录）', () {
    late Directory directory;
    late List<int> raw;
    late List<int> archive;
    late TinyAsrModelFile spec;
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('moss_tinyasr_test_');
      raw = utf8.encode('synthetic-model-bytes');
      archive = gzip.encode(raw);
      spec = TinyAsrModelFile(
        name: 'fixture.tzf',
        downloadBytes: archive.length,
        installedBytes: raw.length,
        downloadSha256: sha256.convert(archive).toString(),
        installedSha256: sha256.convert(raw).toString(),
      );
    });
    tearDown(() async {
      await directory.delete(recursive: true);
    });

    test('首条线路坏数据后换线，校验完成才提交 ready', () async {
      var calls = 0;
      final progress = <double>[];
      final client = MockClient((request) async {
        calls++;
        expect(
          await tinyAsrFilesReady(directory, files: <TinyAsrModelFile>[spec]),
          isFalse,
        );
        return http.Response.bytes(
          calls == 1 ? List<int>.filled(archive.length, 1) : archive,
          200,
        );
      });
      await installTinyAsr(
        directory,
        files: <TinyAsrModelFile>[spec],
        client: client,
        onProgress: progress.add,
      );
      expect(calls, 2);
      expect(await File('${directory.path}/fixture.tzf').readAsBytes(), raw);
      expect(
        await tinyAsrFilesReady(directory, files: <TinyAsrModelFile>[spec]),
        isTrue,
      );
      expect(progress.last, 1);
      expect(
        await directory.list().any((f) => f.path.endsWith('.part')),
        isFalse,
      );
      client.close();
    });

    test('全部断流不留下 ready 或半个模型，错误列出每条线路', () async {
      final client = MockClient(
        (_) async => http.Response.bytes(archive.take(4).toList(), 200),
      );
      await expectLater(
        installTinyAsr(
          directory,
          files: <TinyAsrModelFile>[spec],
          client: client,
        ),
        throwsA(
          predicate(
            (e) =>
                '$e'.contains('hf-mirror.com') &&
                '$e'.contains('huggingface.co') &&
                '$e'.contains('SHA-256'),
          ),
        ),
      );
      expect(
        await tinyAsrFilesReady(directory, files: <TinyAsrModelFile>[spec]),
        isFalse,
      );
      expect(await directory.list().toList(), isEmpty);
      client.close();
    });

    test('已有 marker 但缺文件或长度不对仍是未就绪', () async {
      await File('${directory.path}/$kTinyAsrReadyFile').writeAsString(
        jsonEncode(<String, String>{'revision': kTinyAsrRevision}),
      );
      expect(
        await tinyAsrFilesReady(directory, files: <TinyAsrModelFile>[spec]),
        isFalse,
      );
      await File('${directory.path}/${spec.name}').writeAsString('short');
      expect(
        await tinyAsrFilesReady(directory, files: <TinyAsrModelFile>[spec]),
        isFalse,
      );
    });
  });
}
