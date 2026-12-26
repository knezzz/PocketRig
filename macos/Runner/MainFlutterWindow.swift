import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(NSRect(x: windowFrame.minX, y: windowFrame.minY, width: 1280, height: 800), display: true)
    self.minSize = NSSize(width: 380, height: 560)
    self.title = "PocketRig"

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Tell the app when this window is the key one: another app in front stops its animations.
    let channel = FlutterMethodChannel(name: "dev.pocketrig/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      NotificationCenter.default.addObserver(forName: name, object: self, queue: .main) { [weak self] _ in
        channel.invokeMethod("active", arguments: self?.isKeyWindow ?? true)
      }
    }

    super.awakeFromNib()
  }
}
