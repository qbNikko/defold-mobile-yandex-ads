#!/bin/sh
# Проверяет Objective-C++ исходники на Mac с Xcode и распакованным SDK из Podfile.
set -eu

framework_directory="${1:?Укажите папку с YandexMobileAds.framework для ios-arm64}"
project_root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
apple_sdk="$(xcrun --sdk iphoneos --show-sdk-path)"

xcrun --sdk iphoneos clang++ \
    -arch arm64 -isysroot "$apple_sdk" -mios-version-min=15.0 \
    -std=c++14 -fobjc-arc -fblocks -fsyntax-only \
    -Werror=objc-method-access -Werror=protocol \
    -DDM_PLATFORM_IOS -F "$framework_directory" \
    "$project_root/qb-yandexads/src/ios.mm" \
    "$project_root/qb-yandexads/src/native_panel_ios.mm"
