import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';
import 'package:test/test.dart';

import 'support/it_support.dart' show pseudoRandom, until;
import 'support/memory_interface.dart';

/// A text message type for the tests.
class _Text implements ChannelMessage {
  _Text([this.text = '']);
  String text;

  @override
  int get msgType => 0x0101;

  @override
  Uint8List pack() => Uint8List.fromList(utf8.encode(text));

  @override
  void unpack(Uint8List raw) => text = utf8.decode(raw);
}

/// Records sends; the test decides which receipts are proved.
class _FakeOutlet implements ChannelOutlet {
  final sent = <Uint8List>[];
  final receipts = <PacketReceipt>[];
  bool timedOutCalled = false;
  bool refuse = false;

  @override
  int get mdu => 431;

  @override
  double get rtt => 0.001;

  @override
  Future<PacketReceipt?> send(Uint8List raw) async {
    if (refuse) return null;
    sent.add(raw);
    final r = PacketReceipt(
      hash: Uint8List(32),
      destination: null,
      timeout: 1,
    );
    receipts.add(r);
    return r;
  }

  @override
  void timedOut() => timedOutCalled = true;
}

Uint8List _env(int type, int seq, List<int> data) => Uint8List.fromList([
      type >> 8,
      type & 0xFF,
      seq >> 8,
      seq & 0xFF,
      data.length >> 8,
      data.length & 0xFF,
      ...data,
    ]);

const _fast = TransportConfig(
  stampAnnounces: false,
  stampPathRequests: false,
  stampLinkRequests: false,
  perHopTimeout: Duration(milliseconds: 300),
);

Future<(Link, Link, MemoryInterface, MemoryInterface, Future<void> Function())>
    _linkPair() async {
  final (ia, ib) = MemoryInterface.pair(mtu: 500);
  final a = await Reticulum.start(
      ReticulumConfig(interfaces: [ia], transport: _fast));
  final b = await Reticulum.start(
      ReticulumConfig(interfaces: [ib], transport: _fast));
  final d = await a.createDestination(
    await Identity.generate(),
    'kestrel',
    ['unit', 'channel'],
  );
  final inbound = Completer<Link>();
  d.onLinkEstablished = (l) => inbound.complete(l as Link);
  final heard = b.announces.first;
  await a.announce(d);
  await heard.timeout(const Duration(seconds: 5));
  final out = b.recallDestination(d.hash, 'kestrel', ['unit', 'channel'])!;
  final link = await b.connect(out);
  final srv = await inbound.future.timeout(const Duration(seconds: 5));
  await until(() => srv.isActive && link.isActive);
  Future<void> stop() async {
    await link.teardown();
    await a.stop();
    await b.stop();
  }

  return (link, srv, ia, ib, stop);
}

void main() {
  group('Channel (fake outlet)', () {
    late _FakeOutlet out;
    late Channel ch;
    late List<String> got;

    setUp(() {
      out = _FakeOutlet();
      ch = Channel(out)..registerMessageType(0x0101, _Text.new);
      got = [];
      ch.addMessageHandler((m) {
        got.add((m as _Text).text);
        return true;
      });
    });
    tearDown(() => ch.shutdown());

    test('envelope wire format: msgtype, sequence, length (big endian)',
        () async {
      await ch.send(_Text('hi'));
      await ch.send(_Text('there'));
      expect(out.sent[0], _env(0x0101, 0, utf8.encode('hi')));
      expect(out.sent[1], _env(0x0101, 1, utf8.encode('there')));
      expect(ch.mdu, 431 - 6);
    });

    test('in order, out of order, duplicates and stale sequences', () {
      ch.receive(_env(0x0101, 1, utf8.encode('b')));
      expect(got, isEmpty); // waits for 0
      ch.receive(_env(0x0101, 0, utf8.encode('a')));
      expect(got, ['a', 'b']);
      ch.receive(_env(0x0101, 1, utf8.encode('b'))); // stale
      ch.receive(_env(0x0101, 3, utf8.encode('d')));
      ch.receive(_env(0x0101, 3, utf8.encode('d'))); // duplicate
      ch.receive(_env(0x0101, 2, utf8.encode('c')));
      expect(got, ['a', 'b', 'c', 'd']);
      // beyond the window
      ch.receive(_env(0x0101, 4 + Channel.windowMaxGlobal + 1, [0x78]));
      // unregistered type
      ch.receive(_env(0x0202, 4, [1]));
      expect(got, ['a', 'b', 'c', 'd']);
    });

    test('system types are reserved for system messages', () {
      expect(
        () => ch.registerMessageType(0xf000, _Text.new),
        throwsA(isA<ChannelException>()),
      );
      ch.registerMessageType(
        StreamDataMessage.type,
        StreamDataMessage.new,
        isSystemType: true,
      );
    });

    test('the window blocks; a delivery opens it and grows it', () async {
      expect(ch.window, Channel.initialWindow);
      await ch.send(_Text('1'));
      await ch.send(_Text('2'));
      expect(ch.isReadyToSend, isFalse);
      await expectLater(
        ch.send(_Text('3')),
        throwsA(
          isA<ChannelException>().having(
            (e) => e.type,
            'type',
            ChannelError.linkNotReady,
          ),
        ),
      );
      final ready = ch.whenReady();
      // the peer proves the first packet
      out.receipts[0].onDelivered!(out.receipts[0]);
      expect(await ready, isTrue);
      expect(ch.window, Channel.initialWindow + 1);
      expect(ch.outstanding, 1);
    });

    test('lost messages are resent, then the link is given up', () async {
      await ch.send(_Text('lost'));
      await until(() => out.timedOutCalled,
          timeout: const Duration(seconds: 10));
      // first send + (maxTries - 1) resends, all with the same envelope
      expect(out.sent.length, ch.maxTries);
      expect(out.sent.toSet().length, 1);
      expect(ch.isClosed, isTrue);
    });

    test('too big for one packet', () async {
      await expectLater(
        ch.send(_Text('x' * 500)),
        throwsA(
          isA<ChannelException>()
              .having((e) => e.type, 'type', ChannelError.tooBig),
        ),
      );
    });
  });

  group('StreamDataMessage', () {
    test('header bits: eof, compressed, stream id', () {
      final m = StreamDataMessage(
        streamId: 0x1234,
        data: Uint8List.fromList([9]),
        eof: true,
      );
      expect(m.pack(), [0x92, 0x34, 9]);
      final u = StreamDataMessage()
        ..unpack(Uint8List.fromList([0x12, 0x34, 9]));
      expect(u.streamId, 0x1234);
      expect(u.eof, isFalse);
      expect(u.compressed, isFalse);
      expect(() => StreamDataMessage(streamId: 0x4000), throwsArgumentError);
    });
  });

  group('over a link', () {
    test('messages both ways, in order, through packet loss', () async {
      final (link, srv, _, ib, stop) = await _linkPair();
      addTearDown(stop);
      final a = link.channel..registerMessageType(0x0101, _Text.new);
      final b = srv.channel..registerMessageType(0x0101, _Text.new);
      final atB = <String>[];
      final atA = <String>[];
      b.addMessageHandler((m) {
        atB.add((m as _Text).text);
        return true;
      });
      a.addMessageHandler((m) {
        atA.add((m as _Text).text);
        return true;
      });
      // the client (on ib) loses about a fifth of the packets it sends
      final rnd = Random(7);
      var n = 0;
      ib.dropFilter = (raw) {
        if (raw.length <= 60) return false; // keep proofs and control
        n++;
        return rnd.nextDouble() < 0.2; // true = lost
      };
      for (var i = 0; i < 20; i++) {
        if (!a.isReadyToSend) await a.whenReady();
        await a.send(_Text('m$i'));
      }
      await b.send(_Text('back'));
      await until(() => atB.length == 20 && atA.isNotEmpty,
          timeout: const Duration(seconds: 20));
      expect(atB, [for (var i = 0; i < 20; i++) 'm$i']);
      expect(atA, ['back']);
      expect(n, greaterThan(20)); // some were lost and resent
    });

    test('buffer: a large stream with compression and EOF', () async {
      final (link, srv, _, _, stop) = await _linkPair();
      addTearDown(stop);
      final data = Uint8List.fromList([
        ...pseudoRandom(20000, seed: 'buf'),
        ...utf8.encode('compressible ' * 3000),
      ]);
      final reader = ChannelReader(7, srv.channel);
      final writer = ChannelWriter(7, link.channel);
      final received = reader.readAll();
      await writer.write(data);
      await writer.close();
      final r = await received.timeout(const Duration(seconds: 30));
      expect(r.length, data.length);
      expect(r, data);
      expect(reader.eof, isTrue);
    });
  });
}
