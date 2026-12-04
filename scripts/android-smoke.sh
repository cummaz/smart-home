#!/usr/bin/env bash
set -euo pipefail

mkdir -p smoke-logs
logs="$(pwd)/smoke-logs"
trap 'adb logcat -d -t 1500 > "$logs/android.log" || true' EXIT
cd client
flutter drive --debug -d emulator-5554 \
  --target=test_driver/android_smoke.dart \
  --driver=test_driver/android_smoke_test.dart 2>&1 | tee "$logs/flutter-drive.log"
