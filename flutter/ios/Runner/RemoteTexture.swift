import Flutter
import CoreVideo
import Foundation

private let remoteTexturesLock = NSLock()
private var remoteTextures: [String: RemoteTexture] = [:]

@_cdecl("fastdesk_ios_texture_present")
func fastdeskIosTexturePresent(_ key: UnsafePointer<CChar>?, _ pixels: UnsafeRawPointer?,
                              _ length: Int, _ width: Int32, _ height: Int32,
                              _ stride: Int32) -> Int32 {
  guard let key = key, let pixels = pixels else { return -1 }
  let name = String(cString: key)
  remoteTexturesLock.lock()
  let texture = remoteTextures[name]
  remoteTexturesLock.unlock()
  return texture?.present(pixels, length: length, width: Int(width),
                          height: Int(height), stride: Int(stride)) ?? -1
}

private final class RemoteTexture: NSObject, FlutterTexture {
  private let lock = NSLock()
  private let buffers = RemotePixelBuffer()
  private weak var registry: FlutterTextureRegistry?
  private var latest: CVPixelBuffer?
  private var pending = false
  private var closed = false
  private(set) var id: Int64 = -1

  init(registry: FlutterTextureRegistry) {
    self.registry = registry
    super.init()
    id = registry.register(self)
  }

  func present(_ pixels: UnsafeRawPointer, length: Int, width: Int,
               height: Int, stride: Int) -> Int32 {
    lock.lock()
    defer { lock.unlock() }
    guard !closed else { return -1 }
    // A paused Flutter engine may retain its last frame. Never build up
    // display work or overwrite a pixel buffer already owned by the engine.
    if pending { return 0 }
    guard let buffer = buffers.copy(pixels, length: length, width: width,
                                    height: height, stride: stride) else { return -1 }
    latest = buffer
    pending = true
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.lock.lock()
      let notify = !self.closed
      self.lock.unlock()
      if notify { self.registry?.textureFrameAvailable(self.id) }
    }
    return 1
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    guard !closed, let latest = latest else { return nil }
    pending = false
    return Unmanaged.passRetained(latest)
  }

  func close() {
    lock.lock()
    closed = true
    latest = nil
    lock.unlock()
    registry?.unregisterTexture(id)
  }
}

final class FastDeskRemoteTexturePlugin {
  private let channel: FlutterMethodChannel
  private let registry: FlutterTextureRegistry
  private var entries: [String: RemoteTexture] = [:]

  init(registrar: FlutterPluginRegistrar) {
    fastdesk_ios_register_texture_present(fastdeskIosTexturePresent)
    registry = registrar.textures()
    channel = FlutterMethodChannel(name: "fastdesk/ios_texture", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self,
            let arguments = call.arguments as? [String: Any],
            let key = arguments["key"] as? String, !key.isEmpty, key.utf8.count <= 256 else {
        result(FlutterError(code: "invalid_key", message: "Missing texture key", details: nil))
        return
      }
      switch call.method {
      case "create":
        let texture = self.entries[key] ?? RemoteTexture(registry: self.registry)
        self.entries[key] = texture
        remoteTexturesLock.lock()
        remoteTextures[key] = texture
        remoteTexturesLock.unlock()
        result(texture.id)
      case "close":
        remoteTexturesLock.lock()
        remoteTextures.removeValue(forKey: key)
        remoteTexturesLock.unlock()
        self.entries.removeValue(forKey: key)?.close()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
    for (key, texture) in entries {
      remoteTexturesLock.lock()
      remoteTextures.removeValue(forKey: key)
      remoteTexturesLock.unlock()
      texture.close()
    }
  }
}
