from uuid import UUID, uuid4

from fastapi.testclient import TestClient

from app.database import SessionLocal
from app.main import app
from app.models import Warehouse

client = TestClient(app)


def _workspace():
    registered = client.post("/api/v1/auth/register", json={
        "display_name": "Inventory Owner",
        "email": f"{uuid4()}@example.com",
        "password": "safe-test-password-2026",
        "company_name": "Inventory Test Shop",
        "base_currency": "GBP",
    })
    assert registered.status_code == 201, registered.text
    headers = {"Authorization": f"Bearer {registered.json()['access_token']}"}
    company_id = client.get("/api/v1/companies", headers=headers).json()[0]["id"]
    branch = client.get(
        f"/api/v1/companies/{company_id}/branches", headers=headers
    ).json()[0]
    with SessionLocal() as db:
        warehouse = db.query(Warehouse).filter_by(
            company_id=UUID(company_id), branch_id=UUID(branch["id"])
        ).one()
        warehouse_id = str(warehouse.id)
    product = client.post(
        f"/api/v1/companies/{company_id}/products",
        headers=headers,
        json={
            "sku": f"ADJ-{uuid4().hex[:8]}",
            "name": "Adjustment test item",
            "unit_price_minor": 1000,
            "cost_price_minor": 400,
        },
    )
    assert product.status_code == 201, product.text
    return headers, company_id, branch["id"], warehouse_id, product.json()["id"]


def test_stock_adjustment_is_idempotent_and_cannot_create_negative_balance():
    headers, company_id, branch_id, warehouse_id, product_id = _workspace()
    receipt = client.post(
        f"/api/v1/companies/{company_id}/stock/receipts",
        headers=headers,
        json={
            "branch_id": branch_id,
            "warehouse_id": warehouse_id,
            "product_id": product_id,
            "quantity": 5,
        },
    )
    assert receipt.status_code == 201, receipt.text

    url = f"/api/v1/companies/{company_id}/stock/adjustments"
    payload = {
        "branch_id": branch_id,
        "warehouse_id": warehouse_id,
        "product_id": product_id,
        "quantity_delta": -2,
        "reason": "Physical count correction",
    }
    key_headers = {**headers, "Idempotency-Key": "stock-adjustment-replay-001"}
    first = client.post(url, headers=key_headers, json=payload)
    replay = client.post(url, headers=key_headers, json=payload)
    assert first.status_code == 201, first.text
    assert replay.status_code == 201, replay.text
    assert replay.json() == first.json()
    assert first.json()["balance"] == 3

    changed = client.post(
        url,
        headers=key_headers,
        json={**payload, "quantity_delta": -1},
    )
    assert changed.status_code == 409

    negative = client.post(
        url,
        headers={**headers, "Idempotency-Key": "stock-adjustment-negative-001"},
        json={**payload, "quantity_delta": -4},
    )
    assert negative.status_code == 409

    balances = client.get(
        f"/api/v1/companies/{company_id}/stock", headers=headers
    )
    assert balances.status_code == 200, balances.text
    row = next(
        item for item in balances.json()
        if item["product_id"] == product_id and item["warehouse_id"] == warehouse_id
    )
    assert row["quantity"] == 3


def test_stock_adjustment_rejects_zero_delta_and_foreign_company_scope():
    headers, company_id, branch_id, warehouse_id, product_id = _workspace()
    zero = client.post(
        f"/api/v1/companies/{company_id}/stock/adjustments",
        headers=headers,
        json={
            "branch_id": branch_id,
            "warehouse_id": warehouse_id,
            "product_id": product_id,
            "quantity_delta": 0,
            "reason": "No change",
        },
    )
    assert zero.status_code == 422

    other_registered = client.post("/api/v1/auth/register", json={
        "display_name": "Other Owner",
        "email": f"{uuid4()}@example.com",
        "password": "safe-test-password-2026",
        "company_name": "Other Test Shop",
        "base_currency": "GBP",
    })
    assert other_registered.status_code == 201, other_registered.text
    other_headers = {
        "Authorization": f"Bearer {other_registered.json()['access_token']}"
    }
    foreign = client.post(
        f"/api/v1/companies/{company_id}/stock/adjustments",
        headers=other_headers,
        json={
            "branch_id": branch_id,
            "warehouse_id": warehouse_id,
            "product_id": product_id,
            "quantity_delta": 1,
            "reason": "Foreign tenant attempt",
        },
    )
    assert foreign.status_code == 404

def test_stock_receipt_is_idempotent_and_rejects_key_reuse_with_changed_payload():
    headers, company_id, branch_id, warehouse_id, product_id = _workspace()
    url = f"/api/v1/companies/{company_id}/stock/receipts"
    payload = {
        "branch_id": branch_id,
        "warehouse_id": warehouse_id,
        "product_id": product_id,
        "quantity": 4,
        "reference": "DELIVERY-REPLAY-001",
    }
    key_headers = {**headers, "Idempotency-Key": "stock-receipt-replay-001"}

    first = client.post(url, headers=key_headers, json=payload)
    replay = client.post(url, headers=key_headers, json=payload)
    assert first.status_code == 201, first.text
    assert replay.status_code == 201, replay.text
    assert replay.json() == first.json()

    changed = client.post(
        url,
        headers=key_headers,
        json={**payload, "quantity": 5},
    )
    assert changed.status_code == 409

    balances = client.get(
        f"/api/v1/companies/{company_id}/stock", headers=headers
    )
    row = next(
        item for item in balances.json()
        if item["product_id"] == product_id and item["warehouse_id"] == warehouse_id
    )
    assert row["quantity"] == 4
