import 'dart:async';
import 'dart:typed_data';

import 'package:kestrel_core/kestrel_core.dart';
import 'package:reticulum/reticulum.dart';
import 'package:test/test.dart';

import '../../reticulum/test/support/memory_interface.dart';

const _fast = TransportConfig(
  stampAnnounces: false,
  stampPathRequests: false,
  stampLinkRequests: false,
  perHopTimeout: Duration(milliseconds: 300),
);

/// Reverse pairing: the new device (no camera) shows a join request, a
/// device of the group scans it and brings the bundle.
void main() {
  late Reticulum memberRns, newRns;
  late Identity memberKey, newKey, g;
  late GroupState state;
  late GroupDevice memberDev;
  JoinRequestHost? host;

  setUp(() async {
    final (a, b) = MemoryInterface.pair();
    memberRns = await Reticulum.start(
      ReticulumConfig(interfaces: [a], transport: _fast),
    );
    newRns = await Reticulum.start(
      ReticulumConfig(interfaces: [b], transport: _fast),
    );
    memberKey = await Identity.generate();
    newKey = await Identity.generate();
    g = await Identity.generate();
    memberDev = GroupDevice.of(memberKey, name: 'Phone', platform: 'android');
    state = GroupState.create(memberDev, displayName: 'Alice');
  });

  tearDown(() async {
    await host?.close();
    host = null;
    await memberRns.stop();
    await newRns.stop();
  });

  Future<JoinRequestHost> open(
      {bool confirm = true, String? Function()? seen}) async {
    final h = await JoinRequestHost.open(
      newRns,
      newKey,
      name: 'Laptop',
      platform: 'windows',
      confirm: (code) async => confirm,
    );
    host = h;
    await h.announce();
    return h;
  }

  Future<GroupDevice> invite(
    JoinRequest r, {
    bool approve = true,
    List<GroupDevice>? paired,
    void Function(String code)? onCode,
  }) =>
      PairingInviter.invite(
        memberRns,
        memberKey,
        r,
        pathTimeout: const Duration(seconds: 5),
        confirm: (req) async {
          onCode?.call(req.code);
          return approve;
        },
        buildBundle: (dev) async {
          final s = GroupState.decode(state.encode())!..devices.put(dev.copy());
          return PairingBundle(
            groupPrivateKey: g.privateKey!,
            state: s,
            ratchets: [RatchetEntry(Identity.generateRatchet(), 42)],
            stamp: Uint8List(14),
          );
        },
        onPaired: (d) => paired?.add(d),
      );

  test('the QR text round-trips; junk is rejected', () async {
    final h = await open();
    final r = JoinRequest.parse(h.request.encode())!;
    expect(r.publicKey, newKey.publicKey);
    expect(r.secret, h.request.secret);
    expect(r.name, 'Laptop');
    expect(r.platform, 'windows');
    expect(JoinRequest.parse('kestrel-join:v1:xx'), isNull);
    expect(JoinRequest.parse(h.request.encode().replaceFirst('join', 'grp')),
        isNull);
  });

  test('the member brings the bundle; both see one code', () async {
    final h = await open();
    final paired = <GroupDevice>[];
    String? memberCode;
    final dev = await invite(
      JoinRequest.parse(h.request.encode())!,
      paired: paired,
      onCode: (c) => memberCode = c,
    );
    final r = await h.result;
    expect(r.bundle.groupPrivateKey, g.privateKey);
    expect(r.bundle.state.groupId, state.groupId);
    expect(r.bundle.ratchets.single.createdAt, 42);
    expect(r.host!.id, memberDev.id);
    expect(dev.id, toHex(newKey.hash));
    expect(paired.single.name, 'Laptop');
    expect(memberCode, hasLength(6));
    expect(h.isOpen, isFalse);
  });

  test('the new device says the codes differ: nothing is added', () async {
    final h = await open(confirm: false);
    final paired = <GroupDevice>[];
    await expectLater(
      invite(h.request, paired: paired),
      throwsA(
        isA<PairingException>().having(
          (e) => e.error,
          'error',
          PairingError.rejected,
        ),
      ),
    );
    expect(paired, isEmpty);
    await expectLater(
      h.result,
      throwsA(
        isA<PairingException>().having(
          (e) => e.error,
          'error',
          PairingError.cancelled,
        ),
      ),
    );
  });

  test('the member rejects: the new device gets nothing', () async {
    final h = await open();
    await expectLater(
      invite(h.request, approve: false),
      throwsA(isA<PairingException>()),
    );
    expect(h.isOpen, isTrue, reason: 'another member may still scan it');
  });

  test('a wrong secret is refused', () async {
    final h = await open();
    final forged = JoinRequest(
      publicKey: h.request.publicKey,
      secret: Uint8List(32),
      expiresAt: h.request.expiresAt,
      name: 'Laptop',
      platform: 'windows',
    );
    await expectLater(
      invite(forged),
      throwsA(
        isA<PairingException>().having(
          (e) => e.error,
          'error',
          PairingError.badProof,
        ),
      ),
    );
    expect(h.isOpen, isTrue);
  });

  test('an expired request is not tried', () async {
    final h = await open();
    final old = JoinRequest(
      publicKey: h.request.publicKey,
      secret: h.request.secret,
      expiresAt: 1,
      name: 'Laptop',
      platform: 'windows',
    );
    await expectLater(
      invite(old),
      throwsA(
        isA<PairingException>().having(
          (e) => e.error,
          'error',
          PairingError.expired,
        ),
      ),
    );
  });
}
