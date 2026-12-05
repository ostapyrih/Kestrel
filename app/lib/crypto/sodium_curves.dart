import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';
import 'package:sodium/sodium_sumo.dart';

/// X25519 and Ed25519 in libsodium (built and bundled by the `sodium`
/// package's build hooks): a signature check takes microseconds instead of
/// the milliseconds pure Dart needs, so bursts of announces no longer load
/// the CPU. [install] falls back to pure Dart when the library is missing.
class SodiumCurves implements CurveBackend {
  SodiumCurves(this._s);

  final SodiumSumo _s;

  // Secret keys by private key or seed: the same few keys (identity, device,
  // ratchets) sign and exchange for every packet, and building a SecureKey
  // costs guarded memory pages.
  final Map<String, SecureKey> _scalars = {};
  final Map<String, KeyPair> _signers = {};
  static const _maxCached = 256;

  /// Sets [curveBackend] to libsodium for this isolate. Returns whether it
  /// did; on any failure the pure-Dart implementation stays.
  static Future<bool> install() async {
    try {
      final s = await SodiumSumoInit.init();
      final b = SodiumCurves(s);
      if (!b.selfTest()) return false;
      curveBackend = b;
      return true;
    } on Object {
      return false;
    }
  }

  static String _k(List<int> b) => String.fromCharCodes(b);

  SecureKey _scalar(List<int> privateKey) {
    if (_scalars.length >= _maxCached) {
      for (final k in _scalars.values) {
        k.dispose();
      }
      _scalars.clear();
    }
    return _scalars.putIfAbsent(
      _k(privateKey),
      () => _s.secureCopy(Uint8List.fromList(privateKey)),
    );
  }

  KeyPair _signer(List<int> seed) {
    if (_signers.length >= _maxCached) {
      for (final p in _signers.values) {
        p.secretKey.dispose();
      }
      _signers.clear();
    }
    return _signers.putIfAbsent(_k(seed), () {
      final sk = _s.secureCopy(Uint8List.fromList(seed));
      try {
        return _s.crypto.sign.seedKeyPair(sk);
      } finally {
        sk.dispose();
      }
    });
  }

  @override
  Uint8List x25519PublicKey(List<int> privateKey) =>
      _s.crypto.scalarmult.base(n: _scalar(privateKey));

  @override
  Uint8List x25519Exchange(List<int> privateKey, List<int> peerPublicKey) {
    final SecureKey shared;
    try {
      shared = _s.crypto.scalarmult(
        n: _scalar(privateKey),
        p: Uint8List.fromList(peerPublicKey),
      );
    } on SodiumException {
      // libsodium refuses an all-zero result (a low-order peer point)
      throw StateError('X25519 produced an all-zero shared secret');
    }
    try {
      final bytes = shared.extractBytes();
      if (bytes.every((b) => b == 0)) {
        throw StateError('X25519 produced an all-zero shared secret');
      }
      return bytes;
    } finally {
      shared.dispose();
    }
  }

  @override
  Uint8List ed25519PublicKey(List<int> seed) =>
      Uint8List.fromList(_signer(seed).publicKey);

  @override
  Uint8List ed25519Sign(List<int> seed, List<int> message) =>
      _s.crypto.sign.detached(
        message: Uint8List.fromList(message),
        secretKey: _signer(seed).secretKey,
      );

  @override
  bool ed25519Verify(
    List<int> publicKey,
    List<int> signature,
    List<int> message,
  ) {
    try {
      return _s.crypto.sign.verifyDetached(
        message: Uint8List.fromList(message),
        signature: Uint8List.fromList(signature),
        publicKey: Uint8List.fromList(publicKey),
      );
    } on Object {
      return false;
    }
  }

  /// RFC 8032 test 1 and RFC 7748 section 6.1: a build whose library gives
  /// other answers is not used.
  bool selfTest() {
    try {
      final seed = _hex(
        '9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60',
      );
      final pub = _hex(
        'd75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a',
      );
      final sig = _hex(
        'e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155'
        '5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b',
      );
      final alice = _hex(
        '77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a',
      );
      final alicePub = _hex(
        '8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a',
      );
      final bobPub = _hex(
        'de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f',
      );
      final shared = _hex(
        '4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742',
      );
      bool eq(List<int> a, List<int> b) =>
          a.length == b.length &&
          [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);
      return eq(ed25519PublicKey(seed), pub) &&
          eq(ed25519Sign(seed, const []), sig) &&
          ed25519Verify(pub, sig, const []) &&
          !ed25519Verify(pub, sig, const [1]) &&
          eq(x25519PublicKey(alice), alicePub) &&
          eq(x25519Exchange(alice, bobPub), shared);
    } on Object {
      return false;
    }
  }

  static Uint8List _hex(String h) => Uint8List.fromList([
    for (var i = 0; i < h.length; i += 2)
      int.parse(h.substring(i, i + 2), radix: 16),
  ]);
}
