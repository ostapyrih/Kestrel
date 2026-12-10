import 'dart:math' as math;
import 'dart:typed_data';

/// Windowed-sinc low-pass for resampling by an integer [factor]: cut off a
/// little below the low rate's Nyquist frequency, [perPhase] taps for each
/// of the [factor] phases, unity gain at DC.
Float64List _lowpass(int factor, int perPhase) {
  final n = factor * perPhase;
  final fc = 0.45 / factor; // cycles per high-rate sample
  final mid = (n - 1) / 2;
  final h = Float64List(n);
  var sum = 0.0;
  for (var i = 0; i < n; i++) {
    final x = i - mid;
    final sinc = x == 0
        ? 2 * fc
        : math.sin(2 * math.pi * fc * x) / (math.pi * x);
    // Blackman window
    final w =
        0.42 -
        0.5 * math.cos(2 * math.pi * i / (n - 1)) +
        0.08 * math.cos(4 * math.pi * i / (n - 1));
    h[i] = sinc * w;
    sum += h[i];
  }
  for (var i = 0; i < n; i++) {
    h[i] /= sum;
  }
  return h;
}

int _clip(double v) => v.round().clamp(-32768, 32767);

/// Lowers the sample rate by [factor] (48 kHz microphone to 8 kHz Codec2),
/// keeping the filter state between chunks.
class Decimator {
  Decimator(this.factor, {int perPhase = 16})
    : _h = _lowpass(factor, perPhase) {
    _buf = Float64List(_h.length - 1);
    _len = _buf.length;
    _next = _buf.length;
  }

  final int factor;
  final Float64List _h;
  late Float64List _buf;
  late int _len; // samples held in _buf
  late int _next; // index of the newest input of the next output

  Int16List process(Int16List input) {
    final need = _len + input.length;
    if (need > _buf.length) {
      final b = Float64List(need);
      b.setRange(0, _len, _buf);
      _buf = b;
    }
    for (var i = 0; i < input.length; i++) {
      _buf[_len + i] = input[i].toDouble();
    }
    _len = need;
    final out = <int>[];
    final taps = _h.length;
    while (_next < _len) {
      var acc = 0.0;
      for (var k = 0; k < taps; k++) {
        acc += _h[k] * _buf[_next - k];
      }
      out.add(_clip(acc));
      _next += factor;
    }
    // keep the last taps - 1 samples before _next
    final drop = _next - (taps - 1);
    if (drop > 0) {
      _buf.setRange(0, _len - drop, _buf, drop);
      _len -= drop;
      _next -= drop;
    }
    return Int16List.fromList(out);
  }
}

/// Raises the sample rate by [factor] (8 kHz Codec2 to 48 kHz playback),
/// keeping the filter state between chunks.
class Interpolator {
  Interpolator(this.factor, {int perPhase = 16})
    : _h = _lowpass(factor, perPhase),
      _hist = Float64List(perPhase);

  final int factor;
  final Float64List _h;
  final Float64List _hist; // newest input first
  int get _perPhase => _hist.length;

  Int16List process(Int16List input) {
    final out = Int16List(input.length * factor);
    for (var i = 0; i < input.length; i++) {
      _hist.setRange(1, _perPhase, _hist);
      _hist[0] = input[i].toDouble();
      for (var j = 0; j < factor; j++) {
        var acc = 0.0;
        for (var m = 0; m < _perPhase; m++) {
          acc += _h[j + m * factor] * _hist[m];
        }
        out[i * factor + j] = _clip(acc * factor);
      }
    }
    return out;
  }
}
