# Signing, and why there is no Network Extension yet

## The constraint

A macOS VPN built on `NEPacketTunnelProvider` requires the
`com.apple.developer.networking.networkextension` entitlement, which is only
issued through a provisioning profile. That means:

- An Apple Developer Program membership, paid, tied to a team.
- A signed app and a signed extension with the entitlement.
- The extension will not load if any of that is missing.

There is no ad-hoc or unsigned workaround. A free Apple ID can provision a few
capabilities (basic app groups, some iCloud), but not Network Extensions. So an
unsigned build of a Network Extension app can compile and cannot run.

## What this repo does instead

The tunnel is a userspace `wireguard-go` device created by `wg-quick`, driven by
a root LaunchDaemon. That is not a Network Extension, so it needs no
entitlement, no team, no notarisation:

```
launchd (root) → agent.sh → wg-quick (wireguard-go) → utunN
                        └→ rosenpass → wg set ... preshared-key
```

The menu-bar app is only a controller: it reads `launchctl print` and calls
`launchctl kickstart`/`bootout` through the standard macOS admin prompt. It is
also unsigned and runs locally.

## What you lose without the entitlement

- **On-demand**: auto-connect on Wi-Fi/network change. The agent connects at
  boot instead.
- **System VPN UI**: the tunnel does not appear in System Settings → VPN, and
  other apps cannot see it as a VPN.
- **Per-app routing / split tunnel by app**: `wg-quick` can do AllowedIPs only.
- **App Store distribution**: not possible for this design anyway (it needs a
  privileged daemon).

For a laptop that needs database access, none of these usually matter.

## When to buy the membership

Only when on-demand or the system VPN UI becomes a requirement. At that point:

1. Enrol in the Apple Developer Program.
2. Add a `PacketTunnelProvider` target with the Network Extensions capability.
3. Fork `wireguard-apple` (MIT) and drive `WireGuardAdapter.update` from the
   agent, which already rotates PSKs.

The agent and the Rosenpass wiring do not change; only the transport that owns
the `utun` device does.

## Notarisation

Not needed for local use. Needed to hand a `.app`/`.dmg` to someone else without
Gatekeeper warnings. Same membership, Developer ID certificate.
