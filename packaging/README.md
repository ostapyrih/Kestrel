# Store packages

The GitHub release stays the main channel (APK/AAB, IPA, installers, DMG, AppImage, tar.gz). Store
packages are built from the same release bundles and are updated by the stores; a store install turns off
the app's own updater (`storeManaged` in `app/lib/platform.dart`).

| Store | App id / name | Files | Built by |
| --- | --- | --- | --- |
| Snap Store | `kestrel` | [`snap/snapcraft.yaml`](../snap/snapcraft.yaml) | `release-app.yml`, Linux job |
| Flatpak bundle | `com.ostapyrih.kestrel` | [`flatpak/com.ostapyrih.kestrel.yml`](flatpak/com.ostapyrih.kestrel.yml) | release asset `kestrel-<version>-linux-x86_64.flatpak` |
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

## Flatpak bundle

Kestrel is not on Flathub: Flathub does not accept AI-generated manifests or AI-prepared submissions,
and this project is developed with an AI assistant. Instead, the Linux job of `release-app.yml` builds a
single-file bundle, `kestrel-<version>-linux-x86_64.flatpak`, from the release bundle directory with
`flatpak/com.ostapyrih.kestrel.yml` (its archive source swapped for the local directory) and the
[shared-modules](https://github.com/flathub/shared-modules). The bundle names Flathub as its runtime repo,
so `flatpak install --user <file>` fetches the GNOME runtime from there. Inside the sandbox the app's own
updater is off (`FLATPAK_ID`); users update by installing the next release's bundle.

## Microsoft Store

The Windows job builds an unsigned MSIX (`dart run msix:create --store`); the Store signs it. It is a
workflow artifact (`store-windows-msix`), not a release asset. Submit it in Partner Center: the app,
*Start your submission*, *Packages*, upload `kestrel-<version>-windows-x64-store.msix`. The identity in
`msix_config` must match *Product identity* in Partner Center; `publisher_display_name` must match the
account's publisher display name.
