import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let controller = FlutterViewController()
    // This takes the size of the view along, which is none yet.
    let size = frame.size
    contentViewController = controller
    setFrame(NSRect(origin: frame.origin, size: size), display: false)
    RegisterGeneratedPlugins(registry: controller)
    _ = Program.native?.attach_window(
      Unmanaged.passUnretained(self).toOpaque(),
      Unmanaged.passUnretained(controller.view).toOpaque())
    // It starts by itself only when the window shows, which waits for a picture here.
    controller.engine.run(withEntrypoint: nil)
    super.awakeFromNib()
  }
}
