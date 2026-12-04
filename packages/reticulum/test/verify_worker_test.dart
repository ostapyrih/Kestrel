import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';
import 'package:reticulum/src/crypto/curves.dart';
import 'package:test/test.dart';

void main() {
  test('signatures verify on the worker isolate, like on this one', () async {
    final id = await Identity.generate();
    final msg = Uint8List.fromList(List.generate(300, (i) => i % 251));
    final sig = await id.sign(msg);
    final bad = Uint8List.fromList(sig)..[10] ^= 1;

    for (final off in [true, false]) {
      ed25519VerifyOffThread = off;
      addTearDown(() => ed25519VerifyOffThread = true);
      expect(await id.validate(sig, msg), isTrue);
      expect(await id.validate(bad, msg), isFalse);
      expect(await id.validate(sig, [...msg, 0]), isFalse);
    }

    // many at once: every answer reaches its own caller
    ed25519VerifyOffThread = true;
    final ids = [for (var i = 0; i < 8; i++) await Identity.generate()];
    final results = await Future.wait([
      for (var i = 0; i < 40; i++)
        () async {
          final k = ids[i % ids.length];
          final m = Uint8List.fromList([i, 1, 2, 3]);
          final s = await k.sign(m);
          if (i.isOdd) s[0] ^= 0xff;
          return await k.validate(s, m) == i.isEven;
        }(),
    ]);
    expect(results, everyElement(isTrue));
  });
}
