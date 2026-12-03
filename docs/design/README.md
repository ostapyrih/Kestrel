# Redesign mockups

Mockups for the redesign (bottom tab bar, a LoRa tab, glass chrome, desktop rail). They are
a Claude Design canvas: `project/canvas.json` places the artboards, each screen is one
`project/*.dc.html` file.

| File | Screen |
|---|---|
| `Main.dc.html` | Messages (chat list), phone |
| `Chat.dc.html` | Open chat, phone |
| `Browser.dc.html` | NomadNet browser, phone |
| `Lora.dc.html` | LoRa tab, phone |
| `Settings.dc.html` | Settings hub, phone |
| `TabBar.dc.html` | Bottom tab bar, imported by the phone screens (`active`, `unread`, `loraOn`) |
| `Desktop.dc.html` | Desktop: section rail, list, content |

Edit by hand: each file is plain HTML. Layout and colours are inline `style="..."`; the shared
glass look is the `.glass` rule in each file's `<helmet><style>`. The `<script>` at the end
of a file holds the sample data (chats, messages, settings rows). Keep the
`<script src="./support.js">` line; it is provided by the canvas viewer.

Design notes:

- Glass only on floating chrome (tab bar, top bar, composer, sheets); content stays flat.
- Palette from the kestrel's plumage: warm graphite ground `#151311`, cream text `#EDE6DC` /
  `#A39A8F`, rust accent `#D0643A` (light `#E58A5E`), slate blue for LoRa `#8FB3D1`, muted
  earth tones for avatars. No glow gradients. Type: Inter (monospace for addresses and Micron
  pages).
- Sample names and addresses are made up.
