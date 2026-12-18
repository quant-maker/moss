/// Pure-Dart evidence models for one visible SOUL accessibility capture.
///
/// These objects do not call a platform channel, load files, persist themselves,
/// decode attachments, fetch URLs, or infer who authored a visible node.
library;

class SoulContextParseException implements Exception {
  const SoulContextParseException(this.message);

  final String message;

  @override
  String toString() => 'SoulContextParseException: $message';
}

class SoulNodeBounds {
  const SoulNodeBounds({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final int left;
  final int top;
  final int right;
  final int bottom;

  int get width => right - left;
  int get height => bottom - top;

  Map<String, Object> toMap() => <String, Object>{
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
  };

  Map<String, Object> toJson() => toMap();
}

class SoulVisibleNode {
  const SoulVisibleNode({
    required this.text,
    this.className,
    this.viewId,
    this.bounds,
    this.path,
    String kind = kindUi,
  }) : kind = kind == kindText || kind == kindAttachmentHint ? kind : kindUi;

  static const String kindText = 'text';
  static const String kindAttachmentHint = 'attachment_hint';
  static const String kindUi = 'ui';
  static const String directionUnknown = 'unknown';

  /// Visible text exactly as supplied, including duplicates, emoji and NUL.
  final String text;
  final String? className;
  final String? viewId;
  final SoulNodeBounds? bounds;
  final String? path;
  final String kind;

  /// Accessibility visibility does not establish authorship or direction.
  final String direction = directionUnknown;

  /// A source locator only; it is not a person, sender, or message author.
  String get target {
    for (final String? candidate in <String?>[viewId, path, className]) {
      if (candidate != null && candidate.isNotEmpty) return candidate;
    }
    return 'unknown';
  }

  static SoulVisibleNode? fromMap(Object? value, [String field = 'node']) {
    final Map<Object?, Object?> raw = _stringKeyedMap(value, field);
    final bool isPassword = _optionalBool(raw, 'isPassword', field);
    final bool isEditable = _optionalBool(raw, 'isEditable', field);
    if (isPassword || isEditable) return null;

    return SoulVisibleNode(
      text: _optionalString(raw, 'text', field) ?? '',
      className: _optionalString(raw, 'className', field),
      viewId: _optionalString(raw, 'viewId', field),
      bounds: _nodeBounds(raw, field),
      path: _optionalString(raw, 'path', field),
      kind: _optionalString(raw, 'kind', field) ?? kindUi,
    );
  }

  static SoulVisibleNode? fromJson(Object? value) => fromMap(value);

  Map<String, Object?> toMap() => <String, Object?>{
    'text': text,
    'className': className,
    'viewId': viewId,
    'kind': kind,
    'bounds': bounds?.toMap(),
    'path': path,
    'direction': direction,
  };

  Map<String, Object?> toJson() => toMap();
}

class SoulContextSnapshot {
  SoulContextSnapshot({
    required this.ok,
    required this.granted,
    required this.capturing,
    required this.active,
    required this.capturedAt,
    required this.expectedSession,
    required List<SoulVisibleNode> nodes,
    this.skippedInputs = 0,
    this.secretsSkipped = 0,
    this.truncated = false,
    this.error = '',
  }) : nodes = List<SoulVisibleNode>.unmodifiable(nodes),
       source = sourceName,
       sourceVersion = currentSourceVersion,
       readLimitations = limitationText;

  static const String sourceName = 'soul_accessibility';
  static const int currentSourceVersion = 1;
  static const String limitationText =
      'Visible accessibility nodes only; attachment_hint is not decoded image '
      'content. No URL fetching, speaker attribution, per-message authored time, '
      'contact enumeration, or free-form read intent. capturedAt is the read '
      'time, not when an author said a message. Sensitive and editable nodes '
      'are discarded.';

  final bool ok;
  final bool granted;
  final bool capturing;
  final bool active;

  /// Native read time in milliseconds since epoch; null stays unknown.
  final int? capturedAt;
  final String? expectedSession;
  final List<SoulVisibleNode> nodes;
  final int skippedInputs;
  final int secretsSkipped;
  final bool truncated;
  final String error;
  final String source;
  final int sourceVersion;
  final String readLimitations;

  /// Conservative capture state, not proof of session match or message delivery.
  bool get isReadable => ok && granted && capturing && active && error.isEmpty;

  factory SoulContextSnapshot.fromMap(Object? value) {
    final Map<Object?, Object?> raw = _stringKeyedMap(value, 'snapshot');
    _validateArchiveMetadata(raw);

    final Object? rawNodes = raw['nodes'];
    if (rawNodes != null && rawNodes is! List) {
      throw const SoulContextParseException('snapshot.nodes must be a list.');
    }

    final List<Object?> nodeList = rawNodes == null
        ? const <Object?>[]
        : (rawNodes as List).cast<Object?>();
    final List<SoulVisibleNode> nodes = <SoulVisibleNode>[];
    var locallySkippedInputs = 0;
    var locallySkippedSecrets = 0;
    for (var index = 0; index < nodeList.length; index++) {
      final Object? rawNode = nodeList[index];
      final String field = 'snapshot.nodes[$index]';
      final Map<Object?, Object?> nodeMap = _stringKeyedMap(rawNode, field);
      final bool isPassword = _optionalBool(nodeMap, 'isPassword', field);
      final bool isEditable = _optionalBool(nodeMap, 'isEditable', field);
      if (isPassword || isEditable) {
        locallySkippedInputs++;
        if (isPassword) locallySkippedSecrets++;
        continue;
      }
      final SoulVisibleNode? node = SoulVisibleNode.fromMap(nodeMap, field);
      if (node != null) nodes.add(node);
    }

    return SoulContextSnapshot(
      ok: _optionalBool(raw, 'ok', 'snapshot'),
      granted: _optionalBool(raw, 'granted', 'snapshot'),
      capturing: _optionalBool(raw, 'capturing', 'snapshot'),
      active: _optionalBool(raw, 'active', 'snapshot'),
      capturedAt: _optionalInt(raw, 'capturedAt', 'snapshot'),
      expectedSession: _optionalString(raw, 'expectedSession', 'snapshot'),
      nodes: nodes,
      skippedInputs:
          _nonNegativeCount(raw, 'skippedInputs') + locallySkippedInputs,
      secretsSkipped:
          _nonNegativeCount(raw, 'secretsSkipped') + locallySkippedSecrets,
      truncated: _optionalBool(raw, 'truncated', 'snapshot'),
      error: _optionalString(raw, 'error', 'snapshot') ?? '',
    );
  }

  factory SoulContextSnapshot.fromJson(Object? value) =>
      SoulContextSnapshot.fromMap(value);

  Map<String, Object?> toMap() => <String, Object?>{
    'sourceVersion': sourceVersion,
    'source': source,
    'readLimitations': readLimitations,
    'ok': ok,
    'granted': granted,
    'capturing': capturing,
    'active': active,
    'capturedAt': capturedAt,
    'expectedSession': expectedSession,
    'nodes': <Map<String, Object?>>[
      for (final SoulVisibleNode node in nodes) node.toMap(),
    ],
    'skippedInputs': skippedInputs,
    'secretsSkipped': secretsSkipped,
    'truncated': truncated,
    'error': error,
  };

  Map<String, Object?> toJson() => toMap();

  static void _validateArchiveMetadata(Map<Object?, Object?> raw) {
    final Object? source = raw['source'];
    if (source != null && source != sourceName) {
      throw const SoulContextParseException(
        'snapshot.source must be soul_accessibility when supplied.',
      );
    }
    final Object? version = raw['sourceVersion'];
    if (version != null &&
        (version is! int || version != currentSourceVersion)) {
      throw const SoulContextParseException(
        'snapshot.sourceVersion must be 1 when supplied.',
      );
    }
  }
}

Map<Object?, Object?> _stringKeyedMap(Object? value, String field) {
  if (value is! Map) {
    throw SoulContextParseException('$field must be an object.');
  }
  for (final Object? key in value.keys) {
    if (key is! String) {
      throw SoulContextParseException('$field keys must be strings.');
    }
  }
  return value.cast<Object?, Object?>();
}

bool _optionalBool(Map<Object?, Object?> raw, String key, String field) {
  final Object? value = raw[key];
  if (value == null) return false;
  if (value is! bool) {
    throw SoulContextParseException('$field.$key must be a boolean.');
  }
  return value;
}

String? _optionalString(Map<Object?, Object?> raw, String key, String field) {
  final Object? value = raw[key];
  if (value == null) return null;
  if (value is! String) {
    throw SoulContextParseException('$field.$key must be a string or null.');
  }
  return value;
}

int? _optionalInt(Map<Object?, Object?> raw, String key, String field) {
  final Object? value = raw[key];
  if (value == null) return null;
  if (value is! int) {
    throw SoulContextParseException('$field.$key must be an integer or null.');
  }
  return value;
}

int _nonNegativeCount(Map<Object?, Object?> raw, String key) {
  final int value = _optionalInt(raw, key, 'snapshot') ?? 0;
  if (value < 0) {
    throw SoulContextParseException('snapshot.$key must not be negative.');
  }
  return value;
}

SoulNodeBounds? _nodeBounds(Map<Object?, Object?> raw, String nodeField) {
  const String field = 'bounds';
  final Object? boxed = raw[field];
  if (boxed != null) {
    if (boxed is Map) {
      final Map<Object?, Object?> map = _stringKeyedMap(
        boxed,
        '$nodeField.bounds',
      );
      return SoulNodeBounds(
        left: _requiredCoordinate(map, 'left', '$nodeField.bounds'),
        top: _requiredCoordinate(map, 'top', '$nodeField.bounds'),
        right: _requiredCoordinate(map, 'right', '$nodeField.bounds'),
        bottom: _requiredCoordinate(map, 'bottom', '$nodeField.bounds'),
      );
    }
    if (boxed is List) {
      if (boxed.length != 4) {
        throw SoulContextParseException(
          '$nodeField.bounds list must contain left, top, right and bottom.',
        );
      }
      final Map<Object?, Object?> coordinates = <Object?, Object?>{
        'left': boxed[0],
        'top': boxed[1],
        'right': boxed[2],
        'bottom': boxed[3],
      };
      return SoulNodeBounds(
        left: _requiredCoordinate(coordinates, 'left', '$nodeField.bounds'),
        top: _requiredCoordinate(coordinates, 'top', '$nodeField.bounds'),
        right: _requiredCoordinate(coordinates, 'right', '$nodeField.bounds'),
        bottom: _requiredCoordinate(coordinates, 'bottom', '$nodeField.bounds'),
      );
    }
    throw SoulContextParseException(
      '$nodeField.bounds must be an object, four-item list or null.',
    );
  }

  const List<String> coordinates = <String>['left', 'top', 'right', 'bottom'];
  final bool anyPresent = coordinates.any((String key) => raw[key] != null);
  if (!anyPresent) return null;
  return SoulNodeBounds(
    left: _requiredCoordinate(raw, 'left', nodeField),
    top: _requiredCoordinate(raw, 'top', nodeField),
    right: _requiredCoordinate(raw, 'right', nodeField),
    bottom: _requiredCoordinate(raw, 'bottom', nodeField),
  );
}

int _requiredCoordinate(Map<Object?, Object?> raw, String key, String field) {
  final Object? value = raw[key];
  if (value is! int) {
    throw SoulContextParseException(
      '$field.$key must be an integer; all four coordinates are required.',
    );
  }
  return value;
}
