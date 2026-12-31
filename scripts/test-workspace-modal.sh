#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
# Compile the actual shell independently of AppState and the rest of the app.
sed '/^\/\/\/ The same quiet header/,$d' Focuselle/Views/WorkspaceModal.swift > "$temp/WorkspaceModal.swift"
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$temp" "$temp/WorkspaceModal.swift" Tests/WorkspaceModalTests.swift -o "$temp/check"
"$temp/check"
