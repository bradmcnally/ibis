#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
VERSION=$(cat VERSION)
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+$ ]] || { echo "Invalid VERSION" >&2; exit 1; }
BUILD_NUMBER="${VERSION#0.}"
DEST="$PWD/outputs/Ibis.app"
BUILD_TMP="$(mktemp -d /tmp/book-restorer-build.XXXXXX)"
trap 'rm -rf "$BUILD_TMP"' EXIT
APP="$BUILD_TMP/Ibis.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# The user-provided Icon Composer preview is already rendered in Display P3
# with rounded alpha corners. Generate a macOS-size static fallback from it.
if [[ -f "Assets/ibis-iOS-Default-1024@1x.png" ]]; then
    swift -module-cache-path /tmp/book-restorer-swift-cache Assets/generate-icon.swift \
        "Assets/ibis-iOS-Default-1024@1x.png" "$APP/Contents/Resources/Ibis.icns" --preserve-shape
else
    cp Assets/Ibis.icns "$APP/Contents/Resources/Ibis.icns"
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Ibis</string>
<key>CFBundleIdentifier</key><string>local.bookrestorer.studio</string>
<key>CFBundleName</key><string>Ibis</string>
<key>CFBundleIconFile</key><string>Ibis.icns</string>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>local.bookrestorer.project</string>
<key>UTTypeDescription</key><string>Ibis Project</string>
<key>UTTypeConformsTo</key><array><string>public.json</string></array>
<key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>ibis</string></array></dict>
</dict></array>
<key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeName</key><string>Ibis Project</string>
<key>LSItemContentTypes</key><array><string>local.bookrestorer.project</string></array>
<key>CFBundleTypeRole</key><string>Editor</string></dict>
<dict><key>CFBundleTypeName</key><string>PDF Document</string><key>LSItemContentTypes</key><array><string>com.adobe.pdf</string></array><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string></dict></array>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>${VERSION}</string>
<key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# Use the native layered Icon Composer artwork when a compatible Xcode
# installation can compile it. Keep the bundled legacy icon as a fallback.
if [[ -d Assets/ibis.icon ]]; then
    ICON_RESOURCES="$BUILD_TMP/icon-resources"
    mkdir -p "$ICON_RESOURCES"
    # Stage a plain-byte copy away from file-provider metadata.
    python3 - "$PWD/Assets/ibis.icon" "$BUILD_TMP/ibis.icon" <<'PYCOPY'
import shutil, sys
shutil.copytree(sys.argv[1], sys.argv[2], copy_function=shutil.copyfile)
PYCOPY
    if xcrun actool "$BUILD_TMP/ibis.icon" \
        --compile "$ICON_RESOURCES" --platform macosx \
        --minimum-deployment-target 14.0 --target-device mac \
        --app-icon ibis --include-all-app-icons --enable-on-demand-resources NO --output-partial-info-plist "$BUILD_TMP/icon-info.plist" \
        --output-format human-readable-text </dev/null >"$BUILD_TMP/icon-build.log" 2>&1 \
        && [[ -f "$ICON_RESOURCES/Assets.car" || -f "$ICON_RESOURCES/ibis.icns" ]]; then
        ditto --norsrc "$ICON_RESOURCES" "$APP/Contents/Resources"
        # Merge the icon declarations produced by actool into the app plist.
        python3 - "$APP/Contents/Info.plist" "$BUILD_TMP/icon-info.plist" <<'PYPLIST'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    info = plistlib.load(f)
with open(sys.argv[2], "rb") as f:
    info.update(plistlib.load(f))
with open(sys.argv[1], "wb") as f:
    plistlib.dump(info, f)
PYPLIST
        echo "Using Icon Composer artwork."
    else
        echo "Warning: layered Icon Composer compilation failed; using the rendered ICNS fallback." >&2
        cat "$BUILD_TMP/icon-build.log" >&2
    fi
fi
cp Assets/IbisHelp.html LICENSE "$APP/Contents/Resources/"
cp Sources/BookRestorer/*.swift "$BUILD_TMP/"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -module-cache-path /tmp/book-restorer-swift-cache "$BUILD_TMP/"*.swift -o "$APP/Contents/MacOS/Ibis"
xattr -cr "$APP" || true
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
mkdir -p "$PWD/outputs"
rm -rf "$DEST"
ditto --norsrc "$APP" "$DEST"
# Archive the verified staging copy, before file-provider metadata can attach.
ditto -c -k --norsrc --keepParent "$APP" "$PWD/outputs/Ibis-v${VERSION}-macOS.zip"
echo "$DEST"
