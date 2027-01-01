import AppKit
let name = "myntra_stage"
func say(_ s: String) { print("[bar] \(s)"); fflush(stdout) }
func frame() -> CGRect {
  let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
  for w in l where w[kCGWindowOwnerName as String] as? String == name {
    return CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! CFDictionary)!
  }
  return .zero
}
func post(_ t: CGEventType, _ x: CGFloat, _ y: CGFloat, _ clicks: Int64 = 1) {
  let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)!
  e.setIntegerValueField(.mouseEventClickState, value: clicks); e.post(tap: .cghidEventTap); usleep(30000)
}
func click(_ x: CGFloat, _ y: CGFloat, _ n: Int64 = 1) { post(.mouseMoved, x, y); usleep(150000); for i in 1...n { post(.leftMouseDown, x, y, i); post(.leftMouseUp, x, y, i) }; usleep(700000) }
func drag(_ x: CGFloat, _ y: CGFloat) { post(.mouseMoved, x, y); usleep(150000); post(.leftMouseDown, x, y); usleep(80000); for i in 1...10 { post(.leftMouseDragged, x + CGFloat(i) * 10, y + CGFloat(i) * 8) }; post(.leftMouseUp, x + 100, y + 80); usleep(500000) }
for _ in 0..<100 where frame() == .zero { usleep(100000) }
sleep(2)
NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.link2theworld.myntra.stage").first?.activate(); sleep(1)
var f = frame(); say("frame \(f)")
for y in [CGFloat(10), 35] {
  let a = frame(); drag(a.minX + 400, a.minY + y); let b = frame()
  say("drag at \(y) moved by \(b.minX - a.minX),\(b.minY - a.minY)")
}
for y in [CGFloat(10), 35] { f = frame(); click(f.minX + 150, f.minY + y); say("clicked hole at \(y) moved \(frame().minX - f.minX)") }
for y in [CGFloat(10), 35] {
  let a = frame(); click(a.minX + 400, a.minY + y, 2); let b = frame(); say("double click at \(y): \(a.size) to \(b.size)")
  click(b.minX + 400, b.minY + y, 2); say("and back to \(frame().size)")
}
f = frame(); click(f.minX + 400, f.minY + 200); say("clicked body")
