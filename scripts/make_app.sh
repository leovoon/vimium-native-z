#!/bin/sh
# Assemble the macOS application bundle for vimium-native.
#
# Usage: make_app.sh <executable>
#
# The bundle is written to <repo>/zig-out/Vimium Native.app. It is a menu-bar
# agent (LSUIElement), so it has no Dock icon; launch it from Finder, Spotlight,
# or `open`. Assets and the Info.plist are read relative to this script, so the
# command works from any working directory.
set -eu

if [ "$#" -lt 1 ]; then
    echo "usage: make_app.sh <executable>" >&2
    exit 1
fi

BINARY=$1
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT_DIR="$ROOT/zig-out"
APP="$OUT_DIR/Vimium Native.app"
CONTENTS="$APP/Contents"

rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

cp "$BINARY" "$CONTENTS/MacOS/vimium-native"
chmod +x "$CONTENTS/MacOS/vimium-native"
cp "$ROOT/assets/Info.plist" "$CONTENTS/Info.plist"
printf 'APPL????' > "$CONTENTS/PkgInfo"

# Build AppIcon.icns from the 1024px master, when the icon tools are present.
PNG="$ROOT/assets/AppIcon.png"
if [ -f "$PNG" ] && command -v sips >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
    TMP_DIR=$(mktemp -d)
    ICONSET="$TMP_DIR/AppIcon.iconset"
    mkdir -p "$ICONSET"
    sips -z 16 16 "$PNG" --out "$ICONSET/icon_16x16.png" >/dev/null
    sips -z 32 32 "$PNG" --out "$ICONSET/icon_16x16@2x.png" >/dev/null
    sips -z 32 32 "$PNG" --out "$ICONSET/icon_32x32.png" >/dev/null
    sips -z 64 64 "$PNG" --out "$ICONSET/icon_32x32@2x.png" >/dev/null
    sips -z 128 128 "$PNG" --out "$ICONSET/icon_128x128.png" >/dev/null
    sips -z 256 256 "$PNG" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
    sips -z 256 256 "$PNG" --out "$ICONSET/icon_256x256.png" >/dev/null
    sips -z 512 512 "$PNG" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
    sips -z 512 512 "$PNG" --out "$ICONSET/icon_512x512.png" >/dev/null
    cp "$PNG" "$ICONSET/icon_512x512@2x.png"
    iconutil -c icns "$ICONSET" -o "$CONTENTS/Resources/AppIcon.icns"
    rm -rf "$TMP_DIR"
fi

# Ad-hoc signature. Without a Developer ID this is the best we can do; it gives
# the bundle a stable identity for LaunchServices and TCC.
if command -v codesign >/dev/null 2>&1; then
    codesign --force --sign - "$APP" >/dev/null 2>&1 ||
        echo "make_app: warning: ad-hoc codesign failed" >&2
fi

echo "make_app: wrote $APP"
