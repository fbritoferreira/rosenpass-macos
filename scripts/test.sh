#!/usr/bin/env bash
#
# Checks that do not need a gateway or root: the built binary runs, links
# correctly, can produce a keypair, completes a real post-quantum exchange over
# loopback, and the agent's plist is valid.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/.build/bin/rosenpass"

fail() { echo "FAIL: $*" >&2; exit 1; }

[[ -x "$BIN" ]] || fail "missing $BIN (run make build)"

"$BIN" --help >/dev/null || fail "rosenpass does not run"

grep -q '/nix/store' < <(otool -L "$BIN") && fail "binary links against /nix/store"
echo "ok: binary runs and links against Homebrew libraries"

TMP="$(mktemp -d)"
pids=()
cleanup() {
  local p
  for p in "${pids[@]:-}"; do
    kill "$p" 2>/dev/null || true
    wait "$p" 2>/dev/null || true
  done
  rm -rf "$TMP"
}
trap cleanup EXIT

"$BIN" gen-keys --secret-key "$TMP/test.sec" --public-key "$TMP/test.pub"
[[ -s "$TMP/test.sec" ]] || fail "empty secret key"
[[ -s "$TMP/test.pub" ]] || fail "empty public key"
cmp -s "$TMP/test.pub" "$TMP/test.sec" && fail "keys are identical"
echo "ok: key generation"

# --- exchange over loopback -------------------------------------------------
#
# Two instances must derive the same PSK. That agreement is the whole point: a
# different key on each end is a dead tunnel. Side A starts first; simultaneous
# initiation makes both sides cross sessions and briefly disagree, so this
# mirrors a real client dialling a gateway that is already listening.

"$BIN" gen-keys --secret-key "$TMP/a.sec" --public-key "$TMP/a.pub"
"$BIN" gen-keys --secret-key "$TMP/b.sec" --public-key "$TMP/b.pub"

PORT=$(( 52000 + (RANDOM % 400) * 2 ))

"$BIN" exchange public-key "$TMP/a.pub" secret-key "$TMP/a.sec" \
  listen "127.0.0.1:$PORT" \
  peer public-key "$TMP/b.pub" endpoint "127.0.0.1:$((PORT + 1))" \
       outfile "$TMP/a.out" >"$TMP/a.log" 2>&1 &
pids+=("$!")

sleep 2

"$BIN" exchange public-key "$TMP/b.pub" secret-key "$TMP/b.sec" \
  listen "127.0.0.1:$((PORT + 1))" \
  peer public-key "$TMP/a.pub" endpoint "127.0.0.1:$PORT" \
       outfile "$TMP/b.out" >"$TMP/b.log" 2>&1 &
pids+=("$!")

for _ in $(seq 1 60); do
  [[ -s "$TMP/a.out" && -s "$TMP/b.out" ]] && break
  sleep 0.5
done

cleanup_processes() {
  local p
  for p in "${pids[@]:-}"; do
    kill "$p" 2>/dev/null || true
    wait "$p" 2>/dev/null || true
  done
  pids=()
}

[[ -s "$TMP/a.out" ]] || fail "side A produced no PSK: $(tail -3 "$TMP/a.log")"
[[ -s "$TMP/b.out" ]] || fail "side B produced no PSK: $(tail -3 "$TMP/b.log")"

cleanup_processes

cmp -s "$TMP/a.out" "$TMP/b.out" || fail "sides disagree on the PSK"
[[ "$(wc -c <"$TMP/a.out" | tr -d ' ')" == "44" ]] \
  || fail "PSK is not a base64-encoded 32-byte key"
echo "ok: post-quantum exchange produced an agreed 32-byte PSK"

plutil -lint "$ROOT/agent/com.rosenpass.macos.agent.plist" >/dev/null \
  || fail "plist is not valid"
echo "ok: plist"

grep -q 'com.rosenpass.macos.agent' "$ROOT/scripts/install-agent.sh" \
  || fail "install script and plist labels disagree"
echo "ok: labels"

if command -v shellcheck >/dev/null; then
  shellcheck "$ROOT"/scripts/*.sh || fail "shellcheck"
  echo "ok: shellcheck"
else
  echo "skip: shellcheck not installed"
fi

echo "all checks passed"
