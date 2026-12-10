import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:reticulum/reticulum.dart';

/// Sample rate of the call's microphone and playback. Opus works at it
/// directly; Codec2 frames are resampled to and from 8 kHz.
const callAudioRate = 48000;

/// Opus settings of an LXST profile, as `Telephony.Profiles.get_codec` and
/// `Codecs/Opus.py` set them: the bit rate ceiling, the audio bandwidth
/// (the sample rate the Python encoder runs at) and the application.
typedef OpusSettings = ({int bitrate, int bandwidthRate, bool voip});

/// Opus settings for [profile]; null for a Codec2 profile.
OpusSettings? opusSettings(int profile) {
  if (LxstProfile.codec2Rate(profile) != null) return null;
  return switch (profile) {
    // PROFILE_VOICE_HIGH
    LxstProfile.qualityHigh => (
      bitrate: 16000,
      bandwidthRate: 48000,
      voip: true,
    ),
    // PROFILE_VOICE_MAX
    LxstProfile.qualityMax => (
      bitrate: 32000,
      bandwidthRate: 48000,
      voip: true,
    ),
    // PROFILE_AUDIO_MEDIUM
    LxstProfile.streamBalanced => (
      bitrate: 28000,
      bandwidthRate: 24000,
      voip: false,
    ),
    // PROFILE_AUDIO_HIGH
    LxstProfile.streamHigh => (
      bitrate: 56000,
      bandwidthRate: 48000,
      voip: false,
    ),
    // PROFILE_VOICE_MEDIUM: quality medium and the low latency profiles
    _ => (bitrate: 8000, bandwidthRate: 24000, voip: true),
  };
}

/// Most bytes one Opus packet of [frameMs] may take at [bitrate]
/// (`Opus.max_bytes_per_frame`).
int opusMaxBytes(int bitrate, int frameMs) => (bitrate * frameMs / 8000).ceil();

/// OPUS_BANDWIDTH_* for an audio sample rate.
int _bandwidthFor(int rate) => switch (rate) {
  <= 8000 => 1101, // narrowband
  <= 12000 => 1102, // mediumband
  <= 16000 => 1103, // wideband
  <= 24000 => 1104, // superwideband
  _ => 1105, // fullband
};

const _asset = 'package:kestrel/opus';

@Native<Pointer<Void> Function(Int32, Int32, Int32, Int32)>(
  assetId: _asset,
  symbol: 'kestrel_opus_encoder_create',
)
external Pointer<Void> _encoderCreate(
  int rate,
  int voip,
  int bitrate,
  int bandwidth,
);

@Native<Void Function(Pointer<Void>)>(
  assetId: _asset,
  symbol: 'kestrel_opus_encoder_destroy',
)
external void _encoderDestroy(Pointer<Void> enc);

@Native<
  Int32 Function(Pointer<Void>, Pointer<Int16>, Int32, Pointer<Uint8>, Int32)
>(assetId: _asset, symbol: 'kestrel_opus_encode')
external int _encode(
  Pointer<Void> enc,
  Pointer<Int16> pcm,
  int frameSize,
  Pointer<Uint8> out,
  int maxBytes,
);

@Native<Pointer<Void> Function(Int32)>(
  assetId: _asset,
  symbol: 'kestrel_opus_decoder_create',
)
external Pointer<Void> _decoderCreate(int rate);

@Native<Void Function(Pointer<Void>)>(
  assetId: _asset,
  symbol: 'kestrel_opus_decoder_destroy',
)
external void _decoderDestroy(Pointer<Void> dec);

@Native<
  Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32, Pointer<Int16>, Int32)
>(assetId: _asset, symbol: 'kestrel_opus_decode')
external int _decode(
  Pointer<Void> dec,
  Pointer<Uint8> data,
  int len,
  Pointer<Int16> pcm,
  int maxSamples,
);

/// Opus encoder for the frames of one LXST profile: mono PCM at
/// [callAudioRate] in, one Opus packet per frame out (the LXST Opus payload
/// is the bare packet).
class OpusEncoderStream {
  OpusEncoderStream(this.profile)
    : settings = opusSettings(profile)!,
      frameSamples = callAudioRate * LxstProfile.frameMs(profile) ~/ 1000,
      maxBytes = opusMaxBytes(
        opusSettings(profile)!.bitrate,
        LxstProfile.frameMs(profile),
      ) {
    _enc = _encoderCreate(
      callAudioRate,
      settings.voip ? 1 : 0,
      settings.bitrate,
      _bandwidthFor(settings.bandwidthRate),
    );
    if (_enc == nullptr) throw StateError('Opus encoder unavailable');
    _pcm = calloc<Int16>(frameSamples);
    _out = calloc<Uint8>(maxBytes);
  }

  final int profile;
  final OpusSettings settings;

  /// Samples per frame at [callAudioRate].
  final int frameSamples;

  /// Packet size cap, as the Python encoder sets it.
  final int maxBytes;
  late final Pointer<Void> _enc;
  late final Pointer<Int16> _pcm;
  late final Pointer<Uint8> _out;
  bool _closed = false;

  /// Encodes exactly one frame ([frameSamples] samples; a shorter frame is
  /// padded with silence). Null when the encoder fails.
  Uint8List? encode(Int16List pcm) {
    final view = _pcm.asTypedList(frameSamples);
    final n = math.min(pcm.length, frameSamples);
    view.setRange(0, n, pcm);
    if (n < frameSamples) view.fillRange(n, frameSamples, 0);
    final len = _encode(_enc, _pcm, frameSamples, _out, maxBytes);
    if (len <= 0) return null;
    return Uint8List.fromList(_out.asTypedList(len));
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _encoderDestroy(_enc);
    calloc.free(_pcm);
    calloc.free(_out);
  }
}

/// Opus decoder for received LXST Opus frames, whatever profile the sender
/// encodes with: mono PCM at [callAudioRate].
class OpusDecoderStream {
  OpusDecoderStream() {
    _dec = _decoderCreate(callAudioRate);
    if (_dec == nullptr) throw StateError('Opus decoder unavailable');
    _pcm = calloc<Int16>(_maxSamples);
    _data = calloc<Uint8>(_maxPacket);
  }

  // 120 ms, the longest Opus packet
  static const _maxSamples = callAudioRate * 120 ~/ 1000;
  static const _maxPacket = 1500;
  late final Pointer<Void> _dec;
  late final Pointer<Int16> _pcm;
  late final Pointer<Uint8> _data;
  bool _closed = false;

  /// PCM of one Opus packet; null when it does not decode.
  Int16List? decode(Uint8List packet) {
    if (packet.isEmpty || packet.length > _maxPacket) return null;
    _data.asTypedList(packet.length).setAll(0, packet);
    final n = _decode(_dec, _data, packet.length, _pcm, _maxSamples);
    if (n <= 0) return null;
    return Int16List.fromList(_pcm.asTypedList(n));
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _decoderDestroy(_dec);
    calloc.free(_pcm);
    calloc.free(_data);
  }
}
