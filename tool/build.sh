#!/usr/bin/env bash
set -euo pipefail
flutter pub get
flutter analyze
flutter test --concurrency=1
if [ "$(uname)" = "Darwin" ]; then
  swift test --package-path packages/macos_capture/macos
  flutter build macos --release
else
  flutter build linux --release
fi
