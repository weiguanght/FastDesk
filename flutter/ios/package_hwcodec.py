"""Verify a freshly linked iOS app and package an unsigned TrollStore IPA."""
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile


def output(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT)


def version(value):
    return tuple(int(part) for part in value.split('.')) + (0,) * (3 - len(value.split('.')))


def verify(app):
    root = Path(__file__).resolve().parents[2]
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    assert info['CFBundleIdentifier'] == 'com.carriez.fastdesk', info
    assert version(info['MinimumOSVersion']) <= (13, 0, 0), info
    runner = app / info['CFBundleExecutable']
    required = set(re.findall(r"['\"](wire_\w+)['\"]", (root / 'flutter/lib/generated_bridge.dart').read_text()))
    required.update(['session_get_rgba', 'new_StringList_0', 'new_int_32_list_0',
                     'new_uint_8_list_0', 'free_WireSyncReturn', 'store_dart_post_cobject',
                     'get_dart_object', 'drop_dart_object', 'new_dart_opaque'])
    required.update(['fastdesk_ios_texture_enabled', 'fastdesk_ios_texture_present',
                     'fastdesk_ios_register_texture_present'])
    exports = {line.split()[-1].removeprefix('_') for line in output('nm', '-gU', str(runner)).splitlines() if line.split()}
    assert required <= exports, f'Missing native APIs: {required - exports}'
    symbols = output('nm', str(runner))
    assert '_ff_h264_videotoolbox_hwaccel' in symbols, 'H.264 FFmpeg hardware path missing'
    assert '_VTIsHardwareDecodeSupported' in symbols, 'iOS hardware probe missing'
    assert b'iOS VideoToolbox ' in runner.read_bytes(), 'iOS-specific probe missing'
    assert b'ios_texture_frame' in runner.read_bytes(), 'Rust native texture rendering hook missing'
    binaries = []
    for path in app.rglob('*'):
        if not path.is_file():
            continue
        with path.open('rb') as stream:
            magic = stream.read(4)
        if magic not in (b'\xcf\xfa\xed\xfe', b'\xfe\xed\xfa\xcf', b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf'):
            continue
        assert output('lipo', '-archs', str(path)).strip() == 'arm64', path
        load = output('xcrun', 'vtool', '-show-build', str(path))
        assert 'platform IOS\n' in load or 'LC_VERSION_MIN_IPHONEOS' in load, path
        minimum = re.search(r'\b(?:minos|version) (\d+\.\d+(?:\.\d+)?)', load)
        assert minimum and version(minimum[1]) <= (13, 0, 0), (path, load)
        dependencies = output('otool', '-L', str(path)).splitlines()[1:]
        assert not any('/Users/' in line for line in dependencies), path
        assert subprocess.run(['codesign', '-d', str(path)], capture_output=True).returncode != 0, path
        binaries.append({'path': str(path.relative_to(app)), 'arch': 'arm64', 'minimum_ios': minimum[1]})
    for path in app.rglob('Info.plist'):
        minimum = plistlib.loads(path.read_bytes()).get('MinimumOSVersion')
        assert not minimum or version(minimum) <= (13, 0, 0), path
    return {'build': info['CFBundleVersion'], 'native_runtime_api_count': len(required),
            'runner_sha256': hashlib.sha256(runner.read_bytes()).hexdigest(),
            'hardware_path_present': True, 'native_texture_path_present': True,
            'device_test_completed': False, 'binaries': binaries}


def main():
    source, destination = map(Path, sys.argv[1:])
    destination = destination.resolve()
    if destination.exists():
        raise FileExistsError(destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    work = Path(__file__).resolve().parents[2] / 'target/ios-hwcodec'
    work.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=work) as directory:
        payload = Path(directory) / 'Payload'
        app = payload / 'FastDesk.app'
        shutil.copytree(source, app)
        # Only the package copy is altered; the built app remains intact.
        for path in app.rglob('*'):
            if path.is_file() and subprocess.run(['codesign', '-d', str(path)], capture_output=True).returncode == 0:
                subprocess.run(['codesign', '--remove-signature', str(path)], check=True)
        for path in app.rglob('_CodeSignature'):
            shutil.rmtree(path)
        for path in app.rglob('embedded.mobileprovision'):
            path.unlink()
        report = verify(app)
        subprocess.run(['ditto', '-c', '-k', '--norsrc', '--noextattr', '--keepParent', str(payload), str(destination)], check=True)
    with zipfile.ZipFile(destination) as archive:
        assert archive.testzip() is None
    report.update(ipa=str(destination), unsigned=True, ipa_sha256=hashlib.sha256(destination.read_bytes()).hexdigest())
    destination.with_suffix('.verification.json').write_text(json.dumps(report, ensure_ascii=False, indent=2))
    print(f'Verified {report["native_runtime_api_count"]} native APIs; IPA: {destination}')


if __name__ == '__main__':
    main()
