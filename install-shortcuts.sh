#!/usr/bin/env bash
# Installs "ChemFoam Hotkeys": a background helper with system-wide keyboard shortcuts
#   ⌃⌥⌘R  start / restart ChemFoam and copy the any-network link
#   ⌃⌥⌘S  stop ChemFoam
#   ⌃⌥⌘L  copy the current link
# It starts automatically at login. Remove with ./uninstall-shortcuts.sh
set -e
DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
APP="$HOME/Applications/ChemFoam.app"
LABEL="com.chemfoam.hotkeys"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

echo "🔨 Building hotkey helper..."
(cd "$DIR/macos-host" && swift build -c release --product chemfoam-hotkeys 2>&1 | tail -n 1)

# Stop a previous copy
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true

# Wrap the binary in a small app bundle (stable identity for macOS permissions, no Dock icon)
mkdir -p "$APP/Contents/MacOS" "$HOME/Library/LaunchAgents"
cp "$DIR/macos-host/.build/release/chemfoam-hotkeys" "$APP/Contents/MacOS/ChemFoamHotkeys"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.chemfoam.app</string>
  <key>CFBundleName</key><string>ChemFoam</string>
  <key>CFBundleDisplayName</key><string>ChemFoam</string>
  <key>CFBundleExecutable</key><string>ChemFoamHotkeys</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSUIElement</key><true/>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSSupportsSuddenTermination</key><false/>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
EOF
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

# Launch at login and keep running
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/ChemFoamHotkeys</string></array>
  <key>EnvironmentVariables</key><dict>
    <key>CHEMFOAM_DIR</key><string>$DIR</string>
    <key>PATH</key><string>/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>/tmp/chemfoam-hotkeys.log</string>
  <key>StandardErrorPath</key><string>/tmp/chemfoam-hotkeys.log</string>
</dict></plist>
EOF

launchctl bootstrap "gui/$(id -u)" "$PLIST"
sleep 1

echo ""
echo "✅ ChemFoam keyboard shortcuts installed (they also start automatically at login):"
echo "   ⌃⌥⌘R   Start / restart ChemFoam → any-network link copied to clipboard"
echo "   ⌃⌥⌘S   Stop ChemFoam"
echo "   ⌃⌥⌘L   Copy the current link to clipboard"
echo "   (⌃ Control + ⌥ Option + ⌘ Command + key)"
echo ""
echo "Remove with: ./uninstall-shortcuts.sh"
