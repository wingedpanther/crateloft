#!/bin/zsh
# Builds Crateloft.app and signs it with your first Apple Development identity (CRATELOFT_SIGN overrides; "-" signs ad hoc).
#   scripts/bundle.sh          build into $CRATELOFT_OUT (default $TMPDIR/crateloft-out)
#   scripts/bundle.sh --open   build, then quit any running Crateloft and open the new one
#   CRATELOFT_ARCHS="arm64 x86_64" scripts/bundle.sh   universal build, for releases
#   CRATELOFT_VERSION=0.2.0 scripts/bundle.sh          sets the app's version (default 0.1.0)
set -euo pipefail
cd "${0:A:h}/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
scratch="${CRATELOFT_SCRATCH:-${TMPDIR%/}/crateloft-build}"
out="${CRATELOFT_OUT:-${TMPDIR%/}/crateloft-out}"
version="${CRATELOFT_VERSION:-0.1.0}"

archs=()
for a in ${=CRATELOFT_ARCHS:-}; do archs+=(--arch "$a"); done
swift build -c release --scratch-path "$scratch" "${archs[@]}"
bin="$(swift build -c release --scratch-path "$scratch" "${archs[@]}" --show-bin-path)"
app="$out/Crateloft.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Crateloft" "$app/Contents/MacOS/Crateloft"
# The privileged helper. SMAppService finds the plist in Contents/Library/LaunchDaemons and
# launchd runs BundleProgram as root once the user approves it in Login Items.
cp "$bin/CrateloftHelper" "$app/Contents/MacOS/CrateloftHelper"
mkdir -p "$app/Contents/Library/LaunchDaemons"
cat > "$app/Contents/Library/LaunchDaemons/io.github.wingedpanther.crateloft.helper.plist" <<'HELPER'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>io.github.wingedpanther.crateloft.helper</string>
  <key>BundleProgram</key><string>Contents/MacOS/CrateloftHelper</string>
  <key>MachServices</key><dict><key>io.github.wingedpanther.crateloft.helper</key><true/></dict>
  <key>AssociatedBundleIdentifiers</key><array><string>io.github.wingedpanther.crateloft</string></array>
</dict>
</plist>
HELPER

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>io.github.wingedpanther.crateloft</string>
  <key>CFBundleName</key><string>Crateloft</string>
  <key>CFBundleDisplayName</key><string>Crateloft</string>
  <key>CFBundleExecutable</key><string>Crateloft</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# The icon is added once one is approved (scripts/icon.swift draws the candidates).
if [[ -f Resources/AppIcon.icns ]]; then
  cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$app/Contents/Info.plist" >/dev/null
fi

# A stable identity keeps the Full Disk Access grant across rebuilds. Ad hoc changes it every build.
identity="${CRATELOFT_SIGN:-$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 -o '"Apple Development[^"]*"' | tr -d '"' || true)}"
# The helper is signed first, with its own identifier, so Crateloft can check who it's talking to.
codesign --force --sign "${identity:--}" --identifier io.github.wingedpanther.crateloft.helper "$app/Contents/MacOS/CrateloftHelper"
codesign --force --sign "${identity:--}" "$app"
echo "built $app"

if [[ "${1:-}" == "--open" ]]; then
  pkill -x Crateloft 2>/dev/null || true
  open "$app"
fi
