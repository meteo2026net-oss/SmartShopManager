from uuid import uuid4

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_revoke_sessions_invalidates_existing_tokens_and_allows_fresh_login():
    email = f"{uuid4()}@example.com"
    password = "safe-test-password-2026"
    registered = client.post(
        "/api/v1/auth/register",
        json={
            "display_name": "Session Owner",
            "email": email,
            "password": password,
            "company_name": "Session Shop",
            "base_currency": "GBP",
        },
    )
    assert registered.status_code == 201, registered.text
    old_token = registered.json()["access_token"]
    old_headers = {"Authorization": f"Bearer {old_token}"}
    assert client.get("/api/v1/companies", headers=old_headers).status_code == 200

    revoked = client.post("/api/v1/auth/revoke-sessions", headers=old_headers)
    assert revoked.status_code == 204
    rejected = client.get("/api/v1/companies", headers=old_headers)
    assert rejected.status_code == 401

    login = client.post(
        "/api/v1/auth/token",
        json={"email": email, "password": password},
    )
    assert login.status_code == 200, login.text
    fresh_headers = {"Authorization": f"Bearer {login.json()['access_token']}"}
    assert client.get("/api/v1/companies", headers=fresh_headers).status_code == 200
