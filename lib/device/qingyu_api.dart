import 'dart:convert';

import 'package:http/http.dart' as http;

const String kQingyuProviderId = 'qingyu';
const String kQingyuDefaultBaseUrl = 'http://127.0.0.1:18080/v1';

bool _isAllowedClearHost(Uri uri) {
  if (uri.scheme != 'http') return true;
  final String host = uri.host.toLowerCase();
  return host == '127.0.0.1' || host == 'localhost';
}

/// Qingyu permits cleartext only on 127.0.0.1 or localhost, matching the
/// Android network-security XML exactly. HTTPS endpoints remain supported.
Uri validateQingyuBaseUri(Object value) {
  final Uri uri;
  try {
    uri = value is Uri ? value : Uri.parse(value.toString().trim());
  } on FormatException catch (error) {
    throw ArgumentError.value(
      value,
      'baseUrl',
      '轻语 Base URL 无法解析：${error.message}',
    );
  }
  if (!uri.isAbsolute || uri.host.trim().isEmpty) {
    throw ArgumentError.value(value, 'baseUrl', '轻语 Base URL 必须是带主机的绝对地址');
  }
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw ArgumentError.value(value, 'baseUrl', '轻语只接受 http(s) 地址');
  }
  if (!_isAllowedClearHost(uri)) {
    throw ArgumentError.value(
      value,
      'baseUrl',
      '轻语的明文 HTTP 只允许 127.0.0.1 或 localhost；局域网或公网请显式使用 HTTPS',
    );
  }
  if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
    throw ArgumentError.value(value, 'baseUrl', '轻语 Base URL 不能带用户信息、查询参数或片段');
  }
  return uri;
}

/// Keep every provider's configured endpoint unchanged except redundant slashes.
/// Qingyu additionally receives the narrow cleartext/loopback validation.
String validateSelectedChatBaseUrl({
  required String providerId,
  required String baseUrl,
}) {
  String raw = baseUrl.trim();
  if (providerId == kQingyuProviderId) {
    raw = validateQingyuBaseUri(raw).toString();
  }
  while (raw.endsWith('/')) {
    raw = raw.substring(0, raw.length - 1);
  }
  return raw;
}

Uri _serviceUri(Uri base, String endpoint) {
  final String path = base.path.endsWith('/')
      ? base.path.substring(0, base.path.length - 1)
      : base.path;
  return base.replace(path: '$path/$endpoint', query: null, fragment: null);
}

/// GET /v1/models belongs to the OpenAI-compatible base.
Uri qingyuModelsUri(Uri base) =>
    _serviceUri(validateQingyuBaseUri(base), 'models');

/// GET /health belongs to the service root, not to /v1/health.
Uri qingyuHealthUri(Uri base) {
  final Uri checked = validateQingyuBaseUri(base);
  String path = checked.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  if (path == '/v1') {
    path = '';
  } else if (path.endsWith('/v1')) {
    path = path.substring(0, path.length - 3);
  }
  return checked.replace(path: '$path/health', query: null, fragment: null);
}

Map<String, String> qingyuHeaders(String apiKey) => <String, String>{
  'accept': 'application/json',
  if (apiKey.trim().isNotEmpty) 'authorization': 'Bearer ${apiKey.trim()}',
};

Never _httpFailure(String operation, http.BaseResponse response, String body) {
  final String short = body.length > 300 ? '${body.substring(0, 300)}…' : body;
  throw StateError(
    '$operation失败（HTTP ${response.statusCode}）${short.isEmpty ? '' : '：$short'}',
  );
}

/// Small Qingyu-specific probe/model reader. Chat generation stays in Moss's
/// existing OpenAI-compatible HTTP implementation; this is not another engine.
class QingyuApi {
  QingyuApi({required Uri baseUri, String apiKey = '', http.Client? client})
    : baseUri = validateQingyuBaseUri(baseUri),
      _apiKey = apiKey.trim(),
      _client = client ?? http.Client();

  final Uri baseUri;
  final String _apiKey;
  final http.Client _client;

  Future<Map<String, Object?>> health() async {
    final http.Response response = await _client
        .get(qingyuHealthUri(baseUri), headers: qingyuHeaders(_apiKey))
        .timeout(const Duration(seconds: 8));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      _httpFailure(
        '轻语健康检查',
        response,
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
    }
    final Object? decoded = response.bodyBytes.isEmpty
        ? const <String, Object?>{}
        : jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is Map) return decoded.cast<String, Object?>();
    return <String, Object?>{'status': decoded};
  }

  Future<List<String>> models() async {
    final http.Response response = await _client
        .get(qingyuModelsUri(baseUri), headers: qingyuHeaders(_apiKey))
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      _httpFailure(
        '读取轻语模型',
        response,
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
    }
    final Object? decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map ||
        decoded['object'] != 'list' ||
        decoded['data'] is! List) {
      throw StateError('轻语 /models 的返回格式不是 OpenAI object=list；仍可手工填写实际模型名');
    }
    final Set<String> ids = <String>{};
    for (final Object? row in decoded['data'] as List) {
      if (row is Map &&
          row['id'] != null &&
          row['id'].toString().trim().isNotEmpty) {
        ids.add(row['id'].toString().trim());
      }
    }
    return ids.toList()..sort();
  }
}
