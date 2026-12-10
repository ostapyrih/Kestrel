import 'dart:typed_data';

/// What an attachment is. A location travels as LXMF telemetry (Sideband's
/// field 0x02), not as a file.
enum AttachmentKind { file, photo, contact, voice, location }

/// A message attachment independent of its picker, recorder or wire format.
final class MessageAttachment {
  MessageAttachment({
    required this.name,
    required Uint8List bytes,
    this.kind = AttachmentKind.file,
    int? size,
    this.source,
  }) : bytes = Uint8List.fromList(bytes).asUnmodifiableView(),
       size = size ?? bytes.length;

  /// An attachment whose bytes are still on another device of the group
  /// ([source], a device id): only its name, kind and [size] are known here
  /// until it is fetched.
  MessageAttachment.remote({
    required this.name,
    required this.kind,
    required this.size,
    required String this.source,
  }) : bytes = Uint8List(0).asUnmodifiableView();

  final AttachmentKind kind;
  final String name;

  /// The content; empty while [isRemote].
  final Uint8List bytes;

  /// Size of the content in bytes (also known for a remote attachment).
  final int size;

  /// The device of the group that holds the bytes, when this device does not.
  final String? source;

  bool get isRemote => source != null;
}
