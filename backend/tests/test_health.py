from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_liveness_endpoint_is_public():
    response = client.get("/health/live")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}


def test_readiness_endpoint_confirms_database_connectivity():
    response = client.get("/health/ready")

    assert response.status_code == 200
    assert response.json() == {"status": "ready", "database": "reachable"}

 
def test_readiness_endpoint_returns_service_unavailable_when_database_is_down(monkeypatch):
    from sqlalchemy.exc import SQLAlchemyError

    class UnavailableEngine:
        def connect(self):
            raise SQLAlchemyError("database connection failed")

    monkeypatch.setattr("app.database.engine", UnavailableEngine())

    response = client.get("/health/ready")

    assert response.status_code == 503
    assert response.json() == {"detail": "database unavailable"}
