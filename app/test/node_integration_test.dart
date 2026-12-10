@Tags(['integration'])
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/node/identity_store.dart';
import 'package:kestrel/node/location_fields.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/storage/message_attachment.dart';
import 'package:kestrel/storage/database.dart';
import 'package:kestrel/storage/repo.dart';
import 'package:reticulum/reticulum.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/python_peer.dart';

class _ReactionRepo extends Repo {
  _ReactionRepo(super.adb);

  Completer<void>? releaseOutgoingReaction;

  @override
  Future<bool> applyReaction(
    Map<Object?, Object?> data, {
    bool pending = false,
  }) async {
    if (data['outgoing'] == true) {
      await releaseOutgoingReaction?.future;
    }
    return super.applyReaction(data, pending: pending);
  }
}

/// NodeService end to end against the Python LXMF reference
/// (`tools/it/lxmf_peer.py`) over a real TCP connection on loopback.
void main() {
  if (findPython() == null) {
    test('python reference not available', () {}, skip: 'no tools/.venv');
    return;
  }
  setUpAll(sqfliteFfiInit);

  late LxmfPeer peer;
  late AppDatabase adb;
  late _ReactionRepo repo;
  late NodeService node;

  setUp(() async {
    peer = await LxmfPeer.start(name: 'Python Peer');
    adb = await AppDatabase.open(
      inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    repo = _ReactionRepo(adb);
    await repo.setSetting(SettingKeys.serverHost, '127.0.0.1');
    await repo.setSetting(SettingKeys.serverPort, '${peer.port}');
    await repo.setSetting(SettingKeys.displayName, 'Kestrel Test');
    node = NodeService(
      repo: repo,
      secrets: MemorySecretStore(),
      transportConfig: const TransportConfig(
        stampAnnounces: false,
        stampPathRequests: false,
        stampLinkRequests: false,
      ),
      routerConfig: const LxmRouterConfig(
        processInterval: Duration(milliseconds: 200),
        deliveryRetryWait: Duration(seconds: 3),
        pathRequestWait: Duration(seconds: 2),
      ),
    );
    await node.start();
  });

  tearDown(() async {
    await node.stop();
    await peer.stop();
    await adb.close();
  });

  Future<void> waitFor(String stage, Future<bool> Function() cond) async {
    final end = DateTime.now().add(const Duration(seconds: 40));
    while (!await cond()) {
      if (DateTime.now().isAfter(end)) throw StateError('timed out: $stage');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  test('connects over TCP, exchanges messages both ways with Python', () async {
    await waitFor(
      'TCP connection',
      () async => node.connection == NodeConnection.online,
    );

    // Python learns our address from our announce, we learn theirs.
    peer.send({'cmd': 'announce'});
    await waitFor(
      'Python peer announce in the app',
      () async => (await repo.peers()).isNotEmpty,
    );
    expect((await repo.peers()).first.displayName, 'Python Peer');
    await peer.waitFor(
      'announce_received',
      where: (m) => m['dest_hash'] == node.addressHex,
    );

    // Dart -> Python
    final target = await node.openChat(peer.destHash, name: 'Python Peer');
    final sent = await node.sendToPeer(target, 'hello from the app');
    final chat = sent.chatId;
    final mid = sent.messageId;
    final r = await peer.waitFor('received');
    expect(r['content'], 'hello from the app');
    expect(r['source'], node.addressHex);
    expect(r['signature_validated'], isTrue);
    await waitFor(
      'text delivery proof',
      () async => (await repo.message(mid))!.status == MsgStatus.delivered,
    );
    final m = (await repo.message(mid))!;
    expect(
      (m.route, m.transport, m.senderIdentity),
      ('opportunistic', 'tcp', 'B'),
    );
    expect(
      (await repo.log(mid)).map((l) => l.stage),
      containsAllInOrder(['queued', 'sent', 'delivered']),
    );

    // Python -> Dart
    peer.send({
      'cmd': 'send',
      'dest_hash': node.addressHex,
      'content': 'reply from python',
    });
    await waitFor(
      'incoming Python text',
      () async => (await repo.messages(chat)).length == 2,
    );
    final incoming = (await repo.messages(chat)).last;
    expect(incoming.text, 'reply from python');
    expect(incoming.direction, 'in');
    expect(incoming.signatureValid, isTrue);
    await peer.waitFor('delivered');

    // Let the router process the proof before committing the reaction row.
    final writing = Completer<void>();
    repo.releaseOutgoingReaction = writing;
    final proof = node.router.outboundEvents
        .firstWhere((e) => e.state == LxmState.delivered)
        .timeout(const Duration(seconds: 30));
    final addReaction = node.toggleReaction(incoming, '❤️');
    try {
      final (addition, delivered) = await (
        peer.waitFor('received'),
        proof,
      ).wait;
      expect(addition['content'], '');
      expect(addition['reaction'], {
        'target': incoming.lxmfHash,
        'emoji': '❤️',
      });
      expect(toHex(delivered.hash), addition['hash']);
      await node.flushEvents();
    } finally {
      writing.complete();
      repo.releaseOutgoingReaction = null;
      await addReaction;
    }
    expect(
      (await repo.chatReactions(
        peer.destHash,
      ))[incoming.lxmfHash]?.single.pending,
      isFalse,
      reason: 'an early delivery proof clears the pending indicator',
    );

    peer.send({
      'cmd': 'send',
      'dest_hash': node.addressHex,
      'content': '',
      'reaction': {'target': incoming.lxmfHash, 'emoji': '❤️', 'packed': true},
    });
    await waitFor(
      'incoming Python reaction is attached to the message',
      () async =>
          (await repo.chatReactions(
            peer.destHash,
          ))[incoming.lxmfHash]?.length ==
          2,
    );
    final reactions = (await repo.chatReactions(
      peer.destHash,
    ))[incoming.lxmfHash]!;
    expect(reactions.singleWhere((reaction) => !reaction.mine).emoji, '❤️');

    await node.toggleReaction(incoming, '❤️');
    final removal = await peer.waitFor('received');
    expect(removal['content'], '');
    expect(removal['reaction'], isNull);
    final extension =
        unpackb(fromHex(removal['ratspeak_chat'] as String)) as Map;
    expect(extension['kind'], 'reaction');
    expect(extension['action'], 'remove');
    expect(extension['emoji'], '❤️');
    expect(toHex(extension['target'] as List<int>), incoming.lxmfHash);
    expect(
      (await repo.chatReactions(peer.destHash))[incoming.lxmfHash]!.single.mine,
      isFalse,
    );
    expect((await repo.messages(chat)).length, 2);

    await node.deleteMessage(incoming);
    expect((await repo.messages(chat)).single.id, mid);
    expect(await repo.log(incoming.id), isEmpty);
    expect(await repo.chatReactions(peer.destHash), isEmpty);
    expect(await repo.isMessageDeleted('B', incoming.lxmfHash!), isTrue);

    final replyId = await node.sendMessage(chat, 'a reply', replyTo: m);
    final reply = await peer.waitFor('received');
    expect(reply['content'], 'a reply');
    expect(reply['reply_to'], m.lxmfHash);
    expect(reply['reply_quote'], m.text);
    expect(
      (await repo.message(replyId))!.text,
      '> hello from the app\n\na reply',
    );

    peer.send({
      'cmd': 'send',
      'dest_hash': node.addressHex,
      'content': 'Python reply',
      'reply_to': reply['hash'],
      'legacy_reply': true,
    });
    await waitFor(
      'legacy reply without a quote resolves the original in this chat',
      () async =>
          (await repo.messages(chat))
              .any((row) => row.text == '> a reply\n\nPython reply'),
    );

    final fileId = await node.sendAttachments(chat, [
      MessageAttachment(name: 'note.txt', bytes: Uint8List.fromList([0, 255])),
    ]);
    final fileDelivery = await peer.waitFor('received');
    expect(fileDelivery['files'], [
      {'name': 'note.txt', 'bytes': '00ff'},
    ]);
    expect((await repo.messageAttachments(fileId)).single.bytes, [0, 255]);
    peer.send({
      'cmd': 'send',
      'dest_hash': node.addressHex,
      'content': '',
      'files': [
        {'name': 'photo.jpg', 'bytes': 'ff0001'},
        {'name': '../escape.jpg', 'bytes': '01'},
      ],
    });
    await waitFor(
      'incoming file has readable fallback and stored attachment bytes',
      () async =>
          (await repo.messages(chat)).any((row) => row.text == '📎 photo.jpg'),
    );
    final file = (await repo.messages(chat))
        .singleWhere((row) => row.text == '📎 photo.jpg');
    final attachments = await repo.messageAttachments(file.id);
    expect(attachments.single.name, 'photo.jpg');
    expect(attachments.single.bytes, [255, 0, 1]);
    await node.deleteMessage(file);
    expect(await repo.messageAttachments(file.id), isEmpty);

    // Location: Sideband telemetry field both ways.
    final fix = GeoFix(
      lat: 50.4501,
      lon: 30.5234,
      accuracy: 12,
      at: DateTime.now(),
    );
    await node.sendAttachments(chat, [
      encodeLocationAttachment(fix),
    ], caption: locationFallbackText(fix));
    final loc = await peer.waitFor('received');
    final where = (loc['telemetry'] as Map)['location'] as Map;
    expect((where['latitude'] as num).toDouble(), closeTo(50.4501, 1e-6));
    expect((where['longitude'] as num).toDouble(), closeTo(30.5234, 1e-6));
    peer.send({
      'cmd': 'send',
      'dest_hash': node.addressHex,
      'content': '',
      'telemetry': toHex(encodeTelemetry(fix)),
    });
    await waitFor(
      'incoming telemetry becomes a location attachment',
      () async {
        for (final row in await repo.messages(chat)) {
          final a = await repo.messageAttachments(row.id);
          if (a.any((x) => x.kind == AttachmentKind.location) &&
              !row.outgoing) {
            return true;
          }
        }
        return false;
      },
    );

    // Paper: Python reads ours, we read Python's.
    final paper = await node.writePaperMessage(target, 'on paper');
    expect(paper.uri, startsWith('lxm://'));
    peer.send({'cmd': 'ingest_paper', 'uri': paper.uri});
    final fromPaper = await peer.waitFor('received');
    expect(fromPaper['content'], 'on paper');
    peer.send({
      'cmd': 'paper',
      'dest_hash': node.addressHex,
      'content': 'paper from python',
    });
    final py = await peer.waitFor('paper');
    expect(
      await node.readPaperMessage(py['uri'] as String),
      LxmPaperResult.delivered,
    );
    expect(
      await node.readPaperMessage(py['uri'] as String),
      LxmPaperResult.duplicate,
    );
    expect(
      (await repo.messages(chat)).any((r) => r.text == 'paper from python'),
      isTrue,
    );
  });
}
