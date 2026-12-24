import 'dart:convert';

import 'video_link.dart';

class VideoLookupResult {
  const VideoLookupResult({
    required this.pageUrl,
    required this.links,
    this.onlyBlockedStreams = false,
  });
  final String pageUrl;
  final List<VideoLink> links;
  final bool onlyBlockedStreams;
}

/// Reads only URLs from a user-opened player. No cookies, HTML body or login
/// documents are exported to the model or to any third-party extractor.
const String publicVideoLookupScript = r'''
(() => {
  const sources = [];
  const add = value => {
    if (typeof value === 'string' && value.length > 0) sources.push(value);
  };
  document.querySelectorAll('video').forEach(video => add(video.currentSrc || video.src));
  document.querySelectorAll('video source[src]').forEach(node => add(node.getAttribute('src')));
  if (window.performance && window.performance.getEntriesByType) {
    window.performance.getEntriesByType('resource').forEach(entry => {
      if (/\.(mp4|m4v|mov|webm)([?#]|$)/i.test(entry.name)) add(entry.name);
    });
  }
  return JSON.stringify({
    pageUrl: window.location.href,
    sources: Array.from(new Set(sources)).slice(0, 12)
  });
})()
''';

VideoLookupResult decodeVideoLookup(Object? raw) {
  Object? decoded = raw;
  for (int layer = 0; layer < 2 && decoded is String; layer++) {
    if (decoded.length > 16384) {
      throw const FormatException('页面返回的媒体地址列表超过允许大小。');
    }
    decoded = jsonDecode(decoded);
  }
  if (decoded is! Map) {
    throw const FormatException('页面没有返回可读取的媒体地址列表。');
  }
  final List<Object?> sources = decoded['sources'] is List
      ? (decoded['sources'] as List).cast<Object?>()
      : const <Object?>[];
  final List<VideoLink> links = <VideoLink>[];
  var blocked = false;
  for (final Object? entry in sources) {
    final String source = entry is String ? entry : '';
    final Uri? base = Uri.tryParse(decoded['pageUrl'].toString());
    Uri? candidate = Uri.tryParse(source);
    if (candidate != null && !candidate.isAbsolute && base != null) {
      candidate = base.resolveUri(candidate);
    }
    final VideoLink? link = candidate == null
        ? null
        : inspectVideoLink(candidate.toString());
    if (link != null && !links.any((VideoLink old) => old.uri == link.uri)) {
      links.add(link);
    } else if (link == null) {
      blocked = true;
    }
  }
  return VideoLookupResult(
    pageUrl: decoded['pageUrl'].toString(),
    links: List<VideoLink>.unmodifiable(links),
    onlyBlockedStreams: blocked && links.isEmpty,
  );
}
