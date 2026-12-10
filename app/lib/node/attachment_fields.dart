import 'dart:convert';
import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';

import '../storage/message_attachment.dart';
import 'location_fields.dart';
import 'voice_attachment.dart';

const maxAttachmentBytes = 1024 * 1024;
const maxAttachmentsPerMessage = 8;

class AttachmentFastLinkRequired implements Exception {
  const AttachmentFastLinkRequired();
}

/// A paper message needs the peer's public key, known once it announced.
class PaperRecipientUnknown implements Exception {
  const PaperRecipientUnknown();
}

/// The paper message does not fit one QR code.
class PaperTooLong implements Exception {
  const PaperTooLong();
}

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
  final photos = files
      .where((file) => file.kind == AttachmentKind.photo)
      .toList();
  final voice = files
      .where((file) => file.kind == AttachmentKind.voice)
      .toList();
  final location = files
      .where((file) => file.kind == AttachmentKind.location)
      .toList();
  if (photos.length > 1 || voice.length > 1 || location.length > 1) {
    throw ArgumentError(
      'only one inline image, voice recording or location per message',
    );
  }
  final regular = files.where(
    (file) =>
        !photos.contains(file) &&
        !voice.contains(file) &&
        !location.contains(file),
  );
  final mode = voice.isEmpty ? null : codec2ModeForVoiceFile(voice.single.name);
  if (voice.isNotEmpty) {
    final format = codec2VoiceModes[mode];
    final length = voice.single.bytes.length;
    if (format == null || length == 0 || length % format.bytes != 0) {
      throw ArgumentError('invalid Codec2 attachment');
    }
  }
  return {
    if (photos.isNotEmpty) LxmfField.image: ['jpg', photos.single.bytes],
    if (voice.isNotEmpty) LxmfField.audio: [mode, voice.single.bytes],
    if (location.isNotEmpty) LxmfField.telemetry: location.single.bytes,
    if (regular.isNotEmpty)
      LxmfField.fileAttachments: [
        for (final file in regular) [file.name, file.bytes],
      ],
  };
}

List<Object?>? _readList(Object? value) {
  if (value is Uint8List && value.length <= maxAttachmentBytes + 4096) {
    try {
      value = unpackb(value);
    } on FormatException {
      return null;
    } on MsgPackException {
      return null;
    }
  }
  return value is List<Object?> ? value : null;
}

List<MessageAttachment> readFileAttachments(Map<Object?, Object?> fields) {
  final files = <MessageAttachment>[];
  var remaining = maxAttachmentBytes;
  void add(String name, Uint8List bytes, AttachmentKind kind) {
    if (bytes.length > remaining || files.length == maxAttachmentsPerMessage) {
      return;
    }
    remaining -= bytes.length;
    files.add(MessageAttachment(name: name, bytes: bytes, kind: kind));
  }

  final photo = _readList(fields[LxmfField.image]);
  if (photo case [final format, Uint8List bytes]) {
    final ext = format is Uint8List
        ? utf8.decode(format, allowMalformed: true)
        : format;
    if (const {'jpg', 'jpeg', 'png', 'webp'}.contains(ext)) {
      add('photo.$ext', bytes, AttachmentKind.photo);
    }
  }
  final voice = _readList(fields[LxmfField.audio]);
  if (voice case [int mode, Uint8List bytes]) {
    final format = codec2VoiceModes[mode];
    if (format != null &&
        bytes.isNotEmpty &&
        bytes.length % format.bytes == 0) {
      final name = mode == codec2VoiceSendMode ? 'voice.c2' : 'voice-$mode.c2';
      add(name, bytes, AttachmentKind.voice);
    }
  }
  final telemetry = fields[LxmfField.telemetry];
  if (telemetry is Uint8List && decodeTelemetry(telemetry) != null) {
    add(locationAttachmentName, telemetry, AttachmentKind.location);
  }
  final value = _readList(fields[LxmfField.fileAttachments]) ?? const [];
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
    final lower = name.toLowerCase();
    final kind = lower.endsWith('.vcf')
        ? AttachmentKind.contact
        : AttachmentKind.file;
    add(name, bytes, kind);
  }
  return files;
}
