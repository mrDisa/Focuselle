#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/module-cache
xcrun swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$PWD/.build/module-cache" \
  Focuselle/Models/CalendarReminders.swift Tests/CalendarReminderTests.swift -o .build/CalendarReminderTests
.build/CalendarReminderTests
