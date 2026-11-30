#!/usr/bin/env python3
"""Render shipping UI controls and verify bindings/tags on a booted simulator.

Usage: python3 Tests/run-neo-ui-render-probe.py <simulator-UDID> [screenshot-path]
Installs/removes only an isolated probe bundle. Does not alter host app data.
"""
import pathlib
import platform
import plistlib
import subprocess
import sys
import tempfile
import time

if len(sys.argv) not in [2, 3]:
    raise SystemExit(__doc__)
root = pathlib.Path(__file__).resolve().parents[1]
device = sys.argv[1]
screenshot = pathlib.Path(sys.argv[2] if len(sys.argv) == 3 else "/tmp/neo-ui-controls-probe.png")
bundle = "com.tjokas.NeoUIControlsProbe"


def run(*args):
    return subprocess.check_output(args, text=True).strip()


with tempfile.TemporaryDirectory(prefix="NeoUIControlsProbe-") as folder:
    app = pathlib.Path(folder) / "ControlsProbe.app"
    app.mkdir()
    (app / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": bundle, "CFBundleExecutable": "ControlsProbe",
        "CFBundleName": "Neo UI Controls Probe", "CFBundleVersion": "1",
        "CFBundleShortVersionString": "1.0", "CFBundlePackageType": "APPL",
        "LSRequiresIPhoneOS": True, "MinimumOSVersion": "18.4",
        "UIDeviceFamily": [1, 2], "UILaunchScreen": {},
    }))
    sdk = run("xcrun", "--sdk", "iphonesimulator", "--show-sdk-path")
    arch = "arm64" if platform.machine() == "arm64" else "x86_64"
    sources = [str(path) for path in sorted((root / "OmnivoxNeo/UI").glob("*.swift"))]
    run("xcrun", "--sdk", "iphonesimulator", "swiftc", "-swift-version", "5", "-parse-as-library",
        "-default-isolation", "MainActor", "-target", arch + "-apple-ios18.4-simulator", "-sdk", sdk,
        *sources, str(root / "OmnivoxNeo/Views/SplitLayout.swift"),
        str(root / "Tests/NeoUIRenderProbe.swift"), "-o", str(app / "ControlsProbe"))
    try:
        run("xcrun", "simctl", "install", device, str(app))
        container = pathlib.Path(run("xcrun", "simctl", "get_app_container", device, bundle, "data"))
        result = container / "Documents/result.txt"
        result.unlink(missing_ok=True)
        run("xcrun", "simctl", "launch", device, bundle)
        for _ in range(150):
            if result.exists():
                output = result.read_text()
                run("xcrun", "simctl", "io", device, "screenshot", str(screenshot))
                print(output)
                print("Screenshot:", screenshot)
                if not output.startswith("PASS:"):
                    raise SystemExit(1)
                break
            time.sleep(0.2)
        else:
            raise SystemExit("FAIL: UI controls probe timed out")
    finally:
        subprocess.run(["xcrun", "simctl", "uninstall", device, bundle], check=False, capture_output=True)
