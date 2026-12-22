import os
os.environ.setdefault("DATABASE_URL", "sqlite:///./plusvpn-test.db")
os.environ.setdefault("JWT_SECRET_KEY", "test-only-secret-key-at-least-32-characters")

from fastapi.testclient import TestClient
from app.main import app

client = TestClient(app)

def test_root_reports_development():
    response = client.get("/")
    assert response.status_code == 200
    assert response.json()["service"] == "PlusVpn Control Plane"

def test_health_endpoint():
    response = client.get("/v1/health")
    assert response.status_code == 200
    assert response.json()["status"] == "ok"

def test_device_routes_require_auth():
    assert client.get("/v1/devices").status_code == 401
    assert client.post("/v1/devices", json={"name": "phone", "public_key": "A" * 44}).status_code == 401

def test_register_login_and_enroll():
    email = "test-user@example.com"
    password = "correct-horse-battery-staple-2026"
    registered = client.post("/v1/auth/register", json={"email": email, "password": password})
    assert registered.status_code == 201
    token = client.post("/v1/auth/login", json={"email": email, "password": password}).json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}
    enrolled = client.post("/v1/devices", json={"name": "test phone", "public_key": "B" * 44}, headers=headers)
    assert enrolled.status_code == 201
    assert enrolled.json()["status"] == "pending"
    assert client.get("/v1/devices", headers=headers).json()["items"][0]["name"] == "test phone"
