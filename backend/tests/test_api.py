"""API integration tests for PlusVpn authentication and device ownership."""
import base64
import os
import tempfile

_test_db = tempfile.NamedTemporaryFile(prefix="plusvpn-test-", suffix=".db", delete=False)
_test_db.close()
os.environ["DATABASE_URL"] = f"sqlite:///{_test_db.name}"
os.environ["JWT_SECRET_KEY"] = "test-only-secret-key-long-enough-123456789"
os.environ["WIREGUARD_INTERFACE"] = ""

from fastapi.testclient import TestClient
from app.db import Base, engine, get_db, SessionLocal
from app.main import app

Base.metadata.create_all(bind=engine)


def override_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


app.dependency_overrides[get_db] = override_db
client = TestClient(app)
VALID_KEY = base64.b64encode(bytes(range(32))).decode("ascii")


def setup_function():
    Base.metadata.drop_all(bind=engine)
    Base.metadata.create_all(bind=engine)


def teardown_module():
    app.dependency_overrides.clear()
    engine.dispose()
    try:
        os.unlink(_test_db.name)
    except OSError:
        pass


def register_and_login(email):
    password = "secure-test-password-123"
    response = client.post("/v1/auth/register", json={"email": email, "password": password})
    assert response.status_code == 201
    response = client.post("/v1/auth/login", json={"email": email, "password": password})
    assert response.status_code == 200
    return response.json()["access_token"]


def auth_headers(token):
    return {"Authorization": f"Bearer {token}"}


def test_register_login_and_duplicate_email():
    token = register_and_login("alice@example.com")
    assert token
    duplicate = client.post(
        "/v1/auth/register",
        json={"email": "ALICE@example.com", "password": "secure-test-password-123"},
    )
    assert duplicate.status_code == 409


def test_login_rejects_wrong_password():
    client.post(
        "/v1/auth/register", json={"email": "bob@example.com", "password": "secure-test-password-123"}
    )
    response = client.post(
        "/v1/auth/login", json={"email": "bob@example.com", "password": "wrong-password-123"}
    )
    assert response.status_code == 401


def test_device_access_is_scoped_to_owner():
    owner_token = register_and_login("owner@example.com")
    other_token = register_and_login("other@example.com")
    response = client.post(
        "/v1/devices", headers=auth_headers(owner_token),
        json={"name": "Test phone", "public_key": VALID_KEY},
    )
    assert response.status_code == 201
    device_id = response.json()["id"]
    assert response.json()["status"] == "pending"
    owner_items = client.get("/v1/devices", headers=auth_headers(owner_token)).json()["items"]
    other_items = client.get("/v1/devices", headers=auth_headers(other_token)).json()["items"]
    assert len(owner_items) == 1
    assert other_items == []
    assert client.delete(f"/v1/devices/{device_id}", headers=auth_headers(other_token)).status_code == 404


def test_device_enrollment_rejects_malformed_wireguard_key():
    token = register_and_login("badkey@example.com")
    response = client.post(
        "/v1/devices", headers=auth_headers(token),
        json={"name": "Bad key device", "public_key": "A" * 43 + "="},
    )
    assert response.status_code == 422


def test_device_enrollment_rejects_duplicate_public_key():
    token = register_and_login("duplicatekey@example.com")
    headers = auth_headers(token)
    payload = {"name": "First device", "public_key": VALID_KEY}
    assert client.post("/v1/devices", headers=headers, json=payload).status_code == 201
    duplicate = client.post(
        "/v1/devices", headers=headers,
        json={"name": "Second device", "public_key": VALID_KEY},
    )
    assert duplicate.status_code == 409


def test_device_routes_require_authentication():
    assert client.get("/v1/devices").status_code == 401
    response = client.post("/v1/devices", json={"name": "Phone", "public_key": VALID_KEY})
    assert response.status_code == 401


def create_pending_device(token, email):
    response = client.post(
        "/v1/devices", headers=auth_headers(token),
        json={"name": "Revocation test device", "public_key": base64.b64encode(email.encode().ljust(32, b"x")[:32]).decode("ascii")},
    )
    assert response.status_code == 201
    return response.json()["id"]


def test_revoke_device_deletes_record_after_gateway_success(monkeypatch):
    from app.routes import devices

    token = register_and_login("revoke-success@example.com")
    device_id = create_pending_device(token, "revoke-success@example.com")
    removed = []
    monkeypatch.setattr(devices, "remove_peer", lambda key: removed.append(key))

    response = client.delete(f"/v1/devices/{device_id}", headers=auth_headers(token))
    assert response.status_code == 200
    assert response.json()["status"] == "revoked"
    assert len(removed) == 1
    assert client.get("/v1/devices", headers=auth_headers(token)).json()["items"] == []


def test_revoke_device_keeps_record_when_gateway_unconfigured(monkeypatch):
    from app.routes import devices

    token = register_and_login("revoke-unconfigured@example.com")
    device_id = create_pending_device(token, "revoke-unconfigured@example.com")

    def fail_remove(_key):
        raise devices.GatewayNotConfigured("gateway unavailable")

    monkeypatch.setattr(devices, "remove_peer", fail_remove)
    response = client.delete(f"/v1/devices/{device_id}", headers=auth_headers(token))
    assert response.status_code == 503
    items = client.get("/v1/devices", headers=auth_headers(token)).json()["items"]
    assert any(item["id"] == device_id for item in items)


def test_revoke_device_keeps_record_when_gateway_removal_fails(monkeypatch):
    from app.routes import devices

    token = register_and_login("revoke-failure@example.com")
    device_id = create_pending_device(token, "revoke-failure@example.com")

    def fail_remove(_key):
        raise devices.GatewayOperationError("gateway command failed")

    monkeypatch.setattr(devices, "remove_peer", fail_remove)
    response = client.delete(f"/v1/devices/{device_id}", headers=auth_headers(token))
    assert response.status_code == 502
    items = client.get("/v1/devices", headers=auth_headers(token)).json()["items"]
    assert any(item["id"] == device_id for item in items)
