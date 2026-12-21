import 'package:characters/characters.dart';

/// A message actually sent by the owner, not an author found in a public feed.
/// [at] is the timestamp on that real conversation record, not a made-up date.
typedef OwnerUtterance = ({String text, DateTime at});

/// A bounded excerpt of the latest owner-provided text. The original stays in
/// the conversation store. A clipped excerpt must never pretend to be the full quote.
typedef OwnerTopic = ({String excerpt, DateTime at, bool clipped});

OwnerTopic? latestOwnerTopic(
  Iterable<OwnerUtterance> messages, {
  int maxCharacters = 140,
}) {
  if (maxCharacters <= 0) {
    throw ArgumentError.value(maxCharacters, 'maxCharacters');
  }
  final utterances = messages.where((m) => m.text.trim().isNotEmpty);
  if (utterances.isEmpty) return null;
  final latest = utterances.last;
  final characters = latest.text.characters;
  final clipped = characters.length > maxCharacters;
  return (
    excerpt: clipped
        ? '${characters.take(maxCharacters).toString()}…'
        : latest.text,
    at: latest.at,
    clipped: clipped,
  );
}

/// Explain provenance without manufacturing an emotion, a shared acquaintance,
/// or another occasion on the owner's behalf. Empty if the owner has not spoken.
String ownerConversationHint(OwnerTopic? topic) {
  if (topic == null) return '';
  final part = topic.clipped ? '（这段原文较长，下面是节选）' : '';
  return '他真的说过这件事，记录时间是 ${topic.at.toLocal()}。$part\n'
      '「${topic.excerpt}」\n'
      '如果想接着聊，就说你对这件事真实的想法，而不是把他的原话再复述一遍。'
      '这条记录不告诉你他此刻的心情；也不要据此虚构他的日常或你们共同认识的人。';
}
