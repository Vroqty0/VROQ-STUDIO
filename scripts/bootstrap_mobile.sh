#!/usr/bin/env bash
# Generates the Android platform folder for apps/mobile (once) and fetches
# Dart packages. Safe to run repeatedly; it never overwrites lib/ or test/.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/apps/mobile"

if [ ! -d android ]; then
  echo "==> Creating Android platform files"
  flutter create --platforms=android --org com.vroq --project-name vroq_mobile .
  # flutter create adds a counter-app test that does not apply to this app.
  rm -f test/widget_test.dart
fi

echo "==> Applying VROQ Android customisations"
python3 "$ROOT/scripts/patch_android.py" "$ROOT/apps/mobile"

echo "==> flutter pub get"
flutter pub get
echo "Done. Next: scripts/build_rust_android.sh, then 'flutter run' in apps/mobile."
