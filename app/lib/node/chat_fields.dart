import 'dart:convert';
import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';

final _hash = RegExp(r'^[0-9a-fA-F]{64}$');

/// Some clients put an encoded MessagePack map inside the field's binary
/// value. Decode only bounded metadata, never arbitrary attachment fields.
Map<Object?, Object?>? chatFieldMap(Object? value) {
  if (value is Uint8List && value.length <= 512) {
    try {
      value = unpackb(value);
    } on MsgPackException {
      return null;
    } on FormatException {
      return null;
    }
  }
  return value is Map<Object?, Object?> ? value : null;
}

String? chatFieldText(Object? value) {
  if (value is String) return value;
  if (value is! Uint8List) return null;
  try {
    return utf8.decode(value);
  } on FormatException {
    return null;
  }
}

String? chatFieldHash(Object? value) {
  if (value is Uint8List && value.length == 32) return toHex(value);
  final text = chatFieldText(value);
  return text != null && _hash.hasMatch(text) ? text.toLowerCase() : null;
}
