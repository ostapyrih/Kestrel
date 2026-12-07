import 'dart:typed_data';

/// A message attachment independent of its picker, recorder or wire format.
final class MessageAttachment {
  MessageAttachment({required this.name, required Uint8List bytes})
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView();

  final String name;
  final Uint8List bytes;
}
