import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var desktopUpdater: DesktopUpdater?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    minSize = NSSize(width: 440, height: 420)
    setFrame(windowFrame, display: true)
    setFrameAutosaveName("OwnNotesMainWindow")

    RegisterGeneratedPlugins(registry: flutterViewController)
    desktopUpdater = DesktopUpdater(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}
