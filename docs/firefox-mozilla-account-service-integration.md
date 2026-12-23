# Firefox VPN / Mozilla Account service integration

## Reference implementation review

Reviewed:

- Bridge Android: https://github.com/m4hdisa/Bridge-Android
- Bridge's Firefox VPN controller: `app/src/main/java/io/github/m4hdisa/bridge/Fox.kt`
- Bridge's Firefox VPN UI: `app/src/main/java/io/github/m4hdisa/bridge/ui/FoxScreen.kt`
- Arman VPN core dashboard API: https://github.com/armanlife/arman-vpn-client/blob/main/core/doc/DASHBOARD.md
- Arman browser sign-in guidance: https://github.com/armanlife/arman-vpn-client/blob/main/docs/BROWSER-SIGNIN.md

Bridge does not implement Firefox VPN as a mere download link. It bundles Arman VPN's official core for Android ABIs, verifies the release archive hashes in CI, runs it as a local process, and talks to its loopback JSON control API. The core owns Mozilla sign-in and account state; Bridge manages accounts, quota, locations, pings, and routes the local SOCKS5 proxy through its VPN engine.

## PlusVPN status and goal

PlusVPN currently has a Flutter UI, the sing-box `^1.1.1` runtime, and a VPN Hub catalog. Firefox VPN and Mozilla VPN are currently informational/external-service entries only. No account login, Mozilla verification flow, Firefox proxy core, or native Mozilla VPN adapter is implemented. Do not mark either service as connected until a real tunnel/proxy path is active and checked.

Goal: integrate the compatible Firefox VPN service core into PlusVPN without removing or weakening any existing profile, subscription, sing-box, proxy-group, traffic-stat, DNS/routing, or engine-registry feature.

## Authentication and privacy requirements

- Do not collect Mozilla passwords or email/TOTP/unblock codes into PlusVPN's own backend, analytics, logs, or unrelated app storage.
- Prefer Mozilla-hosted browser sign-in when supported by the core; if direct sign-in is used, the core must submit credentials directly to Mozilla and own the verification/CAPTCHA challenge state.
- Verification email, authenticator, unblock code, CAPTCHA, and re-authentication are part of the core's sign-in state machine. Display the exact next challenge returned by the core; do not simulate an email confirmation or accept a PlusVPN-generated confirmation as proof of Mozilla account ownership.
- Store account tokens/credentials only in the core's protected app-private data folder using its documented encryption/secure storage. Never put secrets in SharedPreferences, plain profile JSON, logs, or Flutter crash messages.
- Provide remove-account, re-authentication, usage/quota, location selection, real latency test, connect/disconnect, and a clear privacy disclaimer.
- Account activation means the core reports the Mozilla account ready. VPN connection means the proxy/tunnel is actually working. These are separate UI states.

## Integration architecture (proposed)

1. **Native Android bridge:** Add a Kotlin host-side controller / Flutter MethodChannel for process start-stop, readiness, accounts, sign-in flow, challenges, locations, quota, and connection status. Keep OS process and VPN lifecycle logic outside the Flutter widget tree.
2. **Core packaging:** Pin a reviewed Arman VPN core release and fetch the official Android-compatible binaries for `arm64-v8a`, `armeabi-v7a`, and `x86_64` in CI. Verify every archive against published SHA-256 checksums before packaging. Do not download unverified binaries at app runtime.
3. **Control API:** Bind the core dashboard/control API to loopback only; use its per-install random local API token; never expose the control port to LAN or the public internet. Confirm API authentication and process cleanup on stop/crash.
4. **Traffic path:** Start the Mozilla proxy/core, obtain its local SOCKS5 endpoint, and route PlusVPN traffic to it through a supported sing-box outbound/route path. Test DNS, IPv4/IPv6, UDP limitations, fail-closed behavior, and avoid reporting full-device VPN if only a proxy is active.
5. **Account UI:** Replace the Firefox VPN external website card with Add Account, challenge/verification UI, saved account list, status/quota, locations, ping, and Connect/Disconnect. Use core responses as source of truth.
6. **Mozilla VPN distinction:** Keep Mozilla VPN (paid, full-device official product) separate from Firefox VPN (Mozilla-account-backed proxy/core integration). Do not imply Firefox VPN account login unlocks Mozilla VPN subscriptions or the official Mozilla VPN native tunnel.
7. **Build and validation:** Add unit tests for sign-in step parsing, error mapping, account state, and adapter lifecycle. CI must package all supported ABIs and run Flutter tests/analyzer plus Android build. Then validate account login, verification challenge, proxy connectivity, reconnect, removal, and update-over-existing-install on real Android devices.
8. **Licensing/branding:** Arman VPN core is GPL-3.0. Preserve its license/source notices and check distribution obligations for any linked or bundled code. Bridge itself has additional attribution terms in its repository; do not copy Bridge-specific code/assets without reviewing and complying with those terms. PlusVPN must clearly state this is an independent, unofficial integration, not made, sponsored, or endorsed by Mozilla.

## Acceptance criteria

- Existing PlusVPN functionality remains intact.
- Mozilla account sign-in is handled by the core/Mozilla, with email/TOTP/unblock/CAPTCHA challenges displayed accurately.
- No false account verification, fake Connected status, or PlusVPN-generated email pretending to be Mozilla.
- Account secrets are never logged or stored as plaintext in app-level preferences.
- Account ready, proxy ready, and actual traffic passing are independently observable states.
- The UI can connect/disconnect and demonstrate a real request through the Mozilla-backed proxy.
- CI builds all intended Android ABIs and tests pass; real-device verification is recorded separately from CI success.
