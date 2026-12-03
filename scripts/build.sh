#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
BUILD_DIR="${MINI_JARVIS_BUILD_DIR:-${TMPDIR:-/tmp}/mini-jarvis-build-$(id -u)}"
# Build outside Documents: FileProvider may attach FinderInfo to bundles, which codesign rejects.
swift build --scratch-path "$BUILD_DIR" -c release --product MiniJarvis
BIN_DIR="$(swift build --scratch-path "$BUILD_DIR" -c release --show-bin-path)"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/mini-jarvis-app.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/Mini Jarvis.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MiniJarvis" "$APP/Contents/MacOS/MiniJarvis"
cp scripts/Info.plist "$APP/Contents/Info.plist"
cp scripts/qwen_speech.py "$APP/Contents/Resources/qwen_speech.py"
if [[ -f scripts/AppIcon.icns ]]; then cp scripts/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"; fi
IDENTITY="$(bash scripts/signing.sh)"
KEYCHAIN="$HOME/Library/Application Support/Mini Jarvis/signing/signing.keychain-db"
/usr/bin/codesign --force --sign "$IDENTITY" --keychain "$KEYCHAIN" --identifier local.mini-jarvis --options runtime --entitlements scripts/Entitlements.plist --timestamp=none "$APP"
/usr/bin/codesign --verify --strict --verbose=2 "$APP"
OUTPUT_DIR="${MINI_JARVIS_OUTPUT_DIR:-/Applications}"
OUTPUT_APP="$OUTPUT_DIR/Mini Jarvis.app"
if /usr/bin/pgrep -x MiniJarvis >/dev/null; then
  printf 'Close Mini Jarvis before replacing the release bundle.\n' >&2
  exit 1
fi
mkdir -p "$OUTPUT_DIR" dist
/usr/bin/ditto --norsrc --noextattr "$APP" "$OUTPUT_APP"
/usr/bin/codesign --verify --strict --verbose=2 "$OUTPUT_APP"
if [[ -L "dist/Mini Jarvis.app" ]]; then
  ln -sfn "$OUTPUT_APP" "dist/Mini Jarvis.app"
elif [[ ! -e "dist/Mini Jarvis.app" ]]; then
  ln -s "$OUTPUT_APP" "dist/Mini Jarvis.app"
fi
/usr/bin/ditto -c -k --keepParent --norsrc "$OUTPUT_APP" "dist/MiniJarvis.zip"
printf '\nReady: %s\nArchive: %s/dist/MiniJarvis.zip\n' "$OUTPUT_APP" "$PWD"
