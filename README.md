# PlusVpn — Privacy-focused, cross-platform VPN (in development)

**PlusVpn is an independent VPN project aiming to bring secure, simple VPN access to Android, iOS, and Windows through one account, user-managed devices, and a provider-independent backend.** The project is under active design and early implementation; it is not yet a production-ready VPN service.

## Vision and key capabilities

- **One PlusVpn account:** a single account for managing your PlusVpn devices and connection preferences—no third-party VPN-provider account required for the core service.
- **Cross-platform direction:** Android, iOS, and Windows clients planned around a shared service architecture.
- **WireGuard-based tunnel design:** use a modern, well-reviewed VPN protocol rather than inventing custom cryptography.
- **Multi-device management:** enroll, view, name, and revoke devices, with an independent WireGuard key pair per device.
- **Server/location selection:** planned choice of eligible PlusVpn gateways, with the option to select automatically based on availability and policy.
- **Provider-independent architecture:** PlusVpn-operated servers and accounts remain separate from optional external VPN-provider integrations.
- **Security by design:** client private keys stay on the device; server-side ownership checks; keep credentials and infrastructure secrets out of source control.
- **Room to grow:** documented direction for optional provider integrations and quota-aware account switching, subject to official APIs, provider terms, and reliable quota data.

## Why this project aims to stand out

- **A unified account and device experience** across planned desktop and mobile clients, rather than requiring users to manage a separate third-party account for core PlusVpn access.
- **Transparent, modular architecture:** client, backend control plane, and VPN gateway are separate components, making it easier to evolve or operate infrastructure independently.
- **User and device control:** a clear path to managing multiple devices and revoking access without changing the VPN protocol itself.
- **Security-conscious foundations:** no custom cryptography, no uploading client private keys, and explicit attention to ownership checks, secret handling, and traffic-leak testing.
- **Honest project status:** planned features are distinguished from implemented and production-tested functionality.

> These are project goals and architectural differentiators—not claims of proven speed, privacy superiority, uptime, or feature parity with established commercial VPNs. No comparative benchmarks have been run.

## Feature and implementation status

| Component | Status |
|---|---|
| FastAPI backend scaffold, health/auth/device routes | Initial code present; not yet production-ready |
| User registration and login, JWT authentication | Initial implementation; security review and tests still required |
| Device enrollment and owner-scoped management | Initial implementation; gateway lifecycle needs validation |
| WireGuard gateway adapter | Starter integration; not tested on a live production gateway |
| Android client | Planned |
| iOS client | Planned; Apple Network Extension capability and review requirements apply |
| Windows client | Planned |
| Server/location selection and secure tunnel-config delivery | Design/API draft; not yet implemented end-to-end |
| Automated switching between external provider accounts | Design document only; depends on supported provider APIs |
| Production deployment, routing/NAT/DNS, leak protection, monitoring | Not complete |

## Project documentation

- [Architecture](docs/architecture.md)
- [Cross-platform plan](docs/cross-platform-plan.md)
- [WireGuard architecture](docs/wireguard-architecture.md)
- [API draft](docs/api-draft.md)
- [Account, device, and server management](docs/account-device-server-management.md)
- [Multi-account and auto-switch design](docs/multi-account-auto-switch.md)
- [Backend guide](backend/README.md)
- [Client guide](client/README.md)
- [Deployment guide](deploy/README.md)
- [Tests and validation plan](tests/README.md)

## Repository layout

- `backend/` — control-plane API and service
- `client/` — planned client apps and shared client logic
- `config/` — safe example configuration and schemas
- `deploy/` — deployment templates and operational guides
- `docs/` — architecture, platform notes, and security
- `tests/` — unit, integration, and platform test plans

## Development roadmap

1. Harden and test account, session, and device APIs.
2. Implement server inventory, eligibility checks, and secure connection-configuration delivery.
3. Deploy and validate a WireGuard gateway, including routing, NAT, DNS, IPv4/IPv6, and leak protection.
4. Build and validate the Android client and tunnel lifecycle.
5. Build the iOS client with required capabilities and platform compliance.
6. Build the Windows client and platform-specific networking behavior.
7. Add security review, automated integration tests, monitoring, documentation, and release processes.

## Security

Never commit passwords, tokens, private keys, or real user configuration. Use placeholders in examples and managed secrets in deployed services. Before production, require HTTPS/TLS, secure token lifecycle, rate limiting, database migrations, auditability, gateway hardening, and tests for unauthorized access, DNS/IPv4/IPv6 leaks, reconnects, and failure recovery.

## Current status

**Early development / not production-ready.** Some backend scaffolding and design documentation exist, but cross-platform clients, end-to-end VPN connectivity, production infrastructure, performance benchmarks, and independent security audits are not yet available.

Contributions, feedback, and issue reports are welcome. Please review the project status and documentation before relying on PlusVpn for sensitive traffic.