import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kestrel/node/attachment_fields.dart';
import 'package:kestrel/node/contact_attachment.dart';
import 'package:kestrel/node/photo_attachment.dart';
import 'package:kestrel/node/voice_attachment.dart';
import 'package:kestrel/storage/message_attachment.dart';
import 'package:reticulum/reticulum.dart';

void main() {
  test('photo preparation converts to JPEG and keeps the aspect ratio', () {
    final original = img.Image(width: 1600, height: 800);
    final compressed = compressAttachmentPhoto(img.encodePng(original));
    final decoded = img.decodeJpg(compressed)!;
    expect((decoded.width, decoded.height), (1280, 640));
    expect(compressed.length, lessThan(maxAttachmentBytes));
  });

  test('inline photos use FIELD_IMAGE and retain their attachment type', () {
    final bytes = Uint8List.fromList([0xff, 0xd8, 0xff]);
    final fields = encodeFileAttachments([
      MessageAttachment(
        name: 'photo.jpg',
        bytes: bytes,
        kind: AttachmentKind.photo,
      ),
    ]);
    expect(fields.keys, [LxmfField.image]);
    expect(fields[LxmfField.image], ['jpg', bytes]);
    final file = readFileAttachments(fields).single;
    expect(file.kind, AttachmentKind.photo);
    expect(file.bytes, bytes);
  });

  test(
    'vCard preserves LXMF address and escapes names without injecting fields',
    () {
      final contact = (name: r'Smith, A; \', address: 'ab' * 16);
      final file = encodeContactAttachment(contact);
      final received = readFileAttachments(encodeFileAttachments([file]))
          .single;
      expect(received.kind, AttachmentKind.contact);
      expect(readContactAttachment(received), contact);
    },
  );

  test('bundled Codec2 sends voice as LXMF audio in mode 1200', () {
    final file = encodeVoiceAttachment(Uint8List(640));
    final fields = encodeFileAttachments([file]);
    expect(fields, {
      LxmfField.audio: [codec2VoiceSendMode, file.bytes],
    });
    expect(file.bytes.length, 6);
    final received = readFileAttachments(fields).single;
    expect(received.kind, AttachmentKind.voice);
    final wav = playableVoice(received)!;
    expect(String.fromCharCodes(wav.take(4)), 'RIFF');
    expect(wav.length, 684);
  });

  test('reads longer Codec2 3200 messages sent by default in Rettui', () {
    final frames = Uint8List(8 * 50 * 20);
    final fields = {
      LxmfField.audio: [9, frames],
    };
    final received = readFileAttachments(fields).single;
    expect(received.kind, AttachmentKind.voice);
    expect(encodeFileAttachments([received]), fields);
    expect(playableVoice(received)?.length, 44 + 8000 * 20 * 2);
  });

  test('a fast link sends voice in Codec2 3200, as Rettui does', () {
    final file = encodeVoiceAttachment(
      Uint8List(640),
      mode: codec2VoiceFastMode,
    );
    expect(file.name, 'voice-9.c2');
    expect(file.bytes.length, 16); // two 160-sample frames of 8 bytes
    expect(encodeFileAttachments([file]), {
      LxmfField.audio: [9, file.bytes],
    });
  });

  test('a voice preview has its length and a waveform', () {
    final pcm = ByteData(8000 * 2 * 2); // 2 s: silence, then a tone
    for (var i = 8000; i < 16000; i++) {
      pcm.setInt16(i * 2, (math.sin(i / 4) * 12000).round(), Endian.little);
    }
    final file = encodeVoiceAttachment(pcm.buffer.asUint8List());
    final preview = voicePreview(file)!;
    expect(preview.length, const Duration(seconds: 2));
    expect(preview.levels, hasLength(voiceBars));
    expect(preview.levels.first, lessThan(.3));
    expect(preview.levels.last, greaterThan(.5));
    expect(
      voicePreview(
        MessageAttachment(
          name: 'voice.wav',
          bytes: Uint8List(4),
          kind: AttachmentKind.voice,
        ),
      ),
      isNull,
    );
  });

  test('rejects a voice attachment with no Codec2 mode', () {
    final file = MessageAttachment(
      name: 'voice.wav',
      kind: AttachmentKind.voice,
      bytes: Uint8List(44),
    );
    expect(() => encodeFileAttachments([file]), throwsArgumentError);
  });
}
