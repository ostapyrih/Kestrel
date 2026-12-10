@Tags(['integration'])
library;

import 'dart:async';
import 'dart:io';

import 'package:reticulum/reticulum.dart';
import 'package:test/test.dart';

import '../support/it_support.dart';
import '../support/python_peer.dart';

/// Calls between the Dart [Telephone] and the reference LXST telephone
/// (`tools/it/lxst_peer.py`, LXST 0.6 with stubbed audio).
void main() {
  final python = findPython();
  final hasLxst = python != null &&
      Process.runSync(python, [
            '-c',
            'import importlib.util,sys; sys.exit(importlib.util.find_spec("LXST") is None)'
          ]).exitCode ==
          0;
  if (!hasLxst) {
    test('LXST reference not available', () {},
        skip: 'no tools/.venv with lxst');
    return;
  }

  late PythonPeer peer;
  late Reticulum dart;
  late Telephone phone;
  late Identity peerId;

  setUp(() async {
    peer = await PythonPeer.start(script: 'lxst_peer.py');
    dart = await node(peer.port);
    phone = Telephone(
      dart.transport,
      await Identity.generate(),
      // Kestrel speaks Codec2 only: any Opus wish becomes Codec2 3200
      chooseProfile: (link, requested) =>
          requested != null && LxstProfile.codec2Rate(requested) != null
              ? requested
              : LxstProfile.bandwidthLow,
    );
    peerId = Identity.fromPublicKey(
      fromHex(peer.ready['public_key']! as String),
    );
  });
  tearDown(() async {
    await phone.close();
    await dart.stop();
    await peer.stop();
  });

  Future<T> next<T>(Stream<T> s, bool Function(T) f) =>
      s.firstWhere(f).timeout(const Duration(seconds: 30));

  test('Dart calls Python: rings, connects on Codec2, frames both ways',
      () async {
    final ringing = peer.waitFor('ringing');
    expect(await phone.dial(peerId, profile: LxstProfile.bandwidthLow), isTrue);
    final r = await ringing;
    expect(r['identity'], toHex(phone.identity.hash));
    final up = next(phone.changes, (c) => c?.phase == CallPhase.established);
    final pyUp = peer.waitFor('established');
    peer.send({'cmd': 'answer'});
    await up;
    expect((await pyUp)['profile'], LxstProfile.bandwidthLow);

    final atPy = peer.waitFor('frame');
    await phone.sendFrame(LxstCodec.codec2, [0x06, 1, 2, 3]);
    expect((await atPy)['hex'], '0206010203');

    final atDart = phone.frames.first.timeout(const Duration(seconds: 10));
    peer.send({'cmd': 'send_frame', 'hex': '06aabb'});
    final f = await atDart;
    expect(f.codec, LxstCodec.codec2);
    expect(f.payload, [0x06, 0xAA, 0xBB]);

    final pyEnded = peer.waitFor('ended');
    await phone.hangup();
    await pyEnded;
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Python calls Dart with Opus; Dart answers on Codec2', () async {
    final heard = dart.announces.first;
    peer.send({'cmd': 'announce'});
    await heard.timeout(const Duration(seconds: 10));
    final incoming = next(phone.changes, (c) => c?.phase == CallPhase.incoming);
    peer.send({
      'cmd': 'call',
      'public_key': toHex(phone.identity.publicKey),
      'profile': LxstProfile.qualityMedium,
    });
    final c = await incoming;
    expect(c!.remote!.hash, peerId.hash);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final pyUp = peer.waitFor('established');
    expect(await phone.answer(), isTrue);
    await pyUp;
    peer.send({'cmd': 'profile'});
    expect(
        (await peer.waitFor('profile'))['profile'], LxstProfile.bandwidthLow);
    expect(phone.call!.profile, LxstProfile.bandwidthLow);

    final ended = next(phone.ended, (_) => true);
    peer.send({'cmd': 'hangup'});
    final (_, reason) = await ended;
    expect(reason, CallEndReason.remoteHangup);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('declining a Python call tells it rejected', () async {
    final heard = dart.announces.first;
    peer.send({'cmd': 'announce'});
    await heard.timeout(const Duration(seconds: 10));
    final incoming = next(phone.changes, (c) => c?.phase == CallPhase.incoming);
    peer.send({'cmd': 'call', 'public_key': toHex(phone.identity.publicKey)});
    await incoming;
    final ended = peer.waitFor('ended');
    await phone.hangup();
    // the reference phone gets REJECTED before the link closes (which of
    // the two its callbacks report first is a race inside LXST itself)
    await peer.waitFor(
      'signals',
      where: (m) => (m['signals']! as List).contains(LxstSignal.rejected),
    );
    await ended;
  }, timeout: const Timeout(Duration(minutes: 2)));
}
