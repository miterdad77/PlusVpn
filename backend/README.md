# Backend

The backend is the PlusVpn control plane. It manages identity, devices, configuration provisioning, and gateway assignments. It is not intended to proxy user traffic.

## Proposed stack

Stack selection remains open. Prefer a maintained web framework with typed request/response schemas, HTTPS, structured logging, rate limiting, and automated tests.

## Proposed responsibilities

- authenticate users and authorize device operations;
- register client WireGuard public keys and device records;
- allocate tunnel IPs and select approved gateways;
- provision/remove WireGuard peers on gateways via a restricted management interface;
- issue client configuration metadata without exposing server private keys;
- support device revocation, key rotation, health checks, and audit events.

## Security requirements

- Store client public keys only; client private keys are generated and kept on devices.
- Protect gateway private keys with host permissions or a secret manager.
- Never log tokens, private keys, or full sensitive configurations.
- Enforce per-user/device limits, input validation, rate limits, and least privilege.
- Keep gateway management isolated from the public API.
- Require authenticated, authorized operations and safe error responses.

See [WireGuard architecture proposal](../docs/wireguard-architecture.md). This is documentation only; the backend has not been implemented.
