#!/usr/bin/env bash
#
# Install the root agent: keys, WireGuard config, LaunchDaemon.
# Idempotent. Re-running rotates nothing; anything that exists is left alone.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG_DIR="/usr/local/etc/rosenpass-macos"
CONFIG="$CONFIG_DIR/config.env"
LIBEXEC="/usr/local/libexec/rosenpass-macos"
STATUS_DIR="/usr/local/var/rosenpass-macos"
PLIST="/Library/LaunchDaemons/com.rosenpass.macos.agent.plist"
LABEL="com.rosenpass.macos.agent"
ROSENPASS="$ROOT/.build/bin/rosenpass"

[[ "$(id -u)" == "0" ]] || { echo "run with sudo" >&2; exit 1; }

for bin in wg wg-quick wireguard-go; do
  command -v "$bin" >/dev/null || {
    echo "missing $bin: brew install wireguard-tools wireguard-go" >&2
    exit 1
  }
done
[[ -x "$ROSENPASS" ]] || { echo "missing $ROSENPASS: run make build" >&2; exit 1; }

install -d -m 0700 -o root -g wheel "$CONFIG_DIR"

if [[ ! -f "$CONFIG" ]]; then
  install -m 0600 -o root -g wheel "$ROOT/agent/config.env.example" "$CONFIG"
  echo
  echo "Wrote $CONFIG"
  echo "Fill it in, then re-run: sudo make install-agent"
  exit 1
fi

# shellcheck source=/dev/null
source "$CONFIG"

if grep -q 'REPLACE_ME' "$CONFIG"; then
  echo "$CONFIG still has REPLACE_ME placeholders" >&2
  exit 1
fi
: "${WG_INTERFACE:?}" "${WG_ADDRESS:?}" "${WG_PEER_PUBLIC_KEY:?}" "${WG_ENDPOINT:?}"

# --- keys -------------------------------------------------------------------

WG_KEY="$CONFIG_DIR/wg-private.key"
if [[ ! -f "$WG_KEY" ]]; then
  ( umask 077; wg genkey > "$WG_KEY" )
  echo "generated WireGuard private key"
fi
chmod 600 "$WG_KEY"
WG_PUB="$(wg pubkey < "$WG_KEY")"

if [[ ! -f "$CONFIG_DIR/rosenpass.sec" || ! -f "$CONFIG_DIR/rosenpass.pub" ]]; then
  ( umask 077
    "$ROSENPASS" gen-keys \
      --secret-key "$CONFIG_DIR/rosenpass.sec" \
      --public-key "$CONFIG_DIR/rosenpass.pub" )
  echo "generated Rosenpass keypair"
fi
chmod 600 "$CONFIG_DIR/rosenpass.sec" "$CONFIG_DIR/rosenpass.pub"

if [[ ! -r "${ROSENPASS_PEER_PUBLIC_KEY_FILE:-}" ]]; then
  echo "Missing the gateway's Rosenpass public key file." >&2
  echo "Copy it from the gateway to $CONFIG_DIR/gateway.rosenpass.pub, then update" >&2
  echo "$CONFIG and re-run. Example:" >&2
  echo "  scp gateway:/etc/rosenpass/rosenpass.pub $CONFIG_DIR/gateway.rosenpass.pub" >&2
  exit 1
fi

# --- WireGuard config -------------------------------------------------------

install -d -m 0700 /etc/wireguard
WG_CONF="/etc/wireguard/${WG_INTERFACE}.conf"

PSK_LINE=""
if [[ "${WG_SEED_RANDOM_PSK:-0}" == "1" ]] && ! grep -q '^PresharedKey' "$WG_CONF" 2>/dev/null; then
  PSK_LINE="PresharedKey = $(wg genpsk)"
fi

{
  echo "[Interface]"
  echo "Address = ${WG_ADDRESS}"
  echo "PrivateKey = $(cat "$WG_KEY")"
  [[ -n "${WG_DNS:-}" ]] && echo "DNS = ${WG_DNS}"
  echo
  echo "[Peer]"
  echo "PublicKey = ${WG_PEER_PUBLIC_KEY}"
  echo "Endpoint = ${WG_ENDPOINT}"
  echo "AllowedIPs = ${WG_ALLOWED_IPS:-10.98.0.0/24, 10.99.0.0/24}"
  echo "PersistentKeepalive = ${WG_KEEPALIVE:-25}"
  [[ -n "$PSK_LINE" ]] && echo "$PSK_LINE"
} > "$WG_CONF"
chmod 600 "$WG_CONF"

# --- launchd ----------------------------------------------------------------

install -d -m 0755 -o root -g wheel "$LIBEXEC"
install -m 0755 -o root -g wheel "$ROOT/scripts/agent.sh" "$LIBEXEC/agent.sh"
install -m 0644 -o root -g wheel "$ROOT/agent/com.rosenpass.macos.agent.plist" "$PLIST"

# The menu-bar app reads this directory as a normal user.
install -d -m 0755 -o root -g wheel "$STATUS_DIR"

launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true
launchctl bootstrap system "$PLIST"
launchctl kickstart -k "system/$LABEL"

echo
echo "Installed $LABEL"
echo
echo "This Mac's WireGuard public key: $WG_PUB"
echo "This Mac's Rosenpass public key file: $CONFIG_DIR/rosenpass.pub"
echo
echo "Copy that file to the gateway and add it as a peer there:"
echo "  scp $CONFIG_DIR/rosenpass.pub gateway:/etc/rosenpass/peers/$(scutil --get LocalHostName 2>/dev/null || hostname).pub"
echo
echo "Verify with:"
echo "  sudo wg show ${WG_INTERFACE} preshared-keys"
echo "  cat $STATUS_DIR/status"
echo "  tail -f /var/log/rosenpass-macos.log"
