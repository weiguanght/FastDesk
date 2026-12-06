# Cross-platform video optimization

These changes extend existing FastDesk video paths without changing the wire
protocol, resolution, requested quality, audio or macOS capture/encoding. They
are not a claim of zero-copy video or measured end-to-end FPS improvement.

## Windows

The installer workflow builds with `--hwcodec --vram`, including the existing
DXGI texture -> VRAM encoder and VRAM decoder -> GPU renderer paths. Runtime
selection still requires compatible hardware, codec negotiation, DirectX
capture, hardware-codec preferences and D3D rendering. Existing GDI, recording
and portable-service restrictions and RAM/software fallbacks remain.

The CPU-readback path reuses a staging texture instead of allocating a D3D11
resource every frame. A layout change replaces it; a failed allocation leaves
the prior resource intact. The cache belongs to one capturer/device and is
released with it. Two native D3D11 WARP tests check reuse, resize and allocation
failure. They do not measure NVIDIA/AMD/Intel hardware encoding performance.

## Android capture

`android-owned-capture` copies an ImageReader frame synchronously while the JNI
buffer is valid. Two reusable reference-counted buffers hold the encoder input
and latest pending frame. The consumer borrows the owned frame rather than
copying complete pixels again. A buffer held by an encoder cannot be changed.
Static images still suppress duplicates; stop/restart discards pending data,
and the previous 100 ms freshness limit remains. There is no unbounded queue.

`flutter/ndk_arm64.sh` enables the feature. Omit it to build the original capture
implementation. JNI signatures, ImageReader geometry, permissions and existing
hardware/software encoder selection are unchanged. This remains RGBA capture
-> YUV conversion -> RAM encoder input, not Surface -> direct hardware input.
The incomplete Kotlin Surface encoder is intentionally not enabled.

## iOS rendering

`ios-native-texture` adds a separate FlutterTexture/CVPixelBuffer renderer.
After the first image initializes the existing cursor/canvas state, subsequent
BGRA frames use a bounded IOSurface-backed CoreVideo buffer pool. Flutter
consumes the native texture instead of per-frame Dart ImmutableBuffer,
ImageDescriptor and ui.Image creation. Only one unconsumed frame is submitted;
already engine-owned buffers are not modified.

Creation, close-during-creation, size changes and session close are local to the
new renderer. Missing textures and failed native allocation preserve the old
image fallback. Without the Cargo feature the native plugin is not registered.
`flutter/build_ios_hwcodec.sh` enables it; package verification checks the native
texture APIs and Rust rendering hook. The app registers one immutable C callback
so the Rust cdylib does not depend on a Swift symbol in the final executable.
iOS 13 targets and arm64 packaging are unchanged.

The decoder still outputs RAM pixels and converts YUV -> BGRA. This is not
direct VideoToolbox pixel-buffer output and is not zero-copy.

## Verification and limits

The existing installer workflow runs Android capture ownership tests,
Android/iOS texture lifecycle tests, real CoreVideo pixel/ownership tests and
Windows D3D11 tests. Installer builds verify compilation and packaging, not
physical-device performance. Sustained dynamic-screen tests on Windows and
Android hosts and iOS phones are needed before reporting FPS/latency gains.
Build-only runs default to `platform=windows`, `publish=false`, and do not update
the published 1.5.0 release. Iteration builds select only the affected platform;
full builds are reserved for final cross-platform acceptance/publication.

Network transport, packet queues, codec negotiation, shared decoding, VideoQoS,
Android receiving and macOS video paths are unchanged. Linux has no new
capture/codec backend here and is not in the existing installer matrix.

## Regression surface

- `dxgi/mod.rs`: only CPU staging allocation delegates to a capturer-owned
  cache. Mapping, GPU texture capture, rotation, HDR and recovery remain.
- Android `ffi.rs`, `common/android.rs`, `android/mod.rs`, Cargo features:
  feature/target-gated ownership hooks; feature-off uses the original path.
- `platform/mod.rs`, `flutter.rs`: iOS capability export and thin rendering
  hook. Rendering on other platforms is unchanged.
- iOS AppDelegate, bridging header and Xcode project: register/link the new
  module without changing signing, permissions or deployment targets.
- `model.dart`, mobile `remote_page.dart`: iOS texture events, visible image
  dimensions, scaling and lifecycle; original Android/desktop branches remain.
- Build scripts, workflow and iOS package verification: enable and verify the
  new paths. No dependency pins or submodules change.
