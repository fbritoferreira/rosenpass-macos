# rosenpass-macos

Post-quantum WireGuard for macOS.

WireGuard's handshake is X25519 only, so recorded traffic can be decrypted later if
the curve falls. [Rosenpass](https://rosenpass.eu/) performs a separate post-quantum
key exchange (Classic McEliece + Kyber) and pushes a fresh pre-shared key into
WireGuard roughly every two minutes. WireGuard's keypair never changes, so **nothing
has to be re-issued or re-downloaded when keys rotate**.

This repo packages that for macOS: a root agent (Rosenpass + `wireguard-go`) and a
menu-bar app to start, stop and inspect it.

> Not affiliated with, or endorsed by, the Rosenpass project or the WireGuard project.
> "Rosenpass" and "WireGuard" are used only to describe what this software talks to.

## Status

| Piece | State | Needs |
| --- | --- | --- |
| `agent/` — Rosenpass + WireGuard tunnel daemon | works today | nothing (unsigned) |
| `app/` — menu-bar controller | builds and runs unsigned | nothing (unsigned) |
| `.app` with a Network Extension (on-demand, system VPN UI) | not built | paid Apple Developer account |

A Network Extension cannot load unsigned, so the on-demand/system-VPN variant is
deferred. See [docs/SIGNING.md](docs/SIGNING.md). The agent path needs no Apple
account and no notarisation.

## Quick start

Requires an Apple Silicon Mac, Homebrew, and macOS 13+.

```sh
make deps
make build
make test
```

Generate the keys and install the agent:

```sh
sudo make install-agent
```

The installer writes `/usr/local/etc/rosenpass-macos/config.env` on first run and
stops so you can fill it in. Only two values have no default: the gateway's
WireGuard key/endpoint, and the gateway's Rosenpass public key **file**. Rosenpass
keys are raw binary (a McEliece public key is about 512 KB), so they are copied as
files, never pasted as strings:

```sh
sudo scp gateway:/etc/rosenpass/rosenpass.pub \
  /usr/local/etc/rosenpass-macos/gateway.rosenpass.pub
sudo chmod 600 /usr/local/etc/rosenpass-macos/gateway.rosenpass.pub
sudo "$EDITOR" /usr/local/etc/rosenpass-macos/config.env
sudo make install-agent
```

It prints the path to this Mac's Rosenpass public key. Copy that to the gateway and
add it as a peer there. Then:

```sh
sudo launchctl print system/com.rosenpass.macos.agent | head -5
sudo wg show <iface> preshared-keys
cat /usr/local/var/rosenpass-macos/status
tail -f /var/log/rosenpass-macos.log
```

The `preshared-keys` right-hand column changes every couple of minutes. If it does,
the link is running post-quantum. `make test` proves the same thing without a
gateway: it runs two instances against each other over loopback and asserts they
derive the same 32-byte PSK.

The agent writes `/usr/local/var/rosenpass-macos/status` after every successful
exchange, holding the timestamp and a fingerprint of the PSK (never the key). The
menu-bar app reads it, so it reports whether the link is actually post-quantum
rather than merely whether a daemon is loaded.

Build the menu-bar app:

```sh
make app
open app/build/Build/Products/Release/RosenpassMenuBar.app
```

Uninstall:

```sh
sudo make uninstall-agent
```

## How it works

```
WireGuard peer  <-- PSK every ~2 min --  rosenpass   (UDP, post-quantum exchange)
      |                                     |
      +---------- encrypted data -----------+
```

1. `wg-quick` brings up the interface; the peer has no PSK, so it cannot connect
   classically to a gateway that has one.
2. `rosenpass exchange` completes a post-quantum handshake with the gateway and runs
   `wg set <iface> peer <key> preshared-key`, which is the same injection path
   Rosenpass uses on Linux.
3. On each successful exchange the PSK is replaced. WireGuard hands over to it on the
   next handshake without dropping the tunnel.
4. If Rosenpass dies, both sides keep the last exchanged key and the tunnel keeps
   working classically-protected-but-PQ-derived. The agent restarts it in 5s.

Keys live in `/usr/local/etc/rosenpass-macos/` (0600, root). Nothing is written into
Terraform or a repo.

## Why not a static PSK

A static PSK is a good hedge, but it never rotates: one leak is permanent, and every
rotation means handing out new configs. Rosenpass removes both problems at the cost
of one extra daemon and one extra UDP port. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)
for the failure modes and the trade-offs.

## Not covered

- Traffic before the agent existed stays exposed.
- Signatures/authentication are a separate problem; this is key agreement only.
- macOS only. Linux uses Rosenpass directly; no app needed.

## Credits and licence

MIT. See [LICENSE](LICENSE).

- [Rosenpass](https://github.com/rosenpass/rosenpass) — MIT / Apache-2.0.
- [wireguard-tools](https://git.zx2c4.com/wireguard-tools/) and
  [wireguard-go](https://git.zx2c4.com/wireguard-go/) — MIT.
