#!/usr/bin/env bash
# Build Command Center and install it as the LaunchAgent io.github.commandcenter (runs now and at login).
# Re-run to rebuild. `./install.sh uninstall` removes it.
# Data source and everything else: ~/.config/command-center/config.json (see config.example.json); CC_HOST=host:port
# in the environment still overrides the source. CC_CONFIG_FROM=<file> copies your own config into place.
# Another bundle location: CC_APP="$HOME/Applications/Command Center.app" ./install.sh. CC_ME=<machine id> names this
# Mac when its hostname does not contain a machine id from the config.
# Moving from an older install under another label: CC_LEGACY_LABEL=<old label> ./install.sh unloads that agent
# and copies its saved preferences (source host, last tab) to the new id once.
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LABEL="io.github.commandcenter"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
APP="${CC_APP:-$REPO/bin/Command Center.app}"
BIN="$APP/Contents/MacOS/command-center"

if [ "${1:-}" = "uninstall" ]; then
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  rm -f "$PLIST"
  echo "Removed $LABEL. The app stays at $APP."
  exit 0
fi

# One-time move from an older label: stop that agent, copy its saved preferences, never overwrite new ones.
LEGACY="${CC_LEGACY_LABEL:-}"
if [ -n "$LEGACY" ] && [ "$LEGACY" != "$LABEL" ]; then
  launchctl bootout "gui/$(id -u)/$LEGACY" 2>/dev/null || true
  rm -f "$HOME/Library/LaunchAgents/$LEGACY.plist"
  for k in host tab; do
    if v="$(defaults read "$LEGACY" "$k" 2>/dev/null)" && ! defaults read "$LABEL" "$k" >/dev/null 2>&1; then
      defaults write "$LABEL" "$k" "$v"
    fi
  done
  echo "Moved from $LEGACY."
fi

CC_APP="$APP" "$REPO/build.sh"
# CC_CONFIG_FROM=<file>: install your own tracked config as this Mac's one config file, so the data source lives
# in a file you keep under version control, not in a defaults key or a rebuilt binary.
if [ -n "${CC_CONFIG_FROM:-}" ]; then
  mkdir -p "$HOME/.config/command-center"
  install -m 644 "$CC_CONFIG_FROM" "$HOME/.config/command-center/config.json"
  echo "Config: $CC_CONFIG_FROM -> ~/.config/command-center/config.json"
fi
mkdir -p "$HOME/Library/LaunchAgents"
ENVBLOCK=""
if [ -n "${CC_ME:-}" ]; then
  ENVBLOCK="  <key>EnvironmentVariables</key><dict><key>CC_ME</key><string>$CC_ME</string></dict>"
fi
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$BIN</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>Crashed</key><true/></dict>
  <key>ProcessType</key><string>Interactive</string>
$ENVBLOCK
</dict>
</plist>
PL
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Installed $LABEL. Look at the menu bar."
