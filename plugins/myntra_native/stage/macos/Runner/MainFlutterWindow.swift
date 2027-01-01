import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let controller = FlutterViewController()
    let windowFrame = frame
    contentViewController = controller
    setFrame(windowFrame, display: true)
    RegisterGeneratedPlugins(registry: controller)
    _ = Program.native?.attach_window(
      Unmanaged.passUnretained(self).toOpaque(),
      Unmanaged.passUnretained(controller.view).toOpaque())
    super.awakeFromNib()
  }
}
