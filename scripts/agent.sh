#!/usr/bin/env bash
#
# Root agent: brings up the WireGuard interface, then keeps rosenpass running so
# the peer's PSK stays fresh. Installed to /usr/local/libexec/rosenpass-macos/.
#
# Runs under launchd as root. Restarts rosenpass forever; a dead rosenpass is not
# a dead tunnel, because both sides keep the last exchanged key.

set -uo pipefail
umask 077

CONFIG_DIR="/usr/local/etc/rosenpass-macos"
CONFIG="$CONFIG_DIR/config.env"
STATUS_DIR="/usr/local/var/rosenpass-macos"
STATUS_FILE="$STATUS_DIR/status"
KEY_FILE="$CONFIG_DIR/last-psk"
PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PATH

log() { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $*"; }

[[ -r "$CONFIG" ]] || { log "missing $CONFIG"; exit 1; }
# shellcheck source=/dev/null
source "$CONFIG"

: "${WG_INTERFACE:?WG_INTERFACE missing}"
: "${WG_PEER_PUBLIC_KEY:?WG_PEER_PUBLIC_KEY missing}"
: "${ROSENPASS_LISTEN:?ROSENPASS_LISTEN missing}"
: "${ROSENPASS_PEER_PUBLIC_KEY_FILE:?ROSENPASS_PEER_PUBLIC_KEY_FILE missing}"
: "${ROSENPASS_PEER_ENDPOINT:?ROSENPASS_PEER_ENDPOINT missing}"

[[ -r "$ROSENPASS_PEER_PUBLIC_KEY_FILE" ]] || {
  log "missing gateway Rosenpass public key: $ROSENPASS_PEER_PUBLIC_KEY_FILE"
  exit 1
}

WG_CONF="/etc/wireguard/${WG_INTERFACE}.conf"
export WG_CONF

mkdir -p "$STATUS_DIR"
chmod 0755 "$STATUS_DIR"

# The menu-bar app reads this file. It contains a fingerprint, never the key.
publish_status() {
  local fp now
  [[ -s "$KEY_FILE" ]] || return 0
  fp="$(shasum -a 256 "$KEY_FILE" | cut -c1-16)"
  now="$(date +%s)"
  printf '{"lastExchange":%s,"pskFingerprint":"%s","endpoint":"%s"}\n' \
    "$now" "$fp" "$ROSENPASS_PEER_ENDPOINT" >"$STATUS_FILE.tmp"
  chmod 0644 "$STATUS_FILE.tmp"
  mv "$STATUS_FILE.tmp" "$STATUS_FILE"
}

cleanup() {
  log "bringing ${WG_INTERFACE} down"
  wg-quick down "$WG_CONF" >/dev/null 2>&1 || true
}
trap cleanup EXIT INT TERM

log "bringing ${WG_INTERFACE} up"
if ! wg-quick up "$WG_CONF" 2>&1 | sed 's/^/wg-quick: /'; then
  log "wg-quick failed; exiting so launchd retries"
  exit 1
fi

# wg-quick picks the utun number, so resolve the device by peer key.
resolve_iface() {
  local i
  for _ in $(seq 1 20); do
    for i in $(wg show interfaces 2>/dev/null); do
      if grep -qxF "$WG_PEER_PUBLIC_KEY" < <(wg show "$i" peers 2>/dev/null); then
        echo "$i"
        return 0
      fi
    done
    sleep 0.5
  done
  return 1
}

IFACE="$(resolve_iface)" || { log "no interface has peer $WG_PEER_PUBLIC_KEY"; exit 1; }
log "rosenpass will inject PSKs into $IFACE"

while true; do
  # Rosenpass prints "output-key peer ... exchanged" on stdout after each
  # successful rotation. Forward every line to the log and publish a status on
  # the ones that matter.
  rosenpass exchange \
    public-key "$CONFIG_DIR/rosenpass.pub" \
    secret-key "$CONFIG_DIR/rosenpass.sec" \
    listen "$ROSENPASS_LISTEN" \
    peer public-key "$ROSENPASS_PEER_PUBLIC_KEY_FILE" \
    endpoint "$ROSENPASS_PEER_ENDPOINT" \
    outfile "$KEY_FILE" \
    wireguard "$IFACE" "$WG_PEER_PUBLIC_KEY" 2>&1 |
    while IFS= read -r line; do
      echo "rosenpass: $line"
      case "$line" in
        *"exchanged") publish_status ;;
      esac
    done
  log "rosenpass exited; restarting in 5s"
  sleep 5
done
