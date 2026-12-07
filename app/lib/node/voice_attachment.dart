import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../storage/message_attachment.dart';

const voiceSampleRate = 8000;
const maxVoiceSeconds = 15;
const _maxReceivedVoiceSeconds = 300;
const codec2VoiceSendMode = 4;

// LXMF audio mode → Codec2 ABI mode and frame dimensions.
const codec2VoiceModes = {
  3: (codec: 8, samples: 320, bytes: 4),
  4: (codec: 5, samples: 320, bytes: 6),
  5: (codec: 4, samples: 320, bytes: 7),
  6: (codec: 3, samples: 320, bytes: 7),
  7: (codec: 2, samples: 320, bytes: 8),
  8: (codec: 1, samples: 160, bytes: 6),
  9: (codec: 0, samples: 160, bytes: 8),
};

int? codec2ModeForVoiceFile(String name) {
  if (name == 'voice.c2') return codec2VoiceSendMode;
  final match = RegExp(r'^voice-([3-9])\.c2$').firstMatch(name);
  return match == null ? null : int.parse(match[1]!);
}

const _asset = 'package:kestrel/codec2';

@Native<Pointer<Void> Function(Int32)>(
  assetId: _asset,
  symbol: 'kestrel_codec2_create',
)
external Pointer<Void> _create(int mode);

@Native<Void Function(Pointer<Void>)>(
  assetId: _asset,
  symbol: 'kestrel_codec2_destroy',
)
external void _destroy(Pointer<Void> codec);

@Native<Void Function(Pointer<Void>, Pointer<Uint8>, Pointer<Int16>)>(
  assetId: _asset,
  symbol: 'kestrel_codec2_encode',
)
external void _encode(
  Pointer<Void> codec,
  Pointer<Uint8> bits,
  Pointer<Int16> pcm,
);

@Native<Void Function(Pointer<Void>, Pointer<Int16>, Pointer<Uint8>)>(
  assetId: _asset,
  symbol: 'kestrel_codec2_decode',
)
external void _decode(
  Pointer<Void> codec,
  Pointer<Int16> pcm,
  Pointer<Uint8> bits,
);

MessageAttachment encodeVoiceAttachment(Uint8List pcm) {
  if (pcm.isEmpty ||
      pcm.length.isOdd ||
      pcm.length > voiceSampleRate * maxVoiceSeconds * 2) {
    throw ArgumentError('invalid PCM recording');
  }
  final frames = _codecFrames(pcm, codec2VoiceSendMode, encode: true);
  if (frames == null) throw StateError('Codec2 could not encode the recording');
  return MessageAttachment(
    name: 'voice.c2',
    bytes: frames,
    kind: AttachmentKind.voice,
  );
}

Uint8List? playableVoice(MessageAttachment file) {
  final mode = codec2ModeForVoiceFile(file.name);
  if (mode == null) return null;
  final pcm = _codecFrames(file.bytes, mode, encode: false);
  return pcm == null ? null : _wav(pcm);
}

Uint8List? _codecFrames(Uint8List input, int mode, {required bool encode}) {
  final format = codec2VoiceModes[mode];
  if (format == null || input.isEmpty) return null;
  final pcmFrame = format.samples * 2;
  final frameSize = encode ? pcmFrame : format.bytes;
  final seconds = encode ? maxVoiceSeconds : _maxReceivedVoiceSeconds;
  final maxFrames = voiceSampleRate * seconds ~/ format.samples;
  final frameCount = (input.length + frameSize - 1) ~/ frameSize;
  if (frameCount > maxFrames || (!encode && input.length % frameSize != 0)) {
    return null;
  }
  final codec = _create(format.codec);
  if (codec == nullptr) return null;
  final pcm = calloc<Int16>(format.samples);
  final bits = calloc<Uint8>(format.bytes);
  try {
    final inputBuffer = encode
        ? pcm.cast<Uint8>().asTypedList(pcmFrame)
        : bits.asTypedList(format.bytes);
    final outputBuffer = encode
        ? bits.asTypedList(format.bytes)
        : pcm.cast<Uint8>().asTypedList(pcmFrame);
    final output = Uint8List(frameCount * outputBuffer.length);
    for (var i = 0; i < frameCount; i++) {
      final offset = i * frameSize;
      final end = (offset + frameSize).clamp(0, input.length);
      inputBuffer.fillRange(0, frameSize, 0);
      inputBuffer.setRange(0, end - offset, input, offset);
      if (encode) {
        _encode(codec, bits, pcm);
      } else {
        _decode(codec, pcm, bits);
      }
      output.setRange(
        i * outputBuffer.length,
        (i + 1) * outputBuffer.length,
        outputBuffer,
      );
    }
    return output;
  } finally {
    calloc.free(pcm);
    calloc.free(bits);
    _destroy(codec);
  }
}

// The platform player needs a local PCM container. LXMF carries Codec2 frames.
Uint8List _wav(Uint8List pcm) {
  final buffer = Uint8List(44 + pcm.length);
  final view = ByteData.sublistView(buffer);
  buffer.setAll(0, 'RIFF'.codeUnits);
  view.setUint32(4, buffer.length - 8, Endian.little);
  buffer.setAll(8, 'WAVEfmt '.codeUnits);
  view.setUint32(16, 16, Endian.little);
  view.setUint16(20, 1, Endian.little);
  view.setUint16(22, 1, Endian.little);
  view.setUint32(24, voiceSampleRate, Endian.little);
  view.setUint32(28, voiceSampleRate * 2, Endian.little);
  view.setUint16(32, 2, Endian.little);
  view.setUint16(34, 16, Endian.little);
  buffer.setAll(36, 'data'.codeUnits);
  view.setUint32(40, pcm.length, Endian.little);
  buffer.setAll(44, pcm);
  return buffer;
}
