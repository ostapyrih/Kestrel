# Redesign checklist

Implementation of the mockups in [design/](design/) (Claude Design canvas). Plan row: **UI** in
[PLAN.md](PLAN.md). Each step is its own PR and leaves the app working; old screens are replaced,
not kept side by side.

Rules for every step:

- Colours come only from the theme tokens (`KestrelColors`), never hex in a screen.
- Every new string in `app/lib/l10n` (Ukrainian default, English fallback).
- Phone layout below 900 px, desktop (rail + panes) at 900 px and wider.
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
- [ ] Inter font bundled in the app (offline: no font download at runtime), monospace for
      addresses and Micron
- [x] Shared widgets, first set: glass surface (blur, solid with less transparency), section
      title, "Скоро" chip, stub outline, LoRa tag
- [ ] Shared widgets, rest (with the screens that need them): row, badge, avatar

## R1. Navigation shell

- [ ] Phone: bottom glass tab bar Чати / Вузли / Браузер / LoRa / Налаштування, unread badge
      on Чати, LoRa dot when a radio is connected; each tab keeps its own navigation stack
- [ ] Desktop: section rail (Ctrl+1…5) + list pane + content pane, replacing the current
      two-pane layout
- [ ] Notification taps and deep links open the right tab and chat

## R2. Chats

- [ ] Chat list: Усі / Люди / Кімнати filter, rows with avatar, last message, time, unread,
      LoRa tag, MeshChatX tag; multi-select and delete dialog
- [ ] Chat: bubbles in the new colours, status and route badges, day separators, glass top bar
      and composer, "+" button (attach sheet), mic button (stub)
- [ ] Message sheet / desktop context menu: copy, delivery details, delete; reactions row (stub
      until phase M)
- [ ] Contact sheet / desktop contact pane: address, copy, QR, rename, mute, delete
- [ ] New chat: address field, QR scan, recent announces
- [ ] Desktop: chat list pane + chat pane + contact aside

## R3. Nodes (new tab)

- [ ] Announce list with Люди / Сторінки / Вузли пошти filter, last heard, hops, LoRa tag
- [ ] Row actions: write, open page, use as mail node
- [ ] Map view as a stub (planned with 6b)

## R4. Browser

- [ ] Вузли / Закладки / Історія tabs, search
- [ ] Address bar, back, reload, bookmark, identify button ("Представлено") with the
      confirmation dialog
- [ ] Micron page in the theme colours (page colours still win where the page sets them)
- [ ] Desktop: node list pane + page

## R5. LoRa

- [ ] Status card (signal, channel load, battery), connect / disconnect
- [ ] Device scan (BLE / USB), channel presets and parameters, legal-limit dialog
- [ ] Desktop: LoRa section + connect page

## R6. Settings

- [ ] Hub in the new style; desktop settings nav pane
- [ ] Profile, Devices, Add device, Join group, Network, Mail via node, Notifications,
      Appearance, About, update dialog
- [ ] Bridge settings and setup

## R7. Rooms

- [ ] Rooms in the chat list (Кімнати filter) and the room screen in the new style (bridge
      rooms today)
- [ ] Join room sheet with "Напряму" as a stub until native RRC (phase RRC)
- [ ] Desktop: room pane with members aside

## R8. Stubs for planned features

- [ ] Attach sheet: photo, file, location, paper message, all "Скоро" except what exists
- [ ] Location share screen (stub until phase M)
- [ ] Call screen and voice message recorder (stub until phase V)
- [ ] Paper message (stub until the UI for the LXMF paper format is built)

## R9. Finish

- [ ] Remove the old screens and unused widgets
- [ ] Screenshots of the new look in the README
- [ ] Check on Android, iOS, Windows, macOS, Linux; slow-phone check with less transparency
