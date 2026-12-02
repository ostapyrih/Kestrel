import 'package:kestrel_rns/src/crypto/curves.dart';
import 'package:kestrel_rns/src/crypto/x25519_walk.dart';
import 'package:test/test.dart';

void main() {
  test('walked keys match regular X25519 public keys', () async {
    for (var round = 0; round < 3; round++) {
      final start = X25519Walk.randomStart();
      final w = X25519Walk(start, await x25519PublicKey(start),
          await x25519PublicKey(X25519Walk.plus8(start)));
      // crosses a batch boundary (256)
      for (var i = 0; i < 300; i++) {
        final k = w.next();
        if (i < 3 || i % 97 == 0 || i == 255 || i == 256 || i == 299) {
          expect(k.pub, await x25519PublicKey(k.prv), reason: 'step $i');
        }
        expect(k.prv[0] & 7, 0);
        expect(k.prv[31] & 0xC0, 0x40);
      }
    }
  });
}
