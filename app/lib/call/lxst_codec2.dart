import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:reticulum/reticulum.dart';

/// Sample rate of call audio: Codec2 works at 8 kHz.
const callSampleRate = 8000;

/// Frame layout of a Codec2 mode: the codec2.h mode number, PCM samples and
/// encoded bytes per codec frame.
typedef Codec2Layout = ({int abi, int samples, int bytes});

/// Codec2 layouts by bit rate (700 = 700C).
const codec2Layouts = <int, Codec2Layout>{
  3200: (abi: 0, samples: 160, bytes: 8),
  2400: (abi: 1, samples: 160, bytes: 6),
  1600: (abi: 2, samples: 320, bytes: 8),
  1400: (abi: 3, samples: 320, bytes: 7),
  1300: (abi: 4, samples: 320, bytes: 7),
  1200: (abi: 5, samples: 320, bytes: 6),
  700: (abi: 8, samples: 320, bytes: 4),
};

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

/// One Codec2 state for a stream of call frames. Codec2 keeps state between
/// frames, so a call uses one encoder and one decoder for its whole length.
class Codec2Stream {
  Codec2Stream(this.rate) : layout = codec2Layouts[rate]! {
    _codec = _create(layout.abi);
    if (_codec == nullptr) throw StateError('Codec2 $rate unavailable');
    _pcm = calloc<Int16>(layout.samples);
    _bits = calloc<Uint8>(layout.bytes);
  }

  final int rate;
  final Codec2Layout layout;
  late final Pointer<Void> _codec;
  late final Pointer<Int16> _pcm;
  late final Pointer<Uint8> _bits;
  bool _closed = false;

  /// Encodes whole codec frames of [pcm] (16-bit mono at 8 kHz) into an
  /// LXST Codec2 payload: the mode byte, then the frames. Samples past the
  /// last whole frame are ignored.
  Uint8List encode(Int16List pcm) {
    final n = pcm.length ~/ layout.samples;
    final out = Uint8List(1 + n * layout.bytes);
    out[0] = LxstCodec2Mode.headers[rate]!;
    final pcmView = _pcm.asTypedList(layout.samples);
    final bitsView = _bits.asTypedList(layout.bytes);
    for (var i = 0; i < n; i++) {
      pcmView.setRange(0, layout.samples, pcm, i * layout.samples);
      _encode(_codec, _bits, _pcm);
      out.setRange(1 + i * layout.bytes, 1 + (i + 1) * layout.bytes, bitsView);
    }
    return out;
  }

  /// Decodes codec frames (without the mode byte) to 16-bit PCM.
  Int16List decode(Uint8List frames) {
    final n = frames.length ~/ layout.bytes;
    final out = Int16List(n * layout.samples);
    final pcmView = _pcm.asTypedList(layout.samples);
    final bitsView = _bits.asTypedList(layout.bytes);
    for (var i = 0; i < n; i++) {
      bitsView.setRange(0, layout.bytes, frames, i * layout.bytes);
      _decode(_codec, _pcm, _bits);
      out.setRange(i * layout.samples, (i + 1) * layout.samples, pcmView);
    }
    return out;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _destroy(_codec);
    calloc.free(_pcm);
    calloc.free(_bits);
  }
}

/// Decodes LXST Codec2 payloads, following the mode the sender uses.
class Codec2Receiver {
  Codec2Stream? _stream;

  /// PCM of one LXST Codec2 payload (mode byte + frames); null when the
  /// mode is unknown.
  Int16List? decode(Uint8List payload) {
    if (payload.isEmpty) return null;
    final rate = LxstCodec2Mode.rateFor(payload[0]);
    if (rate == null || !codec2Layouts.containsKey(rate)) return null;
    var s = _stream;
    if (s == null || s.rate != rate) {
      s?.close();
      s = _stream = Codec2Stream(rate);
    }
    return s.decode(Uint8List.sublistView(payload, 1));
  }

  void close() {
    _stream?.close();
    _stream = null;
  }
}
