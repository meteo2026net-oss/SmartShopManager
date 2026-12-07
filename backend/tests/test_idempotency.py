from uuid import UUID, uuid4

from fastapi.testclient import TestClient

from app.database import SessionLocal
from app.main import app
from app.models import Warehouse
from app.commerce_models import PurchaseOrderLine

client = TestClient(app)


def _workspace():
    registered = client.post("/api/v1/auth/register", json={
        "display_name": "Idempotency Owner",
        "email": f"{uuid4()}@example.com",
        "password": "safe-test-password-2026",
        "company_name": "Idempotency Shop",
        "base_currency": "GBP",
    })
    assert registered.status_code == 201, registered.text
    headers = {"Authorization": f"Bearer {registered.json()['access_token']}"}
    company_id = client.get("/api/v1/companies", headers=headers).json()[0]["id"]
    branch = client.get(f"/api/v1/companies/{company_id}/branches", headers=headers).json()[0]
    with SessionLocal() as db:
        warehouse = db.query(Warehouse).filter_by(
            company_id=UUID(company_id), branch_id=UUID(branch["id"])
        ).one()
        warehouse_id = str(warehouse.id)
    product = client.post(f"/api/v1/companies/{company_id}/products", headers=headers, json={
        "sku": f"IDEM-{uuid4().hex[:8]}",
        "name": "Idempotent sale item",
        "unit_price_minor": 1200,
        "cost_price_minor": 500,
    })
    assert product.status_code == 201, product.text
    receipt = client.post(f"/api/v1/companies/{company_id}/stock/receipts", headers=headers, json={
        "branch_id": branch["id"], "warehouse_id": warehouse_id,
        "product_id": product.json()["id"], "quantity": 8,
    })
    assert receipt.status_code == 201, receipt.text
    return headers, company_id, branch, warehouse_id, product.json()["id"]


def test_replayed_sale_returns_original_result_without_double_decrement():
    headers, company_id, branch, warehouse_id, product_id = _workspace()
    payload = {
        "branch_id": branch["id"],
        "warehouse_id": warehouse_id,
        "invoice_number": f"IDEM-{uuid4().hex[:8]}",
        "lines": [{"product_id": product_id, "quantity": 3, "unit_price_minor": 1200}],
        "initial_payment_minor": 0,
    }
    headers = {**headers, "Idempotency-Key": "sale-retry-001"}
    first = client.post(f"/api/v1/companies/{company_id}/sales", headers=headers, json=payload)
    replay = client.post(f"/api/v1/companies/{company_id}/sales", headers=headers, json=payload)
    assert first.status_code == 201, first.text
    assert replay.status_code == 201, replay.text
    assert replay.json() == first.json()
    stock = client.get(f"/api/v1/companies/{company_id}/stock", headers=headers)
    assert stock.status_code == 200
    assert stock.json()[0]["quantity"] == 5


def test_idempotency_key_cannot_be_reused_for_a_different_sale_payload():
    headers, company_id, branch, warehouse_id, product_id = _workspace()
    headers = {**headers, "Idempotency-Key": "sale-retry-002"}
    payload = {
        "branch_id": branch["id"],
        "warehouse_id": warehouse_id,
        "invoice_number": f"IDEM-{uuid4().hex[:8]}",
        "lines": [{"product_id": product_id, "quantity": 1, "unit_price_minor": 1200}],
    }
    first = client.post(f"/api/v1/companies/{company_id}/sales", headers=headers, json=payload)
    changed = {**payload, "lines": [{"product_id": product_id, "quantity": 2, "unit_price_minor": 1200}]}
    replay = client.post(f"/api/v1/companies/{company_id}/sales", headers=headers, json=changed)
    assert first.status_code == 201, first.text
    assert replay.status_code == 409


def test_replayed_invoice_payment_does_not_collect_twice():
    headers, company_id, branch, warehouse_id, product_id = _workspace()
    sale = client.post(f"/api/v1/companies/{company_id}/sales", headers=headers, json={
        "branch_id": branch["id"],
        "warehouse_id": warehouse_id,
        "invoice_number": f"PAY-IDEM-{uuid4().hex[:8]}",
        "lines": [{"product_id": product_id, "quantity": 2, "unit_price_minor": 1200}],
    })
    assert sale.status_code == 201, sale.text
    payment_headers = {**headers, "Idempotency-Key": "payment-retry-001"}
    payment_url = f"/api/v1/companies/{company_id}/sales/{sale.json()['id']}/payments"
    payload = {"amount_minor": 900, "method": "cash", "reference": "counter-1"}
    first = client.post(payment_url, headers=payment_headers, json=payload)
    replay = client.post(payment_url, headers=payment_headers, json=payload)
    assert first.status_code == 201, first.text
    assert replay.status_code == 201, replay.text
    assert replay.json() == first.json()
    assert replay.json()["paid_minor"] == 900


def test_replayed_stock_adjustment_is_applied_only_once():
    headers, company_id, branch, warehouse_id, product_id = _workspace()
    adjustment_headers = {**headers, "Idempotency-Key": "stock-adjustment-retry-001"}
    url = f"/api/v1/companies/{company_id}/stock/adjustments"
    payload = {
        "branch_id": branch["id"],
        "warehouse_id": warehouse_id,
        "product_id": product_id,
        "quantity_delta": 2,
        "reason": "Cycle count correction",
    }
    first = client.post(url, headers=adjustment_headers, json=payload)
    replay = client.post(url, headers=adjustment_headers, json=payload)
    assert first.status_code == 201, first.text
    assert replay.status_code == 201, replay.text
    assert replay.json() == first.json()
    stock = client.get(f"/api/v1/companies/{company_id}/stock", headers=headers)
    assert stock.status_code == 200
    assert stock.json()[0]["quantity"] == 10


def test_stock_adjustment_key_rejects_changed_payload():
    headers, company_id, branch, warehouse_id, product_id = _workspace()
    adjustment_headers = {**headers, "Idempotency-Key": "stock-adjustment-retry-002"}
    url = f"/api/v1/companies/{company_id}/stock/adjustments"
    payload = {
        "branch_id": branch["id"],
        "warehouse_id": warehouse_id,
        "product_id": product_id,
        "quantity_delta": 1,
        "reason": "Cycle count correction",
    }
    first = client.post(url, headers=adjustment_headers, json=payload)
    changed = {**payload, "quantity_delta": 3}
    replay = client.post(url, headers=adjustment_headers, json=changed)
    assert first.status_code == 201, first.text
    assert replay.status_code == 409


def test_replayed_stock_transfer_moves_inventory_only_once():
    headers, company_id, branch, source_warehouse_id, product_id = _workspace()
    destination = client.post(
        f"/api/v1/companies/{company_id}/warehouses",
        headers=headers,
        json={"branch_id": branch["id"], "name": "Secondary", "code": f"SEC-{uuid4().hex[:5]}"},
    )
    assert destination.status_code == 201, destination.text
    destination_id = destination.json()["id"]
    transfer_headers = {**headers, "Idempotency-Key": "stock-transfer-retry-001"}
    url = f"/api/v1/companies/{company_id}/stock/transfers"
    payload = {
        "branch_id": branch["id"],
        "source_warehouse_id": source_warehouse_id,
        "destination_warehouse_id": destination_id,
        "product_id": product_id,
        "quantity": 3,
        "reference": "move-to-secondary",
    }
    first = client.post(url, headers=transfer_headers, json=payload)
    replay = client.post(url, headers=transfer_headers, json=payload)
    assert first.status_code == 201, first.text
    assert replay.status_code == 201, replay.text
    assert replay.json() == first.json()
    balances = client.get(f"/api/v1/companies/{company_id}/stock", headers=headers)
    assert balances.status_code == 200
    quantities = {row["warehouse_id"]: row["quantity"] for row in balances.json()}
    assert quantities[source_warehouse_id] == 5
    assert quantities[destination_id] == 3


def test_replayed_purchase_receipt_does_not_add_stock_or_accounting_twice():
    headers, company_id, branch, warehouse_id, product_id = _workspace()
    order = client.post(f"/api/v1/companies/{company_id}/purchases", headers=headers, json={
        "branch_id": branch["id"],
        "warehouse_id": warehouse_id,
        "order_number": f"IDEM-PO-{uuid4().hex[:8]}",
        "supplier_name": "Idempotent Supplier",
        "lines": [{"product_id": product_id, "quantity": 6, "unit_cost_minor": 450}],
    })
    assert order.status_code == 201, order.text
    with SessionLocal() as db:
        line = db.query(PurchaseOrderLine).filter_by(order_id=UUID(order.json()["id"])).one()
        line_id = str(line.id)
    receipt_headers = {**headers, "Idempotency-Key": "purchase-receipt-retry-001"}
    url = f"/api/v1/companies/{company_id}/purchases/{order.json()['id']}/receipts"
    payload = {"lines": [{"order_line_id": line_id, "quantity": 4}], "reference": "delivery-001"}
    first = client.post(url, headers=receipt_headers, json=payload)
    replay = client.post(url, headers=receipt_headers, json=payload)
    assert first.status_code == 200, first.text
    assert replay.status_code == 200, replay.text
    assert replay.json() == first.json()
    stock = client.get(f"/api/v1/companies/{company_id}/stock", headers=headers)
    assert stock.status_code == 200
    assert stock.json()[0]["quantity"] == 12
    trial = client.get(f"/api/v1/companies/{company_id}/accounting/trial-balance", headers=headers)
    assert trial.status_code == 200
    assert trial.json()["is_balanced"] is True


def test_replayed_purchase_order_creation_returns_original_order():
    headers, company_id, branch, warehouse_id, product_id = _workspace()
    request_headers = {**headers, "Idempotency-Key": "purchase-create-retry-001"}
    url = f"/api/v1/companies/{company_id}/purchases"
    payload = {
        "branch_id": branch["id"],
        "warehouse_id": warehouse_id,
        "order_number": f"IDEM-CREATE-{uuid4().hex[:8]}",
        "supplier_name": "Stable Supplier",
        "lines": [{"product_id": product_id, "quantity": 5, "unit_cost_minor": 500}],
    }
    first = client.post(url, headers=request_headers, json=payload)
    replay = client.post(url, headers=request_headers, json=payload)
    assert first.status_code == 201, first.text
    assert replay.status_code == 201, replay.text
    assert replay.json() == first.json()
    changed = {**payload, "supplier_name": "Different Supplier"}
    conflict = client.post(url, headers=request_headers, json=changed)
    assert conflict.status_code == 409
    purchases = client.get(url, headers=headers)
    assert purchases.status_code == 200
    assert sum(row["order_number"] == payload["order_number"] for row in purchases.json()) == 1
 
def test_replayed_expense_does_not_post_duplicate_ledger_entries():
    headers, company_id, branch, _, _ = _workspace()
    request_headers = {**headers, "Idempotency-Key": "expense-create-retry-001"}
    url = f"/api/v1/companies/{company_id}/expenses"
    payload = {
        "branch_id": branch["id"],
        "category": "Utilities",
        "description": "Electricity bill",
        "amount_minor": 4200,
        "payment_method": "cash",
    }
    first = client.post(url, headers=request_headers, json=payload)
    replay = client.post(url, headers=request_headers, json=payload)
    assert first.status_code == 201, first.text
    assert replay.status_code == 201, replay.text
    assert replay.json() == first.json()
    changed = {**payload, "amount_minor": 5200}
    conflict = client.post(url, headers=request_headers, json=changed)
    assert conflict.status_code == 409
    expenses = client.get(url, headers=headers)
    assert expenses.status_code == 200
    assert sum(row["id"] == first.json()["id"] for row in expenses.json()) == 1

def test_replayed_product_creation_returns_original_product_and_rejects_changed_payload():
    registered = client.post("/api/v1/auth/register", json={
        "display_name": "Catalog Idempotency Owner",
        "email": f"{uuid4()}@example.com",
        "password": "safe-test-password-2026",
        "company_name": "Catalog Idempotency Shop",
        "base_currency": "GBP",
    })
    assert registered.status_code == 201, registered.text
    headers = {
        "Authorization": f"Bearer {registered.json()['access_token']}",
        "Idempotency-Key": "product-create-retry-001",
    }
    companies = client.get("/api/v1/companies", headers=headers)
    company_id = companies.json()[0]["id"]
    url = f"/api/v1/companies/{company_id}/products"
    payload = {
        "sku": f"CAT-IDEM-{uuid4().hex[:8]}",
        "name": "Catalog retry item",
        "unit_price_minor": 1800,
        "cost_price_minor": 700,
    }
    first = client.post(url, headers=headers, json=payload)
    replay = client.post(url, headers=headers, json=payload)
    assert first.status_code == 201, first.text
    assert replay.status_code == 201, replay.text
    assert replay.json() == first.json()

    changed = {**payload, "unit_price_minor": 2100}
    conflict = client.post(url, headers=headers, json=changed)
    assert conflict.status_code == 409
    products = client.get(url, headers=headers)
    assert products.status_code == 200
    assert sum(row["id"] == first.json()["id"] for row in products.json()) == 1
