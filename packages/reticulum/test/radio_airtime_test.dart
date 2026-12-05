import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';
import 'package:test/test.dart';

import 'support/memory_interface.dart';

/// A LoRa-speed interface (below 50 kbit/s counts as a radio).
class _Radio extends MemoryInterface {
  _Radio() : super('radio');
  @override
  int get bitrate => 5000;
}

const _cfg = TransportConfig(
  stampAnnounces: false,
  stampPathRequests: false,
  stampLinkRequests: false,
);

void main() {
  late Reticulum r;
  late MemoryInterface net;
  late _Radio radio;
  var t = DateTime(2026, 12, 5, 12);

  Future<void> start({bool internet = true}) async {
    net = MemoryInterface('net');
    radio = _Radio();
    r = await Reticulum.start(ReticulumConfig(
      interfaces: [if (internet) net, radio],
      transport: _cfg,
    ));
    r.transport.now = () => t;
  }

  tearDown(() => r.stop());

  Uint8List dest(int b) => Uint8List(16)..[0] = b;

  test('path requests: internet first, then the radio with a growing gap',
      () async {
    await start();
    final d = dest(1);
    await r.requestPath(d);
    expect((net.sent.length, radio.sent.length), (1, 0));

    t = t.add(const Duration(seconds: 6)); // internet did not find it
    await r.requestPath(d);
    expect(radio.sent.length, 1);

    t = t.add(const Duration(minutes: 1));
    await r.requestPath(d);
    expect(radio.sent.length, 1, reason: 'within the 2 min gap');

    t = t.add(const Duration(minutes: 2));
    await r.requestPath(d);
    expect(radio.sent.length, 2);

    t = t.add(const Duration(minutes: 3)); // gap is 4 min now
    await r.requestPath(d);
    expect(radio.sent.length, 2);
    t = t.add(const Duration(minutes: 1));
    await r.requestPath(d);
    expect(radio.sent.length, 3);
    expect(net.sent.length, 6, reason: 'the internet is always asked');
  });

  test('without internet the radio gets everything', () async {
    await start(internet: false);
    for (var i = 0; i < 5; i++) {
      await r.requestPath(dest(2));
    }
    expect(radio.sent.length, 5);
  });

  test('a path-less packet goes to the radio only once it is needed', () async {
    await start();
    final p = Packet(destinationHash: dest(3), data: Uint8List(10));
    await r.transport.outbound(p);
    expect((net.sent.length, radio.sent.length), (1, 0));
    t = t.add(const Duration(seconds: 6));
    await r.transport.outbound(p);
    expect(radio.sent.length, 1);
  });

  test('a repeated identical announce stays off the radio', () async {
    await start();
    final d = await r.createDestination(
      await Identity.generate(),
      'kestrel',
      ['radio', 'ann'],
    );
    await r.announce(d, appData: [1]);
    expect((net.sent.length, radio.sent.length), (1, 1));
    await r.announce(d, appData: [1]); // e.g. the internet reconnected
    expect((net.sent.length, radio.sent.length), (2, 1));
    await r.announce(d, appData: [2]); // new name: news for the radio too
    expect(radio.sent.length, 2);
    t = t.add(const Duration(minutes: 11));
    await r.announce(d, appData: [2]);
    expect(radio.sent.length, 3);
  });

  test('a path request heard on the radio is answered there', () async {
    await start();
    final d = await r.createDestination(
      await Identity.generate(),
      'kestrel',
      ['radio', 'pr'],
    );
    await r.announce(d, appData: [1]);
    final before = radio.sent.length;
    await r.transport.announce(d, pathResponse: true, attached: radio);
    expect(radio.sent.length, before + 1);
  });

  test('heard both ways, the internet path wins; the radio one stands in',
      () async {
    // a peer that reaches us over both a fast and a radio link
    final (net1, peerNet) = MemoryInterface.pair();
    final radio1 = _Radio();
    final peerRadio = _Radio();
    radio1.linkTo(peerRadio);
    final me = await Reticulum.start(ReticulumConfig(
      interfaces: [net1, radio1],
      transport: _cfg,
    ));
    final peer = await Reticulum.start(ReticulumConfig(
      interfaces: [peerNet, peerRadio],
      transport: _cfg,
    ));
    r = me;
    addTearDown(peer.stop);
    final d = await peer.createDestination(
      await Identity.generate(),
      'kestrel',
      ['radio', 'both'],
    );
    // the radio copy first (the worst case), then the internet copy
    peerNet.dropFilter = (_) => true;
    await peer.transport.announce(d, appData: [1]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(me.transport.nextHopInterface(d.hash), radio1);
    peerNet.dropFilter = null;
    peerRadio.dropFilter = (_) => true;
    await peer.transport.announce(d, appData: [1]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(me.transport.nextHopInterface(d.hash), net1);

    // a newer announce over the radio does not take the path back
    peerRadio.dropFilter = null;
    peerNet.dropFilter = (_) => true;
    await peer.transport.announce(d, appData: [1]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(me.transport.nextHopInterface(d.hash), net1);

    // the internet goes down: the radio path serves
    await net1.stop();
    expect(me.transport.nextHopInterface(d.hash), radio1);
  });
}
