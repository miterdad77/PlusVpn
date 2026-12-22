# WireGuard architecture proposal

## Goal

Use WireGuard as the VPN data-plane protocol for Android, iOS, and Windows, with a separate backend control plane for account/device management and configuration provisioning.

This is a proposal and design scaffold, not a deployed VPN service. No keys, endpoints, or production infrastructure are included.

## Components

- **Platform clients:** Native tunnel integration on Android, iOS, and Windows. The client handles local permissions, connection state, and secure storage of its private key.
- **Control-plane API:** Authenticates users/devices, registers public keys, assigns approved tunnel addresses, returns server peer/configuration metadata, and supports device revocation.
- **WireGuard gateway:** A maintained WireGuard implementation on a server. It routes approved client traffic and applies firewall, forwarding, DNS, and egress policies.
- **Operations:** Provisioning, monitoring, updates, key rotation, abuse response, and capacity management.

## Enrollment and connection flow

1. User signs in to the control plane over HTTPS.
2. Client generates its own WireGuard key pair locally; private key stays on the device.
3. Client sends the public key and device metadata needed for enrollment.
4. Backend authenticates the request, checks device/account policy, and allocates a tunnel address and gateway assignment.
5. Backend provisions the public key as a peer on the selected gateway through a restricted management channel.
6. Client receives the endpoint, server public key, allowed routes, DNS settings, and keepalive policy.
7. Client starts the native WireGuard tunnel.
8. Client can query status and request configuration refresh; revocation removes the peer from the gateway.

## Backend API sketch

All endpoints require HTTPS. Authenticated endpoints require a short-lived access token and authorization checks.

- `POST /v1/auth/session` — establish a user session (auth provider TBD).
- `GET /v1/devices` — list the user's registered devices.
- `POST /v1/devices` — register a device public key and request enrollment.
- `DELETE /v1/devices/{deviceId}` — revoke a device and remove its peer.
- `POST /v1/connections/config` — return an authorized WireGuard client configuration.
- `GET /v1/gateways` — return eligible gateway metadata, not secrets.
- `GET /v1/health` — operational health check; expose only safe details.

API names are illustrative and must be finalized with authentication, schemas, rate limits, and error handling.

## Key handling

- Client generates and retains its private key using platform-protected storage.
- Backend stores only client public keys and device/account records.
- Gateway private keys remain server-side in a secret manager or protected host storage.
- Never put private keys, tokens, real endpoints, or production configuration in Git.
- Device revocation must remove gateway peer access and invalidate relevant API credentials.

## Routing and DNS

Define split-tunnel or full-tunnel behavior explicitly. For full-tunnel mode, configure IPv4 and IPv6 routes consistently, DNS behavior, firewall policy, and kill-switch expectations. Test for leaks during connect, reconnect, sleep/wake, and failure.

## Platform integration

- Android: use a maintained WireGuard Android integration and Android VPN APIs.
- iOS: use WireGuard-compatible Network Extension integration; confirm required entitlements and distribution constraints.
- Windows: use maintained WireGuard Windows components and a carefully managed service/installer.

Avoid implementing WireGuard cryptography or tunnel primitives from scratch.

## MVP milestones

1. Decide authentication provider and hosting environment.
2. Implement gateway provisioning and safe peer management.
3. Implement a minimal authenticated API and device enrollment.
4. Validate one gateway and one client connection manually in a development environment.
5. Add automated API tests, revocation tests, route/DNS tests, and operational safeguards.
6. Integrate clients per platform and complete platform-specific security/release review.
