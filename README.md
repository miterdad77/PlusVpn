# PlusVpn

A modular VPN project workspace. This repository starts with a framework-neutral structure so the backend, client, configuration, deployment, and tests can be developed independently.

## Repository layout

- `backend/` — VPN service and API implementation.
- `client/` — user-facing client application.
- `config/` — example and documented configuration.
- `deploy/` — deployment templates and operational guidance.
- `docs/` — architecture, setup, and security documentation.
- `tests/` — automated test plans and test code.

## Getting started

The project is currently a scaffold. No VPN protocol, provider, credentials, or deployment target has been selected yet. Review [the architecture notes](docs/architecture.md) before choosing implementation details.

## Security

- Never commit private keys, passwords, access tokens, or production configuration.
- Keep local secrets in environment variables or an approved secret manager.
- Treat example configuration as documentation, not production-ready settings.
- Review protocol, DNS, IPv6, and kill-switch behavior before a production release.

## Status

Initial repository scaffold; implementation is not yet present.
