#!/bin/sh
# Builds the Android release with standard Flutter, as F-Droid does. Refuses another version or a changed Flutter,
# such as Shorebird's, and checks that none of it is in the finished app.
# Uses `flutter` from PATH, or the one in $FLUTTER. The version is pinned in .github/workflows/app.yml.
set -eu
cd "$(dirname "$0")/.."
flutter=${FLUTTER:-flutter}
want=$(sed -n 's/.*flutter-version: *\([0-9.]*\).*/\1/p' .github/workflows/app.yml)
about=$("$flutter" --version --machine)
has() { printf '%s' "$about" | grep -q "\"$1\": \"$2\""; }
has repositoryUrl 'https://github.com/flutter/flutter.git' || { echo "This is not standard Flutter. Set FLUTTER to one from flutter.dev." >&2; exit 1; }
has frameworkVersion "$want" || { echo "Flutter $want is needed (see .github/workflows/app.yml)." >&2; exit 1; }
if [ -n "${FLUTTER_STORAGE_BASE_URL:-}" ]; then echo "FLUTTER_STORAGE_BASE_URL is set, so the engine may not be the standard one." >&2; exit 1; fi

cd app
"$flutter" pub get --enforce-lockfile
"$flutter" build apk --release --target-platform android-arm64
apk=build/app/outputs/flutter-apk/app-release.apk
if unzip -p "$apk" 'lib/*/libflutter.so' | grep -aqi shorebird; then echo "Shorebird is in the finished app." >&2; exit 1; fi
echo "Built with standard Flutter $want: app/$apk"
