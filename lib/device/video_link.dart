/// 用户提供的视频链接只做静态辨识，不在这里发起网络请求。
///
/// 这只决定“允许原生层尝试哪一种公开资源”。域名分类不证明页面无私密
/// 权限、验证码或鉴权，也不保证能提取视频。连接、每次重定向和最终地址仍须由
/// Android 重新做公网 IP 校验，并核对正文、视频 MIME 与文件头。
library;

enum VideoInputKind { sharePage, directVideo }

class VideoLink {
  final Uri uri;
  final VideoInputKind kind;
  final String platform; // 'douyin'、'shipinhao'、'generic'

  const VideoLink({
    required this.uri,
    required this.kind,
    required this.platform,
  });
}

const int _maxRawLength = 4096;

const Set<String> _douyinPageDomains = <String>{'douyin.com', 'iesdouyin.com'};

// CDN 保留 sharePage：有些地址没有文件扩展名，有些返回的其实仍是正文。
// 原生层可以据正文纠偏为媒体响应，不能仅凭这里的分类保存成视频。
const Set<String> _douyinCdnDomains = <String>{
  'douyincdn.com',
  'douyinvod.com',
  'douyinpic.com',
  'douyinstatic.com',
  'bytedance.com',
  'bytecdn.cn',
  'bytecdntp.com',
  'byteimg.com',
  'ibyteimg.com',
  'zjcdn.com',
};

const Set<String> _shipinhaoDomains = <String>{
  'channels.weixin.qq.com',
  'weixin.qq.com',
  'finder.video.qq.com',
};

final RegExp _explicitHttpUrl = RegExp(r'^https?://', caseSensitive: false);
final RegExp _whitespaceOrControl = RegExp(r'[\s\x00-\x1f\x7f]');
final RegExp _videoExtension = RegExp(r'\.(?:mp4|m4v|mov|webm)$');
final RegExp _decimalOrDots = RegExp(r'^[0-9.]+$');
final RegExp _decimalOctet = RegExp(r'^[0-9]+$');
final RegExp _hexGroup = RegExp(r'^[0-9a-fA-F]{1,4}$');
final RegExp _urlInShareText = RegExp(
  r'https?://[^\s<>\u0022\u0027\u3000-\u303f\u4e00-\u9fff\uff00-\uffef]+',
  caseSensitive: false,
);

const String _sentenceEndPunctuation =
    '.,!?;:\u0022\u0027)]}\u3002\uff0c\uff01\uff1f\uff1b\uff1a'
    '\u2018\u2019\u201c\u201d\u3001\u300d\u300f\u3011\u3015'
    '\uff09\u3011\u3009\u300b';

/// 辨识一个不含其它文案的 URL；不合格时返回 null。
///
/// HTTP 会升级为 HTTPS。这里不解析 DNS，因此不能防止 DNS 重绑定，也不把
/// 未列出的 IPv6 地址宣称为公网安全地址；这些工作必须在 Android 连接前补足。
VideoLink? inspectVideoLink(String raw) {
  if (raw.isEmpty || raw.length > _maxRawLength) return null;
  String text = raw.trim();
  if (text.isEmpty) return null;
  text = _withoutSentenceEndPunctuation(text);
  if (text.isEmpty ||
      text.length > _maxRawLength ||
      !_explicitHttpUrl.hasMatch(text) ||
      _whitespaceOrControl.hasMatch(text) ||
      _hasUserInfoSyntax(text)) {
    return null;
  }

  final Uri parsed;
  try {
    parsed = Uri.parse(text);
  } on FormatException {
    return null;
  }

  final String scheme = parsed.scheme.toLowerCase();
  if ((scheme != 'http' && scheme != 'https') ||
      !parsed.hasAuthority ||
      parsed.host.isEmpty ||
      parsed.userInfo.isNotEmpty ||
      parsed.authority.contains('@')) {
    return null;
  }

  // 允许省略端口，或原始协议自己的默认端口；其它显式端口一律拒绝。
  if (parsed.hasPort) {
    final bool defaultPort =
        (scheme == 'http' && parsed.port == 80) ||
        (scheme == 'https' && parsed.port == 443);
    if (!defaultPort) return null;
  }

  final String? host = _canonicalPublicHost(parsed.host);
  if (host == null) return null;

  final Uri uri;
  try {
    // 重建地址可同时去掉原始协议的默认端口，避免生成 https://host:80。
    uri = Uri(
      scheme: 'https',
      host: host,
      path: parsed.path,
      query: parsed.hasQuery ? parsed.query : null,
      fragment: parsed.hasFragment ? parsed.fragment : null,
    );
  } on FormatException {
    return null;
  }

  if (_matchesAnyDomain(host, _douyinPageDomains) ||
      _matchesAnyDomain(host, _douyinCdnDomains)) {
    return VideoLink(
      uri: uri,
      kind: VideoInputKind.sharePage,
      platform: 'douyin',
    );
  }

  // 视频号这里仅允许尝试公网公开资源，不表示必有免鉴权可播放地址。
  if (_shipinhaoDomains.contains(host) ||
      host.endsWith('.channels.weixin.qq.com') ||
      host.endsWith('.finder.video.qq.com')) {
    return VideoLink(
      uri: uri,
      kind: VideoInputKind.sharePage,
      platform: 'shipinhao',
    );
  }

  if (_hasDirectVideoExtension(parsed)) {
    return VideoLink(
      uri: uri,
      kind: VideoInputKind.directVideo,
      platform: 'generic',
    );
  }
  return null;
}

/// 从分享文案中取第一个 HTTP/HTTPS 候选，再使用同一套静态规则检查。
///
/// 不剥离跳转参数，也不把文案中的本地地址换成另一个可接受的地址。
String? videoLinkFromShareText(String raw) {
  if (raw.isEmpty || raw.length > _maxRawLength) return null;
  final RegExpMatch? match = _urlInShareText.firstMatch(raw);
  if (match == null) return null;
  final VideoLink? link = inspectVideoLink(match.group(0)!);
  return link?.uri.toString();
}

bool _hasUserInfoSyntax(String text) {
  final int start = text.indexOf('://') + 3;
  final String remainder = text.substring(start);
  final int separator = remainder.indexOf(RegExp(r'[/?#]'));
  final String authority = separator < 0
      ? remainder
      : remainder.substring(0, separator);
  return authority.contains('@');
}

String _withoutSentenceEndPunctuation(String text) {
  int end = text.length;
  while (end > 0 && _sentenceEndPunctuation.contains(text[end - 1])) {
    end--;
  }
  return text.substring(0, end);
}

bool _hasDirectVideoExtension(Uri uri) {
  if (uri.pathSegments.isEmpty) return false;
  return _videoExtension.hasMatch(uri.pathSegments.last.toLowerCase());
}

bool _matchesAnyDomain(String host, Set<String> domains) {
  for (final String domain in domains) {
    if (host == domain || host.endsWith('.$domain')) return true;
  }
  return false;
}

String? _canonicalPublicHost(String rawHost) {
  String host = rawHost.toLowerCase();
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  while (host.endsWith('.')) {
    host = host.substring(0, host.length - 1);
  }
  if (host.isEmpty || host.contains('%')) return null;

  if (host.contains(':')) {
    final List<int>? address = _parseIpv6(host);
    return address != null && _isAllowedIpv6(address) ? host : null;
  }

  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      _hasLocalSuffix(host, 'local') ||
      _hasLocalSuffix(host, 'lan') ||
      _hasLocalSuffix(host, 'internal')) {
    return null;
  }

  if (_decimalOrDots.hasMatch(host)) {
    final List<int>? address = _parseIpv4(host);
    if (address == null || _isBlockedIpv4(address)) return null;
    return host;
  }

  // 其它进制和缩写数字地址不应交给不同系统各自解释成另一种 IP。
  if (_isNonDecimalNumericHost(host)) return null;
  if (host.contains('\\') || host.contains('/')) return null;
  return host;
}

bool _hasLocalSuffix(String host, String suffix) {
  return host == suffix || host.endsWith('.$suffix');
}

bool _isNonDecimalNumericHost(String host) {
  final RegExp hex = RegExp(r'^0x[0-9a-f]+$');
  if (hex.hasMatch(host)) return true;
  final List<String> parts = host.split('.');
  if (parts.length < 2 || parts.length > 4) return false;
  return parts.every(
    (String part) => _decimalOctet.hasMatch(part) || hex.hasMatch(part),
  );
}

List<int>? _parseIpv4(String host) {
  final List<String> parts = host.split('.');
  if (parts.length != 4) return null;
  final List<int> address = <int>[];
  for (final String part in parts) {
    if (!_decimalOctet.hasMatch(part) || part.length > 3) return null;
    // 前导零在不同网络栈里可能被当作八进制，拒绝这种歧义写法。
    if (part.length > 1 && part.startsWith('0')) return null;
    final int? value = int.tryParse(part);
    if (value == null || value > 255) return null;
    address.add(value);
  }
  return address;
}

bool _isBlockedIpv4(List<int> ip) {
  final int a = ip[0];
  final int b = ip[1];
  final int c = ip[2];

  if (a == 0 || // 本网络及未指定地址。
      a == 10 || // RFC 1918。
      a == 127 || // 回环。
      a >= 224) {
    // 组播、保留段及 255.255.255.255 广播。
    return true;
  }
  if (a == 100 && b >= 64 && b <= 127) return true; // CGNAT。
  if (a == 169 && b == 254) return true; // 链路本地。
  if (a == 172 && b >= 16 && b <= 31) return true; // RFC 1918。
  if (a == 192 && b == 168) return true; // RFC 1918。
  if (a == 192 && b == 0 && c == 0) return true; // IETF 特殊用途。
  if (a == 192 && b == 0 && c == 2) return true; // TEST-NET-1。
  if (a == 192 && b == 88 && c == 99) return true; // 旧 6to4 中继段。
  if (a == 198 && (b == 18 || b == 19)) return true; // 基准测试。
  if (a == 198 && b == 51 && c == 100) return true; // TEST-NET-2。
  if (a == 203 && b == 0 && c == 113) return true; // TEST-NET-3。
  return false;
}

List<int>? _parseIpv6(String rawHost) {
  if (rawHost.isEmpty || rawHost.contains('%')) return null;
  String host = rawHost;

  // 把末尾的十进制 IPv4 转成两个 16 位组，统一走下面的结构校验。
  if (host.contains('.')) {
    final int lastColon = host.lastIndexOf(':');
    if (lastColon < 0) return null;
    final List<int>? ipv4 = _parseIpv4(host.substring(lastColon + 1));
    if (ipv4 == null) return null;
    final int high = (ipv4[0] << 8) | ipv4[1];
    final int low = (ipv4[2] << 8) | ipv4[3];
    host =
        '${host.substring(0, lastColon + 1)}'
        '${high.toRadixString(16)}:${low.toRadixString(16)}';
  }

  final List<String> halves = host.split('::');
  if (halves.length > 2) return null;
  final List<String> left = _ipv6Groups(halves[0]);
  final List<String> right = halves.length == 2
      ? _ipv6Groups(halves[1])
      : <String>[];
  if (left.any((String group) => !_hexGroup.hasMatch(group)) ||
      right.any((String group) => !_hexGroup.hasMatch(group))) {
    return null;
  }

  final int omitted = 8 - left.length - right.length;
  if (halves.length == 1 ? omitted != 0 : omitted < 1) return null;
  final List<String> groups = <String>[
    ...left,
    if (halves.length == 2)
      for (int i = 0; i < omitted; i++) '0',
    ...right,
  ];
  if (groups.length != 8) return null;
  return <int>[for (final String group in groups) int.parse(group, radix: 16)];
}

List<String> _ipv6Groups(String half) {
  return half.isEmpty ? <String>[] : half.split(':');
}

bool _isAllowedIpv6(List<int> ip) {
  final bool allZeroExceptLast = ip.take(7).every((int group) => group == 0);
  if (allZeroExceptLast && (ip[7] == 0 || ip[7] == 1)) {
    return false; // unspecified 与 loopback，包括完整非压缩写法。
  }
  if ((ip[0] & 0xffc0) == 0xfe80) return false; // link-local。
  if ((ip[0] & 0xfe00) == 0xfc00) return false; // ULA。
  if ((ip[0] & 0xff00) == 0xff00) return false; // 组播。
  if (ip[0] == 0x2001 && ip[1] == 0x0db8) return false; // 文档测试段。

  final bool firstFiveZero = ip.take(5).every((int group) => group == 0);
  final bool mapped = firstFiveZero && ip[5] == 0xffff;
  final bool compatible = firstFiveZero && ip[5] == 0;
  if (compatible) return false; // 已废弃的 IPv4-compatible 特殊段。
  if (mapped) {
    final List<int> ipv4 = <int>[
      ip[6] >> 8,
      ip[6] & 0xff,
      ip[7] >> 8,
      ip[7] & 0xff,
    ];
    if (_isBlockedIpv4(ipv4)) return false;
  }
  return true;
}
