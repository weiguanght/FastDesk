import UIKit
import Flutter

@main
@objc class AppDelegate: FlutterAppDelegate {
  private var pairedIPv6Discovery: PairedIPv6Discovery?
  private var remoteTexture: FastDeskRemoteTexturePlugin?
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if fastdesk_ios_texture_enabled() != 0,
       let registrar = registrar(forPlugin: "FastDeskRemoteTexture") {
      remoteTexture = FastDeskRemoteTexturePlugin(registrar: registrar)
    }
    if let registrar = registrar(forPlugin: "PairedIPv6Discovery") {
      pairedIPv6Discovery = PairedIPv6Discovery(messenger: registrar.messenger())
    }
    dummyMethodToEnforceBundling();
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
    
  public func dummyMethodToEnforceBundling() {
      dummy_method_to_enforce_bundling();
    session_get_rgba(nil, 0);
  }
}

private final class PairedIPv6Discovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
  private let channel: FlutterMethodChannel
  private var browser: NetServiceBrowser?
  private var services: [NetService] = []
  private var enabled = false
  private var refresh: Timer?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "rustdesk/paired_ipv6", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "start" else { result(FlutterMethodNotImplemented); return }
      self?.enabled = true
      self?.start()
      result(nil)
    }
    NotificationCenter.default.addObserver(self, selector: #selector(start), name: UIApplication.didBecomeActiveNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(stop), name: UIApplication.willResignActiveNotification, object: nil)
  }

  @objc private func start() {
    guard enabled, browser == nil else { return }
    let browser = NetServiceBrowser()
    browser.delegate = self
    self.browser = browser
    browser.searchForServices(ofType: "_rustdesk-pair._tcp.", inDomain: "local.")
    refresh = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
      self?.services.forEach { $0.resolve(withTimeout: 5) }
    }
  }

  @objc private func stop() {
    refresh?.invalidate()
    refresh = nil
    browser?.stop()
    browser = nil
    services.forEach { $0.stop() }
    services.removeAll()
    publish()
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    guard services.count < 32 else { return }
    service.delegate = self
    services.append(service)
    service.resolve(withTimeout: 5)
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
    services.filter { $0 == service }.forEach { $0.stop() }
    services.removeAll { $0 == service }
    publish()
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
    channel.invokeMethod("error", arguments: "RustDesk local network discovery: \(errorDict)")
    stop()
  }

  func netServiceDidResolveAddress(_ sender: NetService) { publish() }

  private func publish() {
    let devices: [[String: Any]] = services.compactMap { service in
      guard service.port == 21120, let data = service.txtRecordData() else { return nil }
      let txt = NetService.dictionary(fromTXTRecord: data)
      guard let idData = txt["id"], let id = String(data: idData, encoding: .utf8),
            let pkData = txt["pk"], let key = String(data: pkData, encoding: .utf8),
            txt["v"] == Data("1".utf8) else { return nil }
      let addresses: [String] = (service.addresses ?? []).compactMap { data in
        guard data.count >= MemoryLayout<sockaddr_in>.size else { return nil }
        return data.withUnsafeBytes { bytes -> String? in
          guard let raw = bytes.baseAddress else { return nil }
          let address = raw.assumingMemoryBound(to: sockaddr.self)
          guard address.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
          var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
          guard getnameinfo(address, socklen_t(data.count), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
          return String(cString: host)
        }
      }
      guard !addresses.isEmpty else { return nil }
      return ["id": id, "name": service.name, "public_key": key, "port": service.port, "ipv4": Array(Set(addresses)).prefix(8).map { $0 }]
    }
    channel.invokeMethod("devices", arguments: devices)
  }
}
