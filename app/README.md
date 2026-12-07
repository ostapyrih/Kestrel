# Kestrel app

The Flutter client (Android, iOS, Windows, macOS, Linux). Overview and install: [../README.md](../README.md).

* `lib/node` - `NodeService`: Reticulum (TCP, RNode), the LXMF router of the main identity, the outbox
  and every delivery transition (`messages` + `delivery_log`), the device group runtime and the LoRa
  relay through a sibling.
* `lib/group` - device group: pairing, `GroupRuntime` (sync records, announcer election), history backfill.
* `lib/lora` - RNode over BLE (phones) and USB serial (desktop), radio settings, heard nodes.
* `lib/nomadnet` - NomadNet browser: Micron parser and view, page cache, bookmarks, history, browser sync.
* `lib/bridge` - optional MeshChatX bridge client and the history vault.
* `lib/storage` - SQLite schema (a migrations list in `database.dart`) and `Repo`.
* `lib/screens`, `lib/theme` - screens and the shared widgets of the mockups (`docs/design/components.md`).
* `lib/notifications`, `lib/desktop`, `lib/update` - notifications, tray and window, the desktop updater.
* `lib/l10n` - Ukrainian (default) and English strings.

Tests: `flutter test` (DB, NodeService with in-memory interfaces, widgets). Tests tagged
`integration` start `tools/it/lxmf_peer.py` (needs `tools/.venv`, skipped otherwise).
Screenshots for the AltStore source: `KESTREL_SCREENSHOTS=1 flutter test test/screenshots_test.dart`
writes `docs/screenshots/*.png`.

Linux voice recording uses `parecord` from PulseAudio utilities. Playback needs GStreamer with the base and good plugins. Install a compatible `libcodec2` for Codec2 voice messages over LoRa. WAV voice messages require a fast link.
