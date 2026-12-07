import 'dart:typed_data';

enum AttachmentKind { file, photo, contact, voice }

/// A message attachment independent of its picker, recorder or wire format.
final class MessageAttachment {
  MessageAttachment({
    required this.name,
    required Uint8List bytes,
    this.kind = AttachmentKind.file,
  }) : bytes = Uint8List.fromList(bytes).asUnmodifiableView();

  final AttachmentKind kind;
  final String name;
  final Uint8List bytes;
}
