# PlusVpn Backend

FastAPI control-plane starter with SQLite/SQLAlchemy persistence, Argon2 password hashing, JWT bearer authentication, and user-scoped device enrollment. This API does **not** carry VPN traffic and does not yet configure WireGuard gateways.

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
- `POST /v1/devices` — authenticated enrollment, persist device name and WireGuard public key.
- `DELETE /v1/devices/{device_id}` — authenticated ownership lookup, but returns 501 until gateway peer removal is safely implemented.

## Security notes / limitations

- Client private keys must stay on the client. API accepts public keys only.
- Passwords are hashed using Argon2; JWT signing requires `JWT_SECRET_KEY` configured outside source control.
- SQLite and automatic table creation are for development. Use PostgreSQL and Alembic migrations for production.
- Add email verification, password reset, rate limiting, abuse controls, audit logs, TLS, secure secret management, and reviewed production CORS before launch.
- Gateway orchestration is not implemented. Do not expose this starter service publicly or call it a production VPN.
