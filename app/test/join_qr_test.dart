import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/screens/group_screens.dart';
import 'package:kestrel_core/kestrel_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reticulum/reticulum.dart';

import 'support/fixtures.dart';
import 'support/memory_interface.dart';

const _fast = TransportConfig(
  stampAnnounces: false,
  stampPathRequests: false,
  stampLinkRequests: false,
  perHopTimeout: Duration(milliseconds: 300),
);

/// A node whose join request runs over a real (in-memory) Reticulum.
class _JoinNode extends FakeNode {
  _JoinNode(this.net, this.key);

  final Reticulum net;
  final Identity key;
  JoinRequestHost? host;
  final finished = <PairingResult>[];

  @override
  Future<JoinRequestHost> openJoinRequest({
    required Future<bool> Function(String code) confirm,
  }) async {
    final h = await JoinRequestHost.open(
      net,
      key,
      name: 'Laptop',
      platform: 'windows',
      confirm: confirm,
    );
    host = h;
    await h.announce();
    return h;
  }

  @override
  Future<void> finishJoin(PairingResult result) async => finished.add(result);
}

Future<void> _wait(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
}

void main() {
  testWidgets(
    'desktop join: a phone of the group scans the QR and brings the group',
    (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('en');
      tester.platformDispatcher.localesTestValue = [const Locale('en')];
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      tester.view.physicalSize = const Size(1300, 900) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);

      late Reticulum memberRns, newRns;
      late Identity memberKey, newKey, g;
      await tester.runAsync(() async {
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
      });
      addTearDown(
        () => tester.runAsync(() async {
          await memberRns.stop();
          await newRns.stop();
        }),
      );
      final node = _JoinNode(newRns, newKey);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...fixtureOverrides(conn: NodeConnection.online, node: node),
          ],
          child: const KestrelApp(
            home: Scaffold(body: JoinGroupScreen(dialog: true)),
          ),
        ),
      );
      await _wait(
        tester,
        () =>
            find.byKey(const ValueKey('join-request-qr')).evaluate().isNotEmpty,
      );
      await tester.pump();

      final qr = find.byKey(const ValueKey('join-request-qr'));
      expect(qr, findsOneWidget);
      expect(find.text('Scan with your phone'), findsOneWidget);
      // what the QR shows
      final text = node.host!.request.encode();
      final req = JoinRequest.parse(text)!;
      expect(req.publicKey, newKey.publicKey);
      expect(req.name, 'Laptop');

      // the phone scanned it: both show one code
      final member = GroupDevice.of(memberKey, name: 'Phone', platform: 'ios');
      final state = GroupState.create(member, displayName: 'Alice');
      String? memberCode;
      Future<GroupDevice>? invite;
      await tester.runAsync(() async {
        invite = PairingInviter.invite(
          memberRns,
          memberKey,
          req,
          pathTimeout: const Duration(seconds: 5),
          confirm: (r) async {
            memberCode = r.code;
            return true;
          },
          buildBundle: (dev) async => PairingBundle(
            groupPrivateKey: g.privateKey!,
            state: GroupState.decode(state.encode())!..devices.put(dev),
            ratchets: const [],
            stamp: Uint8List(14),
          ),
          onPaired: (_) {},
        );
      });
      await _wait(
        tester,
        () => find.byKey(const ValueKey('join-code')).evaluate().isNotEmpty,
      );
      expect(memberCode, isNotNull);
      expect(find.textContaining(memberCode!), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('join-match')));
      await _wait(tester, () => node.finished.isNotEmpty);
      await tester.runAsync(() async => invite!);
      await _wait(
        tester,
        () => find
            .text('Device joined. It now uses your address.')
            .evaluate()
            .isNotEmpty,
      );
      expect(node.finished.single.bundle.state.groupId, state.groupId);
      expect(find.byKey(const ValueKey('join-request-qr')), findsNothing);
    },
  );
}
