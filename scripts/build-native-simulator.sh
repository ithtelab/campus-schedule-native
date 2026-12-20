#!/usr/bin/env bash
set -euo pipefail

xcodebuild -version
swift test
sdk_version=$(xcrun --sdk iphonesimulator --show-sdk-version)
case "${CAMPUS_UI_RUNTIME:-ios27}" in
  ios27) [[ "${sdk_version%%.*}" -ge 27 ]] || { echo "An iOS 27 or newer SDK is required; found $sdk_version." >&2; exit 1; } ;;
  ios26) [[ "${sdk_version%%.*}" == 26 ]] || { echo "Compatibility run expected an iOS 26 SDK; found $sdk_version." >&2; exit 1; } ;;
  *) echo "Unsupported simulator configuration" >&2; exit 1 ;;
esac
echo "Simulator SDK: $sdk_version"

xcodebuild \
  -project ios/CampusSchedule.xcodeproj \
  -scheme CampusSchedule \
  -configuration Release \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath ios/build \
  CODE_SIGNING_ALLOWED=NO \
  build

mkdir -p build
tar -czf build/CampusSchedule.tar.gz \
  -C ios/build/Build/Products/Release-iphonesimulator CampusSchedule.app
