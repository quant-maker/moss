// On-device ASR: official TinyASR INT4 Chinese, with optional SenseVoice.
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import '../net/gh_mirror.dart';
import 'asr_models.dart';
import 'asr_worker.dart';
import 'tiny_asr_download.dart';

import '../settings/model_dirs_io.dart';
import 'hosts.dart';

class LocalAsrImpl {
  LocalAsrImpl._(this._dir, this.kind);

  final Directory _dir;
  final String kind; // 'tinyasr' | 'sensevoice'

  static const models = kLocalAsrModels;

  static const _urls = <String, String>{
    'sensevoice':
        'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17.tar.bz2',
  };

  static const _repos = <String, String>{
    'sensevoice':
        'csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17',
  };

  /// SenseVoice 文件大小；TinyASR 使用独立的固定版本清单与校验。
  static const _fileSizes = <String, Map<String, int>>{
    'sensevoice': <String, int>{
      'model.int8.onnx': 239233841,
      'tokens.txt': 315894,
    },
  };

  /// 这个模型要下多少字节（界面上的「约 N MB」也该用它）。
  static int downloadBytes(String kind) => normalizeAsrModel(kind) == 'tinyasr'
      ? kTinyAsrFiles.fold<int>(0, (sum, file) => sum + file.downloadBytes)
      : _fileSizes['sensevoice']!.values.fold<int>(0, (a, b) => a + b);

  static Future<LocalAsrImpl> create({String kind = kDefaultAsrModel}) async {
    final model = normalizeAsrModel(kind);
    // No plugin/file IO in widget tests, including model-ready probes.
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      return LocalAsrImpl._(Directory('.'), model);
    }
    return LocalAsrImpl._(await modelDir('asr_$model'), model);
  }

  Future<bool> get ready async {
    if (Platform.environment['FLUTTER_TEST'] == 'true') return false;
    if (kind == 'tinyasr') return tinyAsrFilesReady(_dir);
    try {
      for (final entry in _fileSizes[kind]!.entries) {
        if (await File('${_dir.path}/${entry.key}').length() != entry.value) {
          return false;
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 先按文件从镜像清单里下（哪台通用哪台），实在不行再退到 GitHub 整包。
  ///
  /// 2026-12 实测 hf-mirror 已经整站 308 跳回 huggingface.co，
  /// 所以这里不再假设某一台主机一定通，而是一台台试，并把失败原因带出来。
  Future<void> download({void Function(double progress)? onProgress}) async {
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      throw UnsupportedError('测试不下载真实语音模型');
    }
    await AsrWorker.release();
    if (kind == 'tinyasr') {
      await installTinyAsr(_dir, onProgress: onProgress);
      return;
    }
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
          await pool.run(
            (String host) => _fetch(
              client,
              modelFileUrl(host, _repos[kind]!, file.key),
              target,
              onProgress,
              file.value,
              total,
              offset,
            ),
          );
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

  Future<void> _downloadBundle(
    void Function(double progress)? onProgress,
  ) async {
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

  /// Accepts a 16 kHz mono PCM16 WAV file. Decode in a persistent worker,
  /// never on Flutter's UI isolate, and never reopen weights per sentence.
  Future<String?> transcribe(String wavPath) async {
    if (!await ready) return null;
    return AsrWorker.transcribe(kind, _dir.path, wavPath);
  }
}
