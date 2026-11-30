#!/usr/bin/env python3
"""Run the shipping paper bounds/clipping helper on a supplied booted simulator.

Usage: python3 Tests/run-neo-notes-paper-tests.py <simulator-UDID>
Only an isolated probe app is installed and removed.
"""
import pathlib
import platform
import plistlib
import subprocess
import sys
import tempfile
import time

root = pathlib.Path(__file__).resolve().parents[1]
if len(sys.argv) != 2:
    raise SystemExit(__doc__)
device = sys.argv[1]
bundle = "com.tjokas.NeoNotesPaperTests"


def run(*args):
    return subprocess.check_output(args, text=True).strip()


with tempfile.TemporaryDirectory(prefix="NeoNotesPaperTests-") as folder:
    folder = pathlib.Path(folder)
    app = folder / "PaperTests.app"
    app.mkdir()
    (app / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": bundle, "CFBundleExecutable": "PaperTests",
        "CFBundleName": "Paper Tests", "CFBundleVersion": "1",
        "CFBundleShortVersionString": "1.0", "CFBundlePackageType": "APPL",
        "LSRequiresIPhoneOS": True, "MinimumOSVersion": "18.0",
        "UIDeviceFamily": [1, 2], "UILaunchScreen": {},
    }))
    sdk = run("xcrun", "--sdk", "iphonesimulator", "--show-sdk-path")
    arch = "arm64" if platform.machine() == "arm64" else "x86_64"
    run("xcrun", "--sdk", "iphonesimulator", "swiftc", "-swift-version", "5", "-parse-as-library",
        "-target", arch + "-apple-ios18.0-simulator", "-sdk", sdk,
        str(root / "OmnivoxNeo/NeoApps/Apps/NeoNotesPaperBounds.swift"),
        str(root / "Tests/NeoNotesPaperProbe.swift"), "-o", str(app / "PaperTests"))
    try:
        run("xcrun", "simctl", "install", device, str(app))
        container = pathlib.Path(run("xcrun", "simctl", "get_app_container", device, bundle, "data"))
        result = container / "Documents/result.txt"
        result.unlink(missing_ok=True)
        run("xcrun", "simctl", "launch", device, bundle)
        for _ in range(100):
            if result.exists():
                output = result.read_text()
                print(output)
                if not output.startswith("PASS:"):
                    raise SystemExit(1)
                break
            time.sleep(0.2)
        else:
            raise SystemExit("FAIL: simulator probe timed out")
    finally:
        subprocess.run(["xcrun", "simctl", "uninstall", device, bundle], check=False, capture_output=True)
