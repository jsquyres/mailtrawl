#!/bin/bash
# Builds MailTrawl.app (release) into ./build.
#
#   scripts/build-app.sh            build ./build/MailTrawl.app
#   scripts/build-app.sh --install  also copy it to /Applications
#   scripts/build-app.sh --zip      also make ./build/MailTrawl-VERSION.zip
#
# It is built for this Mac's processor, unless ARCHS says otherwise:
# ARCHS="arm64 x86_64" makes one app for both kinds, as releases are.
# VERSION is taken from version.txt, which Release Please keeps. Unless
# RELEASE=1, the app also says that it isn't a release (see version.sh).
#
# Signing: set SIGN_IDENTITY to a code-signing identity to sign with it.
# Otherwise the app is signed ad hoc, which means macOS treats every
# rebuild as a new app and Full Disk Access must be granted again.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT=$(pwd)
APP="$ROOT/build/MailTrawl.app"
BUNDLE_ID="${BUNDLE_ID:-local.mailtrawl.MailTrawl}"
VERSION=$(cat version.txt)
FULL_VERSION=$(scripts/version.sh)

case "${1:-}" in
    "" | --install | --zip) ;;
    *) echo "usage: scripts/build-app.sh [--install | --zip]" >&2; exit 2 ;;
esac

BINS=()
if [[ -z "${ARCHS:-}" ]]; then
    swift build -c release --product MailTrawl
    BINS+=("$(swift build -c release --show-bin-path)/MailTrawl")
else
    for arch in $ARCHS; do
        # Each in a place of its own: SwiftPM may use one path for both.
        OPTIONS=(-c release --triple "$arch-apple-macosx14.0" --scratch-path "$ROOT/.build/$arch")
        swift build "${OPTIONS[@]}" --product MailTrawl
        BINS+=("$(swift build "${OPTIONS[@]}" --show-bin-path)/MailTrawl")
    done
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/MailTrawl"

# Icon, from the supplied branding artwork (Branding/AppIcon).
ICNS="$ROOT/build/AppIcon.icns"
TMP=$(mktemp -d)
SET="$TMP/AppIcon.iconset"
mkdir "$SET"
# macOS 26 frames icons that aren't full-bleed, so derive one (see the script).
swift "$ROOT/scripts/fullbleed-icon.swift" "$ROOT/Branding/AppIcon/icon-1024.png" "$TMP/full.png"
for s in 16 32 128 256 512; do
    sips -z $s $s "$TMP/full.png" --out "$SET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) "$TMP/full.png" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o "$ICNS"
rm -rf "$TMP"
cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Branding/MailTrawlWelcome.png" "$ROOT/LICENSE" "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>MailTrawl</string>
    <key>CFBundleDisplayName</key><string>MailTrawl</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>MailTrawl</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>MailTrawlVersion</key><string>${FULL_VERSION}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSSupportsAutomaticTermination</key><false/>
    <key>LSUIElement</key><true/>
    <key>NSContactsUsageDescription</key><string>MailTrawl can suggest names and addresses from Contacts while you type a from: or to: search. It only reads Contacts, and only when you turn this on in Settings.</string>
</dict>
</plist>
PLIST

# The hardened runtime blocks Contacts unless the app is entitled to ask.
ENT="$ROOT/scripts/MailTrawl.entitlements"
# Sign with the stable local certificate when it exists (see
# make-signing-cert.sh), so macOS keeps MailTrawl's permissions across
# rebuilds; otherwise ad hoc. SIGN_IDENTITY overrides both.
if [[ -z "${SIGN_IDENTITY:-}" ]] &&
    [[ "$(security find-identity -v -p codesigning 2>/dev/null)" == *'"MailTrawl Local Signing"'* ]]; then
    SIGN_IDENTITY="MailTrawl Local Signing"
fi
codesign --force --options runtime --entitlements "$ENT" --sign "${SIGN_IDENTITY:--}" "$APP"
echo "Signed with: ${SIGN_IDENTITY:-ad hoc}"

# The bundle is recreated at the same path on every build, and Finder keeps
# showing whatever icon it cached for that path. Re-register the app with
# Launch Services and bump its date so Finder reloads the icon.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
touch "$APP"
"$LSREGISTER" -f "$APP" >/dev/null 2>&1 || true
echo "Built $APP, version $FULL_VERSION"

if [[ "${1:-}" == "--install" ]]; then
    rm -rf /Applications/MailTrawl.app
    cp -R "$APP" /Applications/
    touch /Applications/MailTrawl.app
    "$LSREGISTER" -f /Applications/MailTrawl.app >/dev/null 2>&1 || true
    echo "Installed /Applications/MailTrawl.app"
fi

if [[ "${1:-}" == "--zip" ]]; then
    ZIP="$ROOT/build/MailTrawl-${FULL_VERSION%% *}.zip"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    # Check what people will unpack, not what was packed.
    CHECK=$(mktemp -d)
    ditto -x -k "$ZIP" "$CHECK"
    codesign --verify --deep --strict "$CHECK/MailTrawl.app"
    echo "Made $ZIP ($(lipo -archs "$CHECK/MailTrawl.app/Contents/MacOS/MailTrawl"))"
    rm -rf "$CHECK"
fi
