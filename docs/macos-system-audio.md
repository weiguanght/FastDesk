# macOS system audio capture

Enable the existing ScreenCaptureKit backend when building RustDesk for an Intel
Mac or Apple Silicon Mac:

```sh
python3 build.py --flutter --hwcodec --unix-file-copy-paste --screencapturekit
```

This option sets the Rust, CocoaPods, and application deployment targets to
macOS 12.3 without rewriting the Xcode project or Cargo manifest. Capturing system
audio requires macOS 13 or later. On systems where ScreenCaptureKit audio is
unavailable, the existing input-device fallback remains in use. Building without
the option retains the existing macOS 10.14 deployment target.

The macOS workflow keeps the original Intel build and also produces an Intel
package with a `-x86_64-screencapturekit.dmg` suffix. The Apple Silicon build
continues to enable ScreenCaptureKit.

## Requirements and verification

Use a complete checkout with the pinned `libs/hbb_common` submodule, the Flutter
and Rust toolchains selected by the macOS workflow, CocoaPods, Xcode, and the
vcpkg native dependencies. A source archive with an empty submodule directory is
insufficient to compile RustDesk.

Run the build-command regression checks without invoking compilers or changing
the running application:

```sh
python3 -B -m unittest -v test_build_macos
```

Before installing a test build on a headless Mac, confirm an independent working
remote access path. Replacing or restarting the installed RustDesk requires the
operator's approval. The build command itself does not install or launch the
application.

After installing the approved build, allow screen recording and select
**System Sound** as RustDesk's audio input. Allow audio in the host's access
permissions and enable sound playback in each phone's remote session. An
explicitly selected microphone continues to capture that microphone.

While playing ordinary unprotected audio on the Mac, check the server log for
`Audio capture received first PCM block` and
`Audio capture received first nonzero PCM`. Confirm audible playback on both the
Android USB connection and the iPhone Wi-Fi connection. These messages confirm
capture and signal arrival; phone playback is the end-to-end check.

Audio uses the existing RustDesk connection; the Android USB port-forwarding
configuration does not need a separate audio port.
