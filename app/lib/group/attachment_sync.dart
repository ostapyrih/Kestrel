import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';

import '../node/attachment_fields.dart';
import '../storage/message_attachment.dart';

/// Attachments up to this many bytes in total travel inside the `messages`
/// record itself (voice notes, contact cards, small pictures). Larger ones
/// are described only and fetched from the device that has them
/// (docs/device-sync.md, "Attachments").
const inlineAttachmentBytes = 16 * 1024;

/// SHA-256 of [bytes] in hex (the `h` of an attachment descriptor).
String attachmentDigest(List<int> bytes) => toHex(Identity.fullHash(bytes));

bool _validName(String name) =>
    name.trim().isNotEmpty &&
    name != '.' &&
    name != '..' &&
    !RegExp(r'[/\\\x00-\x1f\x7f]').hasMatch(name) &&
    utf8.encode(name).length <= 255;

final _hexDigest = RegExp(r'^[0-9a-f]{64}$');
final _hexDevice = RegExp(r'^[0-9a-f]{32}$');

/// The `att` list of a `messages` record or a backfilled message:
/// `[{n, k, s, h, src?, b?}]` in attachment order. `b` (the bytes) is set
/// when [inline] and all local attachments together fit
/// [inlineAttachmentBytes]; `src` names the device holding the bytes
/// ([ownId] for local ones, the stored source for ones this device has not
/// fetched itself).
List<Map<String, Object?>> attachmentDescriptors(
  List<MessageAttachment> files, {
  required String ownId,
  required Map<int, String> digests,
  bool inline = true,
}) {
  final local = files.where((f) => !f.isRemote);
  final total = local.fold<int>(0, (n, f) => n + f.size);
  final withBytes = inline && total <= inlineAttachmentBytes;
  return [
    for (final (i, f) in files.indexed)
      {
        'n': f.name,
        'k': f.kind.name,
        's': f.size,
        'h': digests[i] ?? (f.isRemote ? '' : attachmentDigest(f.bytes)),
        'src': f.source ?? ownId,
        if (withBytes && !f.isRemote) 'b': f.bytes,
      },
  ];
}

/// One validated descriptor: the attachment to store (remote unless the
/// bytes came along) and its digest.
typedef SyncedAttachment = ({MessageAttachment file, String digest});

/// Reads the `att` list of a record. Malformed entries, a bad digest or
/// inline bytes that do not match it drop the whole list (the message text
/// still names the files). Limits as on the wire: [maxAttachmentsPerMessage]
/// files, [maxAttachmentBytes] in total. [fallbackSource] is the record's
/// origin, used when a descriptor names no `src`.
List<SyncedAttachment> readAttachmentDescriptors(
  Object? att, {
  String? fallbackSource,
}) {
  if (att is! List || att.isEmpty || att.length > maxAttachmentsPerMessage) {
    return const [];
  }
  final out = <SyncedAttachment>[];
  var total = 0;
  for (final e in att) {
    if (e is! Map) return const [];
    final name = e['n'];
    final kindName = e['k'];
    final size = e['s'];
    final digest = e['h'];
    final src = e['src'] is String ? e['src'] as String : fallbackSource;
    final bytes = e['b'];
    if (name is! String ||
        !_validName(name) ||
        size is! int ||
        size < 0 ||
        digest is! String ||
        !_hexDigest.hasMatch(digest)) {
      return const [];
    }
    total += size;
    if (total > maxAttachmentBytes) return const [];
    final kind =
        AttachmentKind.values.asNameMap()[kindName] ?? AttachmentKind.file;
    if (bytes is Uint8List) {
      if (bytes.length != size || attachmentDigest(bytes) != digest) {
        return const [];
      }
      out.add((
        file: MessageAttachment(name: name, bytes: bytes, kind: kind),
        digest: digest,
      ));
    } else {
      if (src == null || !_hexDevice.hasMatch(src)) return const [];
      out.add((
        file: MessageAttachment.remote(
          name: name,
          kind: kind,
          size: size,
          source: src,
        ),
        digest: digest,
      ));
    }
  }
  return out;
}

/// The bytes of one attachment as a device serves them to a sibling.
typedef ServedAttachment = ({Uint8List bytes, String digest});

/// Storage side of [AttachmentFetcher] (the app's repository).
abstract class AttachmentStore {
  /// Bytes of attachment [position] of the message with LXMF [hash], or null
  /// when this device does not have them.
  Future<ServedAttachment?> attachmentBytes(String hash, int position);

  /// Stores fetched [bytes] when they match the expected digest. True when
  /// stored.
  Future<bool> storeAttachmentBytes(String hash, int position, Uint8List bytes);

  /// The device the bytes of an attachment are expected on, or null when
  /// the attachment is local (or gone).
  Future<String?> attachmentSource(String hash, int position);

  /// Remote attachments to fetch automatically, oldest first.
  Future<List<({String hash, int position, String source})>> remoteAttachments({
    int limit,
  });
}

/// Fetches attachment bytes from the siblings of a group and serves this
/// device's bytes to them, over the group sync (targeted, end-to-end
/// encrypted records): `att_req {hash, pos}` answered by
/// `att {hash, pos, b}` or `att {hash, pos, gone: true}`.
///
/// Both go directly (never via the propagation node): a request is only
/// worth answering while the asker is online, and the node would hold up to
/// a megabyte per sibling for nothing.
class AttachmentFetcher {
  AttachmentFetcher({
    required this.store,
    required this.send,
    required this.alive,
    required this.autoFetch,
    this.timeout = const Duration(seconds: 90),
    this.retryAfter = const Duration(minutes: 30),
  });

  final AttachmentStore store;

  /// Sends a targeted record ([kind], [data]) to device [to], directly.
  final Future<void> Function(String kind, Object? data, String to) send;

  /// Live siblings (ids), the preferred ones first.
  final List<String> Function() alive;

  /// True when attachments may be fetched without a tap: this device and
  /// [source] reach each other over the internet (never over LoRa alone).
  final bool Function(String source) autoFetch;
  final Duration timeout;

  /// An automatic fetch that no sibling could serve waits this long before
  /// [pump] tries it again (a tap always tries at once).
  final Duration retryAfter;

  final Map<String, _Fetch> _fetches = {};
  final Map<String, DateTime> _failed = {};
  bool _pumping = false;

  static const kindRequest = 'att_req';
  static const kindAnswer = 'att';

  static String _key(String hash, int pos) => '$hash/$pos';

  /// Attachments being fetched right now (`hash/position`).
  Iterable<String> get inFlight => _fetches.keys;

  bool isFetching(String hash, int position) =>
      _fetches.containsKey(_key(hash, position));

  /// Fetches attachment [position] of message [hash]: from its source when
  /// alive, else from the other live siblings in turn. Completes with true
  /// once the bytes are stored, false when no live sibling had them.
  Future<bool> fetch(String hash, int position) async {
    final key = _key(hash, position);
    final running = _fetches[key];
    if (running != null) return running.done.future;
    final source = await store.attachmentSource(hash, position);
    if (source == null) return true; // already here
    final live = alive();
    final order = [
      if (live.contains(source)) source,
      for (final id in live)
        if (id != source) id,
    ];
    if (order.isEmpty) {
      _failed[key] = DateTime.now();
      return false;
    }
    final f = _Fetch(order);
    _fetches[key] = f;
    unawaited(_ask(hash, position, f));
    return f.done.future;
  }

  Future<void> _ask(String hash, int position, _Fetch f) async {
    final key = _key(hash, position);
    if (f.next >= f.order.length) {
      _finish(key, false);
      return;
    }
    final to = f.order[f.next++];
    f.timer?.cancel();
    f.timer = Timer(timeout, () => unawaited(_ask(hash, position, f)));
    try {
      await send(kindRequest, {'hash': hash, 'pos': position}, to);
    } on Object {
      f.timer?.cancel();
      unawaited(_ask(hash, position, f));
    }
  }

  void _finish(String key, bool ok) {
    if (ok) {
      _failed.remove(key);
    } else {
      _failed[key] = DateTime.now();
    }
    final f = _fetches.remove(key);
    if (f == null) return;
    f.timer?.cancel();
    if (!f.done.isCompleted) f.done.complete(ok);
  }

  /// A record of kind [kindRequest] or [kindAnswer] from device [from].
  Future<void> onRecord(String kind, Object? data, String from) async {
    if (data is! Map) return;
    final hash = data['hash'];
    final pos = data['pos'];
    if (hash is! String || pos is! int || pos < 0) return;
    if (kind == kindRequest) {
      final a = await store.attachmentBytes(hash, pos);
      await send(
        kindAnswer,
        a == null
            ? {'hash': hash, 'pos': pos, 'gone': true}
            : {'hash': hash, 'pos': pos, 'b': a.bytes},
        from,
      );
      return;
    }
    if (kind != kindAnswer) return;
    final key = _key(hash, pos);
    final b = data['b'];
    if (b is Uint8List && await store.storeAttachmentBytes(hash, pos, b)) {
      _finish(key, true);
      return;
    }
    final f = _fetches[key];
    if (f != null && f.order.contains(from)) {
      // this sibling does not have it (or sent garbage): ask the next one
      unawaited(_ask(hash, pos, f));
    }
  }

  /// Fetches the waiting remote attachments whose source is reachable over
  /// the internet, one after another. Called when a record with remote
  /// attachments arrived and when a sibling comes online.
  Future<void> pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      final live = alive().toSet();
      final todo = await store.remoteAttachments(limit: 50);
      final now = DateTime.now();
      for (final t in todo) {
        if (!live.contains(t.source) || !autoFetch(t.source)) continue;
        final failed = _failed[_key(t.hash, t.position)];
        if (failed != null && now.difference(failed) < retryAfter) continue;
        if (!await fetch(t.hash, t.position)) break;
      }
    } on Object {
      // retried on the next record or sibling
    } finally {
      _pumping = false;
    }
  }

  void dispose() {
    for (final key in [..._fetches.keys]) {
      _finish(key, false);
    }
  }
}

class _Fetch {
  _Fetch(this.order);
  final List<String> order;
  int next = 0;
  Timer? timer;
  final done = Completer<bool>();
}
