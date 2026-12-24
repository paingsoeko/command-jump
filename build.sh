#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
APP="Command Jump.app"
VERSION="4.0"
BUILD_NUMBER="12"
WORK=".build"
mkdir -p "$WORK/swift-cache"
# App sources: every Swift file under source/ except build-time tools in source/Resources.
APP_SOURCES=()
while IFS= read -r file; do APP_SOURCES+=("$file"); done < <(find source -name '*.swift' -not -path 'source/Resources/*' | sort)
FRAMEWORKS=(-framework SwiftUI -framework AppKit -framework ApplicationServices -framework CoreAudio -framework CoreMediaIO
            -framework IOKit -framework ServiceManagement -framework AppIntents)
SWIFTC=(xcrun swiftc -module-cache-path "$WORK/swift-cache" -target arm64-apple-macos27.0 -swift-version 6 -parse-as-library)

if [[ "${1:-}" == "--test" ]]; then
    # Unit tests: Swift Testing, compiled with the app sources (minus @main) into one runner.
    # Works with the Command Line Tools or Xcode, wherever Testing.framework is.
    DEV="$(xcode-select -p)"
    TESTING_FW="" TESTING_LIB="" PLUGINS=""
    for dir in "$DEV/Library/Developer/Frameworks" "$DEV/Platforms/MacOSX.platform/Developer/Library/Frameworks"; do
        [[ -d "$dir/Testing.framework" ]] && TESTING_FW="$dir"
    done
    for dir in "$DEV/Library/Developer/usr/lib" "$DEV/Platforms/MacOSX.platform/Developer/usr/lib"; do
        [[ -e "$dir/lib_TestingInterop.dylib" ]] && TESTING_LIB="$dir"
    done
    for dir in "$DEV/usr/lib/swift/host/plugins/testing" "$DEV/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins/testing"; do
        [[ -d "$dir" ]] && PLUGINS="$dir"
    done
    [[ -n "$TESTING_FW" ]] || { echo "Testing.framework not found under $DEV" >&2; exit 1; }
    TEST_SOURCES=()
    for file in "${APP_SOURCES[@]}"; do [[ "$file" == source/App/CommandJumpApp.swift ]] || TEST_SOURCES+=("$file"); done
    "${SWIFTC[@]}" -Onone -enable-testing -F "$TESTING_FW" -Xlinker -rpath -Xlinker "$TESTING_FW" \
        ${TESTING_LIB:+-Xlinker -rpath -Xlinker "$TESTING_LIB"} ${PLUGINS:+-plugin-path "$PLUGINS"} \
        "${TEST_SOURCES[@]}" tests/*.swift -o "$WORK/CommandJumpTests" "${FRAMEWORKS[@]}" -framework Testing
    "$WORK/CommandJumpTests"
    exit $?
fi

mkdir -p "$APP/Contents/MacOS"
"${SWIFTC[@]}" -O "${APP_SOURCES[@]}" -o "$APP/Contents/MacOS/CommandJump" "${FRAMEWORKS[@]}"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>CommandJump</string>
<key>CFBundleIdentifier</key><string>local.codex.mousemover</string>
<key>CFBundleName</key><string>Command Jump</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleDisplayName</key><string>Command Jump</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
<key>LSMinimumSystemVersion</key><string>27.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
mkdir -p "$APP/Contents/Resources"
xcrun swiftc -module-cache-path "$WORK/swift-cache" source/Resources/make-icon.swift -o "$WORK/make-icon" -framework Cocoa
"$WORK/make-icon" "$WORK/CommandJump.iconset"
python3 - "$APP/Contents/Resources/AppIcon.icns" "$WORK/CommandJump.iconset" <<'PYICON'
import struct, sys
from pathlib import Path
entries = []
for kind, name in [(b'icp4', 'icon_16x16.png'), (b'icp5', 'icon_32x32.png'), (b'icp6', 'icon_32x32@2x.png'), (b'ic07', 'icon_128x128.png'), (b'ic08', 'icon_256x256.png'), (b'ic09', 'icon_512x512.png'), (b'ic10', 'icon_512x512@2x.png')]:
    data = (Path(sys.argv[2]) / name).read_bytes()
    entries.append(kind + struct.pack('>I', len(data) + 8) + data)
payload = b''.join(entries)
Path(sys.argv[1]).write_bytes(b'icns' + struct.pack('>I', len(payload) + 8) + payload)
PYICON
codesign --force --sign - "$APP"
plutil -lint "$APP/Contents/Info.plist"
codesign --verify --strict "$APP"

if [[ "${1:-}" == "--package" ]]; then
    mkdir -p dist
    ZIP="dist/Command-Jump-$VERSION.zip"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    (cd dist && shasum -a 256 "$(basename "$ZIP")" | tee "$(basename "$ZIP").sha256")
fi
