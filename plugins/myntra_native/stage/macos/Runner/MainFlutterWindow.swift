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
    styleMask.insert(.fullSizeContentView)
    titlebarAppearsTransparent = true
    titleVisibility = .hidden
    NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
      guard let self, event.window === self else { return event }
      let height = self.contentView?.bounds.height ?? 0
      let x = event.locationInWindow.x
      let y = height - event.locationInWindow.y
      FileHandle.standardOutput.write(Data("monitor \(x) \(y) clicks \(event.clickCount)\n".utf8))
      guard y < 40, x < 100 || x >= 200, x > 80 else { return event }
      if event.clickCount == 2 {
        self.performZoom(nil)
      } else {
        self.performDrag(with: event)
      }
      return nil
    }
  }
}
