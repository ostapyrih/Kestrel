# Plan: Kestrel

> Living document: decisions that still hold and the phase status. Updated after every phase.
> Superseded designs (the two-identity A/B mode, one identity per device) were removed; they are in git history.

---

## 1. Goal

One Flutter app (Android, iOS, Windows, macOS, Linux) for Reticulum / LXMF that keeps working without the internet:

- **One address on all the user's devices** (device group): the main identity G is shared by every paired device;
  chats, read state, deletions and browser data stay in sync over Reticulum, end-to-end encrypted.
- **Transports:** TCP to `rns.ostapyrih.com:4242` (or the user's server) and LoRa through an RNode (BLE on phones,
  USB on desktop). A device without a radio sends through a sibling that has one.
- **Optional MeshChatX bridge:** the `kestrel-bridge` sidecar shows the chats and rooms of a MeshChatX identity next
  to the user's own; turning it off removes only that cached data.
- Every message shows how it travelled: route (direct / opportunistic / via a node), transport (TCP / LoRa) and
  status (queued, sent, delivered, failed), with a per-message delivery log.

## 2. Architecture

```
Flutter UI ── SQLite (accounts, chats, messages, outbox, delivery_log, nomad_*, browser_sync)
   │
packages/reticulum (pure Dart RNS + LXMF + NomadNet + RNode), identity G
   ├── TCPClient → rns.ostapyrih.com:4242
   └── RNode (BLE / USB) → LoRa
packages/kestrel_core: device group (pairing, election, sync records, backfill), vault crypto
   │
optional: kestrel-bridge sidecar next to MeshChatX on a server (identity S, HTTP/WS API of MeshChatX)
```

### Device group (decided 2026-11-27, design in [device-sync.md](device-sync.md))
- **G** is the only identity used to talk to people, on every device; each device also has a hidden device key used
  between the user's own devices and for the bridge.
- **One announcer at a time**: devices elect who announces G (internet before LoRa-only, then the lowest device id),
  make-before-break handover, shared announce timebase, merged ratchets, copied announce stamp. Only the announcer
  syncs G's propagation inbox; everything is deduped by LXMF message hash.
- **Sync records** (LXMF between the device keys, vault envelope): messages, deletions, read state, browser data,
  device list, name, identity changes; history backfill for a new device; LoRa relay requests.
- **Honest limit:** a lost device keeps G's private key. Remedy: "change address" (new G, contacts notified).
- Spike with the rules and experiments: [spikes/device-group.md](spikes/device-group.md); known risks:
  [edge-cases.md](edge-cases.md).

### MeshChatX bridge (sidecar, decided 2026-11-25)
- A sidecar container, not a MeshChatX plugin (the plugin API exposes neither LXMF/RRC events nor RNS objects).
- The app talks to the bridge only over Reticulum (Link + `identify()` online, LXMF commands over LoRa); the
  whitelist holds device public keys; anti-replay for LXMF commands. Protocol: [bridge-protocol.md](bridge-protocol.md).
- MeshChatX API facts the sidecar relies on: one web password (no tokens; never log out), WebSocket without replay
  (resync over HTTP after reconnect), no `since` on conversations (own cursors), RRC text starting with `/` is a hub
  command (rejected in `send_rrc`), shared instance via `network_mode: service:meshchatx`, version allowlist and
  contract tests. The MeshChatX image stays `latest-extra` (owner's decision).
- The owner does not use the bridge today: keep it working, low priority.

### Platform limits
- iOS: no push without an Apple Developer account; BGAppRefresh checks the inbox periodically.
- Android: a foreground service keeps Reticulum running.
- LoRa relies on community gateways with internet uplinks; no own gateway is planned. Radio parameters are editable;
  path discovery over LoRa is slow and the UI shows it.

---

## 3. Phases

| # | Phase | Status |
|---|---|---|
| R | Repo, CI/CD, release-please (app + bridge) | ✅ |
| 0, 1a | Reconnaissance of the MeshChatX plugin and HTTP/WS API (reports in `docs/private/`) | ✅ |
| 1 | `kestrel-bridge` sidecar | ✅ deployed on amd1 2026-11-26 |
| 2, 3a, 3b | Dart RNS core, network layer, LXMF router, standalone messenger | ✅ |
| 4, 4b | Bridge mode, device pairing over the bridge, E2E history vault | ✅ app 0.5–0.7 |
| U | Updates: desktop updater (Ed25519 + SHA-256), Obtainium, AltStore | ✅ app 0.6.0 |
| N | NomadNet browser: pages, forms, files, bookmarks, history, cache | ✅ app 0.8.0; full Micron (tables, images, partials) in 0.20.6 |
| X | Chat deletion everywhere, no resurrection | ✅ app 0.8.0 |
| N2 | Browser data sync (bookmarks, favourites, settings, history, LoRa tags) | ✅ app 0.9.0; LoRa tags 0.20.6 |
| 5 | Propagation nodes: auto/pinned node, send via node, inbox sync | ✅ app 0.9.1 |
| 6 | RNode: BLE on phones, USB on desktop, editable radio parameters | ✅ app 0.10.0 |
| 7 | Background + notifications on every platform | ✅ app 0.10.0 (iOS periodic only) |
| S | Device group without the bridge | ✅ app 0.10.0, follow-ups to 0.16.x |
| S2 | Sync reliability: live records, prompt gap requests, catch-up on resume | 🟡 works; next if still slow: records over a link |
| L | LoRa relay: a device without a radio sends through a sibling with one | 🟡 in progress |
| P | `reticulum` on pub.dev (version = RNS release) | ✅ 1.6.2 published 2026-12-03 |
| C | RNS 1.6.2 / LXMF 1.3.2 compatibility | 🟡 app done; the bridge stays on `rns==1.6.1` until its integration test passes under 1.6.2 stamp enforcement |
| D | Desktop builds (Windows, macOS, Linux) | ✅; verify the unsigned macOS keychain on a real Mac |
| R2 | Refactor: split the big screen `build()` methods | 🟡 settings done; chats, chat, LoRa left |
| UI | Redesign to the mockups in `docs/design/` ([redesign.md](redesign.md)) | 🟡 R0–R5 done; Nodes tab, rooms, stubs, finish left |
| RRC | Native RRC rooms from G, without the bridge; rooms in the chat list | ⬜ |
| M | Reactions, location sharing (Sideband telemetry field), paper message UI, later attachments | ⬜ |
| 6b | LoRa channel picker with a map of nearby nodes (open: where node positions come from) | ⬜ |
| V | Voice: LXST calls on fast links, Codec2 voice messages on LoRa | ⬜ |

Order agreed with the owner: batch releases and leave time to test; `1.0.0` only with the owner's explicit approval.
After 1.0.0: [post-release-checklist.md](post-release-checklist.md).
