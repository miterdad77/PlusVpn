# PlusVpn Backend

FastAPI control-plane starter with SQLite/SQLAlchemy persistence, Argon2 password hashing, JWT bearer authentication, user-scoped device enrollment, and an optional WireGuard gateway adapter.

## Local setup

Python 3.11+:

```bash
cd backend
python -m venv .venv
# Windows: .venv\\Scripts\\activate
# macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
# Set JWT_SECRET_KEY to a long, unique random value before using login.
uvicorn app.main:app --reload
```

Open `http://127.0.0.1:8000/docs` for interactive API documentation.

## Endpoints

- `GET /` and `GET /v1/health` — status and health.
- `POST /v1/auth/register` — create account (minimum 12-character password).
- `POST /v1/auth/login` — returns short-lived JWT bearer token.
- `GET /v1/devices` — authenticated, current-user device list.
- `POST /v1/devices` — authenticated enrollment, persist device name and WireGuard public key; tries gateway provisioning only when configured.
- `DELETE /v1/devices/{device_id}` — removes a peer from the configured gateway, then deletes the owner's database record.

## Optional WireGuard gateway

Set `WIREGUARD_INTERFACE` in the runtime environment to the existing interface name (for example `wg0`). The adapter uses fixed argument lists for `wg set`, not a shell, and maps device IDs into `WIREGUARD_ADDRESS_PREFIX` (default `10.77`) /32 addresses. IDs outside the supported pool fail closed.

**Security deployment requirements:**
- Do not expose this starter service publicly or run it as unrestricted root.
- Prefer a dedicated gateway agent / isolated network namespace with narrowly scoped access to the interface and `wg` command.
- Gateway config, private keys, JWT secret, and host credentials must remain outside source control.
- Review address allocation, peer state reconciliation, rollback/retry behavior, database transactions, concurrency, and audit logging before production.
- SQLite and automatic table creation are development-only. Use PostgreSQL and Alembic migrations for production.
- Add email verification, password reset, rate limiting, abuse controls, audit logs, TLS, secure secret management, and reviewed production CORS before launch.
- This API manages the control plane; it does not yet configure routing, NAT, DNS, firewall policy, server key generation, or client configuration downloads.
