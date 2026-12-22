# Initial architecture

## Components

1. **Client** — user interface and local connection lifecycle.
2. **Backend** — authenticated control plane for account and configuration operations.
3. **VPN data plane** — the selected VPN protocol and server infrastructure.
4. **Deployment** — repeatable infrastructure and operational configuration.

## Decisions still required

- Target client platforms.
- Backend language/framework.
- VPN protocol and server implementation.
- Hosting environment and regions.
- Identity, subscription, and access-control model.
- Configuration provisioning and key rotation strategy.

## Security principles

- Minimize collection and retention of user data.
- Use authenticated, encrypted control-plane communication.
- Keep secrets out of source control and logs.
- Apply least privilege to services and deployment identities.
- Validate DNS, IPv4/IPv6 routing, reconnect behavior, and traffic-leak protections.
- Add automated tests and a documented incident/rollback process before production.
