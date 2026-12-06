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


def test_password_change_rotates_sessions_and_requires_current_password():
    email = f"{uuid4()}@example.com"
    old_password = "safe-test-password-2026"
    new_password = "new-safe-password-2026"
    registered = client.post(
        "/api/v1/auth/register",
        json={
            "display_name": "Password Owner",
            "email": email,
            "password": old_password,
            "company_name": "Password Shop",
            "base_currency": "GBP",
        },
    )
    assert registered.status_code == 201, registered.text
    old_token = registered.json()["access_token"]
    old_headers = {"Authorization": f"Bearer {old_token}"}

    wrong = client.post(
        "/api/v1/auth/password/change",
        headers=old_headers,
        json={"current_password": "incorrect-password", "new_password": new_password},
    )
    assert wrong.status_code == 400
    assert client.get("/api/v1/companies", headers=old_headers).status_code == 200

    changed = client.post(
        "/api/v1/auth/password/change",
        headers=old_headers,
        json={"current_password": old_password, "new_password": new_password},
    )
    assert changed.status_code == 200, changed.text
    new_headers = {"Authorization": f"Bearer {changed.json()['access_token']}"}
    assert client.get("/api/v1/companies", headers=old_headers).status_code == 401
    assert client.get("/api/v1/companies", headers=new_headers).status_code == 200

    old_login = client.post(
        "/api/v1/auth/token",
        json={"email": email, "password": old_password},
    )
    assert old_login.status_code == 401
    new_login = client.post(
        "/api/v1/auth/token",
        json={"email": email, "password": new_password},
    )
    assert new_login.status_code == 200



def test_registration_normalizes_identity_and_rejects_blank_names():
    email = f"{uuid4()}@example.com"
    invalid = client.post(
        "/api/v1/auth/register",
        json={
            "display_name": "   ",
            "email": email,
            "password": "test-credential-2026-strong",
            "company_name": "Valid Shop",
            "base_currency": "gbp",
        },
    )
    assert invalid.status_code == 422

    registered = client.post(
        "/api/v1/auth/register",
        json={
            "display_name": "  Normalized Owner  ",
            "email": f"  {email.upper()}  ",
            "password": "test-credential-2026-strong",
            "company_name": "  Normalized Shop  ",
            "base_currency": "gbp",
        },
    )
    assert registered.status_code == 201, registered.text
    headers = {"Authorization": f"Bearer {registered.json()['access_token']}"}
    companies = client.get("/api/v1/companies", headers=headers)
    assert companies.status_code == 200
    assert companies.json()[0]["name"] == "Normalized Shop"
    assert companies.json()[0]["base_currency"] == "GBP"

    duplicate = client.post(
        "/api/v1/auth/register",
        json={
            "display_name": "Another Owner",
            "email": email,
            "password": "test-credential-2026-strong",
            "company_name": "Another Shop",
            "base_currency": "GBP",
        },
    )
    assert duplicate.status_code == 409


def test_login_trims_and_normalizes_email_address():
    email = f"{uuid4()}@example.com"
    password = "test-credential-2026-strong"
    registered = client.post(
        "/api/v1/auth/register",
        json={
            "display_name": "Login Owner",
            "email": email,
            "password": password,
            "company_name": "Login Shop",
            "base_currency": "GBP",
        },
    )
    assert registered.status_code == 201
    login = client.post(
        "/api/v1/auth/token",
        json={"email": f"  {email.upper()}  ", "password": password},
    )
    assert login.status_code == 200, login.text
