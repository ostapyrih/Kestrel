# Microsoft Store listing

Text for the Partner Center *Store listings* page, one section per language.
Keep it in step with `packaging/linux/com.ostapyrih.kestrel.metainfo.xml`.

Common to both languages:

- **Privacy policy URL:** https://github.com/ostapyrih/Kestrel/blob/main/PRIVACY.md
- **Website:** https://github.com/ostapyrih/Kestrel
- **Support contact info:** https://github.com/ostapyrih/Kestrel/issues
- **Copyright and trademark info:** © 2026 Ostap Pyrih. MIT License.
- **Developed by:** Ostap Pyrih
- **Short title:** Kestrel. **Voice title** and **Additional license terms:** leave empty.
- **Screenshots:** `screenshots/<lang>/`, desktop 1920×1200, rendered from showcase data with
  `KESTREL_SCREENSHOTS=1 flutter test test/screenshots_test.dart --plain-name "store screenshot"`
  (in `app/`, written to `app/build/store-screenshots/<lang>/`). Desktop only, no Xbox.
- **Store logos:** `images/`: 9:16 poster 1440×2160 and 1:1 box art 2160×2160 (the icon's gradient
  and bird, "Kestrel Messenger" on the poster); tile icons 300/150/71 are the app icon scaled.
  Rebuild with `python tools/store/make_logos.py`.

---

## English (United States)

**Product name:** Kestrel Messenger

**Short description** (270 characters or fewer):

> Private messenger for the Reticulum mesh network. No accounts, no phone numbers, no central servers. Messages are end-to-end encrypted and travel over the internet or over a LoRa radio when there is no internet at all.

**Description:**

> Kestrel is a messenger for Reticulum, the cryptographic mesh network, and its messaging protocol LXMF. There are no accounts, phone numbers or central servers: your address is a key that lives on your device, and every message is end-to-end encrypted.
>
> Messages travel over whatever link is available: the internet, or a LoRa radio (an RNode) when there is no internet at all. Kestrel talks to other Reticulum apps such as Sideband, MeshChatX and NomadNet.
>
> Kestrel is free and open source (MIT). It has no ads, no analytics and no tracking.

**What's new in this version:**

> First release in the Microsoft Store.

**Product features** (one per line):

> End-to-end encrypted chats with delivery receipts, images and files
> No accounts or phone numbers: your address is a key on your device
> Works over the internet, the local network or a LoRa radio (RNode over USB)
> Messages wait on a propagation node while you are offline
> Your phone and computers share one address and sync their chats
> A browser for NomadNet pages
> A list of the nodes heard on the network
> Compatible with Sideband, MeshChatX and NomadNet
> Free and open source, no ads and no tracking

**Search terms** (up to 7):

> Reticulum, LXMF, mesh, LoRa, encrypted messenger, off-grid, NomadNet

---

## Ukrainian (Ukraine)

**Product name:** Kestrel Messenger

**Short description:**

> Приватний месенджер для mesh-мережі Reticulum. Без акаунтів, номерів телефону і центральних серверів. Повідомлення наскрізно зашифровані й ідуть через інтернет або через LoRa-радіо, коли інтернету немає зовсім.

**Description:**

> Kestrel — месенджер для Reticulum, криптографічної mesh-мережі, і її протоколу повідомлень LXMF. Тут немає акаунтів, номерів телефону чи центральних серверів: ваша адреса — це ключ, який живе на вашому пристрої, а кожне повідомлення наскрізно зашифроване.
>
> Повідомлення йдуть будь-яким доступним каналом: через інтернет або через LoRa-радіо (RNode), коли інтернету немає зовсім. Kestrel спілкується з іншими застосунками Reticulum: Sideband, MeshChatX і NomadNet.
>
> Kestrel безкоштовний і з відкритим кодом (MIT). Без реклами, аналітики й стеження.

**What's new in this version:**

> Перший реліз у Microsoft Store.

**Product features:**

> Наскрізно зашифровані чати зі звітами про доставку, фото й файлами
> Без акаунтів і номерів телефону: ваша адреса — ключ на вашому пристрої
> Працює через інтернет, локальну мережу або LoRa-радіо (RNode через USB)
> Повідомлення чекають на propagation-вузлі, поки ви офлайн
> Телефон і комп'ютери мають одну адресу й синхронізують чати
> Браузер сторінок NomadNet
> Список вузлів, почутих у мережі
> Сумісний із Sideband, MeshChatX і NomadNet
> Безкоштовний, з відкритим кодом, без реклами й стеження

**Search terms:**

> Reticulum, LXMF, mesh, LoRa, зашифрований месенджер, офлайн, NomadNet

---

## Submission options

**Restricted capabilities — why runFullTrust:**

> Kestrel Messenger is a Win32 desktop application built with Flutter and packaged as MSIX (desktop bridge). runFullTrust is required for any packaged Win32 desktop app; the app has no UWP equivalent and runs as a regular desktop process.
>
> The full-trust process is used for:
> - TCP connections to Reticulum network nodes (by default the public node rns.ostapyrih.com:4242) and local-network peer discovery;
> - USB serial (COM port) access to RNode LoRa radios through the Win32 serial API, so messages can be sent without internet;
> - storing the user's identity key in Windows Credential Manager;
> - a local SQLite database for messages and contacts in the user's app data folder;
> - a system tray icon (the app keeps receiving messages when its window is closed) and toast notifications with a COM activator.
>
> The app does not install drivers or services, does not modify system settings, and does not update itself: the in-app updater is disabled in the Store build. The source code is public: https://github.com/ostapyrih/Kestrel

**Notes for certification:**

> No account or sign-in is needed. On first launch the app creates a local identity (a cryptographic key) and connects to the public Reticulum node rns.ostapyrih.com:4242 over the internet. To test messaging, start a new chat with the developer's address d2463edc3bd4f25b408612f7f5ecb914, or open the Nodes and Browser tabs to see network activity. LoRa features need an RNode radio connected over USB and can be skipped.
