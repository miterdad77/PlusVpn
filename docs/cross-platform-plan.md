# Cross-platform product plan

## Target platforms

- Android
- iOS
- Windows

## Recommended separation

### Client apps
Each platform has its own user interface and platform-specific tunnel integration. Share protocol/configuration models and API contracts where practical, but keep OS networking, permissions, background execution, and tunnel lifecycle native.

### Backend control plane
Responsibilities to define:
- user authentication and authorization;
- device registration and revocation;
- secure VPN configuration provisioning;
- subscription/account state if needed;
- health, abuse prevention, and minimal operational telemetry.

The backend should not handle user traffic unless the chosen architecture explicitly requires it.

### VPN data plane
Choose an established, audited protocol and maintained server implementation. Do not design custom encryption. Confirm platform support, server operations, performance, and licensing before committing to a protocol.

## Platform constraints

- **Android:** VpnService integration, foreground/background lifecycle, battery behavior, and permission flow.
- **iOS:** Network Extension packet tunnel APIs, entitlement approval, app review constraints, and on-demand behavior.
- **Windows:** tunnel adapter/service lifecycle, privilege requirements, DNS and route management, and installer/update strategy.

## Security and privacy acceptance criteria

- No secrets committed to source control or logged.
- Key/configuration rotation and device revocation designed.
- DNS, IPv4, IPv6, reconnect, sleep/wake, and failure cases tested.
- Clear consent and privacy policy for any telemetry.
- Release builds, dependency updates, and vulnerability response documented.

## Decisions before implementation

1. VPN protocol and server software.
2. Hosting provider and initial region(s).
3. Login/account model and whether subscriptions are required.
4. UI framework choices for each platform.
5. MVP feature set and distribution plan.
