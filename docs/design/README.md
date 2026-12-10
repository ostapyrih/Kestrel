# Redesign mockups

Mockups for the redesign (bottom tab bar, a LoRa tab, glass chrome, the desktop dock over rounded cards). They are
a Claude Design canvas: `project/canvas.json` places the artboards on pages, each screen is
one `project/*.dc.html` file.

## Pages and screens

| Page | Rows and files |
|---|---|
| Phone | Tabs: `Main` (chat list), `Nodes` (everything heard: people, pages, room hubs, mail nodes), `Chat`, `Browser`, `Lora`, `Settings`. Chats and rooms: `NewChat`, `ChatSelect`, `DeleteChat`, `ContactSheet`, `MessageSheet`, `ReactSheet`, `AttachSheet`, `ChatMedia` (photo, file and contact bubbles, waiting attachment), `PhotoViewer`, `ShareContact`, `VoiceRecord` (tweak `state`: holding / locked), `ChatNotice`, `LocationShare`, `PaperMessage`, `Call` (tweak `state`: talking / incoming / calling / lora / muted / ended), `Rooms`, `Room`, `RoomJoin`. Settings: `Profile`, `Devices`, `AddDevice`, `JoinGroup`, `Network`, `PropNodes`, `Notifications`, `Appearance`, `BridgeSettings`, `BridgeSetup`, `About`, `UpdateDialog`. Nodes, browser and LoRa: `NodesMap`, `BrowserNodes`, `Bookmarks`, `BrowserIdentify`, `LoraDevice`, `LoraChannel`, `LoraRegs` |
| Desktop | Chats and rooms: `Desktop`, `DesktopNewChat`, `DesktopContact`, `DesktopMessageMenu` (right click), `DesktopMuteMenu`, `DesktopLocation`, `DesktopAttach`, `DesktopVoice` (tweak `state`: holding / locked), `DesktopNotice`, `DesktopCall` (tweak `state` as `Call`), `DesktopRoom`, `DesktopJoinRoom`. Sections: `DesktopNodes` (list and the selected node), `DesktopBrowser`, `DesktopBrowserHistory`, `DesktopLora`, `DesktopLoraConnect`. Settings: `DesktopProfile`, `DesktopDevices`, `DesktopDeviceMenu` (tweak `device`: another device or this one, with "leave group"), `DesktopJoinGroup`, `DesktopNetwork`, `DesktopIntervalMenu`, `DesktopNotifications`, `DesktopSettings` (appearance), `DesktopBridge`, `DesktopAbout` |
| Components | Shared by the mockups and the app: `TabBar`, `TopBarNav`, `ChatTopBar`, `MessageBubble`, `Composer`, `ReactionBar`, `MenuCard`, `AttachTile`, `AddressField`, `StatusChips`, `VoiceMessage`, `VoiceRecordingBar`, `Notice`; lists: `SearchField`, `ListRow` (people, pages, mail nodes, hubs, browser nodes, bookmarks, history), `InfoRow` (label and value on a detail card). Desktop parts imported by the desktop screens (edit once): `SectionDock`, `DesktopChatList`, `DesktopChatPane`, `DesktopSettingsNav`, `DesktopListPane` (the 360 px list of Nodes and Browser) |
| Palette | `ThemeCompare` (all themes side by side), `Palette` (tune colours live) |

Screens of features not built yet (RRC rooms, paper messages, the node map, location) sit
in the row of their section like the rest; inside them a dashed outline and a "Скоро" chip
mark what is still a stub.

Back buttons, rows and tabs are prototype links between the files, so the canvas can play
the flows.

Stubs: a dashed outline (`.stub`) and a "Скоро" chip (`.chip-soon`) mark places for
planned features (location, paper messages, the LoRa node map), so the layout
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

## Viewing in a browser

From the repository root, run `python3 -m http.server 8000 --bind 127.0.0.1 --directory docs/design/project` and open <http://127.0.0.1:8000/>. The runtime loads shared components over HTTP.

## Editing by hand

Each file is plain HTML. Layout is inline `style="..."`; colours should come from
`var(--...)`, not hex, so themes keep working. The `<script>` at the end of a file holds the
sample data (chats, messages, nodes). Keep the scripts from `project/_runtime/` and the
`theme.css` link in the page header.

## Desktop shell

Every desktop screen is `<div class="screen desk">` with two rounded cards (`theme.css`): a
`.side-card` (362 px, the section's list) with the frosted `SectionDock` in a `.dock-slot` over
its bottom, and a `.main-card` with the content. There is no side rail or logo. Lists keep
their last row clear of the dock (76 px). App: `DesktopSideCard`, `DesktopMainCard`,
`SectionDock`.

## Design notes

- Glass only on floating chrome (tab bar, desktop dock, top bar, composer, sheets, the notice);
  content stays flat. Glass blurs everywhere it is drawn.
  Appearance has a "less transparency" switch for slow phones.
- No glow gradients. Type: Inter, monospace for addresses and Micron pages.
- Sample names and addresses are made up.
