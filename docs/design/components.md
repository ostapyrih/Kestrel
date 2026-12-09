# Shared components

The mockups in `docs/design/project` and the app share one component library.
Every component below exists twice under the same name:

- a mockup component, `docs/design/project/<Name>.dc.html`, imported by the mockup
  screens with `<dc-import name="<Name>" …>` and shown on the canvas page "Компоненти";
- a Flutter widget of the same name in `app/lib/theme/kestrel_widgets.dart`, used by the app screens.

**Rule:** change a component in both places in the same PR. A screen never re-draws a
component inline; it imports the mockup component or uses the widget.

| Component | Mockup props | Widget | Used by |
|---|---|---|---|
| `TopBarNav` | `heading`, `back`, `backLabel`, `count`, `soon`, `action` | `TopBarNav(title, actions)` | settings pages, new chat, appearance, devices, nodes, LoRa, rooms, bridge scan |
| `ChatTopBar` | `nameText`, `sub`, `desktop`, `back`, `contact`, `call` | `ChatTopBar(title, subtitle, badge, onTitle, actions, desktop)` | chat (phone + desktop pane), contact sheet backdrop |
| `MessageBubble` | `text`, `out`, `time`, `state`, `failed`, `route`, `desktop`, `reactions` | `MessageBubble(message, …)` (in `screens/chat_screen.dart`) | chat, desktop chat pane |
| `Composer` | `desktop`, `attach`, `voice` | `Composer(controller, focusNode, onSend, onAttach, onKey, desktop)` | chat |
| `ReactionBar` | `picked` | `ReactionBar(picked, onPick)` | message menu (phone + desktop) |
| `MenuCard` | `items: [{label, icon, keys, soon, danger}]`, `w` | `MenuCard(items: [MenuCardItem(…)], width)` | message menu, desktop attach menu |
| `AttachTile` | `label`, `icon`, `main`, `soon` | `AttachTile(icon, label, main, soon, onTap)` | phone attach sheet |
| `AddressField` | `address`, `label`, `desktop` | `AddressField(address, onCopy, label, desktop)` | contact sheet, desktop contact pane |
| `VoiceMessage` | `out`, `playing`, `progress`, `seconds` | `VoiceMessage(file, out)` (in `screens/voice_message.dart`) | voice bubbles, phone + desktop chat |
| `VoiceRecordingBar` | `desktop`, `locked`, `time`, `w` | `VoiceRecordingBar(controller)` (in `screens/voice_record_widgets.dart`) | composer while recording |
| `Notice` | `text`, `error` | `NoticeHost` + `showNotice` (in `theme/notices.dart`) | errors and confirmations app-wide |
| `SectionDock` | `active`, `lora` | `SectionDock(selected, onSelect)` (in `screens/home_shell.dart`) | every desktop section |
| `StatusChips` | `server` (online / connecting / offline), `lora`, `devices` | `StatusChips()` (in `screens/chats_screen.dart`) | chat list on phone and desktop |

`MessageBubble`, `StatusChips`, `VoiceMessage`, `VoiceRecordingBar` and `SectionDock` live next to their screens because they read app state;
everything else is model-free and lives in the theme library.
