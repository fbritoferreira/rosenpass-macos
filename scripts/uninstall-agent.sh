#!/usr/bin/env bash
#
# Remove the agent, its keys and its WireGuard config. Does not touch anything
# that was not installed by install-agent.sh.

set -euo pipefail

CONFIG_DIR="/usr/local/etc/rosenpass-macos"
CONFIG="$CONFIG_DIR/config.env"
LIBEXEC="/usr/local/libexec/rosenpass-macos"
STATUS_DIR="/usr/local/var/rosenpass-macos"
PLIST="/Library/LaunchDaemons/com.rosenpass.macos.agent.plist"
LABEL="com.rosenpass.macos.agent"

[[ "$(id -u)" == "0" ]] || { echo "run with sudo" >&2; exit 1; }

WG_INTERFACE=""
if [[ -r "$CONFIG" ]]; then
  # shellcheck source=/dev/null
  source "$CONFIG"
  WG_INTERFACE="${WG_INTERFACE:-}"
fi

launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true
rm -f "$PLIST"

[[ -n "$WG_INTERFACE" && -f "/etc/wireguard/${WG_INTERFACE}.conf" ]] && {
  wg-quick down "/etc/wireguard/${WG_INTERFACE}.conf" >/dev/null 2>&1 || true
  rm -f "/etc/wireguard/${WG_INTERFACE}.conf"
}

rm -rf "$LIBEXEC"
rm -rf "$STATUS_DIR"
rm -rf "$CONFIG_DIR"

echo "Removed $LABEL and its local material."
