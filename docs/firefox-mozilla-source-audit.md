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


## Second-pass architecture correction (checked against upstream Android source)

- Upstream Arman VPN repository also contains a native Android app and a substantial Kotlin `CoreService.kt` implementing Android VPN/TUN lifecycle. Its core documentation describes packet handling through the TUN interface and Mozilla-backed proxy.
- Therefore, the integration must compare two concrete options before selecting one: (A) package the command-line core and expose its loopback SOCKS5 API (Bridge's approach), then route PlusVpn traffic through it; (B) adapt upstream Android CoreService/TUN into PlusVpn's engine architecture. Option B is more direct for full-device routing but has a major lifecycle and service ownership merge; it must not start a second competing Android VPN while sing-box is active.
- Android grants one active VPN interface per user/device at a time. PlusVpn must coordinate sing-box and Firefox core under a single user-visible connect/disconnect policy; do not promise simultaneous independent tunnels.
- The PlusVpn Android host is currently a bare FlutterActivity, and the manifest currently has no dedicated Firefox core service/channel. A production integration needs a tested native bridge, account challenge state machine, foreground service/notification and clean process/service teardown.
- The upstream Arman Android APK release is not itself a drop-in core binary or Android library. Do not copy its APK into PlusVpn or attempt to launch its package as an internal engine. Build/integrate upstream source or a documented core artifact, verify ABI, provenance, licenses and checksum.
- The Bridge v0.6.1 release page provides arm64-v8a and armeabi-v7a APKs with published SHA-256 digests, but these are complete app packages, not reusable core artifacts. They are useful only as reference/test builds, not a PlusVpn runtime dependency.

## Updated decision
Proceed with upstream core source/module integration after validating its Android build targets and license obligations. First deliver the native account/core controller and UI state integration; then connect it to the existing single VPN lifecycle, add tests for account challenges and proxy/tunnel state, and only then build a release APK. Mozilla VPN remains a separate integration requiring its own supported client/runtime; Firefox account login alone does not activate it.


## Third-pass implementation-level validation (2026-12-24)

This pass checked the upstream public mobile-package API, Android packaging notes, and current release metadata rather than relying only on the desktop/core description.

### Verified upstream Android integration surface

- Upstream documents a dedicated Go mobile package at `core/mobile`, compiled into an Android AAR with `gomobile bind -target=android -androidapi 24 -o ../app/android/app/libs/core.aar ./mobile`. The AAR is generated locally and ignored by upstream Git; it is not a checked-in Maven dependency or a ready-made PlusVpn plugin.
- The documented API includes `Start(dataDir, on)`, `Stop()`, `Running()`, `IsOn()`, `Connect()`, `SetOn(on)`, `DashboardAddress()`, `ProxyAddress()`, `LastError()`, `NetworkChanged(connected)`, `TunConfig(mtu)`, and `StopTun()`. This is a credible native bridge surface for a Flutter host, but account/challenge/location operations are primarily exposed through the authenticated loopback dashboard API, not as direct mobile-package methods.
- Upstream Android uses a foreground Android `VpnService` (`CoreService`) and a native `hev-socks5-tunnel` library to bridge TUN packets to the core's local SOCKS5 proxy. It excludes the app's own traffic to prevent a proxy loop. Therefore full-device routing requires integrating both the Go AAR and the upstream service/TUN/tun2socks lifecycle; embedding only the Go AAR or starting only its proxy does not deliver a full-device VPN.
- The local dashboard API uses a per-install local token and is intended for loopback. Account sign-in challenges and account management should be implemented as an authenticated API client/state machine, not by scraping UI or collecting passwords in PlusVpn storage.
- The latest upstream release page currently lists Arman VPN 1.0.24 (2026-12-09) and Android APK assets with checksums. Those APKs are complete apps and are not reusable core libraries; the release APK hash cannot substitute for a checksum of the generated AAR or its source inputs.
- Upstream documentation describes the service's network constraints: only specified TCP/UDP ports are carried by Mozilla's proxy, and other destinations can be refused/dropped. PlusVpn must disclose these restrictions and test fail-closed routing rather than claim unrestricted internet access.

### PlusVpn-specific blockers confirmed

- PlusVpn Android manifest currently grants only Internet permission and registers a bare Flutter `MainActivity`; it has no VPN service declaration, foreground-service permissions, or Firefox core lifecycle.
- PlusVpn currently initializes sing-box as its existing tunnel runtime. Adding Arman VPN's own `VpnService` without coordination would create competing tunnel ownership and risk breaking the current sing-box connection/profile flow.
- The PlusVpn Android Gradle project uses Flutter's NDK version and does not currently configure the upstream native C tun2socks build, Go/gomobile toolchain, generated AAR, native service, or ABI packaging.
- The Flutter app already depends on `flutter_secure_storage` for profile content. This does not automatically make it an appropriate credential store for the upstream core; account data should remain in the core's own protected app-private directory and be controlled through the documented core API.

### Implementation decision (not a fake completion)

The next implementation must be a coordinated single-tunnel architecture: add and pin the upstream core source, reproducibly build its mobile AAR and native tun2socks library in CI, port/adapt its Android VPN service into PlusVpn's lifecycle (or deliberately switch the selected engine while disconnected), add the authenticated loopback dashboard adapter and Flutter account/challenge UI, then test on-device. Until these pieces are merged and tested, the Firefox VPN tile must remain explicitly informational and no account-ready/connected status may be fabricated.

### Validation status

- Source/API/release/documentation review: completed for this pass.
- PlusVpn code changes for native core integration, account UI, or tunnel adapter: not yet implemented in this pass.
- Android CI build, Mozilla account sign-in, real traffic test, leak/fail-closed test, and update-over-existing-install test: not run in this pass.
- Mozilla VPN product/runtime integration: still separate and not unlocked by Firefox-account authentication.


## Android split-tunneling parity implementation (2026-12-24)

User requested the app-routing section to match Arman VPN's behavior, not its visual design. The PlusVpn Flutter app now has a two-mode Android app split-tunneling editor:

- **Selected apps use VPN:** checked launcher apps are routed through the VPN; the rest connect directly.
- **Selected apps bypass VPN:** checked apps connect directly; all other listed launcher apps are routed through the VPN.
- The editor lists installed launchable apps by display label and package name, supports select-all/clear, saves mode and selection locally, applies the computed allow-list through the existing sing-box `setProxyApps` API, and restores those settings at app startup.
- Native Android MainActivity exposes the launcher app list over a private Flutter MethodChannel. Android manifest adds `QUERY_ALL_PACKAGES` for installed-app discovery.

### Compatibility / scope notes

- This is Android per-app split tunneling; it is not the domain/subnet routing editor and does not change it.
- It uses the current sing-box VPN allow-list API. Bypass mode is implemented by sending the complement of the checked packages as the VPN allow-list; it is not a native disallow-list feature.
- Package discovery is based on launchable apps. Android package visibility and store policy may restrict broad app enumeration in Play-distributed builds; the current CI/test APK is sideloaded, and Play policy review is required before store release.
- The editor prevents applying an empty VPN allow-list because the current engine treats an empty list as “all apps,” which would otherwise invert the intended safety behavior.
- Code is committed, but Flutter analyzer/Android CI and real-device per-app routing tests have not yet been run in this implementation pass. Do not treat commit presence as tunnel behavior verified on a phone.


## Fourth-pass security and build notes (2026-12-24)

- Checked the upstream core README and its mobile package documentation. The Android AAR is generated from source using Go/gomobile; upstream does not publish a ready-made AAR in the repo. CI must pin a source commit, install the matching Go/gomobile toolchain, build the AAR and native TUN bridge reproducibly, and record checksums for the outputs. Do not treat the full upstream APK release as an SDK/library.
- The upstream README currently states account credentials are stored in plaintext JSON with owner-only permissions on Linux and explicitly notes the lack of Windows DPAPI integration. Therefore earlier wording that implied core credentials are necessarily encrypted is too strong. Before embedding the core in PlusVpn, inspect the Android storage path and add/verify Android-private storage protections; do not promise encryption-at-rest unless implemented and tested.
- The mobile AAR exposes daemon start/stop and status, but account sign-in, challenge handling, locations and quota are chiefly managed via the authenticated local dashboard API. The integration therefore needs a Kotlin API client with loopback-only transport, per-install token handling, request/response validation, and no secret-bearing logs.
- The core's TunConfig is only one part of the tunnel: the Android VPN service must establish the TUN descriptor and run the upstream native tun2socks bridge, while excluding core/app traffic from its own VPN. PlusVpn must port or adapt that lifecycle and coordinate with sing-box; simply adding core.aar is not a functional full-device VPN.
- This audit is source review, not runtime verification. No Mozilla login, email/TOTP/unblock/CAPTCHA challenge, account quota, real proxy request, leak test, or Android-device tunnel was exercised by this pass.
