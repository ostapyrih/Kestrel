import 'dart:convert';
import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';

import 'chat_fields.dart';

typedef WireReaction = ({String target, String emoji, bool removed});

const reactionTag = 'reaction:';
const _ratspeakV2 = 'ratspeak.chat.v2';
const _ratspeakV1 = 'ratspeak.chat.v1';

Map<Object?, Object?> reactionFields(WireReaction reaction) {
  final target = fromHex(reaction.target);
  return {
    if (!reaction.removed)
      LxmfField.reaction: {
        0: target,
        1: Uint8List.fromList(utf8.encode(reaction.emoji)),
      },
    // Ratspeak's extension names the precise emoji being removed.
    LxmfField.customType: Uint8List.fromList(utf8.encode(_ratspeakV2)),
    LxmfField.customData: packb({
      'kind': 'reaction',
      'target': target,
      'emoji': reaction.emoji,
      'action': reaction.removed ? 'remove' : 'add',
    }),
  };
}

WireReaction? readReaction(Map<Object?, Object?> fields) {
  final standard = chatFieldMap(fields[LxmfField.reaction]);
  final legacy = chatFieldMap(fields[0x10]);
  final type = chatFieldText(fields[LxmfField.customType]);
  final envelope = type == _ratspeakV2 || type == _ratspeakV1
      ? chatFieldMap(fields[LxmfField.customData])
      : null;
  if (envelope?['kind'] == 'reaction' && envelope?['action'] == 'remove') {
    return _reaction(envelope?['target'], envelope?['emoji'], removed: true);
  }
  return _reaction(
        standard?[0] ?? standard?['0'],
        standard?[1] ?? standard?['1'],
      ) ??
      _reaction(legacy?['reaction_to'], legacy?['emoji']) ??
      (envelope?['kind'] == 'reaction' && envelope?['action'] == 'add'
          ? _reaction(envelope?['target'], envelope?['emoji'])
          : null);
}

WireReaction? _reaction(Object? hash, Object? content, {bool removed = false}) {
  final target = chatFieldHash(hash);
  final emoji = chatFieldText(content);
  if (target == null ||
      emoji == null ||
      emoji.trim().isEmpty ||
      utf8.encode(emoji).length > 64) {
    return null;
  }
  return (target: target, emoji: emoji, removed: removed);
}
