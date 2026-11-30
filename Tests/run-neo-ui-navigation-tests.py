#!/usr/bin/env python3
"""Render shipping Neo navigation/tabs in an isolated iOS Simulator app.

Usage: python3 Tests/run-neo-ui-navigation-tests.py <booted-simulator-UDID> [output-directory]
Checks real route preference propagation, visible titles/actions, command scopes,
header hiding, native pop-gesture availability, and retained tab state. It does
not synthesize mouse/keyboard/touch input or claim physical-device testing.
"""
import json
import pathlib
import platform
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time

root = pathlib.Path(__file__).resolve().parents[1]
if len(sys.argv) not in [2, 3]:
    raise SystemExit(__doc__)
device = sys.argv[1]
bundle = "com.tjokas.NeoUINavigationTests"


def run(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT).strip()


with tempfile.TemporaryDirectory(prefix="NeoUINavigationTests-") as folder:
    folder = pathlib.Path(folder)
    app = folder / "NavigationTests.app"
    app.mkdir()
    stub = folder / "NeoTokens.swift"
    stub.write_text('''import SwiftUI
import UIKit
enum Neo {
    static let canvas = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let inset = Color(uiColor: .tertiarySystemGroupedBackground)
    static let separator = Color(uiColor: .separator)
    static let accent = Color.blue
}
''')
    (app / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": bundle, "CFBundleExecutable": "NavigationTests",
        "CFBundleName": "Navigation Tests", "CFBundleVersion": "1",
        "CFBundleShortVersionString": "1.0", "CFBundlePackageType": "APPL",
        "LSRequiresIPhoneOS": True, "MinimumOSVersion": "18.4",
        "UIDeviceFamily": [1, 2], "UILaunchScreen": {},
    }))
    sdk = run("xcrun", "--sdk", "iphonesimulator", "--show-sdk-path")
    arch = "arm64" if platform.machine() == "arm64" else "x86_64"
    run("xcrun", "--sdk", "iphonesimulator", "swiftc", "-swift-version", "5", "-parse-as-library",
        "-target", arch + "-apple-ios18.4-simulator", "-sdk", sdk, str(stub),
        *map(str, sorted((root / "OmnivoxNeo/UI").glob("*.swift"))),
        str(root / "OmnivoxNeo/Views/SplitLayout.swift"),
        str(root / "Tests/NeoUINavigationProbe.swift"), "-o", str(app / "NavigationTests"))
    try:
        run("xcrun", "simctl", "install", device, str(app))
        container = pathlib.Path(run("xcrun", "simctl", "get_app_container", device, bundle, "data"))
        documents = container / "Documents"
        for name in ["complete.txt", "result.json"]:
            (documents / name).unlink(missing_ok=True)
        run("xcrun", "simctl", "launch", device, bundle)
        for _ in range(300):
            if (documents / "complete.txt").exists():
                break
            time.sleep(0.2)
        else:
            raise SystemExit("FAIL: navigation simulator probe timed out")
        stages = {stage["stage"]: stage for stage in json.loads((documents / "result.json").read_text())}
        if len(sys.argv) == 3:
            output = pathlib.Path(sys.argv[2]).resolve()
            output.mkdir(parents=True, exist_ok=True)
            for artifact in documents.iterdir():
                if artifact.suffix in [".json", ".png"]:
                    shutil.copyfile(artifact, output / artifact.name)

        checks = 0

        def expect(condition, message):
            global checks
            if not condition:
                raise SystemExit("FAIL: " + message + "\n" + json.dumps(stages, indent=2))
            checks += 1

        def words(stage):
            return " ".join(stages[stage]["words"]).upper()

        expect("ROOT HEADING" in words("root"), "root title was lost by a later chrome modifier")
        expect("ROOT ACTION" in words("root"), "root toolbar action was lost")
        expect(stages["root"]["commands"] == ["feature.root"], "root command registration")
        expect("UPDATED HEADING" in words("updated"), "live title update")
        expect("HEADING" not in words("hidden") and "ROOT CONTENT" in words("hidden"), "hidden chrome must disappear while content remains")
        root_y = next(line["y"] for line in stages["root"]["lines"] if line["text"] == "ROOT CONTENT")
        hidden_y = next(line["y"] for line in stages["hidden"]["lines"] if line["text"] == "ROOT CONTENT")
        expect(hidden_y > root_y + 0.005, "hidden chrome must release its reserved header height")
        expect("DETAIL HEADING" in words("detail"), "destination title")
        expect("DETAIL ACTION" in words("detail") and "ROOT ACTION" not in words("detail"), "destination toolbar isolation")
        expect(stages["detail"]["commands"] == ["feature.detail", "navigation.back"], "covered-root commands must not leak into destination")
        expect(stages["detail"]["nativePopGestureEnabled"], "native interactive pop recognizer must remain enabled")
        expect("UPDATED HEADING" in words("returned"), "root heading restoration after pop")
        expect(stages["returned"]["commands"] == ["feature.root"], "root command restoration after pop")
        expect("TAB ALPHA" not in words("alpha") and "TAB BETA" not in words("alpha"), "full-width reader hides tab bar")
        expect("TAB BETA" in words("beta"), "ordinary tab shows tab bar")
        expect("TAB ALPHA" not in words("alphaReturned") and "TAB BETA" not in words("alphaReturned"), "returning to retained full-width tab must keep bar hidden")
        expect(stages["alpha"]["tokens"]["tab.0"] == stages["alphaReturned"]["tokens"]["tab.0"], "visited tab state must be retained")
        expect("tab.feature.0" not in stages["beta"]["commands"] and "tab.feature.1" in stages["beta"]["commands"], "inactive tab command suppression")
        expect("tab.feature.1" not in stages["alphaReturned"]["commands"] and "tab.feature.0" in stages["alphaReturned"]["commands"], "selected tab command restoration")
        print(f"PASS: {checks} rendered navigation, route command, header and retained-tab checks")
    finally:
        subprocess.run(["xcrun", "simctl", "uninstall", device, bundle], check=False, capture_output=True)
