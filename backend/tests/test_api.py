from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_root_reports_scaffold():
    response = client.get("/")
    assert response.status_code == 200
    assert response.json()["service"] == "PlusVpn Control Plane"


def test_health_endpoint():
    response = client.get("/v1/health")
    assert response.status_code == 200
    assert response.json()["status"] == "ok"


def test_device_list_is_scaffold():
    response = client.get("/v1/devices")
    assert response.status_code == 200
    assert response.json()["items"] == []


def test_enroll_requires_fields():
    response = client.post("/v1/devices", json={})
    assert response.status_code == 422
