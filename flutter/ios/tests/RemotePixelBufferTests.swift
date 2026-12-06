import Foundation
import CoreVideo

@main
struct RemotePixelBufferTests {
  static func main() {
    paddedRowsKeepBgraPixels()
    engineOwnedFrameIsNotOverwritten()
    invalidImageDoesNotAllocate()
    print("RemotePixelBuffer: 3 tests passed")
  }

  static func paddedRowsKeepBgraPixels() {
    let source: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8, 99, 99, 99, 99,
                           9, 10, 11, 12, 13, 14, 15, 16, 99, 99, 99, 99]
    let buffers = RemotePixelBuffer()
    let frame = source.withUnsafeBytes {
      buffers.copy($0.baseAddress!, length: source.count, width: 2, height: 2, stride: 12)
    }!
    precondition(CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_32BGRA)
    precondition(CVPixelBufferGetWidth(frame) == 2 && CVPixelBufferGetHeight(frame) == 2)
    CVPixelBufferLockBaseAddress(frame, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
    let pixels = CVPixelBufferGetBaseAddress(frame)!.assumingMemoryBound(to: UInt8.self)
    precondition(Array(UnsafeBufferPointer(start: pixels, count: 8)) == Array(source[0..<8]))
    let next = pixels.advanced(by: CVPixelBufferGetBytesPerRow(frame))
    precondition(Array(UnsafeBufferPointer(start: next, count: 8)) == Array(source[12..<20]))
  }

  static func engineOwnedFrameIsNotOverwritten() {
    let buffers = RemotePixelBuffer()
    var source = [UInt8](repeating: 7, count: 3840 * 2160 * 4)
    let first = source.withUnsafeBytes {
      buffers.copy($0.baseAddress!, length: source.count, width: 3840, height: 2160, stride: 3840 * 4)
    }!
    source[0] = 9
    let second = source.withUnsafeBytes {
      buffers.copy($0.baseAddress!, length: source.count, width: 3840, height: 2160, stride: 3840 * 4)
    }!
    precondition(first !== second)
    CVPixelBufferLockBaseAddress(first, .readOnly)
    precondition(CVPixelBufferGetBaseAddress(first)!.load(as: UInt8.self) == 7)
    CVPixelBufferUnlockBaseAddress(first, .readOnly)
    CVPixelBufferLockBaseAddress(second, .readOnly)
    precondition(CVPixelBufferGetBaseAddress(second)!.load(as: UInt8.self) == 9)
    CVPixelBufferUnlockBaseAddress(second, .readOnly)
  }

  static func invalidImageDoesNotAllocate() {
    let buffers = RemotePixelBuffer()
    let source = [UInt8](repeating: 1, count: 16)
    source.withUnsafeBytes {
      precondition(buffers.copy($0.baseAddress!, length: 16, width: 2, height: 2, stride: 4) == nil)
      precondition(buffers.copy($0.baseAddress!, length: 8, width: 2, height: 2, stride: 8) == nil)
      precondition(buffers.copy($0.baseAddress!, length: 16, width: 0, height: 2, stride: 8) == nil)
    }
  }
}
