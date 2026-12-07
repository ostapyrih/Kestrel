import 'dart:convert';
import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';

import '../storage/message_attachment.dart';

const maxAttachmentBytes = 1024 * 1024;
const maxAttachmentsPerMessage = 8;

bool _validName(String name) =>
    name.trim().isNotEmpty &&
    name != '.' &&
    name != '..' &&
    !RegExp(r'[/\\\x00-\x1f\x7f]').hasMatch(name) &&
    utf8.encode(name).length <= 255;

Map<Object?, Object?> encodeFileAttachments(List<MessageAttachment> files) {
  if (files.isEmpty || files.length > maxAttachmentsPerMessage) {
    throw ArgumentError.value(
      files.length,
      'files',
      'invalid attachment count',
    );
  }
  var remaining = maxAttachmentBytes;
  for (final file in files) {
    remaining -= file.bytes.length;
    if (!_validName(file.name) || remaining < 0) {
      throw ArgumentError('invalid attachment name or size');
    }
  }
  return {
    LxmfField.fileAttachments: [
      for (final file in files) [file.name, file.bytes],
    ],
  };
}

List<MessageAttachment> readFileAttachments(Map<Object?, Object?> fields) {
  var value = fields[LxmfField.fileAttachments];
  if (value is Uint8List && value.length <= maxAttachmentBytes + 4096) {
    try {
      value = unpackb(value);
    } on FormatException {
      return const [];
    } on MsgPackException {
      return const [];
    }
  }
  if (value is! List<Object?>) return const [];
  final files = <MessageAttachment>[];
  var remaining = maxAttachmentBytes;
  for (final entry in value.take(maxAttachmentsPerMessage)) {
    if (entry is! List<Object?> || entry.length != 2) continue;
    final rawName = entry[0];
    final name = rawName is Uint8List && rawName.length <= 255
        ? utf8.decode(rawName, allowMalformed: true)
        : rawName;
    final bytes = entry[1];
    if (name is! String ||
        !_validName(name) ||
        bytes is! Uint8List ||
        bytes.length > remaining) {
      continue;
    }
    remaining -= bytes.length;
    files.add(MessageAttachment(name: name, bytes: bytes));
  }
  return files;
}
