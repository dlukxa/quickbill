import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    let launchBg = NSColor(red: 10.0 / 255.0, green: 17.0 / 255.0, blue: 33.0 / 255.0, alpha: 1.0)
    self.backgroundColor = launchBg
    flutterViewController.backgroundColor = launchBg
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
