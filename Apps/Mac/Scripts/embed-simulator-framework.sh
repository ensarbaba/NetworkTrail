#!/bin/bash
# Build phase of NetworkTrailMac: builds NetworkTrailSimulator.framework for the iOS Simulator and puts it into
# NetworkTrail.app/Contents/Frameworks. The Simulator snippet loads the framework from there.
#
# The framework is always built in the Debug configuration: NetworkTrailSDK compiles its capture code only under DEBUG.
# It is built by target, not by scheme, so that it does not show in the scheme menu of Xcode. Such a build needs its own
# folders, and it fails with the index store on.
# `env -i` gives xcodebuild a clean environment, so the macOS settings of this build do not leak into the iOS build.
# A macOS app accepts only versioned framework bundles (Versions/A/...) in Contents/Frameworks, so the script moves
# the binary and Info.plist of the iOS framework into that layout and signs it with the identity of the app.
set -euo pipefail

name="NetworkTrailSimulator"
build_dir="$TARGET_TEMP_DIR/${name}Build"
source="$build_dir/Products/Debug-iphonesimulator/$name.framework"
framework="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/$name.framework"

env -i HOME="$HOME" PATH="$PATH" DEVELOPER_DIR="$DEVELOPER_DIR" xcodebuild \
    -project "$PROJECT_FILE_PATH" \
    -target "$name" \
    -configuration Debug \
    -sdk iphonesimulator \
    -clonedSourcePackagesDirPath "$build_dir/SourcePackages" \
    -quiet \
    SYMROOT="$build_dir/Products" \
    OBJROOT="$build_dir/Intermediates" \
    COMPILER_INDEX_STORE_ENABLE=NO \
    ONLY_ACTIVE_ARCH=NO \
    build

rm -rf "$framework"
mkdir -p "$framework/Versions/A/Resources"
ditto "$source/$name" "$framework/Versions/A/$name"
ditto "$source/Info.plist" "$framework/Versions/A/Resources/Info.plist"
ln -s A "$framework/Versions/Current"
ln -s "Versions/Current/$name" "$framework/$name"
ln -s Versions/Current/Resources "$framework/Resources"
# A release sets OTHER_CODE_SIGN_FLAGS to "--timestamp ...": Apple notarizes only signatures with a timestamp.
# The variable has no quotes, because it can hold more than one flag.
codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" ${OTHER_CODE_SIGN_FLAGS:---timestamp=none} "$framework"
