# Redesign mockups

Mockups for the redesign (bottom tab bar, a LoRa tab, glass chrome, desktop rail). They are
a Claude Design canvas: `project/canvas.json` places the artboards on pages, each screen is
one `project/*.dc.html` file.

## Pages and screens

| Page | Files |
|---|---|
| Main (phone tabs) | `Main` (chat list), `Nodes` (announces: people, pages, propagation nodes), `Chat`, `Browser`, `Lora`, `Settings`, `TabBar` (imported by the tab screens: `active`, `unread`, `loraOn`) |
| New and planned | `ReactSheet` (reactions and message actions), `AttachSheet`, `LocationShare` (once or live), `PaperMessage`, `Call`, `NodesMap` |
| Chats | `NewChat`, `ChatSelect` (multi-select), `DeleteChat` (dialog), `ContactSheet`, `MessageSheet` |
| Settings | `Profile`, `Devices`, `AddDevice`, `JoinGroup`, `Network`, `PropNodes`, `Notifications`, `Appearance`, `About`, `UpdateDialog` |
| Browser and LoRa | `BrowserNodes`, `Bookmarks`, `LoraDevice` (BLE/USB scan), `LoraChannel` (presets, parameters, legal max), `LoraRegs` (dialog) |
| RRC rooms and bridge | `Rooms`, `Room`, `RoomJoin`, `BridgeSettings`, `BridgeSetup`. Rooms are first-class chats (Усі / Люди / Кімнати filter) and are joined directly from your address; bridge rooms from MeshChatX are a second source in the same list (plan: phase RRC) |
| Desktop | Chats: `Desktop`, `DesktopNewChat`, `DesktopContact`, `DesktopMuteMenu` (mute duration, anchored to the switch), `DesktopMessageMenu` (right click, at the pointer), `DesktopLocation`, `DesktopAttach` (the + menu), `DesktopVoice` (stub), `DesktopCall`. Rooms: `DesktopRoom`, `DesktopJoinRoom`. Sections: `DesktopNodes`, `DesktopBrowser`, `DesktopBrowserHistory`, `DesktopLora`, `DesktopLoraConnect`. Settings: `DesktopProfile`, `DesktopDevices`, `DesktopDeviceMenu` (device actions), `DesktopJoinGroup` (modal), `DesktopNetwork`, `DesktopIntervalMenu` (mail check interval), `DesktopNotifications`, `DesktopSettings` (appearance), `DesktopBridge`, `DesktopAbout` |
| Desktop parts | `DesktopRail`, `DesktopChatList`, `DesktopChatPane`, `DesktopSettingsNav`: imported by the desktop screens, edit once |
| Palette | `ThemeCompare` (all themes side by side), `Palette` (tune colours live) |

Back buttons, rows and tabs are prototype links between the files, so the canvas can play
the flows.

Stubs: a dashed outline (`.stub`) and a "Скоро" chip (`.chip-soon`) mark places for
planned features (voice, calls, photos and files, the LoRa node map, replies), so the layout
already has room for them.

## Colours

All colours live in `project/theme.css` as CSS variables (`--bg`, `--surface`, `--text`,
`--muted`, `--accent`, `--lora`, `--glass`, ...) under seven themes:

- `.t-kestrel`: warm graphite, cream text, rust accent `#D0643A`, slate-blue LoRa `#8FB3D1`
- `.t-light`: paper and ink, the same rust and slate a shade deeper
- `.t-dusk`: cool slate night, ochre accent, terracotta LoRa
- `.t-moss`: green-black, sage accent, amber LoRa
- `.t-graphite`: neutral black, lime accent, cyan LoRa
- `.t-ocean`: night navy, coral accent, sky-blue LoRa
- `.t-paper`: neutral white, ink-blue accent, rust LoRa

Every screen has a **Тема** tweak, so any screen can be viewed in
any theme. To try new colours:

1. Open the Palette page and change the colours in Tweaks. The sample chat, buttons,
   chips, switches and fields redraw at once, and a contrast table flags pairs under 4.5:1.
2. Copy the generated block on the right into `theme.css` in place of a theme (or as a new
   `.t-<name>` class, then add the name to the `theme` options of the screens).
3. Every screen using that theme follows.

The shared components (`.glass`, `.card`, `.row`, `.btn`, `.chip`, `.switch`, `.bubble`,
`.sheet`, `.dialog`, ...) are also in `theme.css`; change a shape there once, not per screen.

## Editing by hand

Each file is plain HTML. Layout is inline `style="..."`; colours should come from
`var(--...)`, not hex, so themes keep working. The `<script>` at the end of a file holds the
sample data (chats, messages, nodes). Keep the `<script src="./support.js">` line and the
`theme.css` link after it; `support.js` is provided by the canvas viewer.

## Design notes

- Glass only on floating chrome (tab bar, top bar, composer, sheets); content stays flat.
  Appearance has a "less transparency" switch for slow phones.
- No glow gradients. Type: Inter, monospace for addresses and Micron pages.
- Sample names and addresses are made up.
