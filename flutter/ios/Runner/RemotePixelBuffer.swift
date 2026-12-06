import Foundation
import CoreVideo

final class RemotePixelBuffer {
  private var pool: CVPixelBufferPool?
  private var size = (width: 0, height: 0)

  func copy(_ pixels: UnsafeRawPointer, length: Int, width: Int, height: Int,
            stride: Int) -> CVPixelBuffer? {
    guard width > 0, height > 0, width <= 16384, height <= 16384,
          stride >= width * 4, stride <= Int.max / height,
          length >= stride * height else { return nil }
    if pool == nil || size.width != width || size.height != height {
      let attributes: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        kCVPixelBufferMetalCompatibilityKey as String: true,
      ]
      var created: CVPixelBufferPool?
      guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &created) == kCVReturnSuccess,
            let created = created else { return nil }
      pool = created
      size = (width, height)
    }
    guard let pool = pool else { return nil }
    var allocated: CVPixelBuffer?
    let limit = [kCVPixelBufferPoolAllocationThresholdKey as String: 3] as CFDictionary
    guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, limit, &allocated) == kCVReturnSuccess,
          let buffer = allocated,
          CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let destination = CVPixelBufferGetBaseAddress(buffer) else { return nil }
    let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
    guard rowBytes >= width * 4 else { return nil }
    for row in 0..<height {
      memcpy(destination.advanced(by: row * rowBytes), pixels.advanced(by: row * stride), width * 4)
    }
    return buffer
  }
}
