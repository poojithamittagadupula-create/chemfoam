#!/usr/bin/env bash
# Removes the ChemFoam keyboard-shortcut helper (ChemFoam itself is not touched)
LABEL="com.chemfoam.hotkeys"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/ChemFoam.app"
echo "✅ ChemFoam keyboard shortcuts removed."
