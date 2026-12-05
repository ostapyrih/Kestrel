# Kestrel privacy policy

Effective 5 December 2026.

Kestrel is an open-source messenger for the Reticulum network. It has no accounts, no analytics,
no advertising and no tracking. The developer runs no server that collects or stores your data.

## What stays on your device

Your identity key, contacts, messages, groups and settings are stored only on your device.
The identity key is kept in the system keychain or keyring. Uninstalling the app deletes the data.
If you link your own devices into a device group, they sync this data directly with each other,
end-to-end encrypted.

## What goes over the network

- **Messages.** Messages are end-to-end encrypted with LXMF and sent over Reticulum, through the
  nodes you connect to (by default the public entry point `rns.ostapyrih.com:4242`), over LoRa radio,
  or over your local network. Nodes that relay messages see encrypted packets and Reticulum addresses,
  not message content. Messages waiting for an offline recipient may be held, encrypted, on a
  propagation node until they are delivered.
- **Announces.** Like every Reticulum client, Kestrel announces your Reticulum address and the display
  name you choose, so other people can reach you. Do not put anything in the display name that you
  do not want to be public.
- **Update checks.** Desktop versions installed outside an app store check
  `api.github.com` for new releases. GitHub may see your IP address
  ([GitHub privacy statement](https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement)).
  You can turn this off in Settings. Store installs leave updates to the store.

## Permissions

- **Bluetooth and USB serial** are used only to talk to an RNode LoRa radio you connect.
- **Location (iOS)** is used only to keep the app running in the background while an RNode is
  connected. Your location is not read, stored or sent anywhere.
- **Notifications** are shown on the device only. No push service is used.
- **Camera** is used only to scan QR codes for contacts and device pairing.

## Children

Kestrel is not directed at children and collects no data from anyone.

## Changes and contact

Changes to this policy are published in this file in the
[Kestrel repository](https://github.com/ostapyrih/Kestrel).
For questions, open an issue there or send an LXMF message to `d2463edc3bd4f25b408612f7f5ecb914`.
