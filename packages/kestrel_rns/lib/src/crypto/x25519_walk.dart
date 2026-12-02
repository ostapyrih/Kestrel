import 'dart:typed_data';

import 'random.dart';

/// Walks X25519 key pairs `k, k+8, k+16, ...` cheaply.
///
/// A fresh key costs a full scalar multiplication (~0.8 ms in pure Dart). The
/// public key of `k + 8n` is `(k + 8n)·B = P_n`, and `P_{n+1} = P_n + Q` with
/// `Q = 8·B`, so each next public key is one x-only differential addition on
/// Curve25519 (its difference `P_{n-1}` is known), plus a share of a batched
/// inversion: about ten field multiplications instead of ~2500.
///
/// Stepping by 8 keeps every key clamped (low three bits stay zero), so the
/// private bytes are a valid X25519 key that clamps to itself. Only the
/// public key is ever revealed, as with any ephemeral key; the start is
/// random. Used to search for stamped link keys (RNS 1.6.2), where most
/// candidates are thrown away.
class X25519Walk {
  /// Starts at a random clamped key; [first] and [second] must be the public
  /// keys of [start] and `start + 8`, computed by the regular X25519 code.
  X25519Walk._(this._k, Uint8List first, Uint8List second)
      : _xPrev = _decode(first),
        _zPrev = BigInt.one,
        _x = _decode(second),
        _z = BigInt.one,
        _n = 1,
        _primed = true;

  static final BigInt _p = (BigInt.one << 255) - BigInt.from(19);
  static final BigInt _mask = (BigInt.one << 255) - BigInt.one;
  static final BigInt _nineteen = BigInt.from(19);
  static final BigInt _two = BigInt.two;
  static final BigInt _eight = BigInt.from(8);
  static final BigInt _a24 = BigInt.from(121665);

  /// u-coordinate of `Q = 8·B`.
  static final BigInt _uQ = _computeUQ();
  static final BigInt _uQp1 = _uQ + BigInt.one;
  static final BigInt _uQm1 = _uQ - BigInt.one;

  final BigInt _k; // start key k_0; P_n belongs to k_0 + 8n
  BigInt _xPrev, _zPrev, _x, _z; // P_{n-1}, P_n projective
  int _n;
  bool _primed; // P_n not returned yet
  final List<BigInt> _bufX = [];
  final List<BigInt> _bufK = [];
  int _bufPos = 0;

  /// Random clamped start key: bit 254 set, bits 255 and 0..2 clear, and
  /// bit 253 clear so `k + 8n` cannot carry into bit 255 for any n < 2^249.
  static Uint8List randomStart({RandomBytes? random}) {
    final k = (random ?? secureRandomBytes)(32);
    k[0] &= 248;
    k[31] = (k[31] & 31) | 64;
    return k;
  }

  /// [start] from [randomStart]; [first]/[second] are the X25519 public keys
  /// of `start` and `start + 8`.
  factory X25519Walk(Uint8List start, Uint8List first, Uint8List second) {
    final k = _decode(start);
    return X25519Walk._(k, first, second);
  }

  /// `start + 8` as key bytes.
  static Uint8List plus8(Uint8List start) => _encode(_decode(start) + _eight);

  /// Next `(private, public)` pair, starting with `start + 8`.
  ({Uint8List prv, Uint8List pub}) next() {
    if (_bufPos >= _bufX.length) _fill(256);
    final i = _bufPos++;
    final u = _bufX[i];
    return (prv: _encode(_bufK[i]), pub: _encode(u));
  }

  /// Computes the next [count] public keys with one inversion.
  void _fill(int count) {
    final xs = <BigInt>[];
    final zs = <BigInt>[];
    final ks = <BigInt>[];
    for (var i = 0; i < count; i++) {
      if (_primed) {
        _primed = false;
      } else {
        _step();
      }
      xs.add(_x);
      zs.add(_z);
      ks.add(_k + _eight * BigInt.from(_n));
    }
    // Batch inversion (Montgomery's trick).
    final acc = List<BigInt>.filled(count, BigInt.one);
    var a = BigInt.one;
    for (var i = 0; i < count; i++) {
      acc[i] = a;
      a = _mul(a, zs[i]);
    }
    var inv = a.modPow(_p - _two, _p);
    final us = List<BigInt>.filled(count, BigInt.zero);
    for (var i = count - 1; i >= 0; i--) {
      us[i] = _mul(xs[i], _mul(inv, acc[i]));
      inv = _mul(inv, zs[i]);
    }
    _bufX
      ..clear()
      ..addAll(us.map((u) => u % _p));
    _bufK
      ..clear()
      ..addAll(ks);
    _bufPos = 0;
  }

  /// `P_{n+1} = P_n + Q` given `P_{n-1} = P_n - Q` (RFC 7748 ladder add).
  void _step() {
    final u = _mul(_sub(_x, _z), _uQp1);
    final v = _mul(_x + _z, _uQm1);
    final s = u + v;
    final d = _sub(u, v);
    final nx = _mul(_zPrev, _mul(s, s));
    final nz = _mul(_xPrev, _mul(d, d));
    _xPrev = _x;
    _zPrev = _z;
    _x = nx;
    _z = nz;
    _n++;
  }

  static BigInt _sub(BigInt a, BigInt b) {
    final r = a - b;
    return r.isNegative ? r + _p + _p : r;
  }

  /// Product reduced to < 2^256 using 2^255 ≡ 19 (mod p).
  static BigInt _mul(BigInt a, BigInt b) {
    var r = a * b;
    r = (r & _mask) + (r >> 255) * _nineteen;
    r = (r & _mask) + (r >> 255) * _nineteen;
    return r;
  }

  static BigInt _decode(List<int> b) {
    var r = BigInt.zero;
    for (var i = 31; i >= 0; i--) {
      r = (r << 8) | BigInt.from(b[i]);
    }
    return r;
  }

  static Uint8List _encode(BigInt v) {
    final out = Uint8List(32);
    var x = v;
    for (var i = 0; i < 32; i++) {
      out[i] = (x & BigInt.from(255)).toInt();
      x = x >> 8;
    }
    return out;
  }

  /// u(8·B) by three x-only doublings of the base point u = 9.
  static BigInt _computeUQ() {
    var x = BigInt.from(9);
    var z = BigInt.one;
    for (var i = 0; i < 3; i++) {
      final a = x + z;
      final aa = _mul(a, a);
      final b = _sub(x, z);
      final bb = _mul(b, b);
      final e = _sub(aa, bb);
      x = _mul(aa, bb);
      z = _mul(e, aa + _mul(_a24, e));
    }
    return _mul(x, z.modPow(_p - _two, _p)) % _p;
  }
}
