# Redesign checklist

Implementation of the mockups in [design/](design/) (Claude Design canvas). Plan row: **UI** in
[PLAN.md](PLAN.md). Each step is its own PR and leaves the app working; old screens are replaced,
not kept side by side. Settings come right after the navigation shell (owner decision
2026-12-03): they hold Appearance and are the simplest screens to settle the new look on.
The Nodes tab comes after Browser and LoRa, right before Rooms (owner decision 2026-12-03).

Rules for every step:

- Colours come only from the theme tokens (`KestrelColors`), never hex in a screen.
- Every new string in `app/lib/l10n` (Ukrainian default, English fallback).
- Phone layout below 900 px, desktop (side card + panes, section dock on the card) at 900 px and wider.
- Planned features are drawn as stubs: dashed outline + "Скоро" chip, not hidden.
- Widget tests for new behaviour; existing tests keep passing.

## R0. Foundation

- [x] Theme tokens: `KestrelColors` theme extension with the `theme.css` variables (bg, surface,
      surface-2, line, text, muted, accent, accent-text, accent-soft, on-accent, lora, lora-soft,
      danger, bubble-in, bubble-out, field, glass, glass-line, glass-hi, shadow, scrim)
- [x] Seven themes: Боривітер (default), Світла, Сутінки, Мох, Графіт, Океан, Папір
- [x] `ThemeData` built from the tokens (colour scheme, app bar, cards, list tiles, inputs,
      buttons, switches, chips, dialogs, bottom sheets, snack bars)
- [x] Appearance settings, stored per device: theme, "like the system" (light theme by day,
      the chosen dark theme at night), less transparency, compact lists
- [x] Appearance page in Settings with theme previews
- [x] Contrast test: text and muted on bg/surface, on-accent on accent at least 4.5:1
- [x] Inter font bundled in the app (offline: no font download at runtime), JetBrains Mono
      for addresses and Micron
- [x] Shared widgets: glass surface (blur, solid with less transparency), section title,
      "Скоро" chip, stub outline, LoRa tag, row, count badge, avatar
- [x] Every glass surface blurs. Chrome on the plain page background (bars above a list, the
      composer, status chips) passes `shareBackdrop` and shares one backdrop copy per
      scaffold; every other surface makes its own copy. Surfaces inside a surface reuse its copy
      and lay its tint under their own (Impeller only; `GlassSurface.floating` for overlays built
      inside a surface).

## R1. Navigation shell

- [x] Phone: bottom glass tab bar Чати / Вузли / Браузер / LoRa / Налаштування, unread badge
      on Чати, LoRa dot when a radio is connected; each tab keeps its state, pages opened from
      a tab cover the tab bar (as in the mockups)
- [x] Desktop: no side rail or logo; each section's left column is a rounded side card
      (`DesktopSideCard`), the content beside it a matching card (`DesktopMainCard`), with a frosted icon dock floating over its bottom (Ctrl+1…5, ⌘ on
      macOS); sections keep their own list + content panes (chats: list + chat)
- [x] Notification taps open the Chats section and the chat
- [x] Nodes section as a placeholder until R6; Pages and Settings buttons leave the chat list
      (they are sections now)

## R2. Settings

- [x] Hub in the new style (profile card, grouped cards); desktop: areas pane + page
- [x] Pages on cards: Profile, My devices, Network (server, LoRa, mail via node),
      Notifications, Appearance, Bridge (+ vault)
- [x] About Kestrel (version, updates and tray on desktop, update channels on phones,
      licences); replaces the desktop-only "App" page
- [x] Inner pages in cards too: Add device, Add group device, Join group, Bridge setup, the
      mail node list, the update dialog notes; outlined input borders and square QR boxes gone

## R3. Chats

- [x] Chat list: Усі / Люди / Кімнати filter, search, rows with avatar, last message, time, unread,
      LoRa tag, MeshChatX tag; server / LoRa / devices chips; multi-select and delete dialog.
      Кімнати explains that rooms come with R7 (bridge rooms stay one tap away)
- [x] Chat: bubbles in the new colours, status and route line, day chips, glass top bar
      and composer, "+" button (attach sheet), mic and call buttons; replies and forwarding
- [x] Message sheet / desktop context menu: copy text and hash, delivery facts and log;
      reactions row and picker (phase M)
- [x] Contact sheet / desktop contact pane: address, copy, QR, rename, mute, delete;
      paper message
- [x] New chat: address field, paste, QR scan (phones, macOS), heard nearby with hops
- [x] Desktop: chat list pane + chat pane + contact pane (from 1240 px)

## R4. Browser

- [x] Вузли / Закладки / Історія tabs, search
- [x] Address bar, back, reload, bookmark, identify button ("Представлено") with the
      confirmation dialog
- [x] Micron page in the theme colours (page colours still win where the page sets them)
- [x] Desktop: node list pane + page
- [x] LoRa tag on nodes heard over LoRa (synced between devices)

## R5. LoRa

- [x] Status card (signal, channel load, battery), connect / disconnect
- [x] Device scan (BLE / USB), channel presets and parameters, legal-limit dialog
- [x] Desktop: LoRa section + connect page

## R6. Nodes (new tab)

- [x] Announce list (table `heard`, every copy of every announce) with Усі / Люди / Сторінки /
      Кімнати / Пошта filter, search, last heard, hops, LoRa tag (synced, op `heard.lora`)
- [x] Row actions: write, open page, mail nodes; desktop detail card with the LoRa signal and
      "copy address"; RRC hubs say "later" until R7
- [ ] Map view: left out until node positions exist (6b); the fake grid on the LoRa tab was
      removed, the LoRa tab lists who was heard over a radio (this device's or a sibling's)

## R7. Rooms

- [ ] Rooms in the chat list (Кімнати filter) and the room screen in the new style (bridge
      rooms today)
- [ ] Join room sheet with "Напряму" as a stub until native RRC (phase RRC)
- [ ] Desktop: room pane with members aside

## R8. Stubs for planned features

- [x] Attach sheet: camera and gallery (one photo tile without a camera), file, contact, location, paper message
- [x] Location share screen (phone page with a sheet, desktop dialog; send once or live)
- [x] Voice messages: hold-to-record with slide to cancel and lock, inline player in the bubble
- [x] Call screen (phase V; system call screen on phones)
- [x] Paper message: write a QR code, copy or share it; read one by scanning or pasting

## R9. Finish

- [ ] Remove the old screens and unused widgets
- [x] Screenshots of the new look in the README (`test/screenshots_test.dart`, also used by the AltStore source)
- [ ] Check on Android, iOS, Windows, macOS, Linux; slow-phone check with less transparency
