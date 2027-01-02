import Foundation
import SystemConfiguration

func say(_ value: [String: Any]) {
  let data = try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
  FileHandle.standardOutput.write(data + Data("\n".utf8))
}

func read() -> [String: Any] {
  let all = SCDynamicStoreCopyProxies(nil) as? [String: Any] ?? [:]
  let manual = all["HTTPEnable"] as? Int == 1 || all["HTTPSEnable"] as? Int == 1
  let script = all["ProxyAutoConfigEnable"] as? Int == 1
  let ports =
    "\(all["HTTPProxy"] ?? "")\(all["HTTPPort"].map { ":\($0)" } ?? "") "
    + "\(all["HTTPSProxy"] ?? "")\(all["HTTPSPort"].map { ":\($0)" } ?? "")"
  let parts = [manual ? ports : "", script ? "\(all["ProxyAutoConfigURLString"] ?? "")" : ""]
  return ["on": manual || script, "detail": parts.filter { !$0.isEmpty }.joined(separator: " ")]
}

func watch() {
  say(read())
  let changed: SCDynamicStoreCallBack = { _, _, _ in say(read()) }
  let store = SCDynamicStoreCreate(nil, "leak-rig" as CFString, changed, nil)!
  SCDynamicStoreSetNotificationKeys(store, ["State:/Network/Global/Proxies"] as CFArray, nil)
  CFRunLoopAddSource(
    CFRunLoopGetCurrent(), SCDynamicStoreCreateRunLoopSource(nil, store, 0), .defaultMode)
  CFRunLoopRun()
}

func ask(_ url: String) {
  var number = 0
  while true {
    number += 1
    let settings = URLSessionConfiguration.ephemeral
    settings.timeoutIntervalForRequest = 3
    settings.requestCachePolicy = .reloadIgnoringLocalCacheData
    let session = URLSession(configuration: settings)
    let done = DispatchSemaphore(value: 0)
    var answer: Any = NSNull()
    session.dataTask(with: URL(string: url + String(number))!) { data, response, _ in
      if (response as? HTTPURLResponse)?.statusCode == 200, let data {
        answer = String(decoding: data, as: UTF8.self)
      }
      done.signal()
    }.resume()
    done.wait()
    session.invalidateAndCancel()
    say(["answer": answer])
    usleep(100_000)
  }
}

switch CommandLine.arguments[1] {
case "watch": watch()
case "ask": ask(CommandLine.arguments[2])
default: exit(64)
}
