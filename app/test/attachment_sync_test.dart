import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/group/attachment_sync.dart';
import 'package:kestrel/group/history_backfill.dart';
import 'package:kestrel/storage/database.dart';
import 'package:kestrel/storage/message_attachment.dart';
import 'package:kestrel/storage/repo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final peer = '11' * 16;
final devA = 'aa' * 16;
final devB = 'bb' * 16;
final hash = 'cd' * 32;

class _Store implements AttachmentStore {
  _Store(this.repo);
  final Repo repo;

  @override
  Future<ServedAttachment?> attachmentBytes(String hash, int position) =>
      repo.attachmentBytes(hash, position);

  @override
  Future<String?> attachmentSource(String hash, int position) =>
      repo.attachmentSource(hash, position);

  @override
  Future<List<({String hash, int position, String source})>> remoteAttachments({
    int limit = 50,
  }) => repo.remoteAttachments(limit: limit);

  @override
  Future<bool> storeAttachmentBytes(
    String hash,
    int position,
    Uint8List bytes,
  ) => repo.storeAttachmentBytes(hash, position, bytes);
}

void main() {
  setUpAll(sqfliteFfiInit);

  Future<Repo> open() async => Repo(
    await AppDatabase.open(
      inMemoryDatabasePath,
      factory: databaseFactoryFfi,
      singleInstance: false,
    ),
  );

  Uint8List bytes(int n, [int seed = 1]) =>
      Uint8List.fromList(List.generate(n, (i) => (i * 7 + seed) & 0xff));

  /// A message on device A with [files], received from [peer].
  Future<void> received(Repo a, List<MessageAttachment> files) async {
    final chat = await a.findOrCreateChat('B', peer);
    await a.insertIncoming(
      identity: 'B',
      chatId: chat,
      lxmfHash: hash,
      text: '📎 files',
      ts: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      route: 'opportunistic',
      transport: 'tcp',
      signatureValid: true,
      attachments: files,
    );
  }

  /// The `messages` record device A publishes for [hash].
  Future<Map<String, Object?>> record(Repo a) async {
    final att = await a.syncAttachments(hash);
    return {
      'hash': hash,
      'peer': peer,
      'incoming': true,
      'text': '📎 files',
      'ts': 1700000000000,
      'att': attachmentDescriptors(
        att.files,
        ownId: devA,
        digests: att.digests,
      ),
    };
  }

  Future<List<MessageAttachment>> attachmentsOf(Repo r) async {
    final chat = await r.findChatId('B', peer);
    final m = (await r.messages(chat!)).single;
    return r.messageAttachments(m.id);
  }

  test('small attachments travel inside the record', () async {
    final a = await open();
    final b = await open();
    final voice = bytes(1200);
    await received(a, [
      MessageAttachment(
        name: 'voice.c2',
        bytes: voice,
        kind: AttachmentKind.voice,
      ),
    ]);
    expect(await b.applySyncedMessage(await record(a), origin: devA), isTrue);
    final got = (await attachmentsOf(b)).single;
    expect(got.isRemote, isFalse);
    expect(got.kind, AttachmentKind.voice);
    expect(got.bytes, voice);
  });

  test('a large attachment is a placeholder until fetched', () async {
    final a = await open();
    final b = await open();
    final photo = bytes(200 * 1024, 3);
    await received(a, [
      MessageAttachment(
        name: 'photo.jpg',
        bytes: photo,
        kind: AttachmentKind.photo,
      ),
      MessageAttachment(name: 'notes.txt', bytes: bytes(10, 5)),
    ]);
    final rec = await record(a);
    final att = rec['att']! as List;
    expect(
      att.every((e) => (e as Map)['b'] == null),
      isTrue,
      reason: 'over the inline budget nothing is inlined',
    );
    await b.applySyncedMessage(rec, origin: devA);
    final files = await attachmentsOf(b);
    expect(files.map((f) => f.isRemote), [true, true]);
    expect(files.first.size, photo.length);
    expect(files.first.source, devA);
    expect(files.first.bytes, isEmpty);

    // wire the two fetchers to each other: a targeted record from one is
    // handed to the other's onRecord
    late AttachmentFetcher fa;
    late AttachmentFetcher fb;
    final sent = <String>[];
    fa = AttachmentFetcher(
      store: _Store(a),
      send: (kind, data, to) async {
        sent.add('A->$kind');
        scheduleMicrotask(() => fb.onRecord(kind, data, devA));
      },
      alive: () => [devB],
      autoFetch: (_) => true,
    );
    fb = AttachmentFetcher(
      store: _Store(b),
      send: (kind, data, to) async {
        sent.add('B->$kind');
        scheduleMicrotask(() => fa.onRecord(kind, data, devB));
      },
      alive: () => [devA],
      autoFetch: (_) => true,
    );
    final fetched = <int>[];
    final sub = b.attachmentsFetched.listen(fetched.add);
    expect(await fb.fetch(hash, 0), isTrue);
    expect(sent, ['B->att_req', 'A->att']);
    final after = await attachmentsOf(b);
    expect(after.first.isRemote, isFalse);
    expect(after.first.bytes, photo);
    expect(after[1].isRemote, isTrue);
    await pumpEventQueue();
    expect(fetched, hasLength(1));

    // the rest comes by itself while both reach the internet
    await fb.pump();
    expect((await attachmentsOf(b)).every((f) => !f.isRemote), isTrue);
    await sub.cancel();
  });

  test('bytes that do not match the digest are refused', () async {
    final a = await open();
    final b = await open();
    await received(a, [
      MessageAttachment(name: 'big.bin', bytes: bytes(40 * 1024)),
    ]);
    await b.applySyncedMessage(await record(a), origin: devA);
    expect(await b.storeAttachmentBytes(hash, 0, bytes(40 * 1024, 9)), isFalse);
    expect(await b.storeAttachmentBytes(hash, 0, bytes(10)), isFalse);
    expect((await attachmentsOf(b)).single.isRemote, isTrue);
    expect(await b.storeAttachmentBytes(hash, 0, bytes(40 * 1024)), isTrue);
    expect((await attachmentsOf(b)).single.isRemote, isFalse);
  });

  test('over LoRa nothing is fetched without a tap', () async {
    final a = await open();
    final b = await open();
    await received(a, [
      MessageAttachment(name: 'big.bin', bytes: bytes(40 * 1024)),
    ]);
    await b.applySyncedMessage(await record(a), origin: devA);
    var asked = 0;
    final fb = AttachmentFetcher(
      store: _Store(b),
      send: (kind, data, to) async => asked++,
      alive: () => [devA],
      autoFetch: (_) => false,
    );
    await fb.pump();
    expect(asked, 0);
    unawaited(fb.fetch(hash, 0));
    // the source lookup is a database query: wait for it, not for a fixed
    // number of microtask turns (too few on slower CI runners)
    for (var i = 0; i < 100 && asked == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(asked, 1, reason: 'a tap asks even over LoRa');
    fb.dispose();
  });

  test('a sibling without the bytes hands over to the next one', () async {
    final b = await open();
    final a = await open();
    await received(a, [
      MessageAttachment(name: 'big.bin', bytes: bytes(40 * 1024)),
    ]);
    await b.applySyncedMessage(await record(a), origin: devA);
    final devC = 'cc' * 16;
    final asked = <String>[];
    late AttachmentFetcher fb;
    fb = AttachmentFetcher(
      store: _Store(b),
      send: (kind, data, to) async {
        asked.add(to);
        final d = data! as Map;
        scheduleMicrotask(
          () => fb.onRecord(
            'att',
            to == devC
                ? {'hash': d['hash'], 'pos': d['pos'], 'gone': true}
                : {'hash': d['hash'], 'pos': d['pos'], 'b': bytes(40 * 1024)},
            to,
          ),
        );
      },
      // the source (A) is not alive: C first, then nobody else has it
      alive: () => [devC],
      autoFetch: (_) => true,
    );
    expect(await fb.fetch(hash, 0), isFalse);
    expect(asked, [devC]);
  });

  test('malformed descriptors are dropped as a whole', () {
    final ok = {'n': 'a.txt', 'k': 'file', 's': 3, 'h': 'ab' * 32};
    expect(readAttachmentDescriptors([ok], fallbackSource: devA), hasLength(1));
    expect(readAttachmentDescriptors([ok]), isEmpty, reason: 'no holder');
    for (final bad in [
      {...ok, 'n': '../x'},
      {...ok, 'h': 'zz'},
      {...ok, 's': -1},
      {...ok, 's': 2 * 1024 * 1024},
      {
        ...ok,
        'b': Uint8List.fromList([1, 2, 3]),
      },
    ]) {
      expect(
        readAttachmentDescriptors([ok, bad], fallbackSource: devA),
        isEmpty,
        reason: '$bad',
      );
    }
  });

  test('history backfill brings the attachments along', () async {
    final a = await open();
    final b = await open();
    final voice = bytes(900);
    await received(a, [
      MessageAttachment(
        name: 'voice.c2',
        bytes: voice,
        kind: AttachmentKind.voice,
      ),
      MessageAttachment(name: 'big.bin', bytes: bytes(60 * 1024)),
    ]);
    final src = AppBackfillSource(a, ownId: devA);
    final sink = AppBackfillSink(b);
    final batch = await src.read(BackfillPhase.messages, 0);
    await sink.apply(BackfillPhase.messages, batch.items);
    final files = await attachmentsOf(b);
    expect(files.map((f) => f.name), ['voice.c2', 'big.bin']);
    expect(
      files.every((f) => f.isRemote),
      isTrue,
      reason: 'together over the inline budget',
    );
    expect(files.first.source, devA);
  });
}
