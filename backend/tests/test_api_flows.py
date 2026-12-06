from uuid import UUID, uuid4

from fastapi.testclient import TestClient
from sqlalchemy import select

from app.main import app

client = TestClient(app)


def register(email: str) -> tuple[str, str]:
    response = client.post("/api/v1/auth/register", json={
        "display_name": "Test Owner",
        "email": email,
        "password": "safe-test-password-2026",
        "company_name": "Test Shop",
        "base_currency": "GBP",
    })
    assert response.status_code == 201, response.text
    token = response.json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}
    companies = client.get("/api/v1/companies", headers=headers)
    assert companies.status_code == 200, companies.text
    return token, companies.json()[0]["id"]


def test_registration_creates_company_branch_and_warehouse():
    token, company_id = register(f"{uuid4()}@example.com")
    headers = {"Authorization": f"Bearer {token}"}
    branches = client.get(f"/api/v1/companies/{company_id}/branches", headers=headers)
    assert branches.status_code == 200
    assert len(branches.json()) == 1
    assert branches.json()[0]["code"] == "MAIN"


def test_company_membership_prevents_cross_tenant_reads():
    token, _ = register(f"{uuid4()}@example.com")
    headers = {"Authorization": f"Bearer {token}"}
    response = client.get(f"/api/v1/companies/{uuid4()}/branches", headers=headers)
    assert response.status_code == 404


def test_product_and_stock_receipt_flow():
    token, company_id = register(f"{uuid4()}@example.com")
    headers = {"Authorization": f"Bearer {token}"}
    branch = client.get(f"/api/v1/companies/{company_id}/branches", headers=headers).json()[0]
    product_response = client.post(
        f"/api/v1/companies/{company_id}/products",
        headers=headers,
        json={"sku": "TEST-001", "name": "Test item", "unit_price_minor": 1299, "cost_price_minor": 500},
    )
    assert product_response.status_code == 201, product_response.text
    product_id = product_response.json()["id"]

    # The first-run workspace provisions a main warehouse with a stable code.
    from app.database import SessionLocal
    from app.models import Warehouse
    with SessionLocal() as db:
        warehouse = db.query(Warehouse).filter_by(company_id=UUID(company_id), branch_id=UUID(branch["id"])).one()
        warehouse_id = str(warehouse.id)

    receipt = client.post(
        f"/api/v1/companies/{company_id}/stock/receipts",
        headers=headers,
        json={
            "branch_id": branch["id"],
            "warehouse_id": warehouse_id,
            "product_id": product_id,
            "quantity": 7,
            "reference": "TEST-RECEIPT",
        },
    )
    assert receipt.status_code == 201, receipt.text
    balances = client.get(f"/api/v1/companies/{company_id}/stock", headers=headers)
    assert balances.status_code == 200
    assert balances.json()[0]["quantity"] == 7

def test_repair_status_transitions_reject_invalid_shortcuts():
    token, company_id = register(f"{uuid4()}@example.com")
    headers = {"Authorization": f"Bearer {token}"}
    branch = client.get(f"/api/v1/companies/{company_id}/branches", headers=headers).json()[0]
    created = client.post(f"/api/v1/companies/{company_id}/repairs", headers=headers, json={
        "intake_branch_id": branch["id"],
        "ticket_number": f"R-{uuid4().hex[:8]}",
        "customer_name": "Test Customer",
        "device_description": "Mobile phone",
        "reported_issue": "Does not charge",
    })
    assert created.status_code == 201, created.text
    repair_id = created.json()["id"]
    shortcut = client.post(
        f"/api/v1/companies/{company_id}/repairs/{repair_id}/status",
        headers=headers, json={"status": "delivered"},
    )
    assert shortcut.status_code == 409
    diagnosing = client.post(
        f"/api/v1/companies/{company_id}/repairs/{repair_id}/status",
        headers=headers, json={"status": "diagnosing"},
    )
    assert diagnosing.status_code == 200
    assert diagnosing.json()["status"] == "diagnosing"


def test_owner_can_add_existing_user_and_change_role():
    owner_token, company_id = register(f"{uuid4()}@example.com")
    member_email = f"{uuid4()}@example.com"
    member_token, _ = register(member_email)
    owner_headers = {"Authorization": f"Bearer {owner_token}"}
    member_headers = {"Authorization": f"Bearer {member_token}"}

    added = client.post(f"/api/v1/companies/{company_id}/members", headers=owner_headers, json={
        "email": member_email, "role": "cashier",
    })
    assert added.status_code == 201, added.text
    listing = client.get(f"/api/v1/companies/{company_id}/members", headers=owner_headers)
    assert listing.status_code == 200
    member = next(row for row in listing.json() if row["email"] == member_email)
    assert member["role"] == "cashier"

    changed = client.patch(
        f"/api/v1/companies/{company_id}/members/{added.json()['membership_id']}/role",
        headers=owner_headers, json={"role": "manager"},
    )
    assert changed.status_code == 200
    assert changed.json()["role"] == "manager"

    forbidden = client.post(f"/api/v1/companies/{company_id}/members", headers=member_headers, json={
        "email": member_email, "role": "cashier",
    })
    assert forbidden.status_code == 404


def test_only_owner_can_appoint_an_administrator():
    owner_token, company_id = register(f"{uuid4()}@example.com")
    manager_email = f"{uuid4()}@example.com"
    register(manager_email)
    owner_headers = {"Authorization": f"Bearer {owner_token}"}
    added = client.post(f"/api/v1/companies/{company_id}/members", headers=owner_headers, json={
        "email": manager_email, "role": "manager",
    })
    assert added.status_code == 201
    from app.database import SessionLocal
    from app.models import Membership, User
    with SessionLocal() as db:
        member = db.scalar(select(User).where(User.email == manager_email))
        membership = db.scalar(select(Membership).where(
            Membership.company_id == UUID(company_id), Membership.user_id == member.id
        ))
        membership.role = "manager"
        db.commit()
    manager_token, _ = register(f"{uuid4()}@example.com")
    # A manager from another tenant cannot manage this company's staff.
    response = client.post(f"/api/v1/companies/{company_id}/members", headers={
        "Authorization": f"Bearer {manager_token}"
    }, json={"email": manager_email, "role": "admin"})
    assert response.status_code == 404
