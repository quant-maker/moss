import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../settings/kv_store.dart';

/// A native, local file. It is not a claim that a share page has downloaded.
class VideoDownloadRecord {
  const VideoDownloadRecord({
    required this.id,
    required this.name,
    required this.path,
    required this.sourceUrl,
    required this.actualUrl,
    required this.bytes,
    required this.sha256,
    required this.createdAtMs,
    required this.gallerySaved,
    this.galleryUri,
    this.galleryError,
  });

  final String id;
  final String name;
  final String path;
  final String sourceUrl;
  final String actualUrl;
  final int bytes;
  final String sha256;
  final int createdAtMs;
  final bool gallerySaved;
  final String? galleryUri;
  final String? galleryError;

  static int nonNegativeInt(Object? value) {
    final int? result = value is num ? value.toInt() : int.tryParse('$value');
    return result == null || result < 0 ? 0 : result;
  }

  factory VideoDownloadRecord.fromNative(Map<Object?, Object?> source) {
    final String path = (source['path'] ?? '').toString();
    final int bytes = nonNegativeInt(source['bytes']);
    if (path.isEmpty || bytes <= 0) {
      throw const FormatException('原生层没有返回大小明确的本地视频文件。');
    }
    final String name = (source['name'] ?? source['id'] ?? '').toString();
    if (name.isEmpty) {
      throw const FormatException('本地视频记录缺少文件名。');
    }
    // Never carry a previously successful URI across a failed gallery save.
    final Object? savedValue = source.containsKey('gallerySaved')
        ? source['gallerySaved']
        : source['gallery_saved'];
    final bool saved = savedValue == true;
    final String error =
        (source['galleryError'] ??
                source['gallery_error'] ??
                source['error'] ??
                '')
            .toString();
    return VideoDownloadRecord(
      id: (source['id'] ?? name).toString(),
      name: name,
      path: path,
      sourceUrl: (source['sourceUrl'] ?? source['source_url'] ?? '').toString(),
      actualUrl: (source['actualUrl'] ?? source['actual_url'] ?? '').toString(),
      bytes: bytes,
      sha256: (source['sha256'] ?? '').toString(),
      createdAtMs: nonNegativeInt(
        source['createdAtMs'] ?? source['created_at_ms'],
      ),
      gallerySaved: saved,
      galleryUri: saved
          ? (source['galleryUri'] ?? source['gallery_uri'])?.toString()
          : null,
      galleryError: saved ? null : (error.isEmpty ? null : error),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'path': path,
    'sourceUrl': sourceUrl,
    'actualUrl': actualUrl,
    'bytes': bytes,
    'sha256': sha256,
    'createdAtMs': createdAtMs,
    'gallerySaved': gallerySaved,
    if (galleryUri != null) 'galleryUri': galleryUri,
    if (galleryError != null) 'galleryError': galleryError,
  };

  VideoDownloadRecord withGalleryState(VideoGalleryResult result) {
    return VideoDownloadRecord(
      id: id,
      name: name,
      path: path,
      sourceUrl: sourceUrl,
      actualUrl: actualUrl,
      bytes: bytes,
      sha256: sha256,
      createdAtMs: createdAtMs,
      gallerySaved: result.saved,
      galleryUri: result.saved ? result.uri : null,
      galleryError: result.saved ? null : result.error,
    );
  }

  /// Sparse physical `list` rows prove the file facts; persisted records only
  /// restore provenance and gallery state that the native index intentionally
  /// does not own. Never let stale metadata replace a physical size or path.
  VideoDownloadRecord _withProvenance(VideoDownloadRecord old) {
    return VideoDownloadRecord(
      id: id,
      name: name,
      path: path,
      sourceUrl: sourceUrl.isEmpty ? old.sourceUrl : sourceUrl,
      actualUrl: actualUrl.isEmpty ? old.actualUrl : actualUrl,
      bytes: bytes,
      sha256: sha256.isEmpty ? old.sha256 : sha256,
      createdAtMs: createdAtMs,
      gallerySaved: old.gallerySaved,
      galleryUri: old.gallerySaved ? old.galleryUri : null,
      galleryError: old.gallerySaved ? null : old.galleryError,
    );
  }

  String get sourceLabel {
    if (sourceUrl.startsWith('content://')) return '你导入的本地视频';
    final Uri? uri = Uri.tryParse(sourceUrl);
    if (uri == null || uri.host.isEmpty) return '本地视频';
    return '来源：${uri.host}';
  }
}

typedef VideoGalleryResult = ({bool saved, String? uri, String? error});

class VideoPendingInput {
  const VideoPendingInput({required this.kind, required this.value});
  final String kind;
  final String value;
}

class VideoDownloadProgress {
  const VideoDownloadProgress({
    required this.ticket,
    required this.done,
    required this.total,
    required this.stage,
  });
  final String ticket;
  final int done;
  final int total;
  final String stage;
}

typedef VideoDownloadInvoker =
    Future<Object?> Function(String method, Map<String, dynamic> arguments);

const Map<String, String> _officialLoginPages = <String, String>{
  'douyin': 'https://www.douyin.com/',
  'shipinhao': 'https://channels.weixin.qq.com/',
};

String? officialVideoLoginUrl(String platform) => _officialLoginPages[platform];

class VideoLoginPage {
  const VideoLoginPage({required this.platform, required this.uri});
  final String platform;
  final Uri uri;
}

/// A non-secret grant descriptor, never proof of account/video access.
class VideoSessionAuthorization {
  const VideoSessionAuthorization({
    required this.platform,
    required this.host,
    required this.scope,
  });
  final String platform;
  final String host;
  final String scope;
}

/// Binary video bytes stay in native streaming IO, never in MethodChannel data.
class VideoDownloads {
  VideoDownloads._();

  static const MethodChannel _channel = MethodChannel('moss/video_downloads');
  static bool _wired = false;
  static void Function(VideoDownloadProgress)? onProgress;

  @visibleForTesting
  static VideoDownloadInvoker? invokerForTesting;

  static Future<Object?> _invoke(
    String method, [
    Map<String, dynamic> arguments = const <String, dynamic>{},
  ]) async {
    final VideoDownloadInvoker? test = invokerForTesting;
    if (test != null) return test(method, arguments);
    if (!_wired) {
      _wired = true;
      _channel.setMethodCallHandler((MethodCall call) async {
        if (call.method != 'downloadProgress') return;
        final Map<Object?, Object?> args = Map<Object?, Object?>.from(
          call.arguments as Map,
        );
        onProgress?.call(
          VideoDownloadProgress(
            ticket: (args['ticket'] ?? '').toString(),
            done: VideoDownloadRecord.nonNegativeInt(args['done']),
            total: VideoDownloadRecord.nonNegativeInt(args['total']),
            stage: (args['stage'] ?? '').toString(),
          ),
        );
      });
    }
    return _channel.invokeMethod(method, arguments);
  }

  static Map<Object?, Object?> _map(Object? raw) {
    if (raw is! Map) throw const FormatException('视频下载通道返回格式不正确。');
    return Map<Object?, Object?>.from(raw);
  }

  static VideoDownloadRecord _video(Object? raw) {
    final Map<Object?, Object?> result = _map(raw);
    if (result['ok'] != true) {
      throw StateError('原生下载没有返回已校验的文件。');
    }
    return VideoDownloadRecord.fromNative(_map(result['video']));
  }

  static Future<VideoDownloadRecord> download({
    required String url,
    required String ticket,
    bool saveGallery = true,
    bool useSession = false,
  }) async => _video(
    await _invoke('download', <String, dynamic>{
      'url': url,
      'ticket': ticket,
      'saveGallery': saveGallery,
      // Omission preserves the original public protocol; native defaults false.
      if (useSession) 'useSession': true,
    }),
  );

  /// Returns only an exact official template. No cookie/session value crosses Dart.
  static Future<VideoLoginPage> loginPage(String platform) async {
    final String? expected = officialVideoLoginUrl(platform);
    if (expected == null) throw ArgumentError.value(platform, 'platform');
    final Map<Object?, Object?> result = _map(
      await _invoke('loginPage', <String, dynamic>{'platform': platform}),
    );
    if (result['platform'] != platform || result['url'] != expected) {
      throw StateError('官方登录页返回的平台或地址不匹配，已拒绝打开。');
    }
    return VideoLoginPage(platform: platform, uri: Uri.parse(expected));
  }

  /// Explicit owner action only; native memory alone receives the raw cookie.
  static Future<VideoSessionAuthorization> authorizeSession(
    String platform,
  ) async {
    final String? expected = officialVideoLoginUrl(platform);
    if (expected == null) throw ArgumentError.value(platform, 'platform');
    final Map<Object?, Object?> result = _map(
      await _invoke('authorizeSession', <String, dynamic>{
        'platform': platform,
      }),
    );
    final String host = Uri.parse(expected).host;
    if (result['authorized'] != true ||
        result['platform'] != platform ||
        result['host'] != host ||
        result['scope'] != 'in_memory_official_host') {
      throw StateError('没有取得当前平台、当前官方主机的有效授权回执。');
    }
    return VideoSessionAuthorization(
      platform: platform,
      host: host,
      scope: 'in_memory_official_host',
    );
  }

  /// Forgets only the downloader's in-memory copy; never logs out the website.
  static Future<void> clearSessionAuthorization() async {
    await _invoke('clearSessionAuthorization');
  }

  static Future<VideoDownloadRecord> importUri(
    String uri, {
    bool saveGallery = true,
  }) async => _video(
    await _invoke('importUri', <String, dynamic>{
      'uri': uri,
      'saveGallery': saveGallery,
    }),
  );

  static Future<List<VideoDownloadRecord>> list() async {
    final Map<Object?, Object?> result = _map(await _invoke('list'));
    final List<Object?> values = result['videos'] is List
        ? (result['videos'] as List).cast<Object?>()
        : const <Object?>[];
    return <VideoDownloadRecord>[
      for (final Object? value in values)
        VideoDownloadRecord.fromNative(_map(value)),
    ];
  }

  static Future<VideoPendingInput?> takePending() async {
    final Object? raw = await _invoke('takePending');
    if (raw == null) return null;
    final Map<Object?, Object?> result = _map(raw);
    final String kind = (result['kind'] ?? '').toString();
    if (kind != 'text' && kind != 'file') return null;
    return VideoPendingInput(
      kind: kind,
      value: (result[kind == 'text' ? 'text' : 'uri'] ?? '').toString(),
    );
  }

  static Future<void> cancel(String ticket) async {
    await _invoke('cancel', <String, dynamic>{'ticket': ticket});
  }

  static Future<VideoDownloadRecord?> pick({bool saveGallery = true}) async {
    final Map<Object?, Object?> result = _map(
      await _invoke('pick', <String, dynamic>{'saveGallery': saveGallery}),
    );
    if (result['cancelled'] == true) return null;
    return _video(result);
  }

  static Future<VideoGalleryResult> saveGallery(String path) async {
    final Map<Object?, Object?> result = _map(
      await _invoke('saveGallery', <String, dynamic>{'path': path}),
    );
    final bool saved = result['gallerySaved'] == true;
    final String error = (result['galleryError'] ?? result['error'] ?? '')
        .toString();
    return (
      saved: saved,
      uri: saved ? result['galleryUri']?.toString() : null,
      error: saved || error.isEmpty ? null : error,
    );
  }

  static Future<void> openUrl(String url) async {
    await _invoke('openUrl', <String, dynamic>{'url': url});
  }

  static Future<void> share(String path) async {
    await _invoke('share', <String, dynamic>{'path': path});
  }
}

/// KvStore records provenance; physical native files independently prove bytes.
class VideoDownloadLibrary {
  static const String key = 'moss.video_downloads.v1';
  static const int _limit = 30;

  static Future<List<VideoDownloadRecord>> persisted() async {
    final List<String>? values = await KvStore.getStringList(key);
    if (values == null) return const <VideoDownloadRecord>[];
    final List<VideoDownloadRecord> rows = <VideoDownloadRecord>[];
    for (final String value in values) {
      try {
        final Object? decoded = jsonDecode(value);
        if (decoded is Map) {
          rows.add(VideoDownloadRecord.fromNative(decoded));
        }
      } catch (_) {
        // Corrupt metadata never hides an independently listed existing file.
      }
    }
    return rows;
  }

  static Future<List<VideoDownloadRecord>> list() async {
    final List<VideoDownloadRecord> files = await VideoDownloads.list();
    final Map<String, VideoDownloadRecord> known =
        <String, VideoDownloadRecord>{
          for (final VideoDownloadRecord row in await persisted())
            row.path: row,
        };
    return <VideoDownloadRecord>[
      for (final VideoDownloadRecord file in files)
        known[file.path] == null
            ? file
            : file._withProvenance(known[file.path]!),
    ];
  }

  static Future<bool> save(VideoDownloadRecord row) async {
    final List<VideoDownloadRecord> rows = <VideoDownloadRecord>[
      row,
      for (final VideoDownloadRecord old in await persisted())
        if (old.path != row.path) old,
    ].take(_limit).toList();
    return KvStore.setStringList(
      key,
      rows.map((VideoDownloadRecord row) => jsonEncode(row.toJson())).toList(),
    );
  }
}
