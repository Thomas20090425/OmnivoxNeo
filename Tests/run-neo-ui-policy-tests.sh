#!/bin/sh
# Compiles shipping UI policies with their real framework dependencies, without
# opening a window, a portal session, or any existing profile data.
set -eu

neo_ui_root=$(cd "$(dirname "$0")/.." && pwd)
neo_ui_output=$(mktemp -d -t NeoUIPolicyChecks)
trap 'rm -rf "$neo_ui_output"' EXIT
neo_ui_sdk=$(xcrun --sdk macosx --show-sdk-path)
neo_ui_arch=$(uname -m)

xcrun --sdk macosx swiftc \
  -O -parse-as-library -swift-version 5 -default-isolation MainActor \
  -sdk "$neo_ui_sdk" -target "$neo_ui_arch-apple-macos15.0" \
  "$neo_ui_root/OmnivoxNeo/UI/NeoFoundation.swift" \
  "$neo_ui_root/OmnivoxNeo/UI/NeoInput.swift" \
  "$neo_ui_root/OmnivoxNeo/UI/NeoMenus.swift" \
  "$neo_ui_root/OmnivoxNeo/UI/NeoOpaqueEffects.swift" \
  "$neo_ui_root/OmnivoxNeo/UI/NeoPresentation.swift" \
  "$neo_ui_root/Tests/NeoUIPolicyChecks.swift" \
  -o "$neo_ui_output/checks"

"$neo_ui_output/checks"
