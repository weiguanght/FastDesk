# Local low-latency changes: reconciliation with master

Baseline: the local `rustdesk-1.4.9.tar.gz` source archive, compared by file
content with the locally modified 1.4.9 tree. There are 17 changed original
files, no deleted original files. This is not a count of generated files.

Destination: `weiguanght/rustdesk`, based on master
`3656334b7972a3a9224c5aa321dc8d23967f3754` (package version 1.5.0).
Changes are ported selectively; copying whole 1.4.9 files would revert newer
upstream functionality. This does not reproduce the old local binaries.

## Disposition of all 17 files

| File | Disposition |
| --- | --- |
| `flutter/ios/Podfile.lock` | Keep master's dependency resolution; no dependency declaration changes in this port. |
| `flutter/ios/Runner.xcodeproj/project.pbxproj` | Add CoreMedia, CoreVideo and VideoToolbox links in all three build configurations; do not copy local signing team or bundle identifier. |
| `flutter/ios/Runner/Runner.entitlements` | Keep upstream permissions; do not copy the locally emptied entitlements. |
| `flutter/lib/models/model.dart` | Timing probes already ported in `3656334b7972`; retain newer UI code. |
| `flutter/macos/Podfile.lock` | Keep master's dependency resolution. |
| `flutter/pubspec.lock` | Keep master's dependency resolution, not the old local Flutter resolution. |
| `libs/scrap/src/common/codec.rs` | H.264 preference already ported in `f3cec140eda8`; additionally enable the iOS hardware-codec option. |
| `libs/scrap/src/common/hwcodec.rs` | Probing, 60 FPS, iOS discovery and failure disabling already ported; additionally port the iOS software-decoder fallback. |
| `libs/scrap/src/common/quartz.rs` | Port removal of redundant complete-frame comparison/copy. |
| `libs/scrap/src/quartz/config.rs` | Port capture queue depth of one. |
| `libs/scrap/src/quartz/frame.rs` | Port BGRA access backed by the locked IOSurface rather than an additional copy. |
| `res/vcpkg/aom/portfile.cmake` | Port the x64 macOS generic-CPU build workaround, keeping master's AOM versions and patches. |
| `res/vcpkg/ffmpeg/portfile.cmake` | Enable iOS VideoToolbox H.264/HEVC acceleration without reverting other upstream port changes. |
| `src/client.rs` | Timing probes already ported; additionally send saved FPS independently of custom image quality. |
| `src/client/io_loop.rs` | Port queue-driven direct-iOS FPS adjustment. |
| `src/server/video_qos.rs` | Keep the newer upstream controller, including `limit_fps_change`, `recover` and `accelerate_startup`. It already increases FPS on stable sub-150ms excess delay; the old macOS-only increment patch is not copied over it. |
| `src/server/video_service.rs` | Timing probes and stale-H.264 handling already ported; retain newer Windows capture recovery and upstream imports. |

## Exclusions

No `target/`, Flutter build output, Pods, SDK caches, generated bridges,
plugin registrants, local paths, signing identities, `.DS_Store`, application
bundles, DMGs or IPAs are included. The hbb_common submodule stays at master's
pinned commit; the archive's empty submodule directory is not a modification.

## Regression surface

- The three Quartz files affect macOS capture buffering and IOSurface-backed
  frame lifetime. They are needed together to remove the local extra copies.
- `codec.rs` changes only iOS hardware-codec enablement; the previous non-iOS
  preference path is unchanged. A target-gated regression test covers enablement.
- `hwcodec.rs` adds an iOS decoder-initialization fallback. Initialization
  failures also gain a diagnostic; other platforms still return an error.
- `client.rs` changes Flutter session options for non-custom image quality.
  Existing public-server FPS limits are retained.
- `io_loop.rs` changes direct iOS sessions only; other connection paths retain
  their previous control behavior.
- The Xcode and FFmpeg changes are needed to link and build iOS hardware decode.
- The AOM workaround affects x64 macOS builds and disables optimized assembly
  there. It preserves local build compatibility but may reduce AV1 performance;
  it should be revisited when the NASM/AOM toolchain is upgraded.

## Validation

`git diff --check`, Rust syntax parsing of the changed Rust files with rustfmt,
and `plutil -lint flutter/ios/Runner.xcodeproj/project.pbxproj` pass.
These checks do not establish successful compilation or runtime performance.
An offline Cargo test attempt could not resolve the uncached pinned
`tungstenite` Git dependency. An online attempt was stopped during dependency
and submodule fetching, before compilation. Neither the full test suite nor
the two added regression tests have been run successfully in this sync.

Regression test commands once the build prerequisites are available:

```sh
cargo test --locked --lib --features flutter,hwcodec saved_fps_tests
cargo test --locked --lib --features flutter,hwcodec server::video_qos::tests
# Run through an iOS-capable test runner with the Apple/native prerequisites:
cargo test --locked -p scrap --features hwcodec --target aarch64-apple-ios \
  ios_enables_hardware_codec_without_a_preference
```

Before a release, build both Apple targets and exercise hardware-decoder
failure fallback, direct-iOS FPS adjustment, screen changes and static screens.
The added iOS-only test must run on an iOS test target, not on the macOS host.
