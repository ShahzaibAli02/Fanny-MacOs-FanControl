#!/bin/bash

# Exit immediately if any command fails.
set -euo pipefail

APP_NAME="Fan Control"
APP_EXECUTABLE="FanControl"
HELPER_EXECUTABLE="smc-helper"
# Ad hoc ("-") by default. Pass a real identity for distribution, e.g.
# SIGNING_IDENTITY="Developer ID Application: Name (TEAMID)" ./build.sh
SIGNING_IDENTITY="${SIGNING_IDENTITY:--}"
APP_VERSION="$(tr -d '[:space:]' < VERSION)"

APP_OUTPUT="${APP_NAME}.app"
# The bundle is assembled, signed and packaged in a private folder outside the source
# tree, then moved into place. A source folder synced by iCloud Drive (or another File
# Provider) keeps adding Finder-info and file-provider attributes to new files, and
# codesign refuses a bundle carrying them ("resource fork, Finder information, or
# similar detritus not allowed"). Clearing them in place loses that race.
STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/fancontrol-build.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT
APP_DIR="$STAGING_DIR/$APP_OUTPUT"
DIST_DIR="$STAGING_DIR/dist"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

BUILD_DIR="${BUILD_DIR:-.build}"
PRODUCTS_DIR="$BUILD_DIR/products"
MODULE_CACHE_DIR="${MODULE_CACHE_DIR:-$BUILD_DIR/module-cache}"

MACOS_DEPLOYMENT_TARGET="${MACOS_DEPLOYMENT_TARGET:-14.0}"
ARCHS="${ARCHS:-arm64 x86_64}"
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"

HELPER_SOURCES=(
    Core/SMC.swift
    Core/Control/SMCValueDecoding.swift
    Helper/main.swift
)

APP_SOURCES=(
    Core/SMC.swift
    Core/Localization.swift
    Core/Control/*.swift
    Models/*.swift
    ViewModels/*.swift
    Views/*.swift
    App/FanControlApp.swift
)

export MACOSX_DEPLOYMENT_TARGET="$MACOS_DEPLOYMENT_TARGET"
export CLANG_MODULE_CACHE_PATH="$MODULE_CACHE_DIR"

create_universal_binary() {
    local output="$1"
    shift

    if [ "$#" -eq 1 ]; then
        cp "$1" "$output"
    else
        lipo -create "$@" -output "$output"
    fi

    chmod +x "$output"
}

echo "=== Building Fan Control App Bundle ==="
echo "Version: $APP_VERSION"
echo "Deployment target: macOS $MACOS_DEPLOYMENT_TARGET"
echo "Architectures: $ARCHS"

rm -rf "$APP_OUTPUT" "$PRODUCTS_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$PRODUCTS_DIR" "$MODULE_CACHE_DIR"

app_slices=()
helper_slices=()

for arch in $ARCHS; do
    target="${arch}-apple-macosx${MACOS_DEPLOYMENT_TARGET}"
    arch_dir="$PRODUCTS_DIR/$arch"
    helper_output="$arch_dir/$HELPER_EXECUTABLE"
    app_output="$arch_dir/$APP_EXECUTABLE"

    mkdir -p "$arch_dir"

    echo "Compiling $HELPER_EXECUTABLE for $arch..."
    swiftc \
        -target "$target" \
        -sdk "$SDK_PATH" \
        -o "$helper_output" \
        "${HELPER_SOURCES[@]}"

    echo "Compiling $APP_EXECUTABLE for $arch..."
    swiftc \
        -parse-as-library \
        -target "$target" \
        -sdk "$SDK_PATH" \
        -o "$app_output" \
        -framework Cocoa \
        -framework SwiftUI \
        -framework IOKit \
        "${APP_SOURCES[@]}"

    helper_slices+=("$helper_output")
    app_slices+=("$app_output")
done

echo "Creating app bundle binaries..."
create_universal_binary "$MACOS_DIR/$HELPER_EXECUTABLE" "${helper_slices[@]}"
create_universal_binary "$MACOS_DIR/$APP_EXECUTABLE" "${app_slices[@]}"

echo "Writing Info.plist..."
cat <<EOF > "$CONTENTS_DIR/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>$APP_EXECUTABLE</string>
    <key>CFBundleIdentifier</key>
    <string>com.pair.FanControl</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$APP_VERSION</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>fr</string>
        <string>de</string>
        <string>es</string>
        <string>zh-Hans</string>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>$MACOS_DEPLOYMENT_TARGET</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
</dict>
</plist>
EOF

if [ -f "app_icon.png" ]; then
    echo "Copying application icon..."
    sips -s format png app_icon.png --out "$RESOURCES_DIR/AppIcon.png" >/dev/null
else
    echo "Warning: app_icon.png not found. App bundle will use the default generic icon."
fi

if [ -d "Localization" ]; then
    echo "Copying localizations..."
    for localization_dir in Localization/*.lproj; do
        [ -d "$localization_dir" ] || continue
        cp -R "$localization_dir" "$RESOURCES_DIR/"
    done
fi

echo "$APP_EXECUTABLE architectures: $(lipo -archs "$MACOS_DIR/$APP_EXECUTABLE")"
echo "$HELPER_EXECUTABLE architectures: $(lipo -archs "$MACOS_DIR/$HELPER_EXECUTABLE")"
echo "$APP_EXECUTABLE deployment targets:"
vtool -show-build "$MACOS_DIR/$APP_EXECUTABLE" | grep "minos"
echo "$HELPER_EXECUTABLE deployment targets:"
vtool -show-build "$MACOS_DIR/$HELPER_EXECUTABLE" | grep "minos"

# 7. Codesign app bundle and binaries
echo "Codesigning app and binaries..."
# Resources copied from a synced source folder bring its attributes along; drop them.
xattr -cr "$APP_DIR"
codesign --force --sign "$SIGNING_IDENTITY" --options runtime "$MACOS_DIR/$HELPER_EXECUTABLE"
codesign --force --sign "$SIGNING_IDENTITY" --options runtime "$MACOS_DIR/$APP_EXECUTABLE"
codesign --force --sign "$SIGNING_IDENTITY" --options runtime "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

# 8. Create a drag-and-drop DMG when possible. Some managed, sandboxed, or
# headless environments cannot provide the device service that disk image tools
# need; in that case, preserve the signed app in a Finder-installable ZIP instead.
echo "Packaging to DMG..."
rm -f "Fan Control.dmg"
rm -f "Fan Control.zip"
mkdir -p "$DIST_DIR"
cp -R "$APP_DIR" "$DIST_DIR/"
# Add a symbolic link to /Applications for easy drag-and-drop installation
ln -s /Applications "$DIST_DIR/Applications"

# `diskutil image create` replaces `hdiutil create` on newer macOS, where hdiutil prints a
# deprecation warning. Older build hosts don't have it, so fall back to hdiutil there.
create_dmg() {
    local volume_name="Fan Control v$APP_VERSION"
    if diskutil image create from --help >/dev/null 2>&1; then
        diskutil image create from --format UDZO --volumeName "$volume_name" \
            "$DIST_DIR" "Fan Control.dmg"
    else
        hdiutil create -volname "$volume_name" -srcfolder "$DIST_DIR" -ov -format UDZO "Fan Control.dmg"
    fi
}

if create_dmg; then
    if [ "$SIGNING_IDENTITY" != "-" ]; then
        echo "Codesigning DMG..."
        codesign --force --sign "$SIGNING_IDENTITY" "Fan Control.dmg"
    fi
    echo "=== Build and Packaging Complete: 'Fan Control.dmg' created successfully ==="
else
    rm -f "Fan Control.dmg"

    echo "Warning: DMG packaging failed; creating a ZIP fallback..."
    ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "Fan Control.zip"
    echo "=== Build and Packaging Complete: 'Fan Control.zip' created successfully ==="
fi

# Put the signed bundle next to the sources, where `open "Fan Control.app"` expects it.
# A synced folder then tags the bundle folder itself. That leaves the code signature intact
# and the app launches, but `codesign --verify --strict` reports the tag. The signature was
# verified strictly above, and the copy inside the DMG or ZIP is clean.
mv "$APP_DIR" "$APP_OUTPUT"
echo "Signed app bundle: $APP_OUTPUT"
