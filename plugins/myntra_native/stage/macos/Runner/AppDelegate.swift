import Cocoa
import FlutterMacOS

@main
enum Program {
  static let native = openNative()

  static func main() {
    guard let native else {
      FileHandle.standardError.write(Data("the installation is not whole\n".utf8))
      exit(70)
    }
    let code = native.early()
    guard code == -1 else {
      exit(code)
    }
    exit(NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv))
  }

  private static func openNative() -> MyntraNativeTable? {
    guard
      let frameworks = Bundle.main.privateFrameworksPath,
      let library = dlopen("\(frameworks)/\(MYNTRA_NATIVE_MAC_LIBRARY)", RTLD_NOW | RTLD_LOCAL),
      let symbol = dlsym(library, MYNTRA_NATIVE_TABLE)
    else {
      return nil
    }
    let table = unsafeBitCast(symbol, to: MyntraNativeTableFunction.self)
    return table(MYNTRA_NATIVE_VERSION, "stage")?.pointee
  }
}

class AppDelegate: FlutterAppDelegate {
  override func applicationWillFinishLaunching(_ notification: Notification) {
    Program.native?.app_will_launch()
    super.applicationWillFinishLaunching(notification)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(
    _ sender: NSApplication
  ) -> Bool {
    return false
  }

  override func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows flag: Bool
  ) -> Bool {
    Program.native?.reopen()
    return false
  }

  override func applicationShouldTerminate(
    _ sender: NSApplication
  ) -> NSApplication.TerminateReply {
    let event = NSAppleEventManager.shared().currentAppleEvent
    let reason = event?.attributeDescriptor(forKeyword: kAEQuitReason)?.enumCodeValue ?? 0
    return Program.native?.quit_asked(Int32(bitPattern: reason)) == 1
      ? .terminateLater : .terminateNow
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
