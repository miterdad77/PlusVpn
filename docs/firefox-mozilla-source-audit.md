# Firefox VPN / Mozilla integration — source audit report

Audit date: 2026-12-24

## Repositories reviewed
- PlusVpn: https://github.com/miterdad77/PlusVpn
- Reference Android implementation: https://github.com/m4hdisa/Bridge-Android
- Reference release reviewed: Bridge Android v0.6.1 (published 2026-12-18)
- Firefox proxy core: https://github.com/armanlife/arman-vpn-client

## Findings from source
1. Bridge-Android is a Kotlin Android app. Its Firefox integration is implemented in Fox.kt and FoxScreen.kt, not as a download-link-only tile.
2. Bridge bundles Arman VPN core as a native executable (libfox.so), launches it with an app-private data directory, and talks to its loopback dashboard/control API.
3. The core owns Mozilla sign-in and account state. The UI presents core-reported challenges such as email verification, TOTP, unblock code, and CAPTCHA. PlusVpn must not invent its own confirmation email or treat a locally generated confirmation as proof of Mozilla account ownership.
4. The core exposes account readiness/quota and Mozilla locations; Bridge manages account selection, location selection, latency checks, and connection lifecycle.
5. Bridge routes its local SOCKS5 proxy through a VPN engine. Merely launching the core or showing an account as active is not proof that full-device traffic is protected.
6. PlusVpn currently has Flutter and sing-box ^1.1.1, a protocol registry, and service catalog, but no Firefox account/core adapter or Mozilla VPN native runtime. Firefox VPN and Mozilla VPN must remain separate product/service entries.
7. Arman VPN core is GPL-3.0. Bridge has additional repository attribution/terms; copying Bridge source/assets requires a separate license review. Prefer integrating the upstream core and independently implementing PlusVpn UI/controller, preserving required notices and source obligations.
8. Mozilla VPN is not unlocked by a Firefox/Mozilla account sign-in to the Firefox proxy. Do not promise Mozilla VPN native tunnel functionality as part of Firefox VPN integration.

## Implementation plan
- Pin a reviewed Arman VPN Android core release and acquire supported ABI binaries in CI; verify published SHA-256 checksums. Do not download unverified binaries at app runtime.
- Add Kotlin native controller + Flutter MethodChannel for process lifecycle, readiness, accounts, sign-in state/challenges, locations, quota, proxy endpoint, and error mapping.
- Keep the dashboard/control API on loopback only, use the core's local API token, and verify process cleanup.
- Build a Flutter account flow that reflects core-reported sign-in challenges and handles password/code only in the core/Mozilla path. Never log secrets or send them to PlusVpn backend/analytics.
- Store account data only in the core's app-private protected directory; offer account removal and re-authentication.
- Route the local SOCKS5 proxy through a supported sing-box outbound/route path, or clearly limit the feature to proxy mode until a full-device path is verified. Test DNS, IPv4/IPv6, UDP behavior, reconnect, failure handling, and fail-closed behavior.
- Replace external download links for Firefox VPN with Add Account, accounts, quota, locations, ping, connect/disconnect and privacy information.
- Keep Mozilla VPN distinct, showing it as a separate official paid service and not as an account-unlocked Firefox engine.
- Add unit/adapter tests and CI packaging for arm64-v8a, armeabi-v7a and x86_64 where supported. CI build success is not a real-device tunnel test.

## Acceptance criteria
- All existing PlusVpn profile, subscription, sing-box, proxy-group, stats, DNS/routing, and engine registry features remain intact.
- Account-ready, proxy-ready and actual traffic-passing states are distinct and sourced from runtime checks.
- No fake verification or connected status.
- No plaintext secrets in PlusVpn preferences, backend, logs or crash reporting.
- A real request passes through the Mozilla-backed proxy and is independently verified.
- Login/challenge/re-auth/remove/reconnect and update-over-existing-install are tested on Android devices.
