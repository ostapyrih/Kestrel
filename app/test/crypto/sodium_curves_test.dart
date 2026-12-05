import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/crypto/sodium_curves.dart';
import 'package:reticulum/reticulum.dart';

Uint8List _rand(Random r, int n) =>
    Uint8List.fromList([for (var i = 0; i < n; i++) r.nextInt(256)]);

Future<T> _dart<T>(Future<T> Function() f) async {
  final saved = curveBackend;
  curveBackend = null;
  try {
    return await f();
  } finally {
    curveBackend = saved;
  }
}

void main() {
  setUpAll(() async {
    expect(await SodiumCurves.install(), isTrue, reason: 'libsodium loads');
  });
  tearDownAll(() => curveBackend = null);

  test('libsodium and pure Dart agree on random keys', () async {
    final r = Random(42);
    for (var i = 0; i < 20; i++) {
      final seed = _rand(r, 32);
      final priv = _rand(r, 32);
      final peerPriv = _rand(r, 32);
      final msg = _rand(r, r.nextInt(300));

      final pub = await ed25519PublicKey(seed);
      expect(pub, await _dart(() => ed25519PublicKey(seed)));
      final sig = await ed25519Sign(seed, msg);
      expect(sig, await _dart(() => ed25519Sign(seed, msg)));
      expect(await ed25519Verify(pub, sig, msg), isTrue);
      final bad = Uint8List.fromList(sig)..[5] ^= 1;
      expect(await ed25519Verify(pub, bad, msg), isFalse);

      final xpub = await x25519PublicKey(priv);
      expect(xpub, await _dart(() => x25519PublicKey(priv)));
      final peerPub = await _dart(() => x25519PublicKey(peerPriv));
      final shared = await x25519Exchange(priv, peerPub);
      expect(shared, await _dart(() => x25519Exchange(priv, peerPub)));
      expect(shared, await x25519Exchange(peerPriv, xpub));
    }
  });

  test('a low-order peer point is refused like in pure Dart', () async {
    final priv = Uint8List(32)..[0] = 9;
    expect(() => x25519Exchange(priv, Uint8List(32)), throwsStateError);
  });

  test('identities made with either backend interoperate', () async {
    final id = await Identity.generate();
    final msg = Uint8List.fromList([1, 2, 3]);
    final sig = await id.sign(msg);
    expect(await _dart(() => id.validate(sig, msg)), isTrue);
    final dartSig = await _dart(() => id.sign(msg));
    expect(await id.validate(dartSig, msg), isTrue);
  });
}
