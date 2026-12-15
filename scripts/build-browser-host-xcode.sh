#!/bin/bash
set -euo pipefail
app_host="$TARGET_BUILD_DIR/$EXECUTABLE_FOLDER_PATH/FocuselleBrowserHost"
mkdir -p "$(dirname "$app_host")"
xcrun swiftc "$SRCROOT/BrowserIntegration/BridgeState.swift" "$SRCROOT/BrowserIntegration/Host.swift" -o "$app_host"
if [[ "${CODE_SIGNING_ALLOWED:-NO}" == YES ]]; then
    codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$app_host"
fi
