// On-device speech synthesis (via sherpa-onnx).
//
// 两套模型共用这一个实现：
//   kokoro   —— Kokoro int8 多语版，音色多、稳，慢
//   zipvoice —— ZipVoice distill int8，零样本克隆，要一段参考音
// 目录、就绪判断、下载、引擎配置都按型号分开，互不影响。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import '../net/gh_mirror.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../settings/model_dirs_io.dart';
import 'hosts.dart';
import 'kokoro_manifest.dart';
import 'tts_engine.dart';
import 'wav_parse.dart';

class LocalTtsImpl {
  LocalTtsImpl._(this._dir, this.model);

  final Directory _dir;
  final String model;
  final AudioPlayer _player = AudioPlayer();
  sherpa.OfflineTts? _engine;

  /// ZipVoice 的参考音：读一次缓存住，别每句话都解析一遍 wav。
  Float32List? _refSamples;
  int _refRate = 0;

  static const _bundleUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-int8-multi-lang-v1_1.tar.bz2';

  static const _repo = 'csukuangfj/kokoro-int8-multi-lang-v1_1';

  /// 文件清单（374 个、约 209 MB）打进包里，运行时不再问接口要。
  ///
  /// 以前是调 hf-mirror 的 `/api/models/...` 拿列表——2026-12 起那个接口
  /// 整站 308 跳到 huggingface.co，国内直接卡死。清单是死的，就该随包走。
  static const _manifestAsset = 'assets/voice/kokoro_files.json';

  static KokoroManifest? _cached;

  static Future<LocalTtsImpl> create({String model = kTtsModelKokoro}) async {
    final String kind = normalizeTtsModel(model);
    return LocalTtsImpl._(await modelDir('tts_$kind'), kind);
  }

  /// ZipVoice 要的声码器，单独发在 vocoder-models 那个 release 里。
  static const _zipVocoderUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/vocoder-models/vocos_24khz.onnx';

  static const _zipBundleUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/'
      'sherpa-onnx-zipvoice-distill-int8-zh-en-emilia.tar.bz2';

  static const _zipRefText = 'reference.txt';
  static const _zipRefWav = 'reference.wav';

  bool get _isZip => model == kTtsModelZipVoice;

  /// Chinese voices shipped with the multi-lang bundle.
  static const voices = <int, String>{
    45: '小贝（女）',
    46: '小妮（女）',
    47: '小小（女）',
    48: '小艺（女）',
    49: '云间（男）',
    50: '云希（男）',
    51: '云夏（男）',
    52: '云扬（男）',
  };

  File get _model => File('${_dir.path}/model.onnx');

  Future<bool> get ready async {
    if (_isZip) {
      return await File('${_dir.path}/encoder.int8.onnx').exists() &&
          await File('${_dir.path}/decoder.int8.onnx').exists() &&
          await File('${_dir.path}/vocoder.onnx').exists() &&
          await File('${_dir.path}/$_zipRefWav').exists();
    }
    return await _model.exists();
  }

  /// 模型齐了、但还没录参考音——界面要能分开提示这两件事。
  Future<bool> get modelsReady async {
    if (_isZip) {
      return await File('${_dir.path}/encoder.int8.onnx').exists() &&
          await File('${_dir.path}/decoder.int8.onnx').exists() &&
          await File('${_dir.path}/vocoder.onnx').exists();
    }
    return await _model.exists();
  }

  /// 参考音的文字稿是固定的那句，和 kZipVoiceRefSentence 一致。
  Future<String> get referenceText async {
    try {
      final f = File('${_dir.path}/$_zipRefText');
      if (await f.exists()) return (await f.readAsString()).trim();
    } catch (_) {}
    return kZipVoiceRefSentence;
  }

  /// 把用户录的那段 WAV 存成参考音。落盘 + 校验，别存一段读不出来的东西。
  Future<void> setReference(String wavPath) async {
    final bytes = await File(wavPath).readAsBytes();
    final audio = parseWav(bytes);
    if (audio.samples.isEmpty) throw WavFormatException('参考音是空的');
    if (!refAudioLongEnough(audio.duration)) {
      throw WavFormatException('参考音要 3~15 秒，这段是 ${audio.duration.inMilliseconds / 1000} 秒');
    }
    await File('${_dir.path}/$_zipRefWav').writeAsBytes(bytes);
    await File('${_dir.path}/$_zipRefText').writeAsString(kZipVoiceRefSentence);
    _refSamples = audio.samples;
    _refRate = audio.sampleRate;
    _engine = null; // 换了音色，旧的引擎实例不要了
  }

  /// Mirror first (works in China), GitHub bundle as the fallback.
  Future<void> download({void Function(double progress)? onProgress}) async {
    if (_isZip) {
      await _downloadZipVoice(onProgress);
      return;
    }
    // 顺序反过来：先下整包（走 GitHub 镜像，主人网络里只有这条路通），
    // 整包失败再退回逐文件（hf-mirror 那条老路，2026-12 起多半是死的）。
    try {
      await _downloadBundle(onProgress);
      return;
    } catch (e) {
      debugPrint('[moss] kokoro 整包下载失败，改试逐文件：$e');
    }
    await _downloadFromMirror(onProgress);
  }

  /// 按包内清单逐文件下载；哪台主机通用哪台，断了会换一台重来。
  Future<void> _downloadFromMirror(void Function(double progress)? onProgress) async {
    final KokoroManifest manifest = await loadManifest();
    final HostPool pool = HostPool(_repo);
    final http.Client client = http.Client();
    try {
      int done = 0;
      for (final KokoroFile file in manifest.files) {
        final File target =
            File('${_dir.path}/${file.name == 'model.int8.onnx' ? 'model.onnx' : file.name}');
        await target.parent.create(recursive: true);
        final int already = await target.exists() ? await target.length() : 0;
        if (already == file.size) {
          done += file.size;
          onProgress?.call(done / manifest.total);
          continue;
        }
        final int offset = done;
        await pool.run((String host) async {
          final res = await client.send(
            http.Request('GET', Uri.parse(modelFileUrl(host, _repo, file.name))),
          );
          if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
          final sink = target.openWrite();
          try {
            await for (final chunk in res.stream) {
              sink.add(chunk);
              done += chunk.length;
              if (manifest.total > 0) onProgress?.call(done / manifest.total);
            }
          } finally {
            await sink.close();
          }
          if (await target.length() != file.size) {
            throw Exception('${file.name} 大小不对');
          }
        });
        if (await target.length() != file.size) {
          throw Exception('${file.name} 没下全（${await target.length()}/${file.size}）');
        }
        done = offset + file.size;
      }
      onProgress?.call(1);
    } finally {
      client.close();
    }
  }

  /// 这个模型一共要下多少字节——界面上的「约 N MB」用它，别再手写死数字。
  static Future<int> downloadBytes({String model = kTtsModelKokoro}) async {
    if (normalizeTtsModel(model) == kTtsModelZipVoice) {
      return ttsModelApproxBytes(kTtsModelZipVoice);
    }
    return (await loadManifest()).total;
  }

  /// ZipVoice：主包 + 声码器，两个都要。走 archive 解包，和 Kokoro 那条兜底同路子。
  Future<void> _downloadZipVoice(void Function(double progress)? onProgress) async {
    final client = http.Client();
    try {
      // 主包
      if (!await File('${_dir.path}/encoder.int8.onnx').exists()) {
        final archiveFile = File('${_dir.path}/zipvoice.tar.bz2');
        final res = await client.send(http.Request('GET', Uri.parse(_zipBundleUrl)));
        if (res.statusCode != 200) throw Exception('下载失败 HTTP ${res.statusCode}');
        final total = res.contentLength ?? 0;
        var got = 0;
        final sink = archiveFile.openWrite();
        try {
          await for (final chunk in res.stream) {
            sink.add(chunk);
            got += chunk.length;
            if (total > 0) onProgress?.call(got / total * 0.7);
          }
        } finally {
          await sink.close();
        }
        onProgress?.call(0.72);
        final tar = BZip2Decoder().decodeBytes(await archiveFile.readAsBytes());
        final entries = TarDecoder().decodeBytes(tar);
        for (final entry in entries) {
          if (!entry.isFile) continue;
          final parts = entry.name.split('/');
          // 顶层目录去掉；不需要 test_wavs（那是别人声音的样本，别留）。
          final rel = parts.length > 1 ? parts.sublist(1).join('/') : entry.name;
          if (rel.isEmpty || rel.startsWith('test_wavs/') || rel.endsWith('.md')) continue;
          final out = File('${_dir.path}/$rel');
          await out.parent.create(recursive: true);
          await out.writeAsBytes(entry.content as List<int>);
        }
        await archiveFile.delete();
      }
      // 声码器
      final vocoder = File('${_dir.path}/vocoder.onnx');
      if (!await vocoder.exists()) {
        final res = await client.send(http.Request('GET', Uri.parse(_zipVocoderUrl)));
        if (res.statusCode != 200) throw Exception('声码器下载失败 HTTP ${res.statusCode}');
        final total = res.contentLength ?? 0;
        var got = 0;
        final sink = vocoder.openWrite();
        try {
          await for (final chunk in res.stream) {
            sink.add(chunk);
            got += chunk.length;
            if (total > 0) onProgress?.call(0.7 + got / total * 0.3);
          }
        } finally {
          await sink.close();
        }
      }
      onProgress?.call(1);
    } finally {
      client.close();
    }
  }

  static Future<KokoroManifest> loadManifest() async {
    final KokoroManifest? cached = _cached;
    if (cached != null) return cached;
    final String raw = await rootBundle.loadString(_manifestAsset);
    final KokoroManifest parsed = KokoroManifest.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    _cached = parsed;
    return parsed;
  }

  Future<void> _downloadBundle(void Function(double progress)? onProgress) async {
    final archiveFile = File('${_dir.path}/kokoro.tar.bz2');
    // 一条线路不通就换下一条（直连 + 几个 GitHub 镜像），
    // 下载占进度的 85%，解包算剩下的。
    await downloadWithMirrors(
      _bundleUrl,
      archiveFile,
      onProgress: (double p) => onProgress?.call(p * 0.85),
    );
    onProgress?.call(0.86);
    final bytes = await archiveFile.readAsBytes();
    final tar = BZip2Decoder().decodeBytes(bytes);
    final entries = TarDecoder().decodeBytes(tar);
    // Files live under a top-level folder; strip it.
    for (final entry in entries) {
      if (entry.isFile) {
        final parts = entry.name.split('/');
        final rel = parts.length > 1 ? parts.sublist(1).join('/') : entry.name;
        // The mirror path stores the quantised name; the engine wants model.onnx.
        final out = File('${_dir.path}/${rel == 'model.int8.onnx' ? 'model.onnx' : rel}');
        await out.parent.create(recursive: true);
        await out.writeAsBytes(entry.content as List<int>);
      }
    }
    await archiveFile.delete();
    onProgress?.call(1);
  }

  sherpa.OfflineTts _tts() {
    final cached = _engine;
    if (cached != null) return cached;

    sherpa.initBindings();
    if (_isZip) {
      final config = sherpa.OfflineTtsConfig(
        model: sherpa.OfflineTtsModelConfig(
          zipvoice: sherpa.OfflineTtsZipVoiceModelConfig(
            encoder: '${_dir.path}/encoder.int8.onnx',
            decoder: '${_dir.path}/decoder.int8.onnx',
            tokens: '${_dir.path}/tokens.txt',
            lexicon: '${_dir.path}/lexicon.txt',
            vocoder: '${_dir.path}/vocoder.onnx',
          ),
          numThreads: 2,
          debug: false,
        ),
      );
      final engine = sherpa.OfflineTts(config);
      _engine = engine;
      return engine;
    }
    final config = sherpa.OfflineTtsConfig(
      model: sherpa.OfflineTtsModelConfig(
        kokoro: sherpa.OfflineTtsKokoroModelConfig(
          model: '${_dir.path}/model.onnx',
          voices: '${_dir.path}/voices.bin',
          tokens: '${_dir.path}/tokens.txt',
          dataDir: '${_dir.path}/espeak-ng-data',
          dictDir: '${_dir.path}/dict',
          lexicon: '${_dir.path}/lexicon-us-en.txt,${_dir.path}/lexicon-zh.txt',
          lang: 'zh',
        ),
        numThreads: 2,
        debug: false,
      ),
    );
    final engine = sherpa.OfflineTts(config);
    _engine = engine;
    return engine;
  }

  /// 读参考音（一次），ZipVoice 每句话都要它。
  Future<void> _loadReference() async {
    if (_refSamples != null) return;
    final f = File('${_dir.path}/$_zipRefWav');
    if (!await f.exists()) throw WavFormatException('还没录参考音');
    final audio = parseWav(await f.readAsBytes());
    _refSamples = audio.samples;
    _refRate = audio.sampleRate;
  }

  Future<bool> speak(
    String text, {
    int sid = 47,
    double speed = 1.0,
    bool awaitCompletion = false,
  }) async {
    if (!await ready) return false;
    final clean = text.replaceAll(RegExp(r'[*#`>_\[\]()]'), ' ').trim();
    if (clean.isEmpty) return false;

    try {
      sherpa.GeneratedAudio audio;
      if (_isZip) {
        await _loadReference();
        audio = _tts().generateWithConfig(
          text: clean,
          config: sherpa.OfflineTtsGenerationConfig(
            speed: speed,
            referenceAudio: _refSamples,
            referenceSampleRate: _refRate,
            referenceText: await referenceText,
            // 4 步是官方示例的默认值：再少会糊，再多手机上等太久。
            numSteps: 4,
          ),
        );
      } else {
        audio = _tts().generate(text: clean, sid: sid, speed: speed);
      }
      if (audio.samples.isEmpty) return false;
      final path = '${_dir.path}/out_${DateTime.now().microsecondsSinceEpoch}.wav';
      await _writeWav(path, audio.samples, audio.sampleRate);
      await _player.stop();
      // Subscribe before play so a very short clip cannot complete first.
      Future<void>? finished;
      if (awaitCompletion) {
        finished = _player.onPlayerComplete.first
            .timeout(const Duration(seconds: 60))
            .then<void>((_) {}, onError: (Object _) {});
      }
      await _player.play(DeviceFileSource(path));
      await finished;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {}
  }

  static Future<void> _writeWav(String path, Float32List samples, int rate) async {
    final pcm = Int16List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      final v = (samples[i] * 32767).clamp(-32768, 32767).toInt();
      pcm[i] = v;
    }
    final data = pcm.buffer.asUint8List();
    final b = BytesBuilder();
    void str(String s) => b.add(s.codeUnits);
    void u32(int v) => b.add(Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.little));
    void u16(int v) => b.add(Uint8List(2)..buffer.asByteData().setUint16(0, v, Endian.little));

    str('RIFF');
    u32(36 + data.length);
    str('WAVEfmt ');
    u32(16);
    u16(1);
    u16(1);
    u32(rate);
    u32(rate * 2);
    u16(2);
    u16(16);
    str('data');
    u32(data.length);
    b.add(data);

    await File(path).writeAsBytes(b.toBytes());
  }
}
