#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-0.1.0}"
APP_PATH="$PWD/dist/NotchPing.app"
DMG_PATH="$PWD/dist/NotchPing-${VERSION}-arm64.dmg"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

# Rebuild fresh app bundle first
./scripts/build-app.sh

cp -R "$APP_PATH" "$STAGE_DIR/NotchPing.app"
ln -s /Applications "$STAGE_DIR/Applications"

cat > "$STAGE_DIR/First-Run-Note.txt" <<'EOF'
NotchPing (Free Public Beta - Unsigned Ad-hoc Build)
=====================================================
1. Drag NotchPing.app into the Applications folder.
2. Because this free early beta is not yet notarized with an Apple Developer certificate,
   macOS Gatekeeper may show a warning on first launch.
3. To open safely:
   - Right-click (or Control-click) NotchPing.app in Applications -> Open -> Open, OR
   - Run in Terminal: xattr -cr /Applications/NotchPing.app && open /Applications/NotchPing.app

Quick Tips:
- Click the half-circle icon in the top-right menu bar to run the 10s Demo Sequence,
  install/uninstall the Claude Code hook, or copy the Codex/CLI one-liner.
EOF

rm -f "$DMG_PATH"
hdiutil create \
  -volname "NotchPing ${VERSION}" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

shasum -a 256 "$DMG_PATH"
ls -lh "$DMG_PATH"
