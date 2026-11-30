#!/bin/sh
# Runs the shipping Neo Apps core without creating a portal session.
# Storage checks use generated UUID profiles and remove only those profiles.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT

DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer} \
xcrun swiftc \
  -O \
  -parse-as-library \
  -o "$out/neo-app-tests" \
  "$root/OmnivoxNeo/NeoApps/Core/NeoAppManifest.swift" \
  "$root/OmnivoxNeo/NeoApps/Core/NeoAppStorage.swift" \
  "$root/OmnivoxNeo/NeoApps/Core/NeoAppContext.swift" \
  "$root/Tests/NeoAppsCoreTests.swift"

"$out/neo-app-tests"
