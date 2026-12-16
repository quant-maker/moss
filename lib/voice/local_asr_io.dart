// On-device ASR: Dolphin (2025) by default, SenseVoice as the alternative.
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import '../net/gh_mirror.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../settings/model_dirs_io.dart';
import 'hosts.dart';

class LocalAsrImpl {
  LocalAsrImpl._(this._dir, this.kind);

  final Directory _dir;
  final String kind; // 'dolphin' | 'sensevoice'
  sherpa.OfflineRecognizer? _recognizer;

  /// 体积按 HuggingFace 上的真实字节数写，别写「大约」——差了 20 MB 会被当成骗人。
  static const models = <String, String>{
    'dolphin': 'Dolphin 2025（104 MB，快）',
    'sensevoice': 'SenseVoice（239 MB，方言更强）',
  };

  static const _urls = <String, String>{
    'dolphin':
        'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-dolphin-base-ctc-multi-lang-int8-2025-04-02.tar.bz2',
    'sensevoice':
        'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17.tar.bz2',
  };

  static const _repos = <String, String>{
    'dolphin': 'csukuangfj/sherpa-onnx-dolphin-base-ctc-multi-lang-int8-2025-04-02',
    'sensevoice': 'csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17',
  };

  /// 每个模型就两个文件；大小用来算进度，也用来发现「下了一半」。
  static const _fileSizes = <String, Map<String, int>>{
    'dolphin': <String, int>{'model.int8.onnx': 103729802, 'tokens.txt': 504662},
    'sensevoice': <String, int>{'model.int8.onnx': 239233841, 'tokens.txt': 315894},
  };

  /// 这个模型要下多少字节（界面上的「约 N MB」也该用它）。
  static int downloadBytes(String kind) =>
      _fileSizes[kind]!.values.fold<int>(0, (int a, int b) => a + b);

  static Future<LocalAsrImpl> create({String kind = 'dolphin'}) async {
    return LocalAsrImpl._(await modelDir('asr_$kind'), kind);
  }

  File get _model => File('${_dir.path}/model.int8.onnx');
  File get _tokens => File('${_dir.path}/tokens.txt');

  Future<bool> get ready async => await _model.exists() && await _tokens.exists();

  /// 先按文件从镜像清单里下（哪台通用哪台），实在不行再退到 GitHub 整包。
  ///
  /// 2026-12 实测 hf-mirror 已经整站 308 跳回 huggingface.co，
  /// 所以这里不再假设某一台主机一定通，而是一台台试，并把失败原因带出来。
  Future<void> download({void Function(double progress)? onProgress}) async {
    final pool = HostPool(_repos[kind]!);
    final Map<String, int> sizes = _fileSizes[kind]!;
    final int total = downloadBytes(kind);
    try {
      final client = http.Client();
      try {
        int done = 0;
        for (final MapEntry<String, int> file in sizes.entries) {
          final File target = File('${_dir.path}/${file.key}');
          final int offset = done;
          await pool.run((String host) => _fetch(
                client,
                modelFileUrl(host, _repos[kind]!, file.key),
                target,
                onProgress,
                file.value,
                total,
                offset,
              ));
          if (await target.length() < file.value) {
            throw Exception('${file.key} 下完只有 ${await target.length()} 字节');
          }
          done += file.value;
        }
        onProgress?.call(1);
        return;
      } finally {
        client.close();
      }
    } catch (e) {
      debugPrint('[moss] asr mirror download failed, trying github bundle: $e');
    }
    await _downloadBundle(onProgress);
  }

  Future<void> _fetch(
    http.Client client,
    String url,
    File target,
    void Function(double progress)? onProgress,
    int expectedBytes,
    int totalBytes,
    int offsetBytes,
  ) async {
    final res = await client.send(http.Request('GET', Uri.parse(url)));
    if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
    var got = 0;
    final sink = target.openWrite();
    try {
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (totalBytes > 0) {
          onProgress?.call((offsetBytes + got) / totalBytes);
        }
      }
    } finally {
      await sink.close();
    }
    if (got < expectedBytes) throw Exception('只下到 $got/$expectedBytes 字节');
  }

  Future<void> _downloadBundle(void Function(double progress)? onProgress) async {
    final url = _urls[kind]!;
    final tmp = File('${_dir.path}/bundle.tar.bz2');
    // 一条线路不通就换下一条：主人网络里 github.com 连域名都解析不出来。
    await downloadWithMirrors(
      url,
      tmp,
      onProgress: (double p) => onProgress?.call(p * 0.85),
    );
    onProgress?.call(0.86);
    final bytes = await tmp.readAsBytes();
    final tar = BZip2Decoder().decodeBytes(bytes);
    final entries = TarDecoder().decodeBytes(tar);
    for (final entry in entries) {
      if (!entry.isFile) continue;
      final parts = entry.name.split('/');
      final name = parts.last;
      // Only the pieces the recogniser needs.
      if (name != 'model.int8.onnx' && name != 'tokens.txt') continue;
      await File('${_dir.path}/$name').writeAsBytes(entry.content as List<int>);
    }
    await tmp.delete();
    onProgress?.call(1);
  }

  sherpa.OfflineRecognizer _engine() {
    final cached = _recognizer;
    if (cached != null) return cached;

    sherpa.initBindings();
    final model = kind == 'dolphin'
        ? sherpa.OfflineModelConfig(
            dolphin: sherpa.OfflineDolphinModelConfig(model: _model.path),
            tokens: _tokens.path,
            numThreads: 2,
            debug: false,
          )
        : sherpa.OfflineModelConfig(
            senseVoice: sherpa.OfflineSenseVoiceModelConfig(
              model: _model.path,
              language: 'zh',
              useInverseTextNormalization: true,
            ),
            tokens: _tokens.path,
            numThreads: 2,
            debug: false,
          );

    final engine = sherpa.OfflineRecognizer(sherpa.OfflineRecognizerConfig(model: model));
    _recognizer = engine;
    return engine;
  }

  /// Accepts a 16 kHz mono PCM16 WAV file.
  Future<String?> transcribe(String wavPath) async {
    if (!await ready) return null;
    final samples = await _readWav(wavPath);
    if (samples == null || samples.isEmpty) return null;

    final engine = _engine();
    final stream = engine.createStream();
    stream.acceptWaveform(samples: samples, sampleRate: 16000);
    engine.decode(stream);
    final text = engine.getResult(stream).text.trim();
    return text.isEmpty ? null : text;
  }

  static Future<Float32List?> _readWav(String path) async {
    final bytes = await File(path).readAsBytes();
    if (bytes.length < 44) return null;
    var offset = 12;
    while (offset + 8 <= bytes.length) {
      final id = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final size = ByteData.sublistView(bytes, offset + 4, offset + 8).getUint32(0, Endian.little);
      if (id == 'data') {
        final start = offset + 8;
        final end = (start + size).clamp(0, bytes.length);
        final pcm = ByteData.sublistView(bytes, start, end);
        final count = (end - start) ~/ 2;
        final out = Float32List(count);
        for (var i = 0; i < count; i++) {
          out[i] = pcm.getInt16(i * 2, Endian.little) / 32768.0;
        }
        return out;
      }
      offset += 8 + size + (size.isOdd ? 1 : 0);
    }
    return null;
  }
}
