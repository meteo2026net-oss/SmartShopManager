from uuid import UUID, uuid4

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def _register_transfer_user():
    response = client.post("/api/v1/auth/register", json={
        "display_name": "Transfer Owner",
        "email": f"{uuid4()}@example.com",
        "password": "safe-test-password-2026",
        "company_name": "Transfer Test Shop",
        "base_currency": "GBP",
    })
    assert response.status_code == 201, response.text
    token = response.json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}
    company_id = client.get("/api/v1/companies", headers=headers).json()[0]["id"]
    return headers, company_id


def test_cross_branch_transfer_requires_approval_and_supports_partial_receipts():
    headers, company_id = _register_transfer_user()
    branches = client.get(f"/api/v1/companies/{company_id}/branches", headers=headers).json()
    source_branch_id = branches[0]["id"]
    destination = client.post(
        f"/api/v1/companies/{company_id}/branches",
        headers=headers,
        json={"name": "Second branch", "code": "BR-2"},
    )
    assert destination.status_code == 201, destination.text
    destination_branch_id = destination.json()["id"]

    from app.database import SessionLocal
    from app.models import Warehouse
    with SessionLocal() as db:
        source_warehouse_id = str(db.query(Warehouse).filter_by(
            company_id=UUID(company_id), branch_id=UUID(source_branch_id)
        ).one().id)

    destination_warehouse = client.post(
        f"/api/v1/companies/{company_id}/warehouses",
        headers=headers,
        json={"branch_id": destination_branch_id, "name": "Branch 2 stock", "code": "BR2-WH"},
    )
    assert destination_warehouse.status_code == 201, destination_warehouse.text
    destination_warehouse_id = destination_warehouse.json()["id"]

    product = client.post(
        f"/api/v1/companies/{company_id}/products",
        headers=headers,
        json={"sku": "XBR-001", "name": "Cross branch item",
              "unit_price_minor": 1200, "cost_price_minor": 500},
    )
    assert product.status_code == 201, product.text
    product_id = product.json()["id"]
    receipt = client.post(
        f"/api/v1/companies/{company_id}/stock/receipts",
        headers=headers,
        json={"branch_id": source_branch_id, "warehouse_id": source_warehouse_id,
              "product_id": product_id, "quantity": 9},
    )
    assert receipt.status_code == 201, receipt.text

    transfer_id = str(uuid4())
    create_payload = {
        "id": transfer_id,
        "source_branch_id": source_branch_id,
        "destination_branch_id": destination_branch_id,
        "source_warehouse_id": source_warehouse_id,
        "destination_warehouse_id": destination_warehouse_id,
        "lines": [{"product_id": product_id, "quantity": 5}],
        "notes": "Inter-branch replenishment",
    }
    create_url = f"/api/v1/companies/{company_id}/stock/transfers/lifecycle"
    create_headers = {**headers, "Idempotency-Key": "transfer-create-1"}
    created = client.post(create_url, headers=create_headers, json=create_payload)
    assert created.status_code == 201, created.text
    assert created.json()["status"] == "pending_approval"
    replay = client.post(create_url, headers=create_headers, json=create_payload)
    assert replay.status_code == 201
    assert replay.json() == created.json()
    mismatched_replay = client.post(
        create_url,
        headers=create_headers,
        json={**create_payload, "notes": "Changed payload"},
    )
    assert mismatched_replay.status_code == 409

    returned_to_draft = client.post(
        f"{create_url}/{transfer_id}/status",
        headers={**headers, "Idempotency-Key": "transfer-return-draft"},
        json={"status": "draft", "note": "Needs correction"},
    )
    assert returned_to_draft.status_code == 200
    assert returned_to_draft.json()["status"] == "draft"
    resubmitted = client.post(
        f"{create_url}/{transfer_id}/status",
        headers={**headers, "Idempotency-Key": "transfer-resubmit"},
        json={"status": "pending_approval", "note": "Corrected"},
    )
    assert resubmitted.status_code == 200
    assert resubmitted.json()["status"] == "pending_approval"

    shortcut = client.post(
        f"{create_url}/{transfer_id}/status",
        headers={**headers, "Idempotency-Key": "transfer-dispatch-too-early"},
        json={"status": "dispatched"},
    )
    assert shortcut.status_code == 409

    approved = client.post(
        f"{create_url}/{transfer_id}/status",
        headers={**headers, "Idempotency-Key": "transfer-approve-1"},
        json={"status": "approved", "note": "Approved by manager"},
    )
    assert approved.status_code == 200, approved.text
    dispatched = client.post(
        f"{create_url}/{transfer_id}/status",
        headers={**headers, "Idempotency-Key": "transfer-dispatch-1"},
        json={"status": "dispatched"},
    )
    assert dispatched.status_code == 200, dispatched.text

    over_receive = client.post(
        f"{create_url}/{transfer_id}/receive",
        headers={**headers, "Idempotency-Key": "transfer-over-receive"},
        json={"lines": [{"product_id": product_id, "quantity": 6}]},
    )
    assert over_receive.status_code == 409

    partial = client.post(
        f"{create_url}/{transfer_id}/receive",
        headers={**headers, "Idempotency-Key": "transfer-receive-1"},
        json={"lines": [{"product_id": product_id, "quantity": 2}]},
    )
    assert partial.status_code == 200, partial.text
    assert partial.json()["status"] == "partially_received"
    completed = client.post(
        f"{create_url}/{transfer_id}/receive",
        headers={**headers, "Idempotency-Key": "transfer-receive-2"},
        json={"lines": [{"product_id": product_id, "quantity": 3}]},
    )
    assert completed.status_code == 200, completed.text
    assert completed.json()["status"] == "received"

    detail = client.get(f"{create_url}/{transfer_id}", headers=headers)
    assert detail.status_code == 200, detail.text
    listed = client.get(create_url, headers=headers)
    assert listed.status_code == 200, listed.text
    assert any(item["id"] == transfer_id for item in listed.json())
    assert detail.json()["lines"][0]["quantity_received"] == 5
    assert [event["next_status"] for event in detail.json()["events"]] == [
        "pending_approval", "draft", "pending_approval", "approved", "dispatched",
        "partially_received", "received",
    ]
    balances = client.get(f"/api/v1/companies/{company_id}/stock", headers=headers).json()
    quantities = {row["warehouse_id"]: row["quantity"] for row in balances}
    assert quantities[source_warehouse_id] == 4
    assert quantities[destination_warehouse_id] == 5
