# PlusVpn — Cross-platform VPN

PlusVpn is planned for **Android, iOS, and Windows**. This repository currently contains the initial documentation scaffold; production VPN code has not been implemented yet.

## Cross-platform direction

- **Android:** native Android app and platform VPN APIs.
- **iOS:** native iOS app and Network Extension VPN APIs, subject to Apple entitlements and App Store requirements.
- **Windows:** desktop client using supported Windows networking/VPN APIs.
- **Shared control plane:** common account, configuration provisioning, and service API, independent of client UI.
- **Protocol:** select a well-reviewed VPN protocol and compatible server implementation before writing connection code. Avoid inventing custom cryptography.

## Repository layout

- `backend/` — control-plane API and service.
- `client/` — client apps and shared client logic.
- `config/` — safe example configuration and schemas.
- `deploy/` — deployment templates and operational guides.
- `docs/` — architecture, platform notes, and security.
- `tests/` — unit, integration, and platform test plans.

## Planned milestones

1. Confirm protocol, hosting, and account model.
2. Build backend API and secure configuration provisioning.
3. Implement Android client and validate tunnel lifecycle.
4. Implement iOS client with required Network Extension capability.
5. Implement Windows client and routing/DNS handling.
6. Add automated tests, leak checks, observability, and release process.

## Security

Never commit credentials, private keys, tokens, or real user configuration. Use placeholders in examples and a secret manager for deployed services. Before release, test DNS and IPv4/IPv6 behavior, reconnects, failure handling, and traffic leak prevention.

## Current status

Documentation scaffold only. No VPN tunnel or production service is running.
