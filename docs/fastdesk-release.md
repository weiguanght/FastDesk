# FastDesk builds and releases

Repository: https://github.com/weiguanght/FastDesk

The application name is **FastDesk**. Android application ID/namespace,
iOS/macOS bundle IDs, Linux GTK/Flatpak IDs and Windows Win32 manifest identity
are `com.carriez.fastdesk`. Windows EXE installers are not MSIX packages.
Internal Rust crates, Dart imports, FFI symbols and upstream protocol/library
names are unchanged to preserve compatibility and attribution.

The new identity creates a separate installation. RustDesk data, login tokens
and accessibility/screen/audio permissions are not automatically migrated.
Rebranding does not bypass official public-server authentication.

## GitHub Actions

Run **FastDesk installers and release** (`fastdesk-release.yml`) from `master`.
Default release tag: `fastdesk-v1.5.0`; mobile build number: `1`.
Validation defaults to `platform=windows`, `publish=false`: only one Windows
installer job runs. Choose `android`, `ios` or `macos` for platform-specific
validation. macOS includes both architectures. Bridge dependencies are cached
to avoid rebuilding unchanged Rust dependencies on every iteration.

For a complete release explicitly choose `platform=all`, `publish=true`.
Partial builds are rejected before compilation if publication is requested.

| Platform | Artifacts |
| --- | --- |
| Android arm64 | Signed release APK |
| iOS arm64 | Unsigned IPA and native verification report |
| Windows x64 | Install EXE and portable ZIP |
| macOS Intel / Apple Silicon | Separate x64 / arm64 DMGs |

iOS keeps the existing iOS 13 target. Every embedded Mach-O must be standard
arm64 and target iOS 13 or earlier, including use on iOS 16.5 arm64e devices with
compatible sideloading. Packaging verifies the native H.264/VideoToolbox path
and generated FFI exports, rather than replacing only the Flutter framework.

The release job waits for all five builds, checks the complete asset set,
adds SHA256SUMS, creates a draft, and then publishes a GitHub prerelease.
It refuses to overwrite an existing release.

## Signing

Required persistent Android repository secrets:

- `FASTDESK_ANDROID_KEYSTORE_BASE64`
- `FASTDESK_ANDROID_STORE_PASSWORD`
- `FASTDESK_ANDROID_KEY_PASSWORD`
- `FASTDESK_ANDROID_KEY_ALIAS`

Keep the private keystore and passwords securely backed up; never commit them
or upload them as release assets. CI restores them temporarily and deletes
the restored material even on failure. It does not generate disposable keys
or silently switch to debug signing.

The default iOS package is **unsigned** and needs compatible user signing or
sideloading; it is not an App Store/TestFlight delivery. macOS uses ad-hoc
signing and is not notarized. Windows is not Authenticode-signed.
Certificates, provisioning and notarization credentials are needed before
claiming formally signed or trusted-store releases.

Legacy upstream workflows remain available for reference. Use the dedicated
FastDesk workflow for this distribution.
