import 'dart:convert';
import 'dart:typed_data';

/// Reject incompatible audio instead of interpreting arbitrary bytes as PCM.
Float32List decodeAsrWav(Uint8List bytes) {
  String tag(int at) => String.fromCharCodes(bytes.sublist(at, at + 4));
  if (bytes.length < 12 || tag(0) != 'RIFF' || tag(8) != 'WAVE') {
    throw const FormatException('需要 16 kHz 单声道 PCM16 WAV');
  }
  final view = ByteData.sublistView(bytes);
  var formatOk = false;
  Uint8List? pcm;
  for (var offset = 12; offset + 8 <= bytes.length;) {
    final size = view.getUint32(offset + 4, Endian.little);
    final start = offset + 8;
    if (start + size > bytes.length) {
      throw const FormatException('WAV 文件未写完');
    }
    if (tag(offset) == 'fmt ') {
      formatOk =
          size >= 16 &&
          view.getUint16(start, Endian.little) == 1 &&
          view.getUint16(start + 2, Endian.little) == 1 &&
          view.getUint32(start + 4, Endian.little) == 16000 &&
          view.getUint16(start + 12, Endian.little) == 2 &&
          view.getUint16(start + 14, Endian.little) == 16;
    } else if (tag(offset) == 'data') {
      pcm = Uint8List.sublistView(bytes, start, start + size);
    }
    offset = start + size + (size.isOdd ? 1 : 0);
  }
  if (!formatOk || pcm == null || pcm.length.isOdd) {
    throw const FormatException('需要完整的 16 kHz 单声道 PCM16 WAV');
  }
  final data = ByteData.sublistView(pcm);
  return Float32List.fromList(<double>[
    for (var i = 0; i < pcm.length; i += 2)
      data.getInt16(i, Endian.little) / 32768.0,
  ]);
}

/// TinyASR emits per-character Chinese words with `join:true`, and per-word
/// Latin output without it. Preserve both spacing and repeated words.
String tinyAsrWordsText(Iterable<String> pieces) {
  final text = StringBuffer();
  for (final piece in pieces) {
    final value = jsonDecode(piece);
    if (value is! List) throw const FormatException('TinyASR 返回了错误的词表');
    for (final word in value) {
      if (word is! Map || word['text'] is! String) {
        throw const FormatException('TinyASR 返回了错误的文字');
      }
      final part = word['text'] as String;
      if (part.isEmpty) continue;
      if (text.isNotEmpty && word['join'] != true && !part.startsWith('\n')) {
        text.write(' ');
      }
      text.write(part);
    }
  }
  return text.toString().trim();
}
