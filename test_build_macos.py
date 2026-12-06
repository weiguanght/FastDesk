import shlex
import tempfile
import plistlib
from pathlib import Path
import unittest
from unittest import mock

import build


class MacOSAudioBuildTests(unittest.TestCase):
    def build_commands(self, features, skip_cargo=False, machine='x86_64', diagnostic=False):
        with mock.patch.object(build, 'system2') as run, \
                mock.patch.object(build.os, 'chdir'), \
                mock.patch.object(build, 'skip_cargo', skip_cargo), \
                mock.patch.object(build.platform, 'machine', return_value=machine), \
                mock.patch.object(build.shutil, 'copytree'), \
                mock.patch.object(build, 'sign_macos_app_bundle'), \
                mock.patch.object(build, 'configure_macos_ipv6_bundle'):
            build.build_flutter_dmg('test', features, diagnostic)
        return [call.args[0] for call in run.call_args_list]

    def test_native_audio_uses_matching_rust_pods_and_app_targets(self):
        for machine in ('x86_64', 'arm64'):
            with self.subTest(machine=machine):
                commands = self.build_commands('flutter,screencapturekit', machine=machine)
                rust = next(command for command in commands if 'cargo build' in command)
                flutter = next(command for command in commands if 'flutter build macos' in command)
                self.assertIn('MACOSX_DEPLOYMENT_TARGET=12.3', shlex.split(rust))
                for setting in (
                    'RUSTDESK_MACOS_DEPLOYMENT_TARGET=12.3',
                    'FLUTTER_XCODE_MACOSX_DEPLOYMENT_TARGET=12.3',
                ):
                    self.assertIn(setting, shlex.split(flutter))

    def test_standard_product_packages_fastdesk(self):
        commands = self.build_commands('flutter,screencapturekit')
        self.assertTrue(any('FastDesk.app/Contents/MacOS/' in command for command in commands))
        info = Path(build.REPO_ROOT) / 'flutter/macos/Runner/Configs/AppInfo.xcconfig'
        self.assertIn('PRODUCT_NAME = FastDesk', info.read_text())
        self.assertIn('PRODUCT_BUNDLE_IDENTIFIER = com.carriez.fastdesk', info.read_text())

    def test_legacy_build_keeps_existing_commands(self):
        commands = self.build_commands('flutter')
        rust = next(command for command in commands if 'cargo build' in command)
        flutter = next(command for command in commands if 'flutter build macos' in command)
        self.assertEqual(
            rust,
            'MACOSX_DEPLOYMENT_TARGET=10.14 cargo build --locked --features flutter --release',
        )
        self.assertEqual(
            flutter,
            'FLUTTER_XCODE_ARCHS=x86_64 FLUTTER_XCODE_ONLY_ACTIVE_ARCH=YES '
            'flutter build macos --release',
        )

    def test_packaging_cached_native_audio_library_still_sets_app_target(self):
        commands = self.build_commands('flutter,screencapturekit', skip_cargo=True)
        self.assertFalse(any('cargo build' in command for command in commands))
        flutter = next(command for command in commands if 'flutter build macos' in command)
        self.assertIn('FLUTTER_XCODE_MACOSX_DEPLOYMENT_TARGET=12.3', shlex.split(flutter))


    def test_ipv6_build_isolates_rust_and_flutter_identity(self):
        commands = self.build_commands('flutter,screencapturekit', diagnostic=True)
        rust = next(command for command in commands if 'cargo build' in command)
        flutter = next(command for command in commands if 'flutter build macos' in command)
        self.assertIn('RUSTDESK_APP_NAME=RustDesk-IPv6', shlex.split(rust))
        self.assertIn('FLUTTER_XCODE_PRODUCT_NAME=RustDesk-IPv6', shlex.split(flutter))
        self.assertIn('FLUTTER_XCODE_PRODUCT_BUNDLE_IDENTIFIER=com.carriez.rustdesk.ipv6', shlex.split(flutter))
        self.assertTrue(any('RustDesk-IPv6.app/Contents/MacOS/' in command for command in commands))

    def test_ipv6_bundle_does_not_register_standard_rustdesk_links(self):
        with tempfile.TemporaryDirectory(dir=build.REPO_ROOT + '/target') as directory:
            bundle = Path(directory) / 'RustDesk-IPv6.app'
            plist_path = bundle / 'Contents/Info.plist'
            plist_path.parent.mkdir(parents=True)
            original = {'CFBundleName': 'RustDesk-IPv6', 'CFBundleIdentifier': 'com.carriez.rustdesk.ipv6'}
            with plist_path.open('wb') as destination:
                plistlib.dump(original, destination)
            build.configure_macos_ipv6_bundle(bundle)
            with plist_path.open('rb') as source:
                info = plistlib.load(source)
            self.assertEqual(info['CFBundleDisplayName'], 'RustDesk-IPv6')
            self.assertEqual(info['CFBundleURLTypes'][0]['CFBundleURLSchemes'], ['rustdesk-ipv6'])
            self.assertEqual(info['CFBundleIdentifier'], original['CFBundleIdentifier'])


if __name__ == '__main__':
    unittest.main()
