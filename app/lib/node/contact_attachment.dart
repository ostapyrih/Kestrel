import 'dart:convert';
import 'dart:typed_data';

import '../storage/message_attachment.dart';

final _address = RegExp(r'^[0-9a-f]{32}$');

typedef SharedContact = ({String name, String address});

MessageAttachment encodeContactAttachment(SharedContact contact) {
  final address = contact.address.toLowerCase();
  if (!_address.hasMatch(address)) throw ArgumentError('invalid LXMF address');
  final name = contact.name.replaceAll(RegExp(r'[\r\n]'), ' ').trim();
  final escaped = name
      .replaceAll(r'\', r'\\')
      .replaceAll(',', r'\,')
      .replaceAll(';', r'\;');
  return MessageAttachment(
    name: 'contact.vcf',
    kind: AttachmentKind.contact,
    bytes: Uint8List.fromList(
      utf8.encode(
        'BEGIN:VCARD\r\nVERSION:4.0\r\nFN:$escaped\r\nIMPP:lxmf:$address\r\nEND:VCARD\r\n',
      ),
    ),
  );
}

SharedContact? readContactAttachment(MessageAttachment file) {
  if (file.bytes.length > 4096) return null;
  final lines = utf8
      .decode(file.bytes, allowMalformed: true)
      .split(RegExp(r'\r?\n'));
  if (!lines.contains('BEGIN:VCARD') || !lines.contains('END:VCARD')) {
    return null;
  }
  String? name;
  String? address;
  for (final line in lines) {
    if (line.startsWith('FN:')) {
      name = line
          .substring(3)
          .replaceAllMapped(RegExp(r'\\([\\,;])'), (m) => m[1]!);
    } else if (line.toLowerCase().startsWith('impp:lxmf:')) {
      address = line.substring(10).toLowerCase();
    }
  }
  if (address == null || !_address.hasMatch(address)) return null;
  return (
    name: name?.trim().isNotEmpty == true ? name! : address,
    address: address,
  );
}
