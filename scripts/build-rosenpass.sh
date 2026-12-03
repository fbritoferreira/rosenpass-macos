#!/usr/bin/env bash
#
# Build the rosenpass binary for this Mac from a pinned upstream tag.
#
# The upstream aarch64-darwin release artifact is dynamically linked against a
# Nix store libsodium path (/nix/store/...), so it does not run on a normal Mac.
# Building from source is the only portable option until upstream ships a
# properly linked darwin build.

set -euo pipefail

VERSION="${1:-v0.2.3}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/.build/src"
OUT="$ROOT/.build/bin"

command -v cargo >/dev/null || { echo "cargo not found: brew install rust" >&2; exit 1; }
command -v brew >/dev/null || { echo "brew not found" >&2; exit 1; }

mkdir -p "$SRC" "$OUT"

if [[ ! -d "$SRC/.git" ]]; then
  git clone --depth 1 --branch "$VERSION" https://github.com/rosenpass/rosenpass "$SRC"
else
  git -C "$SRC" fetch --depth 1 origin "refs/tags/$VERSION:refs/tags/$VERSION" 2>/dev/null || true
  git -C "$SRC" checkout -q "$VERSION"
fi

# liboqs bindings need libclang; Homebrew's llvm is the reliable source.
export LIBCLANG_PATH="${LIBCLANG_PATH:-$(brew --prefix llvm)/lib}"

echo "building rosenpass $VERSION"
( cd "$SRC" && cargo build --release )

install -m 0755 "$SRC/target/release/rosenpass" "$OUT/rosenpass"
codesign --force --sign - "$OUT/rosenpass" >/dev/null 2>&1 || true

# A /nix/store dependency is the failure mode that makes the upstream darwin
# artifact unusable. Refuse to hand back a binary that has one.
if grep -q '/nix/store' < <(otool -L "$OUT/rosenpass"); then
  echo "error: built binary references /nix/store; link against Homebrew libsodium" >&2
  exit 1
fi

"$OUT/rosenpass" --help >/dev/null
echo "built $OUT/rosenpass"
otool -L "$OUT/rosenpass" | sed -n '2,4p'
