import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // No grey title bar: the app fills the window and draws its own top edge
    // (WindowFrame in lib/desktop/window_frame.dart); the traffic lights stay.
    self.styleMask.insert(.fullSizeContentView)
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    // An empty unified toolbar makes the title bar taller, which lowers the
    // traffic lights into the top left corner of the side card instead of
    // its rounded edge (DesktopSideCard keeps a band free for them).
    self.toolbar = NSToolbar(identifier: "kestrel")
    self.toolbarStyle = .unified

    // Start about the size of a new Safari window: wide enough for the
    // desktop layout, not full screen.
    self.minSize = NSSize(width: 420, height: 560)
    if let screen = (self.screen ?? NSScreen.main)?.visibleFrame {
      let width = min(1280, (screen.width * 0.85).rounded())
      let height = min(860, (screen.height * 0.88).rounded())
      let frame = NSRect(
        x: screen.midX - width / 2,
        y: screen.midY - height / 2,
        width: width,
        height: height
      )
      self.setFrame(frame, display: true)
    }

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
