# Plan: Kestrel


GitHub Pages — Ember website, privacy and support pages implemented. See [publishing and App Store handoff](website.md).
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
- iOS: no server push, by design (no server learns when mail arrives). With an RNode over Bluetooth the app keeps
  receiving over LoRa in the background (bluetooth-central, app 1.0.0); otherwise BGAppRefresh checks the inbox
  periodically and notifies.
- Android: a foreground service keeps Reticulum running.
- LoRa relies on community gateways with internet uplinks; no own gateway is planned. Radio parameters are editable;
  path discovery over LoRa is slow and the UI shows it.

---

## 3. Phases

| # | Phase | Status |
|---|---|---|
| R | Repo, CI/CD, release-please (app + bridge) | ✅ |
| 0, 1a | Reconnaissance of the MeshChatX plugin and HTTP/WS API (reports in `docs/private/`) | ✅ |
| 1 | `kestrel-bridge` sidecar | ✅ deployed on amd1 2026-11-26; no longer deployed since 2026-12 |
| 2, 3a, 3b | Dart RNS core, network layer, LXMF router, standalone messenger | ✅ |
| 4, 4b | Bridge mode, device pairing over the bridge, E2E history vault | ✅ app 0.5–0.7 |
| U | Updates: desktop updater (Ed25519 + SHA-256), Obtainium, AltStore | ✅ app 0.6.0; retries, quiet background checks, honest errors, half-published releases skipped (2.2.x) |
| X | Chat deletion everywhere, no resurrection | ✅ app 0.8.0; late copies from an offline sibling stay deleted since 0.17.0 |
| N | NomadNet browser: pages, forms, files, bookmarks, history, cache | ✅ app 0.8.0; full Micron (tables, images, partials) and the redesign in 0.21.0 |
| N2 | Browser data sync (bookmarks, favourites, settings, history) | ✅ app 0.9.0; LoRa tags of nodes in 0.21.0 |
| 5 | Propagation nodes: auto/pinned node, send via node, inbox sync | ✅ app 0.9.1; a message for someone offline always waits on the node since 0.20.0 |
| 6 | RNode: BLE on phones, USB on desktop, editable radio parameters | ✅ app 0.10.0; legal maximum power by default 0.17.1 |
| 7 | Background + notifications on every platform | ✅ app 0.10.0 (iOS periodic; LoRa over Bluetooth in the background 1.0.0); timed mutes and tray unread badge 0.20.0 |
| S | Device group without the bridge | ✅ app 0.10.0, hardening to 0.16.6; announcer role changes serialized and on one time source (next release) |
| S2 | Sync reliability: live records, prompt gap requests, catch-up on resume, "Sync now", history pulled from every sibling | ✅ app 0.17.0–0.18.0; watch on real devices, next only if still slow: records over a link |
| L | LoRa relay: a device without a radio sends through a sibling with one | ✅ app 0.21.0; needs a real desktop + phone + RNode test |
| P | `reticulum` on pub.dev (version = RNS release) | ✅ Published [1.6.2+2](https://pub.dev/packages/reticulum/versions/1.6.2%2B2) on 2026-12-06. See the [package changelog](../packages/reticulum/CHANGELOG.md). |
| C | RNS 1.6.2 / LXMF 1.3.2 compatibility | ✅ app 0.17.0; bridge on `rns==1.6.2` / `lxmf==1.3.2` with stamped announces, path and link requests by default (1.6.2 transport nodes drop unstamped ones). MeshChatX 4.13 (requires RNS 1.6.2) is on the bridge allowlist. |
| D | Desktop builds (Windows, macOS, Linux) | ✅; own title bar on Windows/Linux 0.20.0; macOS keeps secrets in a 0600 file in the app container (no keychain prompts after updates), keychain items migrated once |
| UI | Redesign to the mockups in `docs/design/` ([redesign.md](redesign.md)) | ✅ app 0.18.0–1.0.0: foundation, navigation, settings, chats, browser, LoRa, Nodes with the planned map, shared list components; rooms get their screens with native RRC |
| RRC | Native RRC rooms from G, without the bridge; rooms in the chat list | ⬜ |
| M | Reactions, location sharing (Sideband telemetry field), paper messages, later attachments | ✅ reactions, attachments and voice messages in app 2.x; location and paper in the next release. Direct LXMF chats support adding and removing reactions with compatible peers, with integration coverage for UTF-8 emoji and delivery proofs that arrive before the local database write. MeshChatX chats support adding and displaying reactions. The message menu, reaction strip, and expanded picker share the frosted surface on phone and desktop. Direct LXMF file attachments use the standard filename and bytes field. SQLite stores files with their message and cascades deletion. The direct-chat picker supports files, compressed JPEG previews, and LXMF contact cards with a vCard and text fallback. Phones pick photos from the camera or the gallery. Photos fill the bubble Telegram-style and open full screen with zoom and save. Files show as a card with name and size, and contacts as a card with a Message action. Contacts are picked from a searchable sheet (phone) or dialog (desktop). Attachments sync between the devices of a group: small ones inside the sync record, larger ones fetched from the device that has them (automatically over the internet, on tap over LoRa), end-to-end encrypted like the rest of the sync (docs/device-sync.md). MeshChatX chats carry files, photos, contact cards and voice messages through the bridge (protocol v4, `lxmf_attachments`): the app fetches the bytes of incoming attachments over the Link and sends its own as A. Direct chats share a location from the attach menu: once, or live for 15 min, 1 h or 8 h. The position travels in the Sideband telemetry field (0x02), byte-compatible with Sideband and checked against Python. Live updates are telemetry-only messages that move the same bubble on both sides, every minute online and every 5 minutes over LoRa, while the app runs (not synced to sibling devices). The bubble shows the coordinates, accuracy and update time with an "Open in map" link (OpenStreetMap); Kestrel draws no map tiles over the mesh. Desktop accepts typed coordinates when the system has no position. Paper messages (LXMF PAPER) are written from the attach menu or the contact sheet as an `lxm://` QR code with copy and share, and read by scanning (phones) or pasting a code; both directions are covered against Python LXMF. |
| 6b | LoRa channel picker with a map of nearby nodes (open: where node positions come from) | ⬜ |
| V | Voice: LXST calls on fast links, Codec2 voice messages on LoRa | 🟡. Direct LXMF chats record from the composer microphone (hold to record with a live waveform, release to send, slide back to cancel, slide up or tap to record hands-free) and play voice messages. App builds bundle Codec2. Kestrel sends Codec2 1200 and plays Codec2 700C through 3200 from the standard audio field, also in MeshChatX chats through the bridge. Live calls: `packages/reticulum` speaks LXST 0.6 telephony (`lxst.telephony`, signalling and frames, checked against the reference `Telephone` in `test/integration/lxst_test.dart`). The app calls from the chat top bar and rings for incoming calls on any screen (a notification when away). Calls use Opus on the internet (libopus 1.6.1 vendored in `app/native/opus`, built by the app's build hook; Kestrel calls with Opus 16k (`QUALITY_HIGH`) and takes any Opus profile up to 32k, so Sideband, MeshChatX and rnphone peers keep Opus) and Codec2 on radio: 1600 on a fast radio, 700C on LoRa. Microphone and playback run at 48 kHz; Codec2 frames are resampled to and from 8 kHz. A peer that sends raw audio is asked to switch to our profile. The microphone uses the platform echo canceller (record `echoCancel`, Android voice communication, Apple voice processing) and SoLoud plays with a jitter buffer. Radio presets "Calls" (EU 869.85 MHz / 250 kHz / SF7 / 7 dBm in the 869.7-870 MHz band without a duty cycle limit; Americas 920 MHz / 500 kHz / SF7 / 30 dBm). Phones use the system call machinery (`flutter_callkit_incoming`): CallKit on iOS and a self-managed Telecom ConnectionService on Android, so incoming calls ring on the lock screen with the system ringtone, calls show in the system call list and status bar, and answer, decline, mute and hang-up work from the system screen. On iOS the microphone starts once CallKit activates the voice-chat audio session. Android receives calls in the background through the existing foreground service; iOS rings only while the app is running (no push server for a suspended app). Open: on-air testing of the radio budget. |

The R2 refactor (split the big screen `build()` methods) was absorbed by the redesign: the screens were rebuilt
from the shared widgets.

### Attachments and voice (M and V)

Files, images, shared contacts and voice recordings share message-owned storage and
deletion. Each format has its own preparation, LXMF encoding and chat presentation.

| Format | Preparation and compatibility |
|---|---|
| File | Keep the original bytes. Use LXMF `FIELD_FILE_ATTACHMENTS` and show the name, size and save action. |
| Photo | Read the orientation and resize and compress a copy within the delivery budget. Preserve the original when sent through File. Use LXMF `FIELD_IMAGE` for the inline preview, following Rettui and MeshChatX. |
| Contact | Share a Kestrel contact's display name and LXMF delivery address. Use a contact card with an explicit open-chat action and a readable name/address fallback. Check peer-client support before defining a structured wire format. |
| Voice | Record from the composer microphone. Encode short recordings as Codec2 frames in LXMF `FIELD_AUDIO` on all transports, following Rettui and Columba. Verify the supported modes and duration against the actual radio budget. |
| Live call | LXST telephony over a link to `lxst.telephony` (ringing, profile negotiation, Codec2 frames, hang-up); see the V row. |

Build the handlers on the shared attachment store and verify the wire format against
peer clients before enabling the corresponding UI. Cross-device byte sync is done
(docs/device-sync.md, "Attachments"). The MeshChatX path goes through bridge protocol v4 (`files`
metadata in messages, `/get_attachment`, `attachments` in `/send_lxmf`, Link only, 1 MiB per message).

## 4. Next

Proposed order (the owner decides; batch releases and leave time to test):

1. **Test on real devices**: LoRa relay desktop → phone → RNode; calls over LoRa (radio budget); location
   permission prompts and live sharing on phones; scanning a paper QR code; the Mac window's traffic lights.
2. **Leave the group** (owner's ask, open): a "Leave group" action, and what a device does when another device
   removes it (a notice, wipe its copy of the group vault, back to standalone).
3. **Rooms (R7) and native RRC**: join hubs from G, rooms in the chat list.
4. **Sync diagnostics** from [edge-cases.md](edge-cases.md): E17 (send failures are silent), E30 (apply failures are
   not logged), E31 (path budget for "Sync now").
5. **Stubs and finish (R8 done, R9 open: remove old screens, check every platform)**. Single-message deletion removes the local record and syncs its tombstone to paired Kestrel devices. Text replies use standard LXMF reply fields in direct chats and quoted text through the bridge. Forwarding stages a text copy with an optional comment in the destination composer. Chat controls and connection status chips share the frosted glass surface. Standard and legacy incoming reply references are recognized. Desktop list panes share the Nodes width, including LoRa Heard. All phone tabs scroll content behind the frosted navigation with clearance for the final row. The desktop side rail and its logo gave way to a frosted icon dock floating over the bottom of each section's rounded left card (chat list, nodes, browser, settings areas, LoRa heard list). On desktop, mouse-wheel notches glide over about 120 ms instead of jumping (trackpads unchanged). Desktop clicks show the pressed highlight at once instead of a 0.6 s ripple, and pages fade in over 150 ms instead of the phone slide or zoom. Glass surfaces keep their blur but share backdrop copies (a desktop chat copies the window 3 times a frame instead of 9), and the desktop message menu opens with its first item at the pointer. A phone call closes the chat keyboard under the call screen. A new chat has the mic, attachments and call button before its first message. On desktop, "Message" on a shared contact opens the chat in the Chats pane, like Nodes, instead of a page with no way back. The Mac window starts at about Safari's size (up to 1280×860) without the grey title bar; a unified toolbar lowers the traffic lights into the top of the left card, which keeps a 30 px band for them, and the search hint shows ⌘K (now bound, with Ctrl+K elsewhere). The Mac updater and voice playback create the sandbox's Caches folder before using it (the update failed with "Creation of temporary directory failed"). Continue **6b** (LoRa channel picker with the node map) and on-air testing for **V**.
6. The bridge and MeshChatX are no longer deployed (owner, 2026-12-08: the app alone is used). Before any new
   deployment, check that its config does not pin `rns.stamps = false` or `allowed_versions = ["4.12."]`.

`1.0.0` only with the owner's explicit approval. After 1.0.0: [post-release-checklist.md](post-release-checklist.md).
