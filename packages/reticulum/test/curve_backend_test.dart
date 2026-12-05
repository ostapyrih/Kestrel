import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';
import 'package:test/test.dart';

/// Records calls; answers with fixed bytes so delegation is visible.
class _Recording implements CurveBackend {
  final calls = <String>[];
  bool throwOnVerify = false;

  @override
  Uint8List x25519PublicKey(List<int> privateKey) {
    calls.add('x25519PublicKey');
    return Uint8List(32)..[0] = 1;
  }

  @override
  Uint8List x25519Exchange(List<int> privateKey, List<int> peerPublicKey) {
    calls.add('x25519Exchange');
    return Uint8List(32)..[0] = 2;
  }

  @override
  Uint8List ed25519PublicKey(List<int> seed) {
    calls.add('ed25519PublicKey');
    return Uint8List(32)..[0] = 3;
  }

  @override
  Uint8List ed25519Sign(List<int> seed, List<int> message) {
    calls.add('ed25519Sign');
    return Uint8List(64)..[0] = 4;
  }

  @override
  bool ed25519Verify(
    List<int> publicKey,
    List<int> signature,
    List<int> message,
  ) {
    calls.add('ed25519Verify');
    if (throwOnVerify) throw StateError('native failure');
    return true;
  }
}

void main() {
  tearDown(() => curveBackend = null);

  test('every curve operation goes to the backend when one is set', () async {
    final b = _Recording();
    curveBackend = b;
    final k = Uint8List(32);
    expect((await x25519PublicKey(k))[0], 1);
    expect((await x25519Exchange(k, k))[0], 2);
    expect((await ed25519PublicKey(k))[0], 3);
    expect((await ed25519Sign(k, [1, 2]))[0], 4);
    expect(await ed25519Verify(k, Uint8List(64), [1]), isTrue);
    expect(b.calls, [
      'x25519PublicKey',
      'x25519Exchange',
      'ed25519PublicKey',
      'ed25519Sign',
      'ed25519Verify',
    ]);
  });

  test('a failing native verify counts as a bad signature', () async {
    curveBackend = _Recording()..throwOnVerify = true;
    expect(await ed25519Verify(Uint8List(32), Uint8List(64), [1]), isFalse);
  });

  test('malformed lengths never reach the backend', () async {
    final b = _Recording();
    curveBackend = b;
    expect(await ed25519Verify(Uint8List(31), Uint8List(64), [1]), isFalse);
    expect(await ed25519Verify(Uint8List(32), Uint8List(63), [1]), isFalse);
    expect(b.calls, isEmpty);
  });

  test('a real identity signs and verifies through the backend path', () async {
    // without a backend: the pure-Dart code, as before
    final id = await Identity.generate();
    final sig = await id.sign(Uint8List.fromList([7, 8, 9]));
    expect(await id.validate(sig, Uint8List.fromList([7, 8, 9])), isTrue);
  });
}
