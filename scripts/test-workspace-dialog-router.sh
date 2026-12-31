#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/module-cache
xcrun swiftc -D PRO_FLOW_TESTS -parse-as-library -swift-version 5 -module-cache-path "$PWD/.build/module-cache" Focuselle/Views/WorkspaceModal.swift Tests/WorkspaceDialogRouterTests.swift -o .build/WorkspaceDialogRouterTests
.build/WorkspaceDialogRouterTests
