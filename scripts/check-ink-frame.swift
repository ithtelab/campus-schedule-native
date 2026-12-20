// A booted simulator can still be showing the solid launch screen. Look for
// contrast inside the app, ignoring the status bar and the home indicator.
import CoreGraphics
import Foundation
import ImageIO

guard CommandLine.arguments.count == 2,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
      let context = CGContext(data: nil, width: 64, height: 128, bitsPerComponent: 8,
                              bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(),
                              bitmapInfo: CGImageAlphaInfo.none.rawValue),
      let data = context.data else { exit(1) }
context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 128))
let content = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self) + 16 * 64,
                                  count: 96 * 64)
let minimum = Int(content.min() ?? 0)
let maximum = Int(content.max() ?? 0)
if maximum - minimum < 24 { exit(1) }
