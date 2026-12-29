#!/bin/sh
# Builds the signed release APK. On ARM Linux, Google's x86-only aapt2 runs through an emulator.
set -e
cd "$(dirname "$0")"
set -- :app:assembleRelease "$@"
[ -x "$HOME/android-toolchain/aapt2" ] && [ "$(uname -m)" = aarch64 ] && set -- "-Pandroid.aapt2FromMavenOverride=$HOME/android-toolchain/aapt2" "$@"
./gradlew "$@"
cp app/build/outputs/apk/release/app-release.apk Flatleaf-1.4.apk
ls -la Flatleaf-1.4.apk
