@Tags(['python'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:kestrel_core/kestrel_core.dart';
import 'package:reticulum/reticulum.dart';
import 'package:test/test.dart';

import '../../reticulum/test/support/vectors.dart';

/// Locates a Python interpreter with rns+lxmf: `$KESTREL_PYTHON`, else
/// `tools/.venv`.
String? findPython() {
  final env = Platform.environment['KESTREL_PYTHON'];
  if (env != null && env.isNotEmpty) return env;
  for (final p in const [
    '../../tools/.venv/Scripts/python.exe',
    '../../tools/.venv/bin/python',
  ]) {
    if (File(p).existsSync()) return File(p).absolute.path;
  }
  return null;
}

Uint8List rnd(Random r, int n) =>
    Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));

void main() {
  final python = findPython();
  final script = File('../../tools/verify_dart_output.py');

  test(
    'python reference opens the Dart vault envelope',
    () async {
      final r = Random.secure();
      final b = await Identity.generate();

      // Vault envelope (docs/bridge-protocol.md 9.4) produced by Dart with
      // real randomness.
      final chain = {
        1: VaultCrypto.generateGroupKey(),
        2: VaultCrypto.generateGroupKey(),
      };
      final inviteSecret = rnd(r, 32);
      final blobData = {
        'messages': [
          {'hash': hex(rnd(r, 16)), 'text': 'Привіт ☃', 'ts': 1.5, 'n': -4},
        ],
      };
      final blobId = hex(rnd(r, 16));
      final deviceId = hex(rnd(r, 16));
      final vault = {
        'recipient': 'b',
        'chain_packed': hex(VaultCrypto.packChain(chain)),
        'wrapped_identity': hex(await VaultCrypto.wrapToIdentity(
            chain, Identity.fromPublicKey(b.publicKey))),
        'wrapped_invite':
            hex(await VaultCrypto.wrapToInvite(chain, inviteSecret)),
        'invite_secret': hex(inviteSecret),
        'group_keys': {for (final e in chain.entries) '${e.key}': hex(e.value)},
        'blob': {
          'blob_id': blobId,
          'device_id': deviceId,
          'seq': 3,
          'key_epoch': 2,
          'kind': 'messages',
          'ts': 1700000000.5,
          'data_packed': hex(packb(blobData)),
          'ciphertext': hex(await VaultCrypto.encryptBlob(
            groupKey: chain[2]!,
            blobId: blobId,
            deviceId: deviceId,
            seq: 3,
            keyEpoch: 2,
            kind: 'messages',
            ts: 1700000000.5,
            data: blobData,
          )),
        },
      };

      final out = {
        'vault': vault,
        'identities': [
          {
            'name': 'b',
            'private_key': hex(b.privateKey!),
            'public_key': hex(b.publicKey),
            'hash': hex(b.hash),
            'lxmf_delivery_hash':
                hex(Destination.hashFor(b, 'lxmf', const ['delivery'])),
          },
        ],
      };
      final dir = Directory.systemTemp.createTempSync('kestrel_vault_xcheck');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/dart_output.json')
        ..writeAsStringSync(json.encode(out));

      final res =
          await Process.run(python!, ['-I', script.absolute.path, file.path]);
      expect(res.exitCode, 0, reason: '${res.stdout}\n${res.stderr}');
    },
    skip: (python == null || !script.existsSync())
        ? 'python venv with rns+lxmf not found (tools/.venv or \$KESTREL_PYTHON)'
        : false,
  );
}
