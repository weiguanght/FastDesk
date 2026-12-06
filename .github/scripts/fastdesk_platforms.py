"""Select installer jobs; partial validation builds must never publish a release."""
import json
import sys

MATRIX = [
    {"platform": "android", "os": "ubuntu-24.04", "arch": "arm64", "target": "aarch64-linux-android", "triplet": "arm64-android"},
    {"platform": "ios", "os": "macos-15", "arch": "arm64", "target": "aarch64-apple-ios", "triplet": "arm64-ios"},
    {"platform": "windows", "os": "windows-2022", "arch": "x64", "target": "x86_64-pc-windows-msvc", "triplet": "x64-windows-static"},
    {"platform": "macos", "os": "macos-15-intel", "arch": "x64", "target": "x86_64-apple-darwin", "triplet": "x64-osx"},
    {"platform": "macos", "os": "macos-15", "arch": "arm64", "target": "aarch64-apple-darwin", "triplet": "arm64-osx"},
]


def select_matrix(platform, publish=False):
    if platform not in {"all", "windows", "android", "ios", "macos"}:
        raise ValueError("Unknown build platform: " + platform)
    if publish and platform != "all":
        raise ValueError("Publishing requires platform=all; partial builds are validation only")
    return {"include": [job for job in MATRIX if platform == "all" or job["platform"] == platform]}


if __name__ == "__main__":
    platform, publish = sys.argv[1:]
    if publish not in {"true", "false"}:
        raise ValueError("publish must be true or false")
    print(json.dumps(select_matrix(platform, publish == "true"), separators=(",", ":")))
