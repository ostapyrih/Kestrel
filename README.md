# Kestrel

**A private messenger that keeps working without the internet.**

<p align="center">
  <a href="https://github.com/ostapyrih/Kestrel/releases?q=app-v&expanded=true"><img alt="Latest release" src="https://img.shields.io/github/v/release/ostapyrih/Kestrel?filter=app-v*&label=release&color=CA643B"></a>
  <a href="#android"><img alt="Get it on Obtainium" src="https://img.shields.io/badge/Android-Obtainium-3DDC84?logo=android&logoColor=white"></a>
  <a href="#ios"><img alt="iOS via AltStore" src="https://img.shields.io/badge/iOS-AltStore%20%2F%20SideStore-0A84FF?logo=apple&logoColor=white"></a>
  <a href="#desktop"><img alt="Windows x64 and ARM64" src="https://img.shields.io/badge/Windows-x64%20%2F%20ARM64-0078D4?logo=windows&logoColor=white"></a>
  <a href="#desktop"><img alt="macOS" src="https://img.shields.io/badge/macOS-DMG-555555?logo=apple&logoColor=white"></a>
  <a href="#desktop"><img alt="Linux: Flatpak, AppImage" src="https://img.shields.io/badge/Linux-Flatpak%20%2F%20AppImage-4A86CF?logo=flatpak&logoColor=white"></a>
  <a href="https://github.com/sponsors/ostapyrih"><img alt="Sponsor" src="https://img.shields.io/badge/sponsor-GitHub%20Sponsors-EA4AAA?logo=githubsponsors&logoColor=white"></a>
</p>
<p align="center">
  <a href="https://snapcraft.io/kestrel"><img alt="Get it from the Snap Store" src="https://snapcraft.io/en/dark/install.svg" height="48"></a>
  <a href="https://apps.microsoft.com/detail/9P16ZVN61769"><img alt="Get it from Microsoft" src="https://get.microsoft.com/images/en-us%20dark.svg" height="48"></a>
</p>

Kestrel is a messenger for [Reticulum](https://reticulum.network/), the cryptographic mesh network, and its
messaging protocol LXMF. There are no accounts, phone numbers or central servers: your address is a key that
lives on your device, every message is end-to-end encrypted, and messages travel over whatever link is
available. That can be the internet (TCP), or a LoRa radio (an RNode) when there is no internet at all.

It runs on Android, iOS, Windows, macOS and Linux, talks to other Reticulum apps (Sideband, MeshChatX,
NomadNet, rettui) and is written in Flutter with a pure-Dart Reticulum implementation verified byte for byte
against the Python reference.

<p align="center">
  <img src="docs/screenshots/chats.png" width="230" alt="Chat list">
  <img src="docs/screenshots/chat.png" width="230" alt="A chat">
  <img src="docs/screenshots/nodes.png" width="230" alt="Nodes heard on the network">
  <br>
  <img src="docs/screenshots/browser.png" width="230" alt="NomadNet browser">
  <img src="docs/screenshots/lora.png" width="230" alt="LoRa radio">
  <img src="docs/screenshots/settings.png" width="230" alt="Settings">
</p>

> **Status: 2.x, beta channel.** Kestrel is used daily by its author. Every release ships as a beta first and becomes stable once tested. Bug reports are welcome.

## Status at a glance

| | Feature | Notes |
| :---: | --- | --- |
| ✅ | One-to-one messages | LXMF, works with Sideband, MeshChatX, NomadNet, rettui; delivery status and route per message; replies, forwarding, deleting a message |
| ✅ | Offline delivery | propagation node picked automatically or by hand |
| ✅ | Internet (TCP) | public entry point by default, own server in Settings |
| ✅ | LoRa radio (RNode) | Bluetooth on phones and macOS, USB on desktop, all radio parameters editable |
| ✅ | LoRa through another device | a desktop without a radio sends through a paired phone that has one |
| ✅ | One address on all your devices | device group: shared address; chats, read state, deletions and browser data sync within seconds |
| ✅ | NomadNet browser | full Micron (tables, images, partials), forms, file downloads, bookmarks, history, identify to a node, LoRa tags |
| ✅ | Notifications | all platforms; Android runs in the background, desktop hides to the tray |
| ✅ | Key import and export | compatible with other Reticulum apps |
| ✅ | Updates | in-app updater on desktop (signed), Obtainium on Android, AltStore on iOS |
| ✅ | MeshChatX bridge | optional, for people who run MeshChatX on a server |
| ✅ | iOS background | with an RNode connected over Bluetooth the app keeps receiving over LoRa; otherwise it checks for mail periodically and notifies (no server push, by design) |
| ✅ | Nodes | everyone heard on the network: people, pages, mail nodes, room hubs; who is reachable over LoRa, also through another device's radio |
| ✅ | New design | seven themes, glass chrome, glass tab bar on phones and desktop; planned features already have their place in the layout |
| ✅ | Attachments | photos (camera or gallery), files and contact cards; synced between your devices |
| ✅ | Reactions | emoji reactions, compatible with other LXMF clients and MeshChatX |
| ✅ | Voice messages | hold to record; Codec2, small enough for LoRa |
| 🟡 | Calls | LXST calls with Sideband, MeshChatX and rnphone: Opus on the internet, Codec2 on radio; system call screen on phones. Calls over LoRa still need on-air testing |
| ✅ | Location | send once or live (15 min to 8 h), compatible with Sideband; "Open in map" |
| ✅ | Paper messages | an encrypted message as a QR code (LXMF paper) to print, share or scan |
| ⬜ | Group chats (RRC rooms) | native, without the bridge |
| ⬜ | LoRa channel picker | with a map of nearby nodes |
| ⬜ | Local network discovery | AutoInterface (Wi-Fi without a server) |
| ⬜ | Closed networks | IFAC |

✅ works today · 🟡 works, with limits · ⬜ planned. Details and order: [docs/PLAN.md](docs/PLAN.md).

## What you can do

- **Chat with anyone on Reticulum.** Send and receive LXMF messages with Kestrel, Sideband, MeshChatX,
  NomadNet and any other LXMF client. Delivery is shown per message: queued, sent, delivered, failed, and
  over which route (direct, link, via a node) and transport (internet, LoRa).
- **Get messages while you are offline.** Messages for you wait on a *propagation node* and are fetched when
  you come back. Kestrel picks a node automatically or uses the one you choose.
- **Use it without the internet.** Pair an [RNode](https://unsigned.io/rnode/) LoRa radio over Bluetooth
  (phones and macOS) or USB (desktop) and messages go over the air. The default channel is the EU 869.525 MHz
  sub-band with a 10 % duty cycle; every radio parameter can be changed. Battery, channel load and signal
  are shown while connected.
- **One address on all your devices.** Pair your phone, laptop and desktop into a *device group*: they share
  one address and one name, decide among themselves which device answers for the address, and keep chats,
  read state, deletions and browser data in sync, directly over Reticulum and end-to-end encrypted.
  A newly paired device pulls the history from the others. A device without a radio (a desktop) hands a
  message to a paired phone with an RNode when the recipient can only be reached over LoRa.
- **More than text.** Send photos, files and contacts, reply to or forward a message, react with an emoji,
  record a voice message (Codec2, small enough for LoRa) and call (Opus on the internet, Codec2 on radio).
  Share where you are once or live for up to 8 hours, in the same format as Sideband. Write a message on
  paper: Kestrel turns it into an encrypted QR code that only the recipient can read, to print or pass on
  any way you like, and reads such codes by scanning or pasting.
- **Browse NomadNet.** Open pages hosted on NomadNet nodes (Micron markup with tables, images and partials,
  links, forms, file downloads), with bookmarks and history synced across your devices. Nodes heard over
  LoRa are tagged. It works over LoRa too.
- **Notifications and background.** New-message notifications on every platform; Android keeps the network
  running in the background; iOS keeps receiving over a Bluetooth RNode and otherwise checks for mail periodically;
  desktop apps hide to the tray.
- **Optional: MeshChatX bridge.** If you run [MeshChatX](https://github.com/liamcottle/reticulum-meshchat) on a
  server, the `kestrel-bridge` sidecar lets Kestrel show and answer that identity's chats as well (see
  [Bridge](#meshchatx-bridge-optional)).

## Getting started

1. **Install** Kestrel for your platform (see [Install](#install)).
2. **Open it.** On first start Kestrel creates your address (a Reticulum identity) and connects to the public
   entry point `rns.ostapyrih.com:4242`. You can change the server in *Settings*.
3. **Share your address.** *Settings* shows your address as text and as a QR code. Give it to a friend, or
   scan theirs with *New chat*.
4. **Write.** The first message to a new contact may take a little longer while the network finds a path.
   If they are offline, the message goes to a propagation node and is delivered when they come back.
5. **Optional:**
   - *Settings, Devices*: add your other devices to the group (scan a QR code on the new device).
   - *Settings, LoRa*: connect an RNode and pick a channel that matches the radios around you.
   - *Settings, Mail via node*: choose a propagation node instead of the automatic one.

Back up your key: *Settings, Devices, Export key* saves the private key of your address (compatible with
other Reticulum apps). Anyone with that file can read your messages and write as you, so keep it safe.

## How it works

```
   your devices (one address)                    the Reticulum network
 ┌──────────┐ ┌──────────┐ ┌──────────┐      ┌──────────────────────────────┐
 │  phone   │ │  laptop  │ │ desktop  │─TCP─▶│ transport nodes, other apps, │
 └────┬─────┘ └──────────┘ └──────────┘      │ propagation nodes, NomadNet  │
      │ BLE                                   └──────────────▲───────────────┘
 ┌────▼─────┐        LoRa (869 MHz)                          │
 │  RNode   │ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ▶ other RNodes / gateways
 └──────────┘
```

- **Identity.** Your address is the hash of a public key. The private key never leaves your devices, except
  inside the encrypted pairing of your own device group or an export you make yourself.
- **Encryption.** LXMF messages are encrypted to the recipient (with forward secrecy through ratchets) and
  signed by the sender. Nodes that carry or store them cannot read them.
- **Routing.** Reticulum finds paths by itself. Kestrel is a client: it does not forward other people's
  traffic. Proof-of-work stamps on announces, path requests and link requests follow RNS 1.6.
- **Location.** Kestrel reads your position only when you share it in a chat, and sends it only to that
  chat, encrypted like any message. Live sharing stops at the time you chose, when you stop it, or when the
  app closes. Kestrel downloads no map tiles; "Open in map" opens the place in your map app or browser.
- **Device group.** Each device also has a hidden device key. Devices exchange encrypted sync records over
  LXMF between those keys; one device at a time announces the shared address. Details:
  [docs/device-sync.md](docs/device-sync.md).

## Install

| Platform | Package | Updates |
| --- | --- | --- |
| Android | signed APK (arm64-v8a, armeabi-v7a, x86_64) and AAB | [Obtainium](#android) |
| iOS | unsigned IPA (sideload with your Apple ID) | [AltStore / SideStore](#ios) |
| Windows | Microsoft Store, or per-user installer and zip (not code-signed: SmartScreen warns) | in the app |
| macOS | unsigned DMG (Gatekeeper warns) | in the app |
| Linux | Snap Store, Flatpak bundle, AppImage and tar.gz; needs libsecret and a Secret Service (GNOME Keyring / KWallet) | in the app (AppImage) |

All files are on the [Releases](https://github.com/ostapyrih/Kestrel/releases) page. Store listings come
on top of that, not instead: the [Snap Store](https://snapcraft.io/kestrel) (Linux) and the
[Microsoft Store](https://apps.microsoft.com/detail/9P16ZVN61769) (Windows); store builds are updated by the store, not by the app.

**Stable and beta.** Every release comes out as a beta first (a GitHub *pre-release*) and is promoted
to stable once it has been tested. The stores carry stable releases only (the Snap Store also has
`sudo snap install kestrel --beta`). To get betas elsewhere: the desktop app has a *Beta versions*
switch under Settings → Updates; in Obtainium turn on *Include prereleases* for Kestrel; on iOS
add the beta AltStore / SideStore source (below).

### Android

[Obtainium](https://obtainium.imranr.dev/) installs and updates Kestrel straight from GitHub Releases.
On the phone with Obtainium installed, tap **[Add Kestrel to Obtainium](https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22com.ostapyrih.kestrel%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2Fostapyrih%2Fkestrel%22%2C%22author%22%3A%22ostapyrih%22%2C%22name%22%3A%22Kestrel%22%2C%22additionalSettings%22%3A%22%7B%5C%22includePrereleases%5C%22%3Afalse%2C%5C%22apkFilterRegEx%5C%22%3A%5C%22arm64-v8a%5C%22%2C%5C%22filterReleaseTitlesByRegEx%5C%22%3A%5C%22%5Ebridge%5C%22%2C%5C%22invertReleaseTitlesFilter%5C%22%3Atrue%7D%22%7D)**
(it preselects the `arm64-v8a` APK, ignores pre-releases and skips the `bridge-v*` releases).
If the link does not open, copy this into the phone's browser:

```
obtainium://app/%7B%22id%22%3A%22com.ostapyrih.kestrel%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2Fostapyrih%2Fkestrel%22%2C%22author%22%3A%22ostapyrih%22%2C%22name%22%3A%22Kestrel%22%2C%22additionalSettings%22%3A%22%7B%5C%22includePrereleases%5C%22%3Afalse%2C%5C%22apkFilterRegEx%5C%22%3A%5C%22arm64-v8a%5C%22%2C%5C%22filterReleaseTitlesByRegEx%5C%22%3A%5C%22%5Ebridge%5C%22%2C%5C%22invertReleaseTitlesFilter%5C%22%3Atrue%7D%22%7D
```

Or add the app by hand: *Add app*, source URL `https://github.com/ostapyrih/kestrel`, then in the
app's additional options set *Filter APKs by regular expression* to `arm64-v8a`, *Filter release
titles by regular expression* to `^bridge` with *Invert* on, and leave *Include prereleases* off.

Verify the signature before the first install with
[AppVerifier](https://github.com/soupslurpr/AppVerifier) (package `com.ostapyrih.kestrel`) or
`apksigner verify --print-certs <apk>`. The release certificate SHA-256 is:

```
99:74:09:CA:9C:93:87:F6:7E:29:24:19:14:21:60:31:2B:AA:0F:63:CA:76:56:94:AF:85:50:D9:8E:40:04:C2
```

### iOS

The IPA is unsigned; AltStore and SideStore sign it with your Apple ID and keep it updated.
Add the Kestrel source (AltStore: Browse, Sources, `+`; SideStore: Sources, `+`) with this URL:

```
https://ostapyrih.github.io/Kestrel/altstore.json
```

Or open a deep link on the iPhone:
[AltStore](altstore://source?url=https://ostapyrih.github.io/Kestrel/altstore.json) /
[SideStore](sidestore://source?url=https://ostapyrih.github.io/Kestrel/altstore.json)
(some viewers do not open custom schemes; then use the [source page](https://ostapyrih.github.io/Kestrel/)).
For betas use `https://ostapyrih.github.io/Kestrel/altstore-beta.json` instead (one source, not both).
There is no server push (by design: no server learns when you get mail). With an RNode connected over Bluetooth,
iOS keeps Kestrel receiving over LoRa in the background; otherwise iOS lets it check for new mail periodically.

### Desktop

- **Windows:** install from the [Microsoft Store](https://apps.microsoft.com/detail/9P16ZVN61769), or run `kestrel-<version>-windows-x64-setup.exe` (`windows-arm64-setup.exe` on Windows on ARM); it installs per user to
  `%LOCALAPPDATA%\Programs\Kestrel` without admin rights. SmartScreen warns about an unknown publisher:
  *More info*, then *Run anyway*.
- **macOS:** open the DMG and drag Kestrel to Applications; on first launch right-click, then *Open*.
- **Linux:** `sudo snap install kestrel`, or `flatpak install --user kestrel-<version>-linux-x86_64.flatpak`
  (it pulls the GNOME runtime from Flathub; update by installing the next release's file), or `chmod +x`
  the AppImage and run it.

The desktop apps check GitHub Releases at start-up and every 6 hours, show the release notes and install an
update on request. Before installing they verify the Ed25519 signature of `SHA256SUMS.txt` against the key
built into the app, then the SHA-256 of the download, and refuse on any mismatch.

Closing the window hides Kestrel to the tray (menu bar on macOS) so messages keep arriving; **Quit** in the
tray menu exits. *Settings, Close to tray* turns this off. On Linux the tray needs a StatusNotifierItem host
(KDE, XFCE, most panels; GNOME needs the
[AppIndicator extension](https://extensions.gnome.org/extension/615/appindicator-support/)); without one,
closing minimizes instead.

### Verify a release

Every release has `SHA256SUMS.txt` and `SHA256SUMS.txt.sig`, a base64 Ed25519 signature over the exact
bytes of the checksum file. The public key (raw 32 bytes, base64) is:

```
GeeSuwmBoGEsCARLxFniM3qIlf2w2htnnGT7wYeH7as=
```

Download the files of a release into one directory and run (needs Python and `pip install cryptography`):

```
python tools/release/verify.py SHA256SUMS.txt SHA256SUMS.txt.sig --check-files .
```

The Android certificate fingerprint above is independent of this key.

## MeshChatX bridge (optional)

`kestrel-bridge` is a small Docker sidecar that runs next to a MeshChatX server. With it, Kestrel also shows
the chats and rooms of that server's identity and can answer as it, in addition to its own address; those
chats are marked *MeshChatX*. The bridge is an add-on: Kestrel works fully without it, and turning it off
removes only the bridged data from the device. Setup and protocol: [bridge/](bridge/) and
[docs/bridge-protocol.md](docs/bridge-protocol.md).

## Contact

- **NomadNet site:** `6453b0ae79b8c05052620d7d9d994843:/page/index.mu` (paste it into the Kestrel browser
  or any NomadNet client).
- **Direct messages (LXMF):** `d2463edc3bd4f25b408612f7f5ecb914`. In Kestrel: Chats, New chat, paste the address.

## Support

Kestrel is free and open source. Donations through
[GitHub Sponsors](https://github.com/sponsors/ostapyrih) support its development and pay for publishing
the app on Google Play and the App Store.

## Development

```
app/                    Flutter app (UI, storage, device group, LoRa, NomadNet browser)
packages/reticulum/     pure-Dart Reticulum + LXMF (no Flutter), on pub.dev as `reticulum`
packages/kestrel_core/  device group sync and bridge vault crypto
bridge/                 kestrel-bridge sidecar (Python, Docker)
tools/                  golden-vector generators, release and AltStore tools
docs/                   plan, device sync design, bridge protocol, edge cases, design mockups
```

App (Flutter stable; on Windows `flutter test` needs the Visual Studio C++ toolchain):

```
cd app
flutter pub get
flutter analyze
flutter test
```

Reticulum core and Kestrel's device-group package:

```
cd packages/reticulum
dart test
cd ../kestrel_core
dart test
```

`packages/reticulum` is published on pub.dev as [`reticulum`](https://pub.dev/packages/reticulum) for
anyone building on Reticulum in Dart or Flutter; its version follows the Python RNS release it
implements.

Bridge (Python 3.11+):

```
cd bridge
python -m unittest discover -s tests -t .
docker build -t kestrel-bridge .
```

Linux build dependencies: `clang cmake ninja-build pkg-config libgtk-3-dev libx11-dev libxi-dev libsecret-1-dev liblzma-dev`.

Conventional Commits are required (`feat(app):`, `fix(bridge):`, `docs:`, ...); changelogs and releases are
generated by release-please.

## License

MIT, see [LICENSE](LICENSE).
