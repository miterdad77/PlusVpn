# Clash / sing-box proxy engine migration

## Current state

The Flutter UI currently parses Clash-style YAML/JSON proxy groups for display only. The Android native channel in `MainActivity.kt` starts a WireGuard tunnel through `GoBackend` and accepts only WireGuard `.conf`. Selecting a group in the UI does not route traffic through its selected proxy.

## Candidate core

The project has added `flutter_sing_box` as a dependency candidate (4.2.x). Its upstream plugin documents Android VPN lifecycle support, Clash YAML conversion, proxy/group selection through a Clash-compatible API, and multi-protocol support. This dependency addition alone does **not** activate the engine or make current group UI functional.

Upstream reference: https://github.com/clash-sing/flutter_sing_box
Package reference: https://pub.dev/packages/flutter_sing_box

## Required integration stages

1. **Build compatibility:** resolve the package, run Flutter analyze/tests and Android debug build. Confirm SDK/Gradle versions and manifest merge behavior.
2. **Native VPN ownership:** choose one active VPN backend at a time. Avoid running WireGuard GoBackend and sing-box VPN service concurrently; make service selection explicit and test permission, stop, and failure paths.
3. **Profile pipeline:** keep profile import/storage, add format-aware validation and conversion; route Clash YAML/JSON and supported share links to sing-box; retain WireGuard `.conf` on the existing GoBackend unless migrated deliberately.
4. **Connection lifecycle:** abstract connect/disconnect/status/events behind a Dart engine interface. Make UI state event-driven, handle permission denial, exceptions, switching engines, and app lifecycle.
5. **Proxy groups:** query live groups and members from the core, show the currently selected outbound, perform actual group selection through the core API, and refresh state after selection/reconnect.
6. **Telemetry and diagnostics:** connect actual upload/download stats, traffic totals, and proxy latency; remove placeholder values where the core provides live data.
7. **Security and release:** verify config parsing, protect profile secrets, avoid logging credentials, test DNS/IPv6/leak behavior, inspect package license and notices, and document GPL-3.0 distribution obligations before shipping bundled sing-box.
8. **Validation:** unit tests for profile routing and engine selection; Android build; emulator/device tests for connect, disconnect, group switching, invalid configs, permission denial, and tunnel failure. CI build success is not proof of live network correctness.

## Important compatibility and licensing notes

- The plugin version line 4.2.x documents Flutter 3.44+ / Dart 3.12+ requirements; CI currently uses Flutter stable, so the exact runner SDK must be verified by the build.
- The package bundles native sing-box core binaries, substantially increasing APK size.
- sing-box core/plugin are GPL-3.0; distribution requires complying with corresponding-source and license notice requirements. Resolve legal/release implications before publishing an APK with this engine.
- This is a staged migration, not a claim that the engine is already connected to PlusVPN UI or that proxy groups currently control traffic.
