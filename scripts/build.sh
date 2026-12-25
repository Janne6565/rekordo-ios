#!/bin/sh
# Builds for the simulator, or runs the tests with `scripts/build.sh test`.
cd "$(dirname "$0")/.." || exit 1
exec xcodebuild -project Rekordo.xcodeproj -scheme Rekordo -derivedDataPath build \
  -destination "platform=iOS Simulator,name=${DEVICE:-iPhone 17 Pro}" CODE_SIGNING_ALLOWED="${SIGN:-YES}" "${@:-build}"
