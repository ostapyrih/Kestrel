# Changelog

## [2.6.2](https://github.com/ostapyrih/Kestrel/compare/app-v2.6.1...app-v2.6.2) (2027-01-01)


### Bug Fixes

* **app:** address App Store location and iOS SDK warnings ([f0f85b7](https://github.com/ostapyrih/Kestrel/commit/f0f85b73c2eff8bd9e58a3e953fb1c353c052472))

## [2.6.1](https://github.com/ostapyrih/Kestrel/compare/app-v2.6.0...app-v2.6.1) (2026-12-31)


### Documentation

* fresh screenshots and App Store / Google Play sets ([#201](https://github.com/ostapyrih/Kestrel/issues/201)) ([12c69c6](https://github.com/ostapyrih/Kestrel/commit/12c69c65a63b4b3314770f4c994db83f98a79feb))

## [2.6.0](https://github.com/ostapyrih/Kestrel/compare/app-v2.5.1...app-v2.6.0) (2026-12-10)


### Features

* **app:** location sharing, paper messages, Mac traffic lights ([#198](https://github.com/ostapyrih/Kestrel/issues/198)) ([8f9e8da](https://github.com/ostapyrih/Kestrel/commit/8f9e8dae6a36fc36bf78d0b030b112664819f702))

## [2.5.1](https://github.com/ostapyrih/Kestrel/compare/app-v2.5.0...app-v2.5.1) (2026-12-10)


### Bug Fixes

* **app:** call keyboard, new chats, contact chats, Mac window and updater ([#196](https://github.com/ostapyrih/Kestrel/issues/196)) ([3450de3](https://github.com/ostapyrih/Kestrel/commit/3450de384b1a0345d87aad42031ed176a9cdae87))

## [2.5.0](https://github.com/ostapyrih/Kestrel/compare/app-v2.4.0...app-v2.5.0) (2026-12-10)


### Features

* **app:** Opus for calls on the internet ([#195](https://github.com/ostapyrih/Kestrel/issues/195)) ([c460417](https://github.com/ostapyrih/Kestrel/commit/c4604173ac1b2672156284a908ff0b630a3c8dc1))
* live LXST calls with Codec2 and LoRa call presets ([#193](https://github.com/ostapyrih/Kestrel/issues/193)) ([9a68b60](https://github.com/ostapyrih/Kestrel/commit/9a68b60f277ace00db99798f160dc472cad8dd77))


### Bug Fixes

* **app:** voice messages play again and seek; desktop plays from memory ([#192](https://github.com/ostapyrih/Kestrel/issues/192)) ([51ab5d2](https://github.com/ostapyrih/Kestrel/commit/51ab5d20aef6f01dad6a87df6af2ddf65e5a00bd))

## [2.4.0](https://github.com/ostapyrih/Kestrel/compare/app-v2.3.0...app-v2.4.0) (2026-12-09)


### Features

* **app:** LoRa presets for the Americas ([#189](https://github.com/ostapyrih/Kestrel/issues/189)) ([a46f9eb](https://github.com/ostapyrih/Kestrel/commit/a46f9ebb06cc2d9eec2fb7fe38d6e757f1ff9b70))

## [2.3.0](https://github.com/ostapyrih/Kestrel/compare/app-v2.2.0...app-v2.3.0) (2026-12-09)


### Features

* **app:** desktop content pane as a rounded card; banner keeps layout ([#186](https://github.com/ostapyrih/Kestrel/issues/186)) ([06a9293](https://github.com/ostapyrih/Kestrel/commit/06a92937927234c58c678eaa876da22d9cfa6924))


### Bug Fixes

* **app:** make the desktop updater survive flaky connections and stop blaming the network ([#187](https://github.com/ostapyrih/Kestrel/issues/187)) ([28fd18a](https://github.com/ostapyrih/Kestrel/commit/28fd18ad32d4c2baf49e67080697f393c2166d70))
* **app:** one clean notice for errors instead of a snack bar per pane ([#185](https://github.com/ostapyrih/Kestrel/issues/185)) ([21e1fa5](https://github.com/ostapyrih/Kestrel/commit/21e1fa54f3bb277046912c05e00739fd35b4b7b3))
* **app:** stop repeated macOS keychain prompts after updates ([#184](https://github.com/ostapyrih/Kestrel/issues/184)) ([5ce2d3b](https://github.com/ostapyrih/Kestrel/commit/5ce2d3ba642acf689d0dcb875c47eb71f7bc206a))

## [2.2.0](https://github.com/ostapyrih/Kestrel/compare/app-v2.1.0...app-v2.2.0) (2026-12-09)


### Features

* **app:** play voice messages inline with a waveform, like Telegram ([#182](https://github.com/ostapyrih/Kestrel/issues/182)) ([8f62396](https://github.com/ostapyrih/Kestrel/commit/8f6239662afc9140c2f0bff53d9ea8bfd827552a))

## [2.1.0](https://github.com/ostapyrih/Kestrel/compare/app-v2.0.0...app-v2.1.0) (2026-12-09)


### Features

* **app:** Telegram-style desktop dock instead of the side rail ([#180](https://github.com/ostapyrih/Kestrel/issues/180)) ([ba05ada](https://github.com/ostapyrih/Kestrel/commit/ba05adaca9319aa39d85c1e2e9171231ff43196a))


### Bug Fixes

* **app:** start the Mac microphone reliably and say why when it can't ([#179](https://github.com/ostapyrih/Kestrel/issues/179)) ([7dcbe48](https://github.com/ostapyrih/Kestrel/commit/7dcbe488dbab0db4f434a9e5ff507cbca970e12b))

## [2.0.0](https://github.com/ostapyrih/Kestrel/compare/app-v1.4.0...app-v2.0.0) (2026-12-08)


### ⚠ BREAKING CHANGES

* **bridge:** rns.stamps now defaults to true. A config that sets stamps = false keeps the old behaviour, which only works on networks whose transport nodes do not enforce stamps.

### Features

* **app:** hold the mic to record voice messages with a live waveform ([#172](https://github.com/ostapyrih/Kestrel/issues/172)) ([d15366c](https://github.com/ostapyrih/Kestrel/commit/d15366c11ea086b51e1a7d564947d633d522c04c))
* **app:** redesign attachments with camera, inline photos and contact cards ([#173](https://github.com/ostapyrih/Kestrel/issues/173)) ([949e90b](https://github.com/ostapyrih/Kestrel/commit/949e90bcdbe4f13babe015e945beb42ec43c699a))
* **app:** sync file, photo and voice attachments between devices ([#175](https://github.com/ostapyrih/Kestrel/issues/175)) ([0c177e8](https://github.com/ostapyrih/Kestrel/commit/0c177e8da7af3c2e532fa22c8545e4515b8e7942))
* **bridge:** attachments and voice through MeshChatX, RNS 1.6.2 ([#176](https://github.com/ostapyrih/Kestrel/issues/176)) ([34da73f](https://github.com/ostapyrih/Kestrel/commit/34da73f82c16809cc3983c55ad2ea06145a90226))


### Bug Fixes

* **app:** stop the macOS app crashing when recording a voice message ([#171](https://github.com/ostapyrih/Kestrel/issues/171)) ([421172c](https://github.com/ostapyrih/Kestrel/commit/421172cd18a6e220e86a1deb885b44bc080dace6))


### Performance

* **app:** smoother desktop animations and shared glass backdrops ([#177](https://github.com/ostapyrih/Kestrel/issues/177)) ([241fa56](https://github.com/ostapyrih/Kestrel/commit/241fa560de8b2b326afe0130c7462ebec5ebc7bd))

## [1.4.0](https://github.com/ostapyrih/Kestrel/compare/app-v1.3.2...app-v1.4.0) (2026-12-07)


### Features

* **app:** lay the foundation for LXMF file attachments ([#169](https://github.com/ostapyrih/Kestrel/issues/169)) ([9b833b6](https://github.com/ostapyrih/Kestrel/commit/9b833b6106383e1910af126de37b726fdc2eb6ef))

## [1.3.2](https://github.com/ostapyrih/Kestrel/compare/app-v1.3.1...app-v1.3.2) (2026-12-06)


### Bug Fixes

* **app:** unify the desktop navigation backdrop ([#167](https://github.com/ostapyrih/Kestrel/issues/167)) ([650c137](https://github.com/ostapyrih/Kestrel/commit/650c1370b9e06efcc1611cdb8082f47fe1df1112))

## [1.3.1](https://github.com/ostapyrih/Kestrel/compare/app-v1.3.0...app-v1.3.1) (2026-12-06)


### Bug Fixes

* **app:** improve LXMF chat interoperability and align desktop panes ([#165](https://github.com/ostapyrih/Kestrel/issues/165)) ([313b284](https://github.com/ostapyrih/Kestrel/commit/313b28499eb328f4037a02bc534e253952ba99de))

## [1.3.0](https://github.com/ostapyrih/Kestrel/compare/app-v1.2.2...app-v1.3.0) (2026-12-06)


### Features

* **app:** add chat reactions and single-message deletion ([#161](https://github.com/ostapyrih/Kestrel/issues/161)) ([a7b7a53](https://github.com/ostapyrih/Kestrel/commit/a7b7a530c4c6d90672b7ea4df94e04892cd642f5))
* **app:** add chat replies and forwarding ([#164](https://github.com/ostapyrih/Kestrel/issues/164)) ([2e17d40](https://github.com/ostapyrih/Kestrel/commit/2e17d405dbb7171e8354fe2eafabdbc073169523))
* **app:** stable and beta release channels ([#158](https://github.com/ostapyrih/Kestrel/issues/158)) ([8876054](https://github.com/ostapyrih/Kestrel/commit/88760541e4f6528983ae16b25a15f12743b1d3b5))

## [1.2.2](https://github.com/ostapyrih/Kestrel/compare/app-v1.2.1...app-v1.2.2) (2026-12-05)


### Bug Fixes

* **app:** database lists stop piling up while the window is hidden ([#156](https://github.com/ostapyrih/Kestrel/issues/156)) ([ca8d36b](https://github.com/ostapyrih/Kestrel/commit/ca8d36bac620ec0e43b1f33800b5278d4f61e1c1))

## [1.2.1](https://github.com/ostapyrih/Kestrel/compare/app-v1.2.0...app-v1.2.1) (2026-12-05)


### Bug Fixes

* **app:** My devices shows "Starting node..." instead of a grey page ([#154](https://github.com/ostapyrih/Kestrel/issues/154)) ([217620d](https://github.com/ostapyrih/Kestrel/commit/217620d0177b8c89356452716c6a6b4f31e37693))

## [1.2.0](https://github.com/ostapyrih/Kestrel/compare/app-v1.1.0...app-v1.2.0) (2026-12-05)

Lighter on the CPU and on the radio. Signatures and key exchange now run in native libsodium,
so bursts of announces no longer make the app spike in the tray. With LoRa and the internet both
up, the radio only carries what needs it: path lookups go to the internet first, unchanged
announces are not repeated on air, and a contact heard both ways is reached over the internet.
On iPhone the blue location indicator, which keeps Kestrel running in the background while an
RNode is connected, now starts reliably. Linux users get a `.flatpak` with every release.


### Features

* **app:** Flatpak bundle attached to every release ([#145](https://github.com/ostapyrih/Kestrel/issues/145))
* **app:** X25519 and Ed25519 in libsodium ([#151](https://github.com/ostapyrih/Kestrel/issues/151)) ([0f36ebe](https://github.com/ostapyrih/Kestrel/commit/0f36ebe358212ecf9c27188e62bb49e2ecb9b79c))


### Bug Fixes

* **app:** iOS background keep-alive starts reliably while LoRa is connected ([#152](https://github.com/ostapyrih/Kestrel/issues/152)) ([1bfbe9f](https://github.com/ostapyrih/Kestrel/commit/1bfbe9f7a22cc598a8a405d94da0e1fe99b76827))
* **rns:** keep LoRa airtime to what the radio is needed for; internet paths first ([#153](https://github.com/ostapyrih/Kestrel/issues/153))
* **app:** typing in the Nodes or Sites search no longer closes the keyboard when the list changes ([#147](https://github.com/ostapyrih/Kestrel/issues/147)) ([70e5727](https://github.com/ostapyrih/Kestrel/commit/70e5727467a6592de2f2d064cf0d922447155b52))

## [1.1.0](https://github.com/ostapyrih/Kestrel/compare/app-v1.0.1...app-v1.1.0) (2026-12-05)


### Features

* **app:** language setting; iOS stays awake in the background while an RNode is connected ([#142](https://github.com/ostapyrih/Kestrel/issues/142)) ([49fd94d](https://github.com/ostapyrih/Kestrel/commit/49fd94dff60464284324d30a892488f9366cb16e))
* **app:** MSIX package for the Microsoft Store ([#141](https://github.com/ostapyrih/Kestrel/issues/141)) ([c099a59](https://github.com/ostapyrih/Kestrel/commit/c099a593626a3daafc6990144ed2c48c1d057bb8))
* **app:** Snap Store and Flathub packages; store installs leave updates to the store ([#139](https://github.com/ostapyrih/Kestrel/issues/139)) ([3d1530c](https://github.com/ostapyrih/Kestrel/commit/3d1530cd4aa1adab64375f703642eef50b7ee1c0))
* **app:** Windows on ARM builds; Microsoft Store package name and listing ([#144](https://github.com/ostapyrih/Kestrel/issues/144)) ([05f19cd](https://github.com/ostapyrih/Kestrel/commit/05f19cd0f015456e713bfc71016082e3a377e722))

## [1.0.1](https://github.com/ostapyrih/Kestrel/compare/app-v1.0.0...app-v1.0.1) (2026-12-04)


Kestrel 1.0.1 fixes what showed up on the Mac right after 1.0.0: joining a group by QR, closing to the menu bar, and lag in long lists. An idle phone with an RNode no longer fills the LoRa channel.

- **Join a group on a desktop:** the desktop shows its QR for a phone of the group to scan (a Mac hid it because it has a camera). Desktops show codes, phones scan them.
- **macOS:** closing the window hides Kestrel to the menu bar instead of quitting.
- **LoRa airtime:** with the internet up, a device of your group that is off (no path) is looked for over the internet; the radio gets a path request at most every 5 minutes and no presence packets. An idle phone used to reach 8 % airtime.
- **Smoother desktop:** signature checks of network announces run off the UI thread, so long lists scroll without stutter on busy networks.
- **Bluetooth RNode on macOS:** connect an RNode over Bluetooth on a Mac, as on phones. Windows still uses USB.

### Compatibility

- No change to sync, pairing, database or vault; works with 1.0.0 on other devices.
- Bridge: no protocol change (`protocol_version` 2).


### Bug Fixes

* **app:** Mac joins by QR and closes to the menu bar; LoRa stays quiet while the internet is up ([#134](https://github.com/ostapyrih/Kestrel/issues/134)) ([455d92d](https://github.com/ostapyrih/Kestrel/commit/455d92dbc12d83057db025d8d490e7d863cbeece))
* **app:** smooth lists on desktop (signature checks off the UI thread); Bluetooth RNode on macOS ([#136](https://github.com/ostapyrih/Kestrel/issues/136)) ([d9c9835](https://github.com/ostapyrih/Kestrel/commit/d9c9835bf8d4eab52ed9415108c809ee740b1572))

## [1.0.0](https://github.com/ostapyrih/Kestrel/compare/app-v0.22.1...app-v1.0.0) (2026-12-04)


Kestrel 1.0.0: the new design is complete on every platform, with a new app icon. Devices can leave a group, and desktop Nodes is a full two-pane view. An iPhone with an RNode keeps receiving over LoRa in the background.

- **New icon:** a cream kestrel on the rust of the Kestrel theme. macOS gets its own rounded tile, and the tray icons follow.
- **Leave a group:** your own device in My devices has "Leave group". A device that leaves, or is removed by another device, deletes the group's data and starts over with a new address. The last device left keeps the history and the address.
- **Desktop Nodes:**
  - The selected node fills the right pane: full address, type, distance, last heard, and the LoRa signal.
  - "Message" opens the chat in Chats instead of a full-screen page with no way back.
  - A map button shows the planned node map. It is also on the phone.
- **Node names:** icon glyphs that showed as empty boxes are removed. Nodes with the same name show their short address.
- **Browser on desktop:** pages use the whole pane, so wide pages are no longer shrunk to a tiny font. Bookmark rows show hover again.
- **macOS updates:** the sandboxed app cannot replace itself, so the update opens the verified disk image to drag into Applications.
- **iOS in the background:** with an RNode connected over Bluetooth, iOS wakes Kestrel for every packet. Messages over LoRa arrive and notify while the phone is locked.
- **One look everywhere:** lists, search fields, detail rows and the desktop list pane are shared components, the same in the app and the mockups.

### Compatibility

- Device sync: leaving and removal use two new record kinds. Devices on older versions ignore them, so update every device of a group before you leave or remove one.
- Pairing, database and vault: no change from 0.22.
- Bridge: no protocol change (`protocol_version` 2); any bridge 0.x works as before.


### Features

* **app:** iOS keeps receiving over LoRa in the background ([#131](https://github.com/ostapyrih/Kestrel/issues/131)) ([481b9e7](https://github.com/ostapyrih/Kestrel/commit/481b9e701a61d1f4e351a994bba25c4024c440ff))
* leave a group; a removed device deletes the group data and gets a new address ([#127](https://github.com/ostapyrih/Kestrel/issues/127)) ([47f3189](https://github.com/ostapyrih/Kestrel/commit/47f3189df6a1070a9e10f9f1af510b290ab9c61e))


### Bug Fixes

* **app:** desktop Nodes, wider pages, bookmark hover, new icon ([#129](https://github.com/ostapyrih/Kestrel/issues/129)) ([df84811](https://github.com/ostapyrih/Kestrel/commit/df8481191d4c38e44ef1cb88c21abe1794b3f700))
* **app:** node names without empty boxes; repeated names show the address ([#128](https://github.com/ostapyrih/Kestrel/issues/128)) ([96684b3](https://github.com/ostapyrih/Kestrel/commit/96684b301d3499afd03e80cd51b172b11f010965))
* **app:** updating on macOS opens the verified disk image ([#126](https://github.com/ostapyrih/Kestrel/issues/126)) ([a85509f](https://github.com/ostapyrih/Kestrel/commit/a85509fbfb883876326f221d1df0f30cfb397947))

## [0.22.1](https://github.com/ostapyrih/Kestrel/compare/app-v0.22.0...app-v0.22.1) (2026-12-04)


### Bug Fixes

* **app:** a running progress bar no longer repaints the whole window ([#124](https://github.com/ostapyrih/Kestrel/issues/124)) ([76a77cc](https://github.com/ostapyrih/Kestrel/commit/76a77ccc40f2420c6968545809cf29406f18167c))
* **app:** the desktop browser list pane keeps one width on every tab ([#123](https://github.com/ostapyrih/Kestrel/issues/123)) ([15b1ee3](https://github.com/ostapyrih/Kestrel/commit/15b1ee3dbbc26e8ff183e33c31b3068e7ee75048))

## [0.22.0](https://github.com/ostapyrih/Kestrel/compare/app-v0.21.0...app-v0.22.0) (2026-12-04)


A new Nodes tab lists everything heard on the network, the LoRa tab finally lists who was heard over the radio, a desktop can join a group by showing a QR to a phone, and node lists and pages are much lighter on older machines.

- **Nodes tab:** people, pages, mail nodes and RRC hubs heard on the network, with filters, search and a LoRa tag; tap a person to write, a page to open it.
- **LoRa:** the list of nodes heard over the radio is stored and shared between devices (the placeholder grid map is gone until real positions exist).
- **Join from a desktop by QR:** "Join a group" on a device without a camera shows a QR; scan it on a phone of the group (My devices → Add a device → Scan the new device's code) and confirm the same code on both.
- **Performance:** long lists build only the rows on screen, announces refresh lists at most once a second, hidden tabs pause, and page loading repaints only the progress bar.
- **Browser:** fallback glyphs (arrows, Braille) stay on the Micron grid; Nodes and Bookmarks open in place on phones.

### Compatibility

- Device sync: additive. The browser op heard.lora raises the sync semantics version to 4, so an updated app replays the vault once; older apps ignore it.
- Pairing: the new join QR (kestrel-join:v1) needs 0.22.0 on both devices; the old invite QR keeps working everywhere.
- Database schema 13 (new heard table, migrated automatically).
- Bridge: no protocol change; any bridge 0.x works as before.

### Features

* **app:** join a group from a desktop by scanning its QR; new screenshots ([#122](https://github.com/ostapyrih/Kestrel/issues/122)) ([8befa88](https://github.com/ostapyrih/Kestrel/commit/8befa882dfd84c6cad20edd0aa917484be84a8ea))
* Nodes tab; LoRa tab lists everyone heard over a radio ([#120](https://github.com/ostapyrih/Kestrel/issues/120)) ([b5a2b01](https://github.com/ostapyrih/Kestrel/commit/b5a2b0191375cbd58c90d6ac15ee1a14dbef8572))


### Bug Fixes

* **app:** keep fallback glyphs on the Micron grid; phone browser lists in place ([#118](https://github.com/ostapyrih/Kestrel/issues/118)) ([cc8ee22](https://github.com/ostapyrih/Kestrel/commit/cc8ee22baaa265461d082f65bcfd1e57019439a6))
* **app:** node lists and pages no longer load the CPU ([#121](https://github.com/ostapyrih/Kestrel/issues/121)) ([1454d30](https://github.com/ostapyrih/Kestrel/commit/1454d307a2032da82b7729f8de677672037d3ef0))

## [0.21.0](https://github.com/ostapyrih/Kestrel/compare/app-v0.20.5...app-v0.21.0) (2026-12-04)


A desktop without a radio can now send through your phone's LoRa, the NomadNet browser is redesigned and renders full Micron, and nodes heard over LoRa are tagged on every device.

- **LoRa through another device:** when this device has no radio and no path to the recipient, a paired device with an RNode sends the message over LoRa; the chat shows it delivered with the LoRa tag.
- **Browser:** new look on phone and desktop (address pill, Page / Nodes / Bookmarks, desktop list pane with history by day, "identify yourself" dialog). Micron tables, images (loaded automatically on fast links) and partials; centred and right-aligned ASCII art no longer drifts.
- **Sync:** bookmarks and history from another device show up at once; LoRa tags sync between devices.

### Compatibility

- Device sync: additive. Older apps ignore the new presence flag and the 
elay record (they simply never relay); the browser op lora.seen raises the sync semantics version to 3, so an updated app replays the vault once.
- Database schema 12 (new column, migrated automatically).
- Bridge: no protocol change; any bridge 0.x works as before.

### Features

* **app:** Micron tables/images/partials, browser redesign, LoRa tags ([#113](https://github.com/ostapyrih/Kestrel/issues/113)) ([33e93a7](https://github.com/ostapyrih/Kestrel/commit/33e93a7322c0c37f26914e80d3ab436d62df0c0d))
* **app:** send over a sibling's LoRa radio; docs refresh ([#115](https://github.com/ostapyrih/Kestrel/issues/115)) ([37860d5](https://github.com/ostapyrih/Kestrel/commit/37860d59f32ac8f7a46f9a826cbc3c5e144ee954))

## [0.20.5](https://github.com/ostapyrih/Kestrel/compare/app-v0.20.4...app-v0.20.5) (2026-12-04)


The LoRa tab now shows everything the mockups show: the RNode's state with firmware, power,
airtime, channel noise and battery tiles, a "heard on air" map and list of nodes announced
over the radio, and a frequency-rules dialog with the band table. The LoRa chip in the chat
list shows the power the board really transmits (e.g. 22 dBm, not the requested 27). Long
lists (new chat, propagation nodes, LoRa) scroll on their own while the page header stays,
and pages opened from Settings are centred.

### Compatibility

No protocol changes: works with bridge 0.x as before (`protocol_version` unchanged).

### Bug Fixes

* **app:** LoRa tab parity, lists scroll on their own ([#111](https://github.com/ostapyrih/Kestrel/issues/111)) ([dc1dc42](https://github.com/ostapyrih/Kestrel/commit/dc1dc425c5e87b68f08c6e552d6d66e61745ec60))

## [0.20.4](https://github.com/ostapyrih/Kestrel/compare/app-v0.20.3...app-v0.20.4) (2026-12-04)


The LoRa tab now follows the redesign: a state card with the switch and the radio's live
numbers as tiles, and a channel card that opens the channel page with presets, parameters,
the legal power hint and the frequency rules. On desktop the channel is edited right on the
tab. The bridge page has a clear "Connect another bridge" button and a new "Disconnect"
button that forgets the bridge after asking (the MeshChatX server keeps everything).

### Compatibility

No protocol changes: works with bridge 0.x as before (`protocol_version` unchanged).

### Bug Fixes

* **app:** bridge buttons and the LoRa tab match the mockups ([#109](https://github.com/ostapyrih/Kestrel/issues/109)) ([416a97a](https://github.com/ostapyrih/Kestrel/commit/416a97a37a32ace70f43d3afd7618b4189b9ae5a))

## [0.20.3](https://github.com/ostapyrih/Kestrel/compare/app-v0.20.2...app-v0.20.3) (2026-12-03)


The Appearance, Bridge and About settings pages now use the same cards and rows as the rest
of the redesign. About shows the Reticulum version, and on desktop it holds the update
check, automatic checks and close to tray in one card. The bridge page shows its state as a
chip with the protocol and bridge versions, and history sync has its own section.

### Compatibility

No protocol changes: works with bridge 0.x as before (`protocol_version` unchanged).

### Bug Fixes

* **app:** appearance, bridge and about pages match the mockups ([d02e20b](https://github.com/ostapyrih/Kestrel/commit/d02e20b31c10e79f623bce2d081cf42ee836a544))

## [0.20.2](https://github.com/ostapyrih/Kestrel/compare/app-v0.20.1...app-v0.20.2) (2026-12-03)


On phones the message menu opens by pressing and holding a message, as in other
messengers: the bubble sinks under the finger, then lifts from its own place over a
blurred chat with the reactions above and the menu below. A plain tap no longer opens it.

### Compatibility

No protocol changes: works with bridge 0.x as before (`protocol_version` unchanged).

### Bug Fixes

* **app:** press and hold lifts the message in place on phones ([5fdba0c](https://github.com/ostapyrih/Kestrel/commit/5fdba0c80337f33118d34f688eab469d1a7be30d))

## [0.20.1](https://github.com/ostapyrih/Kestrel/compare/app-v0.20.0...app-v0.20.1) (2026-12-03)


Desktop menus open where you click: the message menu at the pointer on a right click (a
left click now selects text), and the mute, device and mail interval choices next to their
control. New chat and joining a device group open as dialogs over the window, and settings
pages are centred on wide windows.

### Compatibility

No protocol changes: works with bridge 0.x as before (`protocol_version` unchanged).

### Bug Fixes

* **app:** anchored menus and dialogs on desktop ([e1a6468](https://github.com/ostapyrih/Kestrel/commit/e1a6468a51f40f3ca906111577a968e147ea9314))

## [0.20.0](https://github.com/ostapyrih/Kestrel/compare/app-v0.19.0...app-v0.20.0) (2026-12-03)


Settings and the chat list now match the mockups on phone and desktop. On Windows and
Linux the app draws its own window buttons instead of the system title bar. Chats can be
muted for an hour or until morning, and the tray icon shows the unread count.

### Features

* **app:** own window title bar on Windows and Linux: minimise / maximise / close in the top right corner, drag the window by the top edge; close still follows "Close to tray" ([8e24eb5](https://github.com/ostapyrih/Kestrel/commit/8e24eb592c09a04f2094a82c4059d936916eecd5))
* **app:** mute a chat for an hour, until morning or until you unmute it; Settings -> Notifications lists the muted chats and when each mute ends ([8e24eb5](https://github.com/ostapyrih/Kestrel/commit/8e24eb592c09a04f2094a82c4059d936916eecd5))
* **app:** desktop: the unread count on the tray icon (dock badge on macOS), with a switch in Settings -> Notifications ([8e24eb5](https://github.com/ostapyrih/Kestrel/commit/8e24eb592c09a04f2094a82c4059d936916eecd5))
* **app:** adding a device: the code is confirmed on the page, with a "valid for" countdown; on desktop the pairing card opens right under the device list ([e81d03c](https://github.com/ostapyrih/Kestrel/commit/e81d03c1faab46a7d2875856647a0cdc484a0420))

### Bug Fixes

* **app:** chat list: hairline separators between chats, the LoRa chip is always shown and opens LoRa; the tab bar and the desktop rail highlight the current section ([4f44f48](https://github.com/ostapyrih/Kestrel/commit/4f44f4875a7574de6f10c722e4f056523ae1e92d), [d7347b7](https://github.com/ostapyrih/Kestrel/commit/d7347b7c3f22da372c9b6032e17dca4c0cef21ca))
* **app:** desktop chat list shows the server / LoRa / devices chips; switches have a visible track when off ([d7347b7](https://github.com/ostapyrih/Kestrel/commit/d7347b7c3f22da372c9b6032e17dca4c0cef21ca))
* **app:** Profile, My devices, Network and Notifications redone after the mockups; the QR in Profile now encodes your address, so scanning it opens a chat ([4f44f48](https://github.com/ostapyrih/Kestrel/commit/4f44f4875a7574de6f10c722e4f056523ae1e92d), [e81d03c](https://github.com/ostapyrih/Kestrel/commit/e81d03c1faab46a7d2875856647a0cdc484a0420), [f3bc86a](https://github.com/ostapyrih/Kestrel/commit/f3bc86a105a4c91d24522002a2bca43b67c8be36))
* **app:** desktop settings pages use a page heading instead of a top bar ([e81d03c](https://github.com/ostapyrih/Kestrel/commit/e81d03c1faab46a7d2875856647a0cdc484a0420))
* **app:** a message for someone offline always waits on the propagation node; the switch for it is gone ([8e24eb5](https://github.com/ostapyrih/Kestrel/commit/8e24eb592c09a04f2094a82c4059d936916eecd5))

### Compatibility

* Bridge: unchanged; `protocol_version` unchanged. Devices of a group on 0.19.x and 0.20.0 sync with each other.

## [0.19.0](https://github.com/ostapyrih/Kestrel/compare/app-v0.18.0...app-v0.19.0) (2026-12-03)


Busy networks no longer slow the app down: "+ new chat" opens instantly and the app stays
light in the tray. History sync between your devices now runs quietly in the background.
The chat screens are built from one shared component library that matches the mockups.

### Features

* **app:** shared component library for the mockups and the app ([#97](https://github.com/ostapyrih/Kestrel/issues/97)):
  * a tap on a message opens the message menu (reactions bar and actions); delivery details are one of its items
  * on desktop "+" in the composer opens the attach menu above it
  * top bars, chat header, composer, attach tiles and the contact address field look the same on every screen

### Bug Fixes

* **app:** "+ new chat" froze the app on a network with thousands of announced peers; "heard nearby" now lists the 30 most recent ([#98](https://github.com/ostapyrih/Kestrel/issues/98))
* **app:** memory and CPU no longer grow with announces: peers are written in batches and no longer wake every screen ([#98](https://github.com/ostapyrih/Kestrel/issues/98))
* **app:** history sync shows no banners in the chat list, only a thin bar while history arrives; it resumes by itself when another device comes online ([#99](https://github.com/ostapyrih/Kestrel/issues/99))
* **app:** reaction row spacing as in the mockup ([#95](https://github.com/ostapyrih/Kestrel/issues/95))

### Compatibility

* Bridge: unchanged; `protocol_version` unchanged. Works with the current bridge release.

## [0.18.0](https://github.com/ostapyrih/Kestrel/compare/app-v0.17.1...app-v0.18.0) (2026-12-03)


The first big step of the redesign: seven colour themes, a new navigation, and settings
and chats rebuilt to match the design mockups. Sync between your devices now pulls
history in both directions.

### Features

* **app:** seven themes (Kestrel, light, dusk, moss, graphite, ocean, paper) with an Appearance page: follow the system, less glass, compact rows ([#89](https://github.com/ostapyrih/Kestrel/issues/89))
* **app:** new navigation: bottom tabs on phones (Chats, Nodes, Browser, LoRa, Settings) and a section rail on desktop with Ctrl+1…5 ([#89](https://github.com/ostapyrih/Kestrel/issues/89))
* **app:** settings and all inner settings pages in the new style: cards, rows, switches and labelled fields ([#92](https://github.com/ostapyrih/Kestrel/issues/92))
* **app:** chats in the new style ([#94](https://github.com/ostapyrih/Kestrel/issues/94)):
  * chat list with search, Усі / Люди / Кімнати filter and server / LoRa / devices chips; desktop list pane with Ctrl+N and Ctrl+K
  * messages show the time and delivery state as text, and the route only when it is LoRa, a propagation node or the bridge
  * message sheet with copy text / hash, delivery facts and the delivery log; right-click menu on desktop
  * contact sheet (phone) and contact pane (desktop): address, copy, QR, rename, mute, delete. Mute and delete moved here from the old chat menu
  * new chat screen with paste, QR scan and peers heard nearby
  * planned features are shown as "Скоро" stubs: calls, voice, photos, files, location, paper messages, reactions, reply, forward


### Bug Fixes

* **sync:** history is pulled from every sibling device, not only from the one that pushed first, so chats started on a phone also appear on the desktop ([#93](https://github.com/ostapyrih/Kestrel/issues/93))


### Compatibility

* Bridge: unchanged; `protocol_version` unchanged. Works with the current bridge release.

## [0.17.1](https://github.com/ostapyrih/Kestrel/compare/app-v0.17.0...app-v0.17.1) (2026-12-03)


### Bug Fixes

* **app:** LoRa sends at the legal maximum power by default ([#83](https://github.com/ostapyrih/Kestrel/issues/83)) ([fe2b7ec](https://github.com/ostapyrih/Kestrel/commit/fe2b7ecedf2622a035932fb25df14e50aa91877e))
* **rns:** detect dead TCP links and stop rewriting known destinations ([#87](https://github.com/ostapyrih/Kestrel/issues/87)) ([dce63a7](https://github.com/ostapyrih/Kestrel/commit/dce63a718c95874fe8f9e3eeee4a1e8a841baa02))

## [0.17.0](https://github.com/ostapyrih/Kestrel/compare/app-v0.16.6...app-v0.17.0) (2026-12-03)


Sync between your devices is now live and needs no manual pulls, settings are regrouped
into clear sections, message text and contact addresses can be copied, and the NomadNet
browser no longer freezes Android. Under the hood the Dart Reticulum core is now the
`reticulum` package on pub.dev and speaks RNS 1.6.2 / LXMF 1.3.2.

### Features

* **app:** settings split into Profile, Devices, Network, Notifications, App and Bridge pages; your address, public key, QR and key export/import live under Profile
* **app:** message text is selectable and copyable (long press, or select on desktop); the chat title opens the contact's address with a copy button
* **app:** "Sync now" catches up with every device and the propagation node at once (replaces "Sync history"); the app also catches up when it comes back to the foreground ([#78](https://github.com/ostapyrih/Kestrel/issues/78))
* **rns:** Dart core published as the [`reticulum`](https://pub.dev/packages/reticulum) package, versioned with the RNS release it implements; compatible with RNS 1.6.2 / LXMF 1.3.2 (stamped link and path requests, non-expanded LXMF stamps, new propagation costs) ([#78](https://github.com/ostapyrih/Kestrel/issues/78))
* **rns:** link-request and announce stamps are generated about 10x faster ([#78](https://github.com/ostapyrih/Kestrel/issues/78))


### Bug Fixes

* **app:** the browser's top back button leaves the browser; page history stays on the arrows and the system back gesture
* **app:** large NomadNet pages and files are decrypted, unpacked and parsed off the UI thread, so Android no longer reports the app as not responding
* **app:** a chat deleted while another device was closed no longer comes back
* **sync:** messages reach your other devices within seconds instead of up to ~30 minutes after a lost record ([#79](https://github.com/ostapyrih/Kestrel/issues/79))
* **lora:** RNode over Bluetooth works with firmwares that only allow writes with response (Android/iOS `WRITE_NO_RESPONSE` error) ([#78](https://github.com/ostapyrih/Kestrel/issues/78))
* **perf:** database watchers re-run only for the tables they show; dependencies updated ([#78](https://github.com/ostapyrih/Kestrel/issues/78))


### Documentation

* edge cases E38-E41, PLAN rows P (published), S2, R2. ([4a73c38](https://github.com/ostapyrih/Kestrel/commit/4a73c38600349ac5ec663e0d45508d530153238c))

### Compatibility

* Bridge: no change, `protocol_version` unchanged; works with bridge 0.7.x.
* Network: interoperates with RNS 1.6.1 and 1.6.2 / LXMF 1.3.1 and 1.3.2 nodes.

## [0.16.6](https://github.com/ostapyrih/Kestrel/compare/app-v0.16.5...app-v0.16.6) (2026-12-02)


### Bug Fixes

* UI/tray freezes, presence announce flood, sync recovery ([#77](https://github.com/ostapyrih/Kestrel/issues/77)) ([6108f89](https://github.com/ostapyrih/Kestrel/commit/6108f895aa07a560af2e571bc0934dd81826d7a4))


### Documentation

* audit device sync docs, add edge-cases inventory, update phase status ([#75](https://github.com/ostapyrih/Kestrel/issues/75)) ([144b029](https://github.com/ostapyrih/Kestrel/commit/144b029336bdc04accef2fcc2bba04393e06b9e8))

## [0.16.5](https://github.com/ostapyrih/Kestrel/compare/app-v0.16.4...app-v0.16.5) (2026-12-02)


### Bug Fixes

* **sync:** unblock permanently missing gap seqs and batch backfill SQLite writes ([0cc0145](https://github.com/ostapyrih/Kestrel/commit/0cc014533d0c222f99301d9f179ab9d8e3dc98ca))

## [0.16.4](https://github.com/ostapyrih/Kestrel/compare/app-v0.16.3...app-v0.16.4) (2026-12-01)


### Bug Fixes

* **group:** ignore cached path-response announces for presence and resume backfill when online ([28093a6](https://github.com/ostapyrih/Kestrel/commit/28093a697b823e7673537362a7744aeaf0b6d107))
* **group:** stop backfill immediately when no sibling is online and tighten presence timeouts ([12f61c6](https://github.com/ostapyrih/Kestrel/commit/12f61c67dd195168f55774b8424489a107995a96))
* **update:** handle capitalized Kestrel repository URLs in updater ([f40e60e](https://github.com/ostapyrih/Kestrel/commit/f40e60edf491f19d233a45d536fadcba10287562))

## [0.16.3](https://github.com/ostapyrih/Kestrel/compare/app-v0.16.2...app-v0.16.3) (2026-12-01)


### Bug Fixes

* **group:** cap backfill retries and add cancel button ([7fc3226](https://github.com/ostapyrih/Kestrel/commit/7fc322619e936b7f5bead13346b03113191a28bf))
* **group:** sync all devices when online or on pull and isolate device status rebuilds ([068ae57](https://github.com/ostapyrih/Kestrel/commit/068ae57f255c5fe85a1a1414d78f493f6be69c8d))

## [0.16.2](https://github.com/ostapyrih/Kestrel/compare/app-v0.16.1...app-v0.16.2) (2026-12-01)


### Bug Fixes

* **app:** stop leaked polling loops in device screens and show window before restore ([8f7eb09](https://github.com/ostapyrih/Kestrel/commit/8f7eb09dd8cfed4dc9ae772517cdf2ddab0d0fc2))

## [0.16.1](https://github.com/ostapyrih/Kestrel/compare/app-v0.16.0...app-v0.16.1) (2026-12-01)


### Bug Fixes

* improve self-delivery, presence accuracy, backfill reliability, and UI responsiveness ([240bd22](https://github.com/ostapyrih/Kestrel/commit/240bd22c85388b91404814d6c11d399c2752e8e2))

## [0.16.0](https://github.com/ostapyrih/kestrel/compare/app-v0.15.0...app-v0.16.0) (2026-11-29)


### Features

* **group:** add isOnline status to sibling diagnostics and update related logic ([e4e16a7](https://github.com/ostapyrih/kestrel/commit/e4e16a767b0adf2829c50e2c57249bd7d285ee0e))

## [0.15.0](https://github.com/ostapyrih/kestrel/compare/app-v0.14.0...app-v0.15.0) (2026-11-29)


### Features

* **group:** enhance sibling status diagnostics and presence announcement handling ([c2c6166](https://github.com/ostapyrih/kestrel/commit/c2c616641f99af7d6a1cd9eb13a7226c5909c483))


### Bug Fixes

* **group:** prevent unnecessary stopping of services when not ready ([bafdb96](https://github.com/ostapyrih/kestrel/commit/bafdb967f720451ece820fc9ba64d89461f416fc))

## [0.14.0](https://github.com/ostapyrih/kestrel/compare/app-v0.13.0...app-v0.14.0) (2026-11-28)


### Features

* **group:** improve device announcement timing and history sync display ([ee679bf](https://github.com/ostapyrih/kestrel/commit/ee679bf936398c307cbd3ba5386a0c6a065537f0))

## [0.13.0](https://github.com/ostapyrih/kestrel/compare/app-v0.12.0...app-v0.13.0) (2026-11-28)


### Features

* **group:** enable inbox sync and improve presence announcement handling ([d6f544f](https://github.com/ostapyrih/kestrel/commit/d6f544fc4c005bc84b43d010078873cfa57b0c3b))

## [0.12.0](https://github.com/ostapyrih/kestrel/compare/app-v0.11.3...app-v0.12.0) (2026-11-28)


### Features

* **app:** enhance history sync with detailed error handling and localization support ([45c598e](https://github.com/ostapyrih/kestrel/commit/45c598e9dd289e352dd524d169dac3dac1935836))

## [0.11.3](https://github.com/ostapyrih/kestrel/compare/app-v0.11.2...app-v0.11.3) (2026-11-28)


### Bug Fixes

* **app:** fix double-free heap corruption in Windows SerialRNodeLink ([#63](https://github.com/ostapyrih/kestrel/issues/63)) ([8bc0e25](https://github.com/ostapyrih/kestrel/commit/8bc0e255237874fab75cdd7b8139e482024c53fb))

## [0.11.2](https://github.com/ostapyrih/kestrel/compare/app-v0.11.1...app-v0.11.2) (2026-11-28)


### Bug Fixes

* **app:** sync deviceRouter inbox and head using configured interval ([#60](https://github.com/ostapyrih/kestrel/issues/60)) ([b663009](https://github.com/ostapyrih/kestrel/commit/b663009d40612506bcd829b18da6092d2b67953c))
* **rns,app:** raise link receipt timeout on slow LoRa links and add close button to MessageDetails ([#62](https://github.com/ostapyrih/kestrel/issues/62)) ([10ba0f0](https://github.com/ostapyrih/kestrel/commit/10ba0f0817f099c4d15a1a3417f0652102632081))

## [0.11.1](https://github.com/ostapyrih/kestrel/compare/app-v0.11.0...app-v0.11.1) (2026-11-28)


### Bug Fixes

* **app:** fix Windows RNode COM port native crash ([#58](https://github.com/ostapyrih/kestrel/issues/58)) ([654bbb3](https://github.com/ostapyrih/kestrel/commit/654bbb33b181949096532626a4f4d8255d9aa4c5))

## [0.11.0](https://github.com/ostapyrih/kestrel/compare/app-v0.10.1...app-v0.11.0) (2026-11-28)


### Features

* **app:** add RNS key import/export across group and manual history pull ([#56](https://github.com/ostapyrih/kestrel/issues/56)) ([f0b79b8](https://github.com/ostapyrih/kestrel/commit/f0b79b8a09cbcc4a7c7811857f28e22b9e17115d))

## [0.10.1](https://github.com/ostapyrih/kestrel/compare/app-v0.10.0...app-v0.10.1) (2026-11-27)


### Bug Fixes

* **app:** register iOS BGTask launch handler ([61298d5](https://github.com/ostapyrih/kestrel/commit/61298d598d9dfa205d537d1b28a07694991f0bfa))

## [0.10.0](https://github.com/ostapyrih/kestrel/compare/app-v0.9.1...app-v0.10.0) (2026-11-27)


### Features

* address change spreads to all group devices; history backfill for new devices ([#51](https://github.com/ostapyrih/kestrel/issues/51)) ([038883e](https://github.com/ostapyrih/kestrel/commit/038883ede524d0cecfa390fc0f40762936a25fb5))
* **app:** compact mail-via-node settings, node picker, default propagation node ([#44](https://github.com/ostapyrih/kestrel/issues/44)) ([ff7f1e7](https://github.com/ostapyrih/kestrel/commit/ff7f1e70c9aac90d53b614a695a5e010e8dc3875))
* **app:** notifications and background operation (Phase 7) ([#46](https://github.com/ostapyrih/kestrel/issues/46)) ([254aa5d](https://github.com/ostapyrih/kestrel/commit/254aa5dec0feba27a8c8de5cd854935735a59a8c))
* device group sync without the bridge (Phase S) ([#50](https://github.com/ostapyrih/kestrel/issues/50)) ([e7fb4e4](https://github.com/ostapyrih/kestrel/commit/e7fb4e456a89d1c44b3b162f64a252811f29d3a2))
* RNode LoRa interface over BLE and USB serial, radio settings (Phase 6) ([#47](https://github.com/ostapyrih/kestrel/issues/47)) ([8d3e069](https://github.com/ostapyrih/kestrel/commit/8d3e06921ee746bea97f4f132ef3896dedf5b6cf))


### Bug Fixes

* **app:** chat list badge overflow; update outdated tests ([#52](https://github.com/ostapyrih/kestrel/issues/52)) ([af3381b](https://github.com/ostapyrih/kestrel/commit/af3381bc3c945db9a09103903ca34bc5dd6ec642))
* **app:** keep Micron cells on the character grid ([#48](https://github.com/ostapyrih/kestrel/issues/48)) ([b5c61cf](https://github.com/ostapyrih/kestrel/commit/b5c61cf1fc6d8e99af854c3c33c7b754f719676f))
* **app:** update default propagation node hash ([#53](https://github.com/ostapyrih/kestrel/issues/53)) ([65a6ca9](https://github.com/ostapyrih/kestrel/commit/65a6ca90224b8c2d9e575533db8e66ce27d03800))

## [0.9.1](https://github.com/ostapyrih/kestrel/compare/app-v0.9.0...app-v0.9.1) (2026-11-27)


### Features

* **app:** desktop apps hide to the tray on close; single instance ([#40](https://github.com/ostapyrih/kestrel/issues/40)) ([4077c49](https://github.com/ostapyrih/kestrel/commit/4077c4912aeec8961379e5a7f5ec5ff4a801c1ee))
* **app:** Enter sends, Shift+Enter inserts a new line ([#41](https://github.com/ostapyrih/kestrel/issues/41)) ([a12dd68](https://github.com/ostapyrih/kestrel/commit/a12dd685be74d57630d53a69ebc9a4b195a519bb))
* LXMF propagation (offline mail via a propagation node, Phase 5) ([#43](https://github.com/ostapyrih/kestrel/issues/43)) ([87509a6](https://github.com/ostapyrih/kestrel/commit/87509a62c2f1ee28eef9388ffec300ddaec217c9))

## [0.9.0](https://github.com/ostapyrih/kestrel/compare/app-v0.8.3...app-v0.9.0) (2026-11-27)


### Features

* **app:** sync NomadNet bookmarks, favourites, history and per-node settings across devices ([#38](https://github.com/ostapyrih/kestrel/issues/38)) ([ba7f661](https://github.com/ostapyrih/kestrel/commit/ba7f6610c19c4522a7f0880e2f3b14088927633b))

## [0.8.3](https://github.com/ostapyrih/kestrel/compare/app-v0.8.2...app-v0.8.3) (2026-11-27)


### Bug Fixes

* **app:** catch up on deletions missed by older versions; durable A tombstones; full resync ([#34](https://github.com/ostapyrih/kestrel/issues/34)) ([781828d](https://github.com/ostapyrih/kestrel/commit/781828dc076d561338abc2b968af107817ea35b9))
* **app:** Windows updater launches the installer directly and relaunches after install ([#37](https://github.com/ostapyrih/kestrel/issues/37)) ([a3f36ff](https://github.com/ostapyrih/kestrel/commit/a3f36ffacd2769b0a1b72270faa00e2cebd342a9))

## [0.8.2](https://github.com/ostapyrih/kestrel/compare/app-v0.8.1...app-v0.8.2) (2026-11-27)


### Bug Fixes

* **app:** no empty chats; a chat is created with its first message ([#32](https://github.com/ostapyrih/kestrel/issues/32)) ([4a71966](https://github.com/ostapyrih/kestrel/commit/4a719666bc1587de8ec6cf797f4c1ea0d2d259a1))

## [0.8.1](https://github.com/ostapyrih/kestrel/compare/app-v0.8.0...app-v0.8.1) (2026-11-27)


### Bug Fixes

* **app:** keep Micron fixed-width layout on narrow screens ([#31](https://github.com/ostapyrih/kestrel/issues/31)) ([216a649](https://github.com/ostapyrih/kestrel/commit/216a649cb0ac93aaee5b6c755dd50d59366e5ff9))
* **app:** vault push topic, A/B choice for new chats, robust A delete, deletion catch-up, Windows updater ([#29](https://github.com/ostapyrih/kestrel/issues/29)) ([d438fe9](https://github.com/ostapyrih/kestrel/commit/d438fe9e2e158610fe53e338bf5fa77333830dd5))

## [0.8.0](https://github.com/ostapyrih/kestrel/compare/app-v0.7.0...app-v0.8.0) (2026-11-27)


### Features

* delete chats on every device (own B, account A via MeshChatX, other devices' chats) ([#26](https://github.com/ostapyrih/kestrel/issues/26)) ([4ee6320](https://github.com/ostapyrih/kestrel/commit/4ee63205ab7e55269046b11616af60eee1e638f9))
* NomadNet browser (Phase N) ([#28](https://github.com/ostapyrih/kestrel/issues/28)) ([d38ff56](https://github.com/ostapyrih/kestrel/commit/d38ff56873d0dee0aea01f114ab58746156270fa))

## [0.7.0](https://github.com/ostapyrih/kestrel/compare/app-v0.6.0...app-v0.7.0) (2026-11-27)


### Features

* end-to-end encrypted history sync between devices (vault, Phase 4b) ([#24](https://github.com/ostapyrih/kestrel/issues/24)) ([d268021](https://github.com/ostapyrih/kestrel/commit/d268021dbf28168a2c5dd33285dd8ff5a66549ca))

## [0.6.0](https://github.com/ostapyrih/kestrel/compare/app-v0.5.0...app-v0.6.0) (2026-11-26)


### Features

* **app:** desktop updater with signed releases ([fc7c9ed](https://github.com/ostapyrih/kestrel/commit/fc7c9ed9ff78c6f235491ec643cfbbf6cee18a96))
* **ci:** signed Android builds and release signatures ([a00a059](https://github.com/ostapyrih/kestrel/commit/a00a059ef2a4fd76bde6263bb66bc1e6cd906901))
* invite-QR pairing, app-owned device name, plain messenger when the bridge is off ([#22](https://github.com/ostapyrih/kestrel/issues/22)) ([c316067](https://github.com/ostapyrih/kestrel/commit/c316067f2c5a110ccc5b587d77f97f817a6c22ff))


### Bug Fixes

* **app:** satisfy curly_braces lint in the macOS installer ([0418b11](https://github.com/ostapyrih/kestrel/commit/0418b114928f64f24f0391f6c2f826bdea366953))
* **app:** show waiting-for-approval and revoked states from the bridge reject reason ([41532d9](https://github.com/ostapyrih/kestrel/commit/41532d90c9f83efc4e026900c4d6c3243208dd3e))

## [0.5.0](https://github.com/ostapyrih/kestrel/compare/app-v0.4.0...app-v0.5.0) (2026-11-26)


### Features

* **app:** bridge mode UI, devices, pairing and RRC rooms ([2764d6e](https://github.com/ostapyrih/kestrel/commit/2764d6e5fda8453ebf9c657a31027259ee3afef5))
* **app:** bridge protocol v2 client and account A sync ([79b8e91](https://github.com/ostapyrih/kestrel/commit/79b8e91d1c122c227bfd7463cb30e900268395e3))

## [0.4.0](https://github.com/ostapyrih/kestrel/compare/app-v0.3.0...app-v0.4.0) (2026-11-26)


### Features

* **app:** app icon ([132d1d6](https://github.com/ostapyrih/kestrel/commit/132d1d6323dd6fb89f02b6bd17fbf9ad716735de))

## [0.3.0](https://github.com/ostapyrih/kestrel/compare/app-v0.2.0...app-v0.3.0) (2026-11-26)


### Features

* **app:** add Windows, macOS and Linux platform scaffolding ([9f352ea](https://github.com/ostapyrih/kestrel/commit/9f352ea3c8a8a441454b6ebef5d90e4f398e4a97))
* **app:** run on desktop with two-pane layout and device name ([3a60150](https://github.com/ostapyrih/kestrel/commit/3a601500ccc8ef8b6b026c7ed1eca7caf9078259))

## [0.2.0](https://github.com/ostapyrih/kestrel/compare/app-v0.1.0...app-v0.2.0) (2026-11-26)


### Features

* **app:** chats, chat detail, new chat and settings screens ([b863703](https://github.com/ostapyrih/kestrel/commit/b8637035dd114d4b471782f0012967b3615ea540))
* **app:** NodeService runs Reticulum and the LXMF router for identity B ([9991d4a](https://github.com/ostapyrih/kestrel/commit/9991d4aff0d6605904f8046ccfdddef4fb1fe2f0))
* **app:** SQLite schema with migrations and mode-safe repository ([baf43ed](https://github.com/ostapyrih/kestrel/commit/baf43ed147812aaa033edaf7691a27013a27687d))
