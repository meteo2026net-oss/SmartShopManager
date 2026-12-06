from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_live_health_does_not_require_database():
    response = client.get("/health/live")
    assert response.status_code == 200
    assert response.json()["status"] == "ok"


def test_protected_me_requires_authentication():
    response = client.get("/api/v1/auth/me")
    assert response.status_code == 401
