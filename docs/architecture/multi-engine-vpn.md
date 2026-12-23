# PlusVPN multi-engine VPN architecture

## Goal
Keep one Flutter product surface (profile storage, import/export, dashboard, permissions, status and diagnostics) while dispatching each profile to a protocol-appropriate engine. A profile being recognized or stored is **not** proof that its protocol can connect.

## Current baseline (repository audit)
- Flutter Android app initializes and connects through the `sing_box` package (`^1.1.1`).
- Current UI/import flow is centered on sing-box JSON/YAML, proxy-share links/subscriptions, and WireGuard `.conf` file recognition.
- No separate SSTP, SoftEther, or L2TP/IPsec native engine is currently wired into the app.
- Android can run only one active `VpnService` tunnel per app/device session; adapters must share an app-level lifecycle and must not start competing tunnels.
- A protocol-aware registry/adapter contract now exists at `lib/vpn_engine/vpn_engine_registry.dart`. Unsupported engines are explicitly marked `adapterRequired` instead of being presented as connectable.

## Proposed layers
1. **Profile domain** — stable profile ID, display name, protocol, source format, secret refs, parsed endpoint metadata, import origin, and validation status. Preserve original source so round-trip export does not silently lose fields.
2. **Protocol parsers** — separate pure parsers for sing-box JSON/YAML and share-link bundles, WireGuard conf, SSTP URI/credentials, SoftEther `.vpn` files/connection settings, and L2TP/IPsec endpoint + PSK/user credentials. Parsing/validation is not connection.
3. **Engine registry** — resolves protocol to adapter and reports availability/reason. Never silently fall back to another protocol or mark a recognized unsupported profile “connected”.
4. **Engine adapters** — one lifecycle contract (connect, disconnect, state, errors, stats), with implementation-specific native config and permissions:
   - sing-box: existing engine; keep proxy protocols, groups, DNS and routing here.
   - WireGuard: consider sing-box or dedicated native adapter; avoid duplicate TUN ownership.
   - SSTP: evaluate current sing-box SSTP support/version and Android packaging first; otherwise integrate a maintained native client/plugin with source/build reproducibility.
   - SoftEther: separate native/SDK path; validate supported transports and Android TUN support.
   - L2TP/IPsec: native backend feasibility and Android API/privilege constraints must be proven; do not assume a generic Flutter plugin can establish system VPN tunnels.
5. **Tunnel coordinator** — serialized start/stop, single active engine, permission flow, cancellation, cleanup, crash recovery, and consistent connection state.
6. **Unified diagnostics** — adapter-reported state, latency/traffic where supported, clear per-engine failure messages, and no fabricated stats.

## Integration rules
- Never launch a second engine while another tunnel is connected/starting/stopping.
- On switch: confirm intent if connected, stop old engine, await teardown, then start target.
- Keep secrets in secure storage; do not log passwords, PSKs, or raw subscription URLs.
- Make feature status explicit: imported, validated, engine unavailable, connecting, connected, failed, disconnected.
- Add parser tests, adapter lifecycle tests, Android build tests, and device/server tests per protocol. CI build success alone does not establish tunnel interoperability.

## Staged delivery
A. Establish protocol registry and adapter contract (initial groundwork now committed).
B. Fix and stabilize current import/profile CI; add parser and registry unit tests.
C. Implement the tunnel coordinator around the current sing-box adapter without changing existing sing-box behavior.
D. Select and prove one additional native engine on a real Android device with test servers.
E. Add SSTP, SoftEther, and L2TP/IPsec one at a time after licenses, native build support, API compatibility, and device-level connectivity are confirmed.

## Acceptance criteria for a protocol
Import a sample profile; validate fields; store secrets securely; connect to a real compatible server; verify tunneled IP/DNS/routing; measure reconnect and stop behavior; test Android 10+ permission/lifecycle; ensure another engine can take over cleanly; and add regression coverage.
