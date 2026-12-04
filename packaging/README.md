# Store packages

The GitHub release stays the main channel (APK/AAB, IPA, installers, DMG, AppImage, tar.gz). Store
packages are built from the same release bundles and are updated by the stores; a store install turns off
the app's own updater (`storeManaged` in `app/lib/platform.dart`).

| Store | App id / name | Files | Built by |
| --- | --- | --- | --- |
| Snap Store | `kestrel` | [`snap/snapcraft.yaml`](../snap/snapcraft.yaml) | `release-app.yml`, Linux job |
| Flathub | `com.ostapyrih.kestrel` | [`flatpak/com.ostapyrih.kestrel.yml`](flatpak/com.ostapyrih.kestrel.yml) | Flathub, from the release tar.gz |
| Microsoft Store | Kestrel Messenger (`26883apaukraine.KestrelMessenger`) | `msix_config` in [`app/pubspec.yaml`](../app/pubspec.yaml) | `release-app.yml`, Windows job (artifact `store-windows-msix`) |

The Linux bundle of every release carries `share/` with the desktop entry, the AppStream metainfo (with
that release added) and the icon, from [`linux/`](linux). CI validates both files.

## Snap Store

One-time, on a Linux machine with snapcraft (`sudo snap install snapcraft --classic`):

```
snapcraft login
snapcraft register kestrel
snapcraft export-login --snaps=kestrel --channels=stable,candidate,beta,edge --acls=package_access,package_push,package_update,package_release -
```

Put the printed credentials into the repository secret `SNAPCRAFT_STORE_CREDENTIALS`. From then on
every app release uploads the snap to `stable`. Without the secret the snap is built but not uploaded.

A USB RNode needs serial access, which strict snaps do not get automatically:
`sudo snap connect kestrel:raw-usb`. The identity key lives in the system keyring through
`password-manager-service`; if it is not connected automatically:
`sudo snap connect kestrel:password-manager-service`. Both can be requested as auto-connections on the
Snap Store forum once the snap is published.

## Flathub

Flathub builds from its own repository (`flathub/com.ostapyrih.kestrel`), created from a pull request to
[flathub/flathub](https://github.com/flathub/flathub) (base branch `new-pr`) with
`com.ostapyrih.kestrel.yml` and the `shared-modules` submodule. Before submitting, replace `VERSION` and
`SHA256` with a release whose tar.gz has `share/` (1.0.2 or later). After that, the Flathub bot opens an
update pull request for each new release (`x-checker-data`); merging it publishes the update.

Optional verified badge: Flathub asks for a token at
`https://ostapyrih.com/.well-known/org.flathub.VerifiedApps.txt`.

## Microsoft Store

The Windows job builds an unsigned MSIX (`dart run msix:create --store`); the Store signs it. It is a
workflow artifact (`store-windows-msix`), not a release asset. Submit it in Partner Center: the app,
*Start your submission*, *Packages*, upload `kestrel-<version>-windows-x64-store.msix`. The identity in
`msix_config` must match *Product identity* in Partner Center; `publisher_display_name` must match the
account's publisher display name.
