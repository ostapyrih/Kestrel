import 'dart:typed_data';

import 'package:kestrel_rns/src/crypto/curves.dart';
import 'package:kestrel_rns/src/stamps.dart';
import 'package:test/test.dart';

void main() {
  test('stamped link key meets the cost for its material (RNS 1.6.2)',
      () async {
    final material = Uint8List.fromList(List.generate(48, (i) => i));
    const cost = 8.0; // cheap enough for a unit test
    final k = await Stamps.generateStampedKey(material, cost, workers: 2);
    expect(k, isNotNull);
    expect(k!.pub, await x25519PublicKey(k.prv));
    expect(Stamps.isValid(k.pub, cost, material), isTrue);
    expect(Stamps.value(material, k.pub), greaterThanOrEqualTo(cost));
  });

  test('cost 0 gives a plain random key', () async {
    final k = await Stamps.generateStampedKey(const [1, 2, 3], 0);
    expect(k!.pub, hasLength(32));
  });
}
