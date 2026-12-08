import 'dart:typed_data';

import '../node/attachment_fields.dart' show maxAttachmentBytes;
import '../node/voice_attachment.dart';
import '../storage/message_attachment.dart';
import 'codec.dart';

const _imageTypes = {'jpg', 'jpeg', 'png', 'webp'};

/// Whether the app can show [f] once its bytes are fetched: the same formats
/// a direct LXMF message may carry (see `readFileAttachments`).
bool bridgeFileSupported(BridgeFile f) => switch (f.kind) {
  'image' => _imageTypes.contains(f.type),
  'audio' => codec2VoiceModes.containsKey(f.mode),
  _ => f.name.trim().isNotEmpty,
};

/// The bridge attachments of one message the app fetches: supported formats
/// within the per-message byte budget, in wire order.
List<BridgeFile> bridgeFilesToFetch(List<BridgeFile> files) {
  final out = <BridgeFile>[];
  var remaining = maxAttachmentBytes;
  for (final f in files) {
    if (!bridgeFileSupported(f) || f.size > remaining) continue;
    remaining -= f.size;
    out.add(f);
  }
  return out;
}

/// [data] of [f] as a stored attachment, or null when it is not valid.
MessageAttachment? attachmentFromBridge(BridgeFile f, Uint8List data) {
  if (data.isEmpty || data.length > maxAttachmentBytes) return null;
  switch (f.kind) {
    case 'image':
      final type = f.type == 'jpeg' ? 'jpg' : f.type;
      if (!_imageTypes.contains(type)) return null;
      return MessageAttachment(
        name: 'photo.$type',
        bytes: data,
        kind: AttachmentKind.photo,
      );
    case 'audio':
      final mode = f.mode;
      final format = codec2VoiceModes[mode];
      if (mode == null || format == null || data.length % format.bytes != 0) {
        return null;
      }
      return MessageAttachment(
        name: mode == codec2VoiceSendMode ? 'voice.c2' : 'voice-$mode.c2',
        bytes: data,
        kind: AttachmentKind.voice,
      );
    default:
      final name = f.name.split(RegExp(r'[/\\]')).last.trim();
      if (name.isEmpty || name == '.' || name == '..') return null;
      return MessageAttachment(
        name: name,
        bytes: data,
        kind: name.toLowerCase().endsWith('.vcf')
            ? AttachmentKind.contact
            : AttachmentKind.file,
      );
  }
}

/// `attachments` of `/send_lxmf` (protocol v4) for stored attachments.
List<Map<String, Object?>> bridgeAttachmentsArg(
  List<MessageAttachment> files,
) => [
  for (final f in files)
    switch (f.kind) {
      AttachmentKind.photo => {'kind': 'image', 'type': 'jpg', 'data': f.bytes},
      AttachmentKind.voice => {
        'kind': 'audio',
        'mode': codec2ModeForVoiceFile(f.name) ?? codec2VoiceSendMode,
        'data': f.bytes,
      },
      _ => {'kind': 'file', 'name': f.name, 'data': f.bytes},
    },
];
