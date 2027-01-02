// watch <file>: writes every change of the screen to <file> until it is ended.
// The file starts with a width and a height; each frame is a time on the
// clock that runs while the Mac is awake, then every fourth pixel of every
// fourth row.
import CoreMedia
import Foundation
import ScreenCaptureKit

let step = 4

final class Watcher: NSObject, SCStreamOutput {
  let file: FileHandle
  var started = false
  let toSeconds: Double

  init(file: FileHandle) {
    self.file = file
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    toSeconds = Double(base.numer) / Double(base.denom) / 1e9
  }

  func stream(
    _ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType
  ) {
    guard
      let notes = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
        as? [[SCStreamFrameInfo: Any]],
      let status = notes.first?[.status] as? Int,
      status == SCFrameStatus.complete.rawValue,
      let shown = notes.first?[.displayTime] as? UInt64,
      let image = buffer.imageBuffer
    else { return }
    CVPixelBufferLockBaseAddress(image, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
    let width = CVPixelBufferGetWidth(image) / step
    let height = CVPixelBufferGetHeight(image) / step
    let stride = CVPixelBufferGetBytesPerRow(image)
    let base = CVPixelBufferGetBaseAddress(image)!
    var pixels = [UInt32](repeating: 0, count: width * height)
    for y in 0..<height {
      let row = (base + y * step * stride).assumingMemoryBound(to: UInt32.self)
      for x in 0..<width { pixels[y * width + x] = row[x * step] }
    }
    var data = Data()
    if !started {
      started = true
      for side in [UInt32(width), UInt32(height)] {
        withUnsafeBytes(of: side) { data.append(contentsOf: $0) }
      }
    }
    withUnsafeBytes(of: Double(shown) * toSeconds) { data.append(contentsOf: $0) }
    pixels.withUnsafeBytes { data.append(contentsOf: $0) }
    file.write(data)
  }
}

let path = CommandLine.arguments[1]
FileManager.default.createFile(atPath: path, contents: nil)
let watcher = Watcher(file: FileHandle(forWritingAtPath: path)!)
let content = try await SCShareableContent.excludingDesktopWindows(
  false, onScreenWindowsOnly: true)
let display = content.displays[0]
let settings = SCStreamConfiguration()
settings.width = display.width
settings.height = display.height
settings.minimumFrameInterval = CMTime(value: 1, timescale: 120)
settings.pixelFormat = kCVPixelFormatType_32BGRA
settings.showsCursor = false
let stream = SCStream(
  filter: SCContentFilter(display: display, excludingWindows: []),
  configuration: settings, delegate: nil)
try stream.addStreamOutput(
  watcher, type: .screen, sampleHandlerQueue: DispatchQueue(label: "frames"))
try await withCheckedThrowingContinuation { (started: CheckedContinuation<Void, Error>) in
  stream.startCapture { error in
    if let error { started.resume(throwing: error) } else { started.resume() }
  }
}
print("watching", terminator: "\n")
fflush(stdout)
while true { try await Task.sleep(nanoseconds: 1_000_000_000) }
