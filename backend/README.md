# Backend

PlusVpn's backend is a **FastAPI control-plane scaffold** for account/device management and VPN configuration provisioning. It does not proxy VPN traffic and does not yet configure WireGuard gateways.

## Local development

Requires Python 3.11+.

```bash
cd backend
python -m venv .venv
# Windows: .venv\\Scripts\\activate
# macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
uvicorn app.main:app --reload
```

Open `http://127.0.0.1:8000/docs` for interactive API documentation.

## Current endpoints

- `GET /` — scaffold status.
- `GET /v1/health` — health check.
- `GET /v1/devices` — placeholder device list.
- `POST /v1/devices` — validates a basic enrollment payload; does not persist or provision a peer.
- `DELETE /v1/devices/{device_id}` — intentionally returns 501 until authentication, ownership checks, persistence, and gateway revocation are implemented.

## Important limitations

Authentication, database persistence, device ownership, rate limiting, production CORS, and WireGuard gateway provisioning are not implemented. Do not expose this scaffold to the public internet or treat it as a production VPN service.

Client private keys must remain on the device. Only public keys should be sent to the backend.
