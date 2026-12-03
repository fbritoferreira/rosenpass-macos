# Architecture

## Pieces

```
┌─────────────────────────── this Mac ───────────────────────────┐
│                                                                 │
│  launchd (root)                                                 │
│    └─ agent.sh                                                  │
│         ├─ wg-quick up  ──► wireguard-go ──► utunN              │
│         └─ rosenpass exchange ──────────────────────────────┐   │
│              │ every ~2 min: wg set utunN peer … preshared-key│
│              ▼                                              │   │
│           utunN  ◄──────────────────────────────────────────┘   │
│                                                                 │
│  RosenpassMenuBar.app  ── launchctl / osascript ──► launchd     │
└─────────────────────────────────────────────────────────────────┘
                          │ UDP 51821 (WireGuard)
                          │ UDP 51823 → 51822 (Rosenpass)
                          ▼
                     cluster gateway
```

## Data path

WireGuard carries all traffic. Rosenpass never carries traffic: it performs a
post-quantum key exchange and writes the result into WireGuard's PSK slot with
`wg set`. That is the same mechanism Rosenpass uses on Linux; the only macOS
specific part is that `wg` talks to a userspace `wireguard-go` socket instead of
the kernel module.

## Rotation and failure modes

| Event | Result |
| --- | --- |
| Exchange succeeds | New PSK installed; WireGuard picks it up on the next handshake (≤120s) |
| Rosenpass dies | Both ends keep the last exchanged key; the tunnel keeps working |
| Rosenpass restarts | Same key material (keys are on disk); exchange resumes |
| Gateway down | Same as above; no new keys, no traffic loss beyond the outage |
| Gateway keypair regenerated | Link breaks until both sides trust the new public key |
| Clock skew | Handshake can fail; NTP must work |

A dead agent is therefore not a dead tunnel. That is deliberate: it means adding
a daemon to the path does not create a new class of outage.

## Fail-open vs fail-closed

`WG_SEED_RANDOM_PSK=0` (default): the WireGuard config has no PSK, so the peer
works classically until the first exchange, and keeps working classically if
Rosenpass never runs. Good for debugging, bad for guarantees.

`WG_SEED_RANDOM_PSK=1`: a random PSK is written at install time, so the peer
cannot complete a handshake until Rosenpass has supplied the real key. This is
fail-closed and is what a production deployment should use.

## Key material

| File | Purpose | Permissions |
| --- | --- | --- |
| `/usr/local/etc/rosenpass-macos/wg-private.key` | WireGuard identity | 0600 root |
| `/usr/local/etc/rosenpass-macos/rosenpass.sec` | Rosenpass identity | 0600 root |
| `/usr/local/etc/rosenpass-macos/rosenpass.pub` | Shared with the gateway | 0600 root |
| `/usr/local/etc/rosenpass-macos/gateway.rosenpass.pub` | Gateway's Rosenpass identity | 0600 root |
| `/usr/local/etc/rosenpass-macos/config.env` | Peers, endpoints, interface | 0600 root |
| `/usr/local/var/rosenpass-macos/status` | Last exchange + PSK fingerprint, for the app | 0644 root |
| `/etc/wireguard/<iface>.conf` | Rendered WireGuard config | 0600 root |

The WireGuard keypair is generated once and never rotated by this tool. Rotating
it means updating the gateway, which is the thing we are trying to avoid.

## Threat model

Protects against: an attacker recording the link today and decrypting it later
once X25519 falls. The PSK is never sent over the link, so breaking the key
exchange alone does not reveal traffic.

Does not protect against: compromise of this Mac (keys are on disk), a malicious
gateway, traffic sent before the agent was first installed, or metadata analysis.
Authentication/signatures are out of scope; Rosenpass is key agreement only.

## Why not a static PSK

A static PSK gives the same harvest-now-decrypt-later protection, but it never
rotates: a leak is permanent, and every rotation requires reissuing configs to
every user. Rosenpass rotates automatically, so the config file is written once.
The cost is one extra process and one extra UDP port.

## Why not Cloudflare WARP

WARP now does post-quantum MASQUE and needs no local agent. It was left out of
this design because it puts a third party in the path and reintroduces a
reconnect-based failure mode this cluster deliberately removed in 2026. For a
laptop client, either model works; this one keeps the trust boundary small.
