# PlusVpn Account, Device, and Server Management

## Approved product direction

PlusVpn will use its own user registration and login as the default account system. Core VPN connectivity to PlusVpn-operated infrastructure must not require registration with Mozilla VPN or another third-party VPN provider.

## Entities

### User account
- Created through PlusVpn registration and authenticated through PlusVpn login/session APIs.
- Owns devices and user-level preferences.
- Subscription/plan limits can be added later; they must be enforced server-side.
- Password hashes only; never store raw passwords.
- Sessions use short-lived access tokens and a secure refresh/revocation policy.

### Device
- A user can enroll multiple devices.
- Each device has a unique ID, friendly name, platform, public WireGuard key, status, created/revoked timestamps, and optional assigned gateway ID.
- Private WireGuard keys are generated and kept on the client device; they must never be uploaded to PlusVpn.
- All list, update, config, and revoke operations must verify ownership.
- Device limits are a product policy, not a protocol limitation.

### PlusVpn server/gateway
- A server is PlusVpn infrastructure, not an external provider account.
- Client-facing metadata may include opaque server ID, label, region, supported protocol, health, and availability.
- Never expose gateway private keys, management credentials, internal control addresses, or raw infrastructure details to clients.
- Backend chooses or validates a gateway based on availability, capacity, user/device eligibility, and policy.
- Connection configuration is generated only for an authenticated, eligible device and server.

## Client flow

1. User registers or logs in to PlusVpn.
2. Client creates a WireGuard key pair locally.
3. Client enrolls the device by sending its public key and device metadata.
4. PlusVpn lists eligible server locations.
5. User chooses a server, or the client selects an eligible server automatically.
6. Backend authorizes the device/server pair and returns only the minimum tunnel configuration required.
7. Client establishes and monitors the tunnel.
8. User may disconnect, change server, rename device, or revoke a device.

## API direction (draft)

- GET /v1/devices — list only the current user's devices.
- POST /v1/devices — enroll a public key and device metadata.
- PATCH /v1/devices/{deviceId} — rename or update allowed metadata.
- DELETE /v1/devices/{deviceId} — revoke device and remove its gateway peer.
- GET /v1/servers — list safe, client-facing server metadata.
- POST /v1/connections/config — authorize device/server and return tunnel configuration.

Exact request/response schemas, device quotas, server assignment, token refresh, and error codes require implementation and tests. The API draft is not yet a production contract.

## Third-party providers and multi-account

Third-party provider accounts are optional integrations. They require a provider-specific adapter and a documented, authorized API. Provider credentials or tokens must not be stored in plaintext or committed to Git. Client-held provider secrets should use platform secure storage (Android Keystore, iOS Keychain, Windows Credential Manager). Quota-based auto-switching is only possible when the provider supplies reliable, authorized quota data.

## Security and production requirements

- HTTPS/TLS for all client API traffic.
- Short-lived access tokens, secure refresh, logout/revocation, and rate limiting.
- Server-side ownership and entitlement checks on every operation.
- Secret management outside source control; no private keys in logs or API responses.
- Database migrations, audit events for security-sensitive changes, and abuse controls.
- Tests for cross-user device access, key uniqueness, revoke/provision failures, server eligibility, and configuration authorization.
- Production server setup must separately configure routing, NAT, DNS, IPv4/IPv6, firewall rules, capacity monitoring, and leak protection.

## Status

This document records approved architecture direction. It does not mean server selection, client UI, configuration delivery, or production gateway behavior is implemented or tested.