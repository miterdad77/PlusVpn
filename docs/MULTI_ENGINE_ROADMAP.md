# PlusVPN multi-engine roadmap and current capability boundary

This document tracks protocol recognition separately from working tunnel support. Importing or recognizing a profile must never be shown as a successful VPN connection.

## App architecture
- Flutter owns profile storage, import/export, UI, consent, and the single-active-tunnel policy.
- `VpnEngineRegistry` classifies profiles and resolves a registered `VpnEngineAdapter`.
- Engine adapters own protocol-specific parsing, platform permissions, connect/disconnect, and real connection state.
- An adapter is connectable only when it is registered and explicitly supports the profile protocol.
- Only one Android VPN/TUN engine should hold the system VPN slot at a time; switching requires disconnecting the active engine first.

## Protocol catalog

| Protocol / service | Classification | Runtime status |
|---|---|---|
| sing-box JSON/YAML | integrated sing-box | Existing engine; device testing still required |
| VLESS, VMess, Trojan, Shadowsocks | URI/import recognition | Adapter/config conversion required for URI-only inputs; sing-box config may work in existing flow |
| SSR | import recognition | Not natively supported by current sing-box dependency; dedicated converter/engine required |
| Hysteria, Hysteria 2, TUIC | URI/import recognition | Verify exact sing-box core support and conversion before enabling |
| WireGuard | profile recognition | Dedicated adapter required in current architecture |
| SSTP | profile recognition | Native adapter required; not yet implemented |
| SoftEther VPN | profile recognition | Native adapter required; not yet implemented |
| L2TP/IPsec | profile recognition | Native adapter required; Android API/device constraints must be evaluated |
| Firefox VPN | service integration category | Browser-level product; not equivalent to Android full-device VPN tunnel |
| Mozilla VPN | service integration category | Separate official service/app; not a native PlusVPN engine today |
| Cloudflare WARP | service integration category | Separate service; no native WARP account/MASQUE engine today |

## Acceptance gates for each engine
1. Profile parser and round-trip/import tests.
2. Registered adapter advertises only genuinely supported protocols.
3. Android permission and tunnel lifecycle tests; disconnect/reconnect and switching tested.
4. UI displays unsupported/adapter-required distinctly from connected.
5. CI builds APK and automated tests pass.
6. Real-device test with a valid test endpoint before claiming production-ready connectivity.

## Current implementation stage
The registry currently recognizes the listed URI protocols and labels WireGuard/SSTP/SoftEther/L2TP as adapter-required. This is classification/architecture work only; it does not add native SSTP, SoftEther, L2TP/IPsec, SSR, Firefox VPN, Mozilla VPN, or WARP connectivity.
