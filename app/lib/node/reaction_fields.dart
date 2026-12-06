import 'dart:convert';
import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';

typedef WireReaction = ({String target, String emoji, bool removed});

const reactionTag = 'reaction:';
const _ratspeakV2 = 'ratspeak.chat.v2';
const _ratspeakV1 = 'ratspeak.chat.v1';
final _hash = RegExp(r'^[0-9a-fA-F]{64}$');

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
  try {
    final standard = fields[LxmfField.reaction];
    if (standard is Map) return _reaction(standard[0], standard[1]);
    final legacy = fields[0x10];
    if (legacy is Map && legacy.containsKey('reaction_to')) {
      return _reaction(legacy['reaction_to'], legacy['emoji']);
    }
    final type = _text(fields[LxmfField.customType]);
    final bytes = fields[LxmfField.customData];
    if ((type == _ratspeakV2 || type == _ratspeakV1) &&
        bytes is Uint8List &&
        bytes.length <= 512) {
      final data = unpackb(bytes);
      if (data is Map &&
          data['kind'] == 'reaction' &&
          const {'add', 'remove'}.contains(data['action'])) {
        return _reaction(
          data['target'],
          data['emoji'],
          removed: data['action'] == 'remove',
        );
      }
    }
  } on FormatException {
    return null;
  } on MsgPackException {
    return null;
  }
  return null;
}

String? _text(Object? value) => switch (value) {
  String text => text,
  Uint8List bytes => utf8.decode(bytes),
  _ => null,
};

WireReaction? _reaction(Object? hash, Object? content, {bool removed = false}) {
  final target = hash is Uint8List && hash.length == 32
      ? toHex(hash)
      : _text(hash)?.toLowerCase();
  final emoji = _text(content);
  if (target == null ||
      !_hash.hasMatch(target) ||
      emoji == null ||
      emoji.trim().isEmpty ||
      utf8.encode(emoji).length > 64) {
    return null;
  }
  return (target: target, emoji: emoji, removed: removed);
}
