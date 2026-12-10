# reticulum

A pure-Dart implementation of [Reticulum](https://reticulum.network/) (RNS) and LXMF, the
cryptographic mesh networking stack and its messaging protocol. No Flutter and no native code: it
runs in Flutter apps, on servers and in command-line tools.

The goal is **byte-for-byte compatibility with the Python reference implementation**. The Python
`RNS` and `LXMF` packages are the specification: every primitive is checked against golden vectors
generated from them, and the network layer is tested against live Python peers, transport nodes and
propagation nodes.

It is developed as the core of [Kestrel](https://github.com/ostapyrih/Kestrel), a Reticulum messenger
for Android, iOS and desktop.

## Versioning

The version follows the Python RNS release this package implements:

| `reticulum` | RNS | LXMF |
|---|---|---|
| 1.6.2 | 1.6.2 | 1.3.2 |

Fixes made between two RNS releases are published as build numbers (`1.6.2+1`, `1.6.2+2`, ...). A
new RNS release that changes behaviour gets the matching version here once this package follows
it.

## What it covers

- **RNS:** identities, destinations, packets, announces (with proof-of-work stamps), a client
  Transport (path requests, routing via transport nodes, proofs, receipts; no forwarding), links
  (request/response, identify, MTU discovery, stamped link requests), resources (bz2), ratchets.
- **Interfaces:** TCP client, and RNode (LoRa) over any byte pipe you provide (BLE, USB serial).
- **LXMF:** messages, the `LxmRouter` (opportunistic, direct, via propagation node, inbox sync,
  stamps, delivery states).
- **NomadNet:** client for pages and files on NomadNet nodes.
- **LXST:** `Telephone`, the call signalling of LXST 0.6 (`lxst.telephony`): dial, ring, answer,
  decline, profile negotiation and audio frames. Bring your own audio and codecs.

```dart
import 'package:reticulum/reticulum.dart';

final rns = await Reticulum.start(ReticulumConfig(
  interfaces: [TcpClientInterface(host: 'rns.ostapyrih.com', port: 4242)],
));
final me = await Identity.generate();
final router = await LxmRouter.start(rns, me, displayName: 'Me');
await router.announce();
router.incoming.listen((m) => print(m.message.contentAsString));
final out = await router.send(destinationHash: peerHash, content: 'hi');
await out.done;
```

Not yet: transport mode (forwarding), IFAC, AutoInterface and other interfaces, multi-segment
resources and LXMF tickets.

The sections below document each part in detail.

## Implemented

| Area | Module | Notes |
|---|---|---|
| Hashes, HKDF | `crypto/hashes.dart` | SHA-256/512, truncated hash, HMAC-SHA256, RNS-flavoured HKDF |
| Curves | `crypto/curves.dart` | X25519 + Ed25519 over `package:cryptography` (pure Dart) |
| Token | `crypto/token.dart` | AES-256-CBC (and AES-128) + HMAC-SHA256, incl. RNS's lax PKCS7 unpad |
| Identity | `identity.dart` | key load/generate, sign/validate, `encrypt`/`decrypt` incl. ratchets |
| Destination | `destination.dart` | `expand_name`, `name_hash`, destination hash (SINGLE/PLAIN) |
| Packet | `packet.dart` | HEADER_1/HEADER_2, all contexts, flags, hops, packet hash, MTU checks |
| Announce | `announce.dart` | build + validate (with/without ratchet, app_data, path response) |
| HDLC | `framing/hdlc.dart` | escape/frame + streaming decoder mirroring `TCPInterface` read loop |
| KISS | `framing/kiss.dart` | escape/frame + streaming decoder mirroring `RNodeInterface` read loop |
| msgpack | `msgpack/msgpack.dart` | own codec; bin vs str and int vs float64 strictly preserved (umsgpack semantics) |
| LXMF | `lxmf/lx_message.dart` | pack/sign/unpack/validate, ticket stamp, opportunistic + propagated forms, method/representation selection |

### Network layer (Phase 3a)

| Area | Module | Notes |
|---|---|---|
| Interfaces | `interfaces/interface.dart`, `interfaces/tcp_client.dart` | `RnsInterface` abstraction (a later `RNodeBleInterface`/KISS plugs in); `TcpClientInterface`: HDLC over TCP, reconnect with backoff, state stream, `HW_MTU` 262144 / 10 Mbit/s like RNS |
| Transport | `transport/transport.dart` | inbound dispatch + packet-hash dedup (`Transport.packet_filter`), announce validation, known-destination store, path table (hops, via transport id, interface, random-blob/timebase update rules), path requests (send + answer for own destinations, optional PoW stamp), HEADER_2 routing via next hop when `hops > 1`, SINGLE/PLAIN proofs (implicit by default) and receipts with timeouts. **No forwarding** |
| Destinations | `destination.dart` | IN/OUT SINGLE, GROUP (shared symmetric Token key: `createKeys` / `loadPrivateKey`, never announced, one hop) and PLAIN, packet callbacks, proof strategy, `registerRequestHandler`, ratchets (rotate, persist, enforce) |
| Link | `link/link.dart` | initiator and responder: LINKREQUEST/LRPROOF (signature check), ECDH + HKDF keys, MTU/mode signalling (3 bytes), encrypted link packets, keepalive/stale/teardown, RTT, `identify()` + remote-identified callback, request/response (`[ts, path_hash, data]`, resource-sized requests/responses), packet proofs |
| Channel / Buffer | `link/channel.dart`, `link/buffer.dart` | `link.channel`: reliable, ordered messages both ways (envelope `msgtype, seq, len`, CHANNEL packets proved by the peer, resends with backoff, adaptive window 1-48, gives up the link after 5 tries); `ChannelReader` / `ChannelWriter`: byte streams on stream ids (`StreamDataMessage` 0xff00, bz2 chunks, EOF) |
| Resource | `link/resource.dart` | sender and receiver: advertisement, hashmap + HMU, windowed part requests, retries, proof, bz2 (`package:archive`), progress callbacks, `maxResourceSize` |
| Stamps | `stamps.dart` | RNS 1.6 fixed-point PoW stamps (cost/target/value), generation (`Isolate.run`), announce ext payload (`0xC1`, flags, 14-byte stamp, link cost), path-request stamps, persisted per destination |
| Storage | `storage.dart` | `RnsStorage` (JSON maps by key), `MemoryStorage`, `JsonFileStorage`; known destinations, stamps and own ratchets persist through it |
| Facade | `reticulum.dart` | `Reticulum.start(ReticulumConfig)`; streams `announces` / `interfaceEvents`; no global singletons (several instances per process) |

```dart
final rns = await Reticulum.start(ReticulumConfig(
  interfaces: [TcpClientInterface(host: 'rns.ostapyrih.com', port: 4242)],
  storage: JsonFileStorage(Directory(dataDir)),
));
final me = await Identity.generate();
final dest = await rns.createDestination(me, 'lxmf', ['delivery']);
await rns.announce(dest, appData: utf8.encode('name'));   // stamp generated off the UI isolate
rns.announces.listen((a) => print('${toHex(a.destinationHash)} ${a.hops} hops'));
final peer = rns.recallDestination(hash, 'kestrel', ['bridge'])!;
final link = await rns.connect(peer);                      // requests a path if needed
await link.identify(me);
final rr = await link.request('/sync', data: {...});
await rr!.done;                                            // large answers arrive as Resources
```

```dart
class Text implements ChannelMessage {            // app message types stay below 0xf000
  Text([this.text = '']);
  String text;
  @override int get msgType => 0x0101;
  @override Uint8List pack() => utf8.encode(text);
  @override void unpack(Uint8List raw) => text = utf8.decode(raw);
}
final ch = link.channel..registerMessageType(0x0101, Text.new);
ch.addMessageHandler((m) { print((m as Text).text); return true; });
if (!ch.isReadyToSend) await ch.whenReady();
await ch.send(Text('hi'));
final w = ChannelWriter(1, ch);                    // stream 1 to the peer
await w.write(bytes);
await w.close();                                   // EOF
final all = await ChannelReader(2, ch).readAll();  // stream 2 from the peer, until EOF
```

Link MTU discovery follows RNS 1.6: the initiator signals the next-hop interface `HW_MTU` and the
responder clamps/confirms it (a link over `TCPInterface` therefore carries up to `HW_MTU`-sized
packets); `Packet.maxSize` carries the per-link limit.

Crypto library choice: `package:cryptography` (pure-Dart X25519/Ed25519/AES-CBC, can be swapped for
native implementations through `cryptography_flutter` without code changes) plus `package:crypto`
for synchronous SHA/HMAC. `pointycastle` was not needed.

### LXMF router (Phase 3b)

`LxmRouter` (`lib/src/lxmf/lxm_router.dart`) sits on the `Reticulum` facade and implements the
`LXMRouter` behaviour of LXMF 1.3.2 for one identity:

* `lxmf.delivery` destination with ratchets, announce app_data
  `msgpack([name, ceil(cost), [SF_COMPRESSION], cost])` (byte-identical to Python, see
  `lxm_app_data.dart`), peers (display name, required stamp cost) learned from announces.
* Outbound: OPPORTUNISTIC (single packet, auto-upgrade to DIRECT when it does not fit) and DIRECT
  (link; packet when small, Resource when large), delivery proofs, states
  `generating -> outbound -> sending -> sent -> delivered | failed | rejected | cancelled` with
  fine grained stage events (`path_requested`, `link_established`, ...) and timestamps, retries
  (`MAX_DELIVERY_ATTEMPTS`, retry wait, pathless tries, path rediscovery), path requests when no
  path is known, queue held while no interface is online, outbound stamps generated on an isolate
  when the peer announces a cost. Backchannel `identify()` after a direct delivery.
* Inbound: opportunistic packets, link packets and resources, signature validation
  (`signatureValidated`, `unverifiedReason`), dedup by message hash, optional inbound stamp cost
  (announced, validated on an isolate, `enforceStamps` off by default like Python).
* `LxmStore`: pluggable persistence of the outbound queue and inbound dedup (`MemoryLxmStore`
  ships; the app provides SQLite).
* PAPER: `paperMessage(recipient: ...)` writes a signed message encrypted for the recipient as an
  `lxm://` URI that fits one QR code; `ingestPaperUri(uri)` imports one (stamps are not enforced for
  paper messages, like the reference).
* `sendPacked(bytes)` queues a message that another holder of the same identity already packed
  (bytes and hash unchanged, so the recipient dedupes copies that also arrive another way).
* PROPAGATED (client side of LXMF propagation, see below). Tickets: not implemented
  (incoming ticket fields are ignored, no ticket stamps generated).

```dart
final router = await LxmRouter.start(rns, identity, displayName: 'Me', store: myStore);
await router.announce();
router.incoming.listen((m) => print(m.message.contentAsString));
final out = await router.send(destinationHash: hash, content: 'hi', tag: 'row-1');
router.outboundEvents.listen((e) => print('${e.state} ${e.stage}'));
await out.done;
```

Interop is tested against Python LXMF 1.3.2 (`tools/it/lxmf_peer.py`): Dart to Python and back,
opportunistic, direct, resource-sized messages, delivery proofs, stamp-requiring peers in both
directions, path discovery after a late announce.

### Propagation (offline mail, Phase 5)

This package is only ever a *client* of LXMF propagation nodes; it never runs one, peers with one
or forwards for others.

* **Discovery:** `lxmf.propagation` announces are decoded (`PropagationNodeData`: enabled flag,
  per-message and per-sync limits in kB, stamp cost, flexibility, peering cost, name; the
  transitional fractional costs of LXMF 1.3.x are honoured). `router.propagationNodes` lists
  hash, name, hops, last heard, limits, stamp cost, enabled; known nodes are restored from the
  persisted announces.
* **Selection:** a pinned node (`setPinnedNode`) always wins; otherwise `activeNode` is the
  nearest (fewest hops) enabled node heard recently, kept until it becomes unreachable (two
  consecutive failures park it for `nodeUnreachableFor`). `PropagationNodeSelector` is pure.
* **Upload:** `send(method: LxmfMethod.propagated)` encrypts for the recipient (announced
  ratchet if known), attaches the propagation stamp the node requires (`LxmStamper.generatePn`:
  over the transient id, target cost from the announce, generated on an isolate) and sends `msgpack([time, [lxmf_data + stamp]])` over a link to the node: one
  link packet when it fits (acknowledged by the node's proof), otherwise a Resource with the
  app flag. The final state is `LxmState.sent` ("the node has it"). A node answering
  `ERROR_INVALID_STAMP` (0xf5) gives `rejected`; messages over the announced per-message or
  per-sync limit fail locally. A resource-sized upload is proven before the node validates its
  stamps, exactly as in the reference.
* **Fallback:** when OPPORTUNISTIC/DIRECT delivery gives up (attempts exhausted or the path
  never appeared) and a node is available, the message is re-queued as PROPAGATED once
  (`fallbackToPropagation`, on by default). The message hash does not change, so a late direct
  delivery is deduplicated.
* **Inbox sync:** `syncInbox()` requests the list, downloads the wanted messages (our per-transfer
  limit is sent to the node; oversize messages stay there and show up in `remaining`),
  decrypts them with the delivery identity and its ratchets, deduplicates by **LXMF message
  hash** (never by transient id), persists them and only then sends the "haves" that make the
  node delete its copy. A message that cannot be decrypted or persisted is not acknowledged. The
  persistence step is `router.inboundPersister`, which is awaited before a message counts as
  handled. `lastSync`, `syncProgress` and `syncEvents` report phase, progress and result;
  triggers are start/connect, `setSyncInterval` (default 15 minutes) and manual calls.
* **Multi-device:** a node deletes a message after the first download, so with one identity on
  several devices exactly one may sync (`inboxSyncEnabled`, see `docs/spikes/device-group.md` section 4).
* **Stamp search speed:** for block-aligned workblocks (all LXMF stamps) the workblock is
  compressed once (`Sha256Midstate`) and each candidate costs one SHA-256 compression, so a
  cost-16 propagation stamp takes a fraction of a second on a desktop CPU (deriving the
  workblock dominates; the search itself is cheap).

Interop is tested against a real Python LXMF 1.3.2 propagation node and client on loopback
(`test/integration/propagation_test.dart`, `tools/it/lxmf_peer.py --propagation`): Dart to
Python and Python to Dart through the node, stamp enforcement, resource uploads, limits, crash
safety of the haves, dedup, fallback.

### RNode / LoRa interface (Phase 6)

`RNodeInterface` (`lib/src/interfaces/rnode.dart`) is the Dart port of `RNodeInterface.py` (RNS 1.6.2)
on top of an abstract byte pipe, `RNodeLink` (`write`, `received`, `closed`, `close`; no Flutter
dependency, the app provides BLE and USB-serial links). It plugs into `Reticulum` next to
`TcpClientInterface`: Transport broadcasts on, and answers from, every online interface.

* **Handshake** like the reference: wait (2 s), `detect` + firmware + platform + MCU in one write,
  firmware >= 1.52 check, then frequency, bandwidth, TX power, SF, CR (+ optional airtime limits),
  radio on, wait and **validate the reported values** (frequency within 100 Hz, bandwidth, TX power,
  SF, radio state). A mismatch, an old firmware, a missing detect response or a hardware error
  (`CMD_ERROR`) takes the interface offline with `status.error`, and it retries every 5 s.
* **Framing**: `Kiss` / `KissDecoder` with the read-timeout behaviour of the reference (a partial frame
  is dropped after 100 ms, BLE 1.25 s). `RNodeTiming.ble()` carries the BLE delays.
* **Flow control** (`RNodeConfig.flowControl`, off by default like Python): one packet in flight, the rest
  queued until `CMD_READY` (with a safety timeout). `MTU` is 508 and not auto-raised.
* **Reporting**: RSSI/SNR of each received packet (`packets`, `status`), link quality, firmware, platform,
  on-air bitrate (`sf * (4/cr) / (2^sf / bw)`, also what Transport uses for timeouts), airtime and channel
  load, battery, temperature; `airtime(bytes)` estimates time on air.
* **Live reconfigure**: `reconfigure(RNodeConfig)` re-sends and re-validates the parameters without
  reconnecting. `stop()` switches the radio off and sends "leave".
* Not implemented: callsign beacon (`id_interval`/`id_callsign`), display framebuffer, multi-radio RNodes.
* **Router awareness**: `LxmReceived.interface` / `LxmOutboundEvent.interface` say which interface carried a
  message (the app turns that into the `LoRa` badge). Over an interface slower than
  `LxmRouterConfig.slowInterfaceBitrate` (50 kbit/s) a message that would need a Resource larger than
  `slowInterfaceMaxResource` (16 KiB) fails early with `too_large_for_slow_link`.

Tests: `test/rnode_test.dart` (golden vectors in `test/vectors/rnode.json`, generated from the real Python
`RNodeInterface` by `tools/gen_vectors.py`: the bytes it writes for detect, configuration with several
parameter sets, data frames, flow control and shutdown, and what its read loop makes of device output),
`test/support/rnode_emulator.dart` (firmware-side emulator + `FakeAir`) and `test/rnode_lxmf_test.dart`
(two Dart nodes exchange LXMF over two emulated RNodes).

## Compatibility matrix

| This package | RNS | LXMF | Python (vector generation) |
|---|---|---|---|
| 1.6.2 | 1.6.2 | 1.3.2 | 3.12 / 3.14 (`tools/requirements.txt`, `cryptography` 50.x) |

Vectors are generated with the pinned versions in `tools/requirements.txt`; CI regenerates them and
fails on any diff, so a version bump that changes wire behaviour is caught.

## Known gaps / reference quirks (deliberately mirrored or deferred)

* **Announce stamps** are generated (default on, value 25.0, cached per destination) and validated
  (minimum value `requiredAnnounceStampCost`, default 23.5; missing or low stamps are accepted
  unless `enforceAnnounceStamps`, while RNS 1.6.2 nodes enforce them). Generating a value-25 stamp
  takes roughly 2^25 SHA-256 evaluations; it runs on a background isolate and is persisted, so it
  happens once per destination. `Announce.appData` is the raw trailer including any ext payload;
  `Announce.stampTrailer` detects it.
* **Link request stamps** (RNS 1.6.2): the initiator searches for an X25519 link key that is a valid
  stamp for `destination hash + link signing key` at the destination's link cost (default 12.5). Keys
  are walked as `k, k+8, k+16, ...` with one x-only addition per candidate, so a cost-12.5 key takes
  about 0.1 s. Inbound link request stamps are not checked.
* **LXMF stamps** (LXMF 1.3.2) are made over the bare material; stamps over the legacy expanded
  workblocks (3000 / 1000 rounds) are still accepted.
* **Token padding:** RNS `PKCS7.unpad` only checks the last byte (<= 16) and does not verify the
  padding content; we mirror this (see `lax_padding` vectors).
* **msgpack:** ext types, `uint64 >= 2^63` (decoded as `BigInt`), list-typed map keys and
  `bin` map keys (compared by identity in Dart) are edge cases; trailing bytes after the first
  object are ignored, like `umsgpack.unpackb`.
* HDLC/KISS decoders mirror the reference's quirks (shared flags, `<= 19` byte frames dropped,
  escape flag not reset on FEND for KISS).
* Mirrored reference behaviour: any valid announce refreshes the stored app_data/ratchet even when it
  does not change the path table (`Identity.remember`).
* Channel timing: like the reference, a message is resent after
  `1.5^(tries-1) * max(2.5 * rtt, 0.025) * (outstanding + 1.5)` seconds and the link is torn down
  after 5 tries.
* Not implemented: multi-segment (split, > 1 MiB) resources, sending resource metadata / file
  responses, IFAC and KISS-framed TCP, tunnels, transport mode (forwarding, announce rebroadcast,
  path-table persistence), discovery.

## Tests

```
cd packages/reticulum
dart pub get
dart analyze
dart test                # golden vectors, both directions
dart test -x integration # unit + golden vectors (no Python needed)
dart test -t python      # also cross-check random Dart output with Python (needs tools/.venv)
dart test -t integration # Dart network layer against a live Python RNS peer (needs tools/.venv)
```

`dart test` runs everything; integration tests start `tools/it/rns_peer.py` (RNS 1.6.2 with a
`TCPServerInterface` on 127.0.0.1, optionally `enable_transport = Yes`) and skip themselves when no
Python reference is found. Covered: announce receive/send incl. stamps, path requests, SINGLE
proofs, links in both directions (identify, request/response, 50 KB and 200 KB resource responses,
resources both ways, 500-byte-MTU multi-part transfers with hashmap updates, keepalive, teardown),
reconnect after a server restart, and Dart-to-Dart over a Python transport node (HEADER_2 routing).

Each `test/vectors/*.json` is checked in both directions where applicable: Dart produces identical
bytes from the same fixed keys / IVs / ephemeral keys, and Dart decrypts / verifies what Python
produced. `test/python_crosscheck_test.dart` (tag `python`, skipped when no venv is found) writes
random Dart output (signatures, ciphertexts, tokens, announces, LXMF messages, packets, HDLC frames)
and runs `tools/verify_dart_output.py`, which verifies it with the reference RNS/LXMF.

## Regenerating vectors

```
python -m venv tools/.venv
tools/.venv/bin/pip install -r tools/requirements.txt     # Windows: tools\.venv\Scripts\pip
tools/.venv/bin/python tools/gen_vectors.py
```

`gen_vectors.py` monkey-patches randomness (ephemeral X25519 keys, AES IVs, announce random hash,
time) so output is reproducible. All keys are obviously test-only (derived from the string
`kestrel-test-only/...`). Set `KESTREL_PYTHON` to use a specific interpreter for the `python` test.
