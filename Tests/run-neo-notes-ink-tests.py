#!/usr/bin/env python3
"""Exercise shipping PencilKit recognition on a supplied, booted iOS Simulator.

Usage: python3 Tests/run-neo-notes-ink-tests.py <simulator-UDID> [ink-fixture.json]
Installs only an isolated probe app and removes it afterward.
"""
import pathlib
import platform
import plistlib
import subprocess
import sys
import tempfile
import time

root = pathlib.Path(__file__).resolve().parents[1]
if len(sys.argv) not in [2, 3]:
    raise SystemExit(__doc__)
device = sys.argv[1]
bundle = "com.tjokas.NeoNotesInkTests"


def run(*args):
    return subprocess.check_output(args, text=True).strip()


source = (root / "OmnivoxNeo/NeoApps/Apps/NeoNotesApp.swift").read_text()
with tempfile.TemporaryDirectory(prefix="NeoNotesInkTests-") as folder:
    folder = pathlib.Path(folder)
    app = folder / "InkTests.app"
    app.mkdir()
    if len(sys.argv) == 3:
        import shutil
        shutil.copyfile(sys.argv[2], app / "actual-ink.json")
    pieces = []
    for part in ["NNMath.swift", "NNRecognition.swift"]:
        piece = folder / part
        piece.write_text(source.split("// MARK: - SOURCE: " + part + "\n", 1)[1].split("// MARK: - SOURCE:", 1)[0])
        pieces.append(str(piece))
    (app / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": bundle, "CFBundleExecutable": "InkTests",
        "CFBundleName": "Ink Tests", "CFBundleVersion": "1",
        "CFBundleShortVersionString": "1.0", "CFBundlePackageType": "APPL",
        "LSRequiresIPhoneOS": True, "MinimumOSVersion": "18.0",
        "UIDeviceFamily": [1, 2], "UILaunchScreen": {},
    }))
    sdk = run("xcrun", "--sdk", "iphonesimulator", "--show-sdk-path")
    arch = "arm64" if platform.machine() == "arm64" else "x86_64"
    run("xcrun", "--sdk", "iphonesimulator", "swiftc", "-swift-version", "5", "-parse-as-library",
        "-target", arch + "-apple-ios18.0-simulator", "-sdk", sdk, *pieces,
        str(root / "OmnivoxNeo/NeoApps/Apps/NeoNotesInkArithmetic.swift"),
        str(root / "OmnivoxNeo/NeoApps/Apps/NeoNotesEquationRegions.swift"),
        str(root / "Tests/NeoNotesInkProbe.swift"), "-o", str(app / "InkTests"))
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
