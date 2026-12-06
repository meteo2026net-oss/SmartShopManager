def create_workspace(client, email="owner@example.com"):
    response = client.post("/api/v1/auth/register-workspace", json={
        "full_name": "Store Owner",
        "email": email,
        "password": "Correct-Horse-Battery-42",
        "company_name": "Example Store",
        "currency_code": "GBP",
    })
    assert response.status_code == 201
    token = response.json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}
    companies = client.get("/api/v1/companies", headers=headers)
    assert companies.status_code == 200
    company_id = companies.json()[0]["id"]
    return headers, company_id


def test_workspace_registration_and_login(client):
    headers, company_id = create_workspace(client)
    profile = client.get("/api/v1/auth/me", headers=headers)
    assert profile.status_code == 200
    assert profile.json()["email"] == "owner@example.com"
    login = client.post("/api/v1/auth/login", json={
        "email": "owner@example.com",
        "password": "Correct-Horse-Battery-42",
    })
    assert login.status_code == 200
    assert company_id


def test_company_scoped_product_create_and_list(client):
    headers, company_id = create_workspace(client)
    scoped = {**headers, "X-Company-ID": company_id}
    created = client.post("/api/v1/products", headers=scoped, json={
        "sku": "PHONE-001",
        "name": "Sample phone",
        "unit_price_minor": 129900,
        "cost_price_minor": 99000,
    })
    assert created.status_code == 201
    listed = client.get("/api/v1/products", headers=scoped)
    assert listed.status_code == 200
    assert [item["sku"] for item in listed.json()] == ["PHONE-001"]


def test_user_cannot_access_another_company(client):
    headers, _ = create_workspace(client)
    scoped = {**headers, "X-Company-ID": "not-a-company-the-user-belongs-to"}
    response = client.get("/api/v1/products", headers=scoped)
    assert response.status_code == 403


def test_duplicate_registration_is_rejected(client):
    create_workspace(client)
    response = client.post("/api/v1/auth/register-workspace", json={
        "full_name": "Another Owner",
        "email": "owner@example.com",
        "password": "Correct-Horse-Battery-42",
        "company_name": "Duplicate Store",
        "currency_code": "GBP",
    })
    assert response.status_code == 409
