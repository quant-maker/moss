import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'asr_models.dart';
import '../net/gh_mirror.dart' show ModelMirrorException, mirrorHostLabel;

const String kTinyAsrReadyFile = 'installed.json';

Future<bool> tinyAsrFilesReady(
  Directory directory, {
  List<TinyAsrModelFile> files = kTinyAsrFiles,
}) async {
  try {
    final marker = jsonDecode(
      await File('${directory.path}/$kTinyAsrReadyFile').readAsString(),
    );
    if (marker is! Map || marker['revision'] != kTinyAsrRevision) return false;
    for (final spec in files) {
      if (await File('${directory.path}/${spec.name}').length() !=
          spec.installedBytes) {
        return false;
      }
    }
    return true;
  } catch (_) {
    return false;
  }
}

/// Downloads are staged and verified per file. A model is ready only after
/// both files pass size, gzip and SHA-256 verification and the marker commits.
/// Client and file specs are injectable for deterministic, offline tests.
Future<void> installTinyAsr(
  Directory directory, {
  http.Client? client,
  List<TinyAsrModelFile> files = kTinyAsrFiles,
  void Function(double)? onProgress,
}) async {
  final connection = client ?? http.Client();
  final marker = File('${directory.path}/$kTinyAsrReadyFile');
  final total = files.fold<int>(0, (sum, file) => sum + file.downloadBytes);
  var done = 0;
  try {
    await directory.create(recursive: true);
    if (await marker.exists()) await marker.delete();
    for (final spec in files) {
      final failures = <String>[];
      var installed = false;
      final archive = File('${directory.path}/${spec.name}.gz.part');
      final part = File('${directory.path}/${spec.name}.part');
      for (final url in spec.urls) {
        try {
          final response = await connection
              .send(http.Request('GET', Uri.parse(url)))
              .timeout(const Duration(seconds: 25));
          if (response.statusCode != 200) {
            await response.stream.drain<void>();
            throw HttpException('HTTP ${response.statusCode}');
          }
          var received = 0;
          final sink = archive.openWrite();
          try {
            await for (final chunk in response.stream.timeout(
              const Duration(seconds: 30),
            )) {
              received += chunk.length;
              if (received > spec.downloadBytes) {
                throw const FormatException('下载文件超过预期大小');
              }
              sink.add(chunk);
              onProgress?.call(((done + received) / total).clamp(0, 0.99));
            }
          } finally {
            await sink.close();
          }
          if (received != spec.downloadBytes ||
              (await sha256.bind(archive.openRead()).first).toString() !=
                  spec.downloadSha256) {
            throw const FormatException('下载文件大小或 SHA-256 不匹配');
          }
          final output = part.openWrite();
          var expanded = 0;
          try {
            await for (final chunk in gzip.decoder.bind(archive.openRead())) {
              expanded += chunk.length;
              if (expanded > spec.installedBytes) {
                throw const FormatException('解压文件超过预期大小');
              }
              output.add(chunk);
            }
          } finally {
            await output.close();
          }
          if (expanded != spec.installedBytes ||
              (await sha256.bind(part.openRead()).first).toString() !=
                  spec.installedSha256) {
            throw const FormatException('解压模型大小或 SHA-256 不匹配');
          }
          await part.rename('${directory.path}/${spec.name}');
          installed = true;
          break;
        } catch (error) {
          failures.add('${mirrorHostLabel(url)}：${spec.name}：$error');
        } finally {
          for (final file in <File>[archive, part]) {
            if (await file.exists()) await file.delete();
          }
        }
      }
      if (!installed) throw ModelMirrorException('TinyASR 下载失败', failures);
      done += spec.downloadBytes;
    }
    final staging = File('${marker.path}.part');
    await staging.writeAsString(
      jsonEncode(<String, String>{'revision': kTinyAsrRevision}),
      flush: true,
    );
    await staging.rename(marker.path);
    onProgress?.call(1);
  } finally {
    if (client == null) connection.close();
  }
}
