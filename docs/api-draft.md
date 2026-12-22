# PlusVpn control-plane API draft

This is an early contract draft. Authentication mechanism, exact schemas, and versioning policy must be selected before implementation.

## Authentication

All API traffic uses HTTPS. User and device endpoints require a short-lived bearer token. Gateway management is private and uses a separate service identity.

## Endpoints

| Method | Path | Purpose |
|---|---|---|
| POST | `/v1/auth/session` | Create or exchange an authenticated session |
| GET | `/v1/devices` | List devices owned by the current user |
| POST | `/v1/devices` | Enroll a device public key |
| DELETE | `/v1/devices/{deviceId}` | Revoke a device |
| POST | `/v1/connections/config` | Get approved tunnel parameters |
| GET | `/v1/gateways` | List eligible gateway metadata |
| GET | `/v1/health` | Safe service health check |

## PlusVpn account, device, and server model

- A PlusVpn user account is the primary identity; no third-party VPN-provider account is required for self-hosted PlusVpn WireGuard access.
- One user may enroll multiple devices, each with its own WireGuard key pair. The private key remains on that device.
- A device may be assigned to an eligible PlusVpn gateway/server. Gateway selection is managed by PlusVpn, not by an external provider login.
- External provider accounts (for example, a commercial VPN subscription) are a separate optional integration and must not be required for the core PlusVpn flow.
- Server/gateway metadata may include a stable ID, display name, region, health/availability, supported protocol, and capacity state. Do not expose management addresses, private keys, or internal infrastructure details.
- Server selection should validate account/device eligibility and server health. Connection configuration is issued only after authorization.

## Data rules

- Client private keys never leave the device.
- Responses never include gateway private keys or internal management credentials.
- Device IDs are opaque and ownership is checked on every operation.
- Validate public keys, tunnel addresses, and requested gateway IDs.
- Return only the minimum configuration needed to establish a tunnel.

## Next steps

Define JSON schemas, error codes, token expiry/refresh, enrollment approval, device quotas, audit policy, and gateway provisioning contract. Add OpenAPI documentation and tests before shipping.
