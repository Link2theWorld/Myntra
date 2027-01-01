import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let controller = FlutterViewController()
    contentViewController = controller
    // Small enough to be moved about on the screen of a runner.
    setContentSize(NSSize(width: 700, height: 450))
    center()
    RegisterGeneratedPlugins(registry: controller)
    _ = Program.native?.attach_window(
      Unmanaged.passUnretained(self).toOpaque(),
      Unmanaged.passUnretained(controller.view).toOpaque())
    super.awakeFromNib()
  }
}
