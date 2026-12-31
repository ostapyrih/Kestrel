# Device group sync (phase S)

Protocol and primitives for several Kestrel devices sharing one main identity (G) without the MeshChatX
bridge. Design and rationale: `docs/PLAN.md` ("Device group mode without the bridge") and
`docs/spikes/device-group.md`. This document is versioned by `kDeviceSyncVersion` (currently 1).

## Part 1 - device group primitives in `packages/kestrel_core` (S1)

All of these live in the pure-Dart core; they change nothing for a single-device install.

| Primitive | API | Purpose |
|---|---|---|
| Silent destination | `Destination.silent`, `LxmRouter.silent` | A silent destination is never announced (`Transport.announce` returns false, no stamp work) and never answers a path request. Only the elected announcer is audible; stock RNS answers every path request for a registered destination (Transport.py:4018), so non-announcers must be held silent. Inbound traffic that reaches a silent device is still decrypted and delivered. |
| Monotonic timebase | `AnnounceTimebase`, `Destination.announceTimebase`, `Transport.clockSeconds` | Announce emission time is `max(now, last + 1)`; `observe(t)` merges the value synced from siblings. Without it a device with a slow clock cannot take the path over (peers reject announces that are not newer). |
| Stamp copy | `Transport.exportStamp`, `Transport.importStamp` | The announce stamp depends only on `hash + public key + name hash`, so it is identical on every device holding G. Export never generates; import validates against the destination and the configured target value. |
| Ratchet merge | `Destination.exportRatchets`, `mergeRatchets`, `ratchetRotationAllowed`, `RatchetEntry` | Union by key value, newest first by creation time (unknown time = 0 sorts last, local order kept, ties favour local keys), capped at `retainedRatchets` (512). Never overwrites. Creation times persist next to the keys (`ratchets/<hash>` storage key, `times` list). A merged recent ratchet postpones local rotation; a device with `ratchetRotationAllowed = false` announces the shared newest ratchet unchanged (spike case C7). |
| Inbox hook | `LxmRouter.inboxSyncEnabled` | Only the announcer syncs G's propagation inbox (take-once). Honoured by `syncInbox` and by auto/periodic sync. |
| Dedupe | `LxmStore.claimInbound` | Every inbound path (opportunistic, link packet, resource, propagation download) goes through the same claim by LXMF message hash; a message seen on one path is a duplicate on the others. |

Tests: `test/device_group_test.dart` (unit), `test/integration/device_group_test.dart` (against Python RNS 1.6.1:
path-request suppression, slow-clock takeover through a Python transport node, stamp reuse accepted by Python,
merged-ratchet decrypt of a Python-encrypted message), plus cross-path dedupe and `inboxSyncEnabled` tests in
`test/propagation_test.dart`.

## Part 2 - identities, group state, pairing

* **G** (the group identity, "my address") is the only identity used for chats on every device. On an existing install it is the old
  identity B (same key, same address, same chats). **Device key**: one hidden identity per device, never shown, never used for chats;
  used between the user's devices and to authenticate to the bridge. Both live in the secret store
  (`kestrel.identity_b.private_key` = G, `kestrel.device.private_key`); `kestrel.legacy_b.private_key` is a copy of the old B kept
  only while the bridge still knows the device under it.
* **Bridge key migration.** When the bridge connects and a legacy key exists, the device approves its own device key with the legacy
  key (`/devices/approve`, wrapping the vault key chain to it as usual), switches to the device key, reconnects and revokes the legacy
  registration, so no other holder of G stays trusted by the bridge. A failed revoke leaves the old entry in "Bridge devices".
* **GroupState** (msgpack, stored in the secret store): `gid`, key `epoch` + the key chain (`VaultCrypto` chain, envelope of bridge
  protocol 9.4), the device list, the shared name (`name` + `name_rev`), the announce `timebase`. `DeviceList` is merged per device
  by `rev` (higher wins, a tombstone wins a tie); a record whose id is not the hash of its public key is dropped.
* **Pairing without the bridge** (`PairingHost` / `PairingClient`, QR text `kestrel-group:v1:<base64url msgpack {pub, secret, exp,
  name}>`): the host opens `kestrel.group.pair` on its device key and announces it; the new device remembers it from the key in the QR,
  links over RNS (TCP or LoRa), identifies with its device key and sends `/pair` `{pub, name, platform, nonce, proof}` with
  `proof = HMAC-SHA256(secret, tag || link_id || pub || nonce)`. Three bad proofs close the window; the secret never travels. Both
  screens show the 6 digit code `HKDF(secret, salt=link_id, "kestrel-group-pair-code")`. After the host user approved, the answer carries the
  `PairingBundle` (G's private key, group state, merged ratchets, G's announce stamp) in a Token under
  `HKDF(secret, salt=link_id, "kestrel-group-pair-bundle")`. The new device user confirms the code, sends `/pair/done` (HMAC proof) and only then
  does the host add the device. One window = one pairing, 10 minute expiry.
* **Reverse pairing** for a new device without a camera (desktop): `JoinRequestHost` opens `kestrel.group.join` on the new device's
  key, announces it and shows `kestrel-join:v1:<base64url msgpack {pub, secret, exp, name, platform}>` as a QR. A phone of the group scans
  it and runs `PairingInviter.invite`: it links to the new device, identifies with its device key and sends `/join`
  `{pub, name, platform, nonce, proof, bundle}` (bundle under the same HKDF key as above). Both screens show the same 6 digit code; the
  phone's user approves before the bundle is built, the new device's user before it answers `{ok, proof}` (HMAC over the link id). The
  phone adds the device only after that proof. Pasting an invite code instead closes the join request.
* **Joining**: the new device cancels unsent messages, moves its old chats to the read-only histories under its old device id
  (labelled with its name, `group_legacy_devices`; kept when the bridge is turned off), adopts G and the state, and restarts its router.
  Existing vault histories of other devices stay.
* **Remove device**: first a targeted (`seq` 0) `removed` record `{by}` goes to the device being removed, under the key it still
  has; then tombstone + new random key epoch; each remaining device receives the new chain wrapped to its device key in a
  targeted `rekey` record encrypted under the old epoch (the removed device is not a recipient), then the device list.
  On `removed` the device **starts over**: it deletes the group data (all chats and messages, the other devices' histories,
  outgoing queues, sync bookkeeping; the bridge pairing if any) and takes a new address G, a new device key (its old id is a
  tombstone) and a group of one; peers, heard nodes, NomadNet nodes, pages and bookmarks stay. An offline device gets the record
  from the propagation node when it comes back. A lost or stolen device may ignore it: it still holds G, so the UI keeps the
  advice to **Change address**.
* **Leave group** (own device, only when the group has more than one device): a `leave` record in the sequence to every sibling;
  the device waits (up to 30 s) until each sibling got it directly or it lies on the propagation node, then starts over as
  above. The remaining device with the lowest id removes it (one key rotation, no `removed` notice); the remaining devices
  keep G and all history. Older apps ignore `leave` and `removed`: the device stays listed until removed by hand.
* **Sync namespace**: the sync log and backfill state live under the RNS storage root on installs that never left a group;
  after starting over they move to `g/<new device id>/`, so nothing of the old group's log can be served to a new group.
* **Change address**: new G; an LXMF notice ("My new Kestrel address: <hex>") goes from the old G to the 50 most recent contacts, then
  the router restarts on the new G and announces. Old chats stay. The device that ran it then publishes an `identity` record (below), so
  the whole group follows; the notice is sent once, by that device only.

## Part 3 - sync, election, forwarding

**Envelope** (one per record per sibling, in an LXMF message between the device keys' `lxmf.delivery` destinations; fields
`0xFB = "kestrel.sync.v1"`, `0xFC = msgpack(envelope)`):
`{v: 1, blob_id, device_id, seq, key_epoch, ct}`; `ct` = `VaultCrypto.encryptBlob` of `{kind, ts, data}` with the group key of
`key_epoch`. Decryption only through `VaultCrypto.decryptBlob` (inner `blob_id`, `device_id`, `seq`, `key_epoch` must equal the envelope).
`blob_id = hex(truncated_hash("<device>:<seq>"))` (deterministic, so a repeat is the same blob).

* **Transport**: one LXMF per active sibling (a propagation node deletes a message after the first download); direct when the
  sibling is online (large records upgrade to a link/resource), the router falls back to the propagation node otherwise.
  `DeviceSync.extraTransports` (`SyncTransport`) carries the same envelopes elsewhere (the bridge vault); both feed `DeviceSync.ingest`.
* **Continuity**: per origin `seq` (1, 2, ...; 0 = targeted, outside the sequence). Duplicates (`seq <= seen`) are ignored, out-of-order
  records wait, a gap sends `kestrel.sync.gap.v1 {from, to}` and the origin re-sends from its log (up to 200 per request).
* **Kinds**: built in: `devices` (device list), `name` (`{name, rev}`), `ratchets` (`{list: [{k, t}], tb}`, merged into G's destination,
  `tb` observed by the announce timebase), `rekey`. App kinds: `messages` (`{hash, peer, peer_name?, incoming, text, title?, ts (ms),
  route?, state?}`, upsert by LXMF hash, state only moves forward), `delete_chat` (`{peer, before_ts}`; tombstone under device id
  `group`), `read` (`{peer}`), `relay` (targeted, below), `browser` (`{ops}` as in bridge protocol 9.5; the group sync consumes the dirty marks when a group is
  active).
* **`identity`** (versioned, `IdentityChange`): `{v: 1, priv (G' private key), gen, replaces (hash of the old G), name, name_rev,
  ratchets: [{k, t}], stamp?, tb}`. `gen` is a monotonic generation kept in `GroupState` (`id_gen`, `id_hash`; it also travels in the
  pairing bundle): the highest generation wins, at equal generations the larger identity hash, the same change twice is ignored.
  A sibling that adopts it (`DeviceSync.onIdentity`) stores G', switches its LxmRouter to it (merging the ratchets, importing the
  stamp, taking name and timebase), restarts the election so the announcer announces G' at once while the others stay silent, stops
  answering for the old G (destination deregistered) and keeps the old-G chats as history (chats are keyed by the account, so new
  messages to contacts simply go from G'). Sent to every sibling over the normal channel (direct, propagation fallback). The
  record is an ordinary encrypted record, so a removed device (new key epoch) never receives it. No new vault blob kind.
* **History backfill** (`DeviceBackfill`, app: `history_backfill.dart`): after pairing the new device pulls the group's history from
  the pairing host (rotating to another sibling when it does not answer). The pull is symmetric: every device pulls the full
  history once from every sibling, so the host also gets the chats that only the new device had. A sibling is pulled from when it
  comes online and has never been pulled from (`pulled` in `sync/backfill`); after a finished run the next such sibling follows.
  A run the user cancelled is not restarted automatically. Targeted records (seq 0): `backfill_req {p, c}` (phase,
  cursor) answered by `backfill {rp, rc, sp, items, np, nc, total}`. Phases in order: `tomb` (group deletion tombstones, first so
  deleted chats stay deleted), `msg` (messages of the main identity, cursor = local message id, batches of 40 / ~48 kB, upserted by
  LXMF hash, incoming ones do not raise unread), `read` (the source's unread counters, the only thing that sets unread on the new device; raised, never lowered), `bsync` / `bhist` (browser ops and history, as in 9.5).
  MeshChatX chats are not included (they come from the bridge). The new device persists `(phase, cursor)` after each applied batch
  (restart resumes), ignores answers for positions it has passed, re-asks after 20 s and shows "Syncing history..." on the chat
  list. Request, application, and serving failures are logged and exposed in the sync status; failed client requests retry and keep
  rotating siblings. Batches travel directly when the sibling is online (large ones upgrade to a link/resource), otherwise via the propagation node.
* **Attachments** (`app/lib/group/attachment_sync.dart`): a `messages` record of a message with files carries
  `att: [{n (name), k (file | photo | contact | voice), s (size), h (SHA-256 hex), src (device id holding the bytes), b?}]`
  in attachment order. `b` (the bytes) is set only when all attachments of the message together are at most 16 KiB
  (voice notes, contact cards, small pictures); larger ones are a placeholder on the siblings (row with `source` set,
  empty bytes) until fetched. Limits as on the wire (8 files, 1 MiB); a malformed entry, a bad digest or inline bytes
  that do not match it drop the whole list (the text still names the files). A message stored before its attachments
  were known gets them from a later record. Fetch: targeted `att_req {hash, pos}` to the source (then the other live
  siblings, internet ones first), answered by `att {hash, pos, b}` or `att {hash, pos, gone: true}`; both are sent with
  `fallback: false` (directly, upgraded to a link/resource for large ones, never via the propagation node). The bytes
  are stored only when size and SHA-256 match. A sibling that does not answer within 90 s or answers `gone` hands over
  to the next one. **LoRa budget**: a device fetches by itself only while it and the source both reach the internet
  (on every record with attachments, when a sibling comes online and every 20 s for what a backfill brought); over
  LoRa only a tap on the placeholder fetches. A failed automatic fetch waits 30 min. Backfill `msg` items carry the
  same `att` list under the same inline rule (counted in the batch size). Older apps ignore `att`, `att_req` and `att`.
  The bridge vault does not carry attachment bytes.
* **Presence and election** (`GroupAnnouncer`): every 10 s (2 min when the only transport is LoRa) each device sends every
  sibling a signed presence packet `[body, sig]` (`body = {v, dev, t (wall clock), net (TCP path), ann (is announcing), ep, iv
  (own presence interval, s), lr? (a LoRa radio is online)}`) to `kestrel.group.presence`. The same body is the `app_data` of the presence destination's announce,
  and the announcer listens to `Reticulum.announces`: a data packet needs a path to the sibling, an announce is flooded by every
  transport, so presence works before any path exists and each announce creates the path the data needs. Announces are flooded
  through the whole network, so they are rare (edge case E35): while no sibling is alive the presence destination is announced with
  a back-off (8 s doubling up to 5 min; LoRa-only 1 min up to 30 min), restarted by `nudge()`, a lost sibling or a device-list
  change; once a sibling is alive it is re-announced every 10 min (LoRa-only 30 min) and liveness rides on the data packets. Path
  requests are throttled to one per destination per 30 s (5 min on LoRa). Hearing a sibling announce requests the path to its LXMF
  (sync) destination right away. A sibling is alive for three of its advertised intervals (`iv`, at least 31 s); one heard only by
  announce for twice that, enough for the path request and the first data packets. The sync destination itself is announced at
  start and every 15 min (60 min on LoRa-only), and sync heads go out every 5 min. `electAnnouncer`: candidates are
  the live siblings plus this device; a candidate whose clock is more than 30 s ahead of the group median is excluded (a clock far
  behind is harmless with the timebase); devices with a TCP path precede LoRa-only ones; then the lowest device id. The elected device
  starts announcing at once (immediate announce, after sharing a due ratchet rotation) and the others stagger their promotion by
  election rank (30 s grace + one presence interval per rank) so the winner promotes first. A device that ranks after a live sibling (heard
  within the liveness window above) never promotes, and an announcer steps down as soon as it hears a better-ranked device (make-before-break); an
  announcer that hears another announcing re-announces so the monotonic timebase makes its announce the newest. Role decisions run
  one at a time: a presence packet or announce that arrives while a role change is in progress waits for it and is decided after it. Only a device that
  knows siblings but has heard nobody announces itself after the grace period.
* **Roles**: only the announcer announces G, answers path requests for it, rotates ratchets (`ratchetRotationAllowed`) and syncs G's
  propagation inbox (`inboxSyncEnabled`, persist first, then the haves). Every message a device receives is forwarded as a `messages`
  record; every message typed on any device is sent as G and published, delivery state follows as later records. All devices dedupe by
  LXMF message hash.
* **LoRa relay**: a device with no radio of its own that has no path to a recipient (6 s after the message is ready) sends a
  targeted `relay` record `{hash, packed}` to a live sibling that advertises `lr` (one with internet first). The sibling queues the
  packed bytes unchanged (`LxmRouter.sendPacked`, no propagation fallback), so the recipient dedupes whichever copy arrives second;
  the sender keeps trying its own way too. When the sibling's copy is delivered it publishes a `messages` record with
  `state: delivered` and `transport` (`lora`); the sender stops its own attempt and never moves the message back from delivered.
  The sender logs `relay` with the sibling's name.
* **Announce spacing**: a young interface that bursts announces gets them held by transports (RNS ingress control, observed in the
  tests: the 4th announce within a second stays unseen for about a minute). The app spaces the device-key announces by 2 s.

Tests: `test/group_test.dart`, `test/group_election_test.dart`, `test/group_announcer_test.dart` (two devices on a link that delivers
announces only: presence and election still converge, the lower id wins and the survivor takes over when the announcer vanishes),
`test/integration/group_pairing_test.dart`,
`test/group_identity_test.dart` (identity record, generations, sibling switch), `app/test/history_backfill_test.dart`,
`app/test/attachment_sync_test.dart` (inline vs placeholder, fetch with digest check, hand-over, no automatic fetch
over LoRa, backfill), `test/device_sync_e2e_test.dart` (a 200 KiB targeted record goes directly),
`test/integration/group_sync_test.dart` (Python transport node + Python LXMF peer + three Dart devices: pairing, one announcer,
forwarding to siblings, a message sent on a sibling, `delete_chat` and `browser` records, handover with an in-flight message, key rotation
cutting off a removed device, no duplicates, change address on one device moving all, backfill to a newly paired device).

### Known gaps

Known edge cases and risks of the whole device-sync path (presence, election,
`DeviceSync`, backfill, group runtime, network layer) are listed with priority
and test coverage in [edge-cases.md](edge-cases.md).
* Attachment bytes are fetched from a live sibling only; when the only device with a file is offline the others show
  the placeholder until it comes back. A device that never fetched a file cannot serve it to a newly paired one.
* The bridge vault is not yet wired as a `SyncTransport` (the interface and `ingest` dedupe exist); the vault keeps uploading the
  old per-device history semantics (`kSyncSemanticsVersion` 3 and 4 only add the browser ops `lora.seen` and `heard.lora`).
* A sibling that is offline during "Change address" receives the `identity` record when it is next reachable (propagation node or
  gap request); until then it still announces nothing for G (silent) but answers for the old G.
* Backfill is pulled from one device at a time (siblings one after another); the history is a snapshot per phase (a message arriving meanwhile arrives as a
  normal `messages` record). Old histories of retired devices (`group_legacy_devices`) are not backfilled.
* A propagation-node multi-device test (inbox consumed once) is not part of the integration suite; `inboxSyncEnabled` is covered by unit
  tests and asserted on the non-announcers.
