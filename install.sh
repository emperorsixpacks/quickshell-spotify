#!/usr/bin/env bash
# Installs the Spotify popup into a quickshell config and wires it into shell.qml.
# Usage: ./install.sh [path-to-quickshell-config]   (default: ~/.config/quickshell)
set -euo pipefail

QS_DIR="${1:-$HOME/.config/quickshell}"
SRC="$(cd "$(dirname "$0")" && pwd)"
SHELL_QML="$QS_DIR/shell.qml"

[ -f "$SHELL_QML" ] || { echo "No shell.qml in $QS_DIR"; exit 1; }

mkdir -p "$QS_DIR/SpotifyApp"
cp "$SRC/SpotifyWindow.qml" "$QS_DIR/SpotifyApp/"
echo "✓ copied SpotifyWindow.qml"

if [ ! -f "$QS_DIR/CustomTheme/Theme.qml" ]; then
  mkdir -p "$QS_DIR/CustomTheme"
  cp "$SRC/examples/CustomTheme/Theme.qml" "$QS_DIR/CustomTheme/"
  echo "✓ installed a minimal CustomTheme/Theme.qml (none found)"
fi

if ! grep -q 'import "SpotifyApp"' "$SHELL_QML"; then
  # add the import after the last existing import, and the window inside ShellRoot
  last_import=$(grep -n '^import ' "$SHELL_QML" | tail -1 | cut -d: -f1)
  sed -i "${last_import}a import \"SpotifyApp\"" "$SHELL_QML"
  sed -i '0,/ShellRoot {/s//ShellRoot {\n    SpotifyWindow {}/' "$SHELL_QML"
  echo "✓ patched shell.qml"
else
  echo "• shell.qml already imports SpotifyApp"
fi

echo
echo "Done. Reload quickshell (qs kill; qs) and try:  qs ipc call spotify toggle"
echo "Waybar button: see examples/waybar/"
