#!/bin/sh
# Xcode Cloud runs this right after it clones the repo, then archives with xcodebuild.
# It must sit next to Runner.xcworkspace and be executable. It needs no secrets or environment variables.
set -e

# Xcode Cloud has no Flutter. Use the version in .github/workflows/app.yml and tools/build-android.sh.
# Clone the tag, not a commit: without the tag Flutter calls itself 0.0.0-unknown and packages refuse it.
FLUTTER_VERSION="3.44.8"
git clone https://github.com/flutter/flutter.git -b "$FLUTTER_VERSION" --depth 1 "$HOME/flutter"
export PATH="$HOME/flutter/bin:$PATH"

cd "$CI_PRIMARY_REPOSITORY_PATH/app"
flutter precache --ios
flutter pub get

# xcodebuild skips the setup that "flutter build" does. Without this the plugin package stays at Flutter's
# default iOS version instead of the project's, and archiving fails.
flutter build ios --release --config-only --no-codesign
