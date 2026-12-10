import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';

import 'lxst_codec2.dart';
import 'lxst_opus.dart';
import 'resample.dart';

const _codec2Factor = callAudioRate ~/ callSampleRate;

/// The codec of a call profile as the call screen shows it:
/// `Codec2 3200`, `Codec2 700C`, `Opus 16k`.
String callCodecLabel(int profile) {
  final c2 = LxstProfile.codec2Rate(profile);
  if (c2 != null) return 'Codec2 ${c2 == 700 ? '700C' : c2}';
  return 'Opus ${opusSettings(profile)!.bitrate ~/ 1000}k';
}

/// Encodes microphone frames (mono PCM at [callAudioRate], one profile
/// frame at a time) for one LXST profile.
class CallEncoder {
  CallEncoder(this.profile) {
    final rate = LxstProfile.codec2Rate(profile);
    if (rate != null) {
      _codec2 = Codec2Stream(rate);
      _down = Decimator(_codec2Factor);
    } else {
      _opus = OpusEncoderStream(profile);
    }
  }

  final int profile;
  Codec2Stream? _codec2;
  Decimator? _down;
  OpusEncoderStream? _opus;

  /// Samples per frame at [callAudioRate].
  int get frameSamples => callAudioRate * LxstProfile.frameMs(profile) ~/ 1000;

  /// The LXST codec byte and payload of one frame; null when it fails.
  (int, Uint8List)? encode(Int16List pcm) {
    final c2 = _codec2;
    if (c2 != null) {
      return (LxstCodec.codec2, c2.encode(_down!.process(pcm)));
    }
    final packet = _opus!.encode(pcm);
    return packet == null ? null : (LxstCodec.opus, packet);
  }

  void close() {
    _codec2?.close();
    _opus?.close();
  }
}

/// Decodes received frames of any codec the other side picks to mono PCM
/// at [callAudioRate].
class CallDecoder {
  final _codec2 = Codec2Receiver();
  final _up = Interpolator(_codec2Factor);
  OpusDecoderStream? _opus;

  /// PCM of [frame]; null for a raw frame or one that does not decode.
  Int16List? decode(LxstFrame frame) {
    switch (frame.codec) {
      case LxstCodec.codec2:
        final pcm = _codec2.decode(frame.payload);
        return pcm == null ? null : _up.process(pcm);
      case LxstCodec.opus:
        return (_opus ??= OpusDecoderStream()).decode(frame.payload);
      default:
        return null;
    }
  }

  void close() {
    _codec2.close();
    _opus?.close();
    _opus = null;
  }
}
