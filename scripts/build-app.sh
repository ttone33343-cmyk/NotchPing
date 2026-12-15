#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Opt in only when a managed launcher disallows SwiftPM's nested manifest sandbox.
spm_build() {
    if [ "${NOTCHPING_SWIFTPM_NO_NESTED_SANDBOX:-0}" = 1 ]; then
        swift build "$@" --disable-sandbox
    else
        swift build "$@"
    fi
}
spm_build -c release
bin_dir="$(spm_build -c release --show-bin-path)"
app="$PWD/dist/NotchPing.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
/usr/bin/install -m 755 "$bin_dir/NotchPing" "$app/Contents/MacOS/NotchPing"
/usr/bin/install -m 644 AppInfo.plist "$app/Contents/Info.plist"
if [ -f "Resources/AppIcon.icns" ]; then
    /usr/bin/install -m 644 Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
fi
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/bin/codesign --force --deep --sign - "$app"
/usr/bin/codesign --verify --deep --strict "$app"
printf '\n%s\n' "$app"
