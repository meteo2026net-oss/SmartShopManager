from uuid import UUID, uuid4

from fastapi.testclient import TestClient

from app.main import app
from app.database import SessionLocal
from app.models import Warehouse
from app.commerce_models import PurchaseOrderLine, SalesInvoiceLine

client = TestClient(app)


def workspace():
    email = f"{uuid4()}@example.com"
    response = client.post("/api/v1/auth/register", json={
        "display_name": "Commerce Owner", "email": email,
        "password": "safe-test-password-2026", "company_name": "Commerce Shop",
        "base_currency": "GBP",
    })
    assert response.status_code == 201, response.text
    headers = {"Authorization": f"Bearer {response.json()['access_token']}"}
    company_id = client.get("/api/v1/companies", headers=headers).json()[0]["id"]
    branch = client.get(f"/api/v1/companies/{company_id}/branches", headers=headers).json()[0]
    with SessionLocal() as db:
        warehouse = db.query(Warehouse).filter_by(
            company_id=UUID(company_id), branch_id=UUID(branch["id"])
        ).one()
        warehouse_id = str(warehouse.id)
    product = client.post(f"/api/v1/companies/{company_id}/products", headers=headers, json={
        "sku": f"SKU-{uuid4().hex[:8]}", "name": "Commerce item",
        "unit_price_minor": 1000, "cost_price_minor": 400,
    })
    assert product.status_code == 201, product.text
    return headers, company_id, branch, warehouse_id, product.json()["id"]


def test_product_creation_preserves_client_id_and_is_idempotent():
    headers, company_id, _, _, _ = workspace()
    local_product_id = str(uuid4())
    key_headers = {**headers, "Idempotency-Key": "offline-product-create-001"}
    url = f"/api/v1/companies/{company_id}/products"
    payload = {
        "id": local_product_id,
        "sku": f"OFFLINE-{uuid4().hex[:8]}",
        "name": "Offline-created product",
        "barcode": "OFFLINE-123",
        "unit_price_minor": 1500,
        "cost_price_minor": 900,
    }
    first = client.post(url, headers=key_headers, json=payload)
    replay = client.post(url, headers=key_headers, json=payload)
    assert first.status_code == 201, first.text
    assert replay.status_code == 201, replay.text
    assert first.json()["id"] == local_product_id
    assert replay.json() == first.json()
    changed = {**payload, "name": "Changed payload"}
    conflict = client.post(url, headers=key_headers, json=changed)
    assert conflict.status_code == 409
    listed = client.get(url, headers=headers)
    assert listed.status_code == 200
    assert sum(item["id"] == local_product_id for item in listed.json()) == 1



def test_offline_sale_preserves_client_ids_and_replays_idempotently():
    headers, company_id, branch, warehouse_id, product_id = workspace()
    receipt = client.post(
        f"/api/v1/companies/{company_id}/stock/receipts",
        headers=headers,
        json={
            "branch_id": branch["id"],
            "warehouse_id": warehouse_id,
            "product_id": product_id,
            "quantity": 5,
        },
    )
    assert receipt.status_code == 201, receipt.text

    sale_id = str(uuid4())
    line_id = str(uuid4())
    key_headers = {**headers, "Idempotency-Key": "offline-sale-create-001"}
    url = f"/api/v1/companies/{company_id}/sales"
    payload = {
        "id": sale_id,
        "branch_id": branch["id"],
        "warehouse_id": warehouse_id,
        "invoice_number": f"OFFLINE-{uuid4().hex[:8]}",
        "discount_minor": 0,
        "lines": [{
            "id": line_id,
            "product_id": product_id,
            "quantity": 2,
            "unit_price_minor": 1000,
        }],
        "initial_payment_minor": 0,
        "payment_method": "cash",
    }
    first = client.post(url, headers=key_headers, json=payload)
    replay = client.post(url, headers=key_headers, json=payload)
    assert first.status_code == 201, first.text
    assert replay.status_code == 201, replay.text
    assert first.json()["id"] == sale_id
    assert replay.json() == first.json()

    with SessionLocal() as db:
        persisted_line = db.query(SalesInvoiceLine).filter_by(id=UUID(line_id)).one()
        assert str(persisted_line.invoice_id) == sale_id

    changed = {**payload, "discount_minor": 100}
    conflict = client.post(url, headers=key_headers, json=changed)
    assert conflict.status_code == 409
    balances = client.get(
        f"/api/v1/companies/{company_id}/stock",
        headers=headers,
    )
    assert balances.status_code == 200
    assert balances.json()[0]["quantity"] == 3


def test_sale_decrements_stock_and_records_partial_payment():
    headers, company_id, branch, warehouse_id, product_id = workspace()
    receipt = client.post(f"/api/v1/companies/{company_id}/stock/receipts", headers=headers, json={
        "branch_id": branch["id"], "warehouse_id": warehouse_id,
        "product_id": product_id, "quantity": 10,
    })
    assert receipt.status_code == 201, receipt.text
    sale = client.post(f"/api/v1/companies/{company_id}/sales", headers=headers, json={
        "branch_id": branch["id"], "warehouse_id": warehouse_id,
        "invoice_number": f"INV-{uuid4().hex[:8]}", "discount_minor": 0,
        "lines": [{"product_id": product_id, "quantity": 3, "unit_price_minor": 1000}],
        "initial_payment_minor": 1000, "payment_method": "cash",
    })
    assert sale.status_code == 201, sale.text
    assert sale.json()["status"] == "partial"
    assert sale.json()["total_minor"] == 3000
    balances = client.get(f"/api/v1/companies/{company_id}/stock", headers=headers).json()
    assert balances[0]["quantity"] == 7
    trial = client.get(f"/api/v1/companies/{company_id}/accounting/trial-balance", headers=headers)
    assert trial.status_code == 200
    assert trial.json()["is_balanced"] is True
    assert trial.json()["total_debit_minor"] == trial.json()["total_credit_minor"] == 5200


def test_purchase_receipts_are_partial_and_cannot_over_receive():
    headers, company_id, branch, warehouse_id, product_id = workspace()
    order = client.post(f"/api/v1/companies/{company_id}/purchases", headers=headers, json={
        "branch_id": branch["id"], "warehouse_id": warehouse_id,
        "order_number": f"PO-{uuid4().hex[:8]}", "supplier_name": "Test Supplier",
        "lines": [{"product_id": product_id, "quantity": 8, "unit_cost_minor": 400}],
    })
    assert order.status_code == 201, order.text
    with SessionLocal() as db:
        line = db.query(PurchaseOrderLine).filter_by(order_id=UUID(order.json()["id"])).one()
        line_id = str(line.id)
    first = client.post(
        f"/api/v1/companies/{company_id}/purchases/{order.json()['id']}/receipts",
        headers=headers, json={"lines": [{"order_line_id": line_id, "quantity": 3}]},
    )
    assert first.status_code == 200, first.text
    assert first.json()["status"] == "partially_received"
    excess = client.post(
        f"/api/v1/companies/{company_id}/purchases/{order.json()['id']}/receipts",
        headers=headers, json={"lines": [{"order_line_id": line_id, "quantity": 6}]},
    )
    assert excess.status_code == 409
    final = client.post(
        f"/api/v1/companies/{company_id}/purchases/{order.json()['id']}/receipts",
        headers=headers, json={"lines": [{"order_line_id": line_id, "quantity": 5}]},
    )
    assert final.status_code == 200, final.text
    assert final.json()["status"] == "received"
    trial = client.get(f"/api/v1/companies/{company_id}/accounting/trial-balance", headers=headers)
    assert trial.json()["is_balanced"] is True
    assert trial.json()["total_debit_minor"] == trial.json()["total_credit_minor"] == 3200


def test_operating_expense_is_company_scoped_and_listed():
    headers, company_id, branch, _, _ = workspace()
    expense_id = str(uuid4())
    key = f"expense-{uuid4().hex}"
    payload = {
        "id": expense_id,
        "branch_id": branch["id"], "category": "rent", "description": "Monthly shop rent",
        "amount_minor": 85000, "payment_method": "bank_transfer",
    }
    created = client.post(
        f"/api/v1/companies/{company_id}/expenses",
        headers={**headers, "Idempotency-Key": key},
        json=payload,
    )
    assert created.status_code == 201, created.text
    assert created.json()["id"] == expense_id
    replay = client.post(
        f"/api/v1/companies/{company_id}/expenses",
        headers={**headers, "Idempotency-Key": key},
        json=payload,
    )
    assert replay.status_code == 201
    assert replay.json()["id"] == expense_id
    conflict = client.post(
        f"/api/v1/companies/{company_id}/expenses",
        headers={**headers, "Idempotency-Key": key},
        json={**payload, "amount_minor": 86000},
    )
    assert conflict.status_code == 409
    listed = client.get(f"/api/v1/companies/{company_id}/expenses", headers=headers)
    assert listed.status_code == 200
    assert listed.json()[0]["amount_minor"] == 85000
    assert listed.json()[0]["id"] == expense_id
    trial = client.get(f"/api/v1/companies/{company_id}/accounting/trial-balance", headers=headers)
    assert trial.json()["is_balanced"] is True
    assert trial.json()["total_debit_minor"] == trial.json()["total_credit_minor"] == 85000

def test_invoice_payment_closes_balance_and_rejects_overpayment():
    headers, company_id, branch, warehouse_id, product_id = workspace()
    client.post(f"/api/v1/companies/{company_id}/stock/receipts", headers=headers, json={
        "branch_id": branch["id"], "warehouse_id": warehouse_id,
        "product_id": product_id, "quantity": 2,
    })
    sale = client.post(f"/api/v1/companies/{company_id}/sales", headers=headers, json={
        "branch_id": branch["id"], "warehouse_id": warehouse_id,
        "invoice_number": f"PAY-{uuid4().hex[:8]}",
        "lines": [{"product_id": product_id, "quantity": 2, "unit_price_minor": 1000}],
        "initial_payment_minor": 500, "payment_method": "cash",
    })
    assert sale.status_code == 201, sale.text
    invoice_id = sale.json()["id"]
    excess = client.post(
        f"/api/v1/companies/{company_id}/sales/{invoice_id}/payments",
        headers=headers, json={"amount_minor": 1600, "method": "card"},
    )
    assert excess.status_code == 409
    payment = client.post(
        f"/api/v1/companies/{company_id}/sales/{invoice_id}/payments",
        headers=headers, json={"amount_minor": 1500, "method": "card"},
    )
    assert payment.status_code == 201, payment.text
    assert payment.json()["status"] == "paid"
    assert payment.json()["outstanding_minor"] == 0
    trial = client.get(f"/api/v1/companies/{company_id}/accounting/trial-balance", headers=headers)
    assert trial.json()["is_balanced"] is True

def test_remote_catalog_and_purchase_detail_endpoints():
    headers, company_id, branch, warehouse_id, product_id = workspace()
    warehouses = client.get(
        f"/api/v1/companies/{company_id}/warehouses?branch_id={branch['id']}",
        headers=headers,
    )
    assert warehouses.status_code == 200, warehouses.text
    assert warehouses.json()[0]["id"] == warehouse_id
    products = client.get(f"/api/v1/companies/{company_id}/products", headers=headers)
    assert products.status_code == 200
    assert any(row["id"] == product_id for row in products.json())

    order = client.post(f"/api/v1/companies/{company_id}/purchases", headers=headers, json={
        "branch_id": branch["id"], "warehouse_id": warehouse_id,
        "order_number": f"DETAIL-{uuid4().hex[:8]}", "supplier_name": "Remote Supplier",
        "lines": [{"product_id": product_id, "quantity": 6, "unit_cost_minor": 350}],
    })
    assert order.status_code == 201, order.text
    detail = client.get(
        f"/api/v1/companies/{company_id}/purchases/{order.json()['id']}",
        headers=headers,
    )
    assert detail.status_code == 200, detail.text
    assert detail.json()["lines"][0]["quantity_ordered"] == 6
    assert detail.json()["lines"][0]["quantity_received"] == 0

    missing = client.get(
        f"/api/v1/companies/{uuid4()}/purchases/{order.json()['id']}",
        headers=headers,
    )
    assert missing.status_code == 404

def test_purchase_creation_preserves_client_ids_and_is_idempotent():
    headers, company_id, branch, warehouse_id, product_id = workspace()
    purchase_id = str(uuid4())
    line_id = str(uuid4())
    key = f"offline-purchase-{uuid4().hex}"
    payload = {
        "id": purchase_id,
        "branch_id": branch["id"],
        "warehouse_id": warehouse_id,
        "order_number": f"OFFLINE-{uuid4().hex[:8]}",
        "supplier_name": "Offline Supplier",
        "lines": [{
            "id": line_id,
            "product_id": product_id,
            "quantity": 4,
            "unit_cost_minor": 275,
        }],
    }
    created = client.post(
        f"/api/v1/companies/{company_id}/purchases",
        headers={**headers, "Idempotency-Key": key},
        json=payload,
    )
    assert created.status_code == 201, created.text
    assert created.json()["id"] == purchase_id

    replay = client.post(
        f"/api/v1/companies/{company_id}/purchases",
        headers={**headers, "Idempotency-Key": key},
        json=payload,
    )
    assert replay.status_code == 201
    assert replay.json() == created.json()

    changed = {**payload, "supplier_name": "Changed Supplier"}
    conflict = client.post(
        f"/api/v1/companies/{company_id}/purchases",
        headers={**headers, "Idempotency-Key": key},
        json=changed,
    )
    assert conflict.status_code == 409

    detail = client.get(
        f"/api/v1/companies/{company_id}/purchases/{purchase_id}",
        headers=headers,
    )
    assert detail.status_code == 200, detail.text
    assert detail.json()["lines"][0]["id"] == line_id


def test_sales_return_restocks_reverses_ledger_and_is_idempotent():
    headers, company_id, branch, warehouse_id, product_id = workspace()
    receipt = client.post(
        f"/api/v1/companies/{company_id}/stock/receipts",
        headers=headers,
        json={
            "branch_id": branch["id"],
            "warehouse_id": warehouse_id,
            "product_id": product_id,
            "quantity": 5,
        },
    )
    assert receipt.status_code == 201, receipt.text

    sale = client.post(
        f"/api/v1/companies/{company_id}/sales",
        headers=headers,
        json={
            "branch_id": branch["id"],
            "warehouse_id": warehouse_id,
            "invoice_number": f"RETURN-SALE-{uuid4().hex[:8]}",
            "lines": [{
                "product_id": product_id,
                "quantity": 2,
                "unit_price_minor": 1000,
            }],
            "discount_minor": 200,
            "initial_payment_minor": 1800,
            "payment_method": "cash",
        },
    )
    assert sale.status_code == 201, sale.text
    invoice_id = sale.json()["id"]
    with SessionLocal() as db:
        invoice_line = db.query(SalesInvoiceLine).filter_by(
            invoice_id=UUID(invoice_id)
        ).one()
        invoice_line_id = str(invoice_line.id)
        assert invoice_line.unit_cost_minor == 400

    url = f"/api/v1/companies/{company_id}/sales/{invoice_id}/returns"
    payload = {
        "return_number": f"RET-{uuid4().hex[:8]}",
        "reason": "Customer returned one unopened item",
        "refund_method": "cash",
        "lines": [{"invoice_line_id": invoice_line_id, "quantity": 1}],
    }
    key_headers = {**headers, "Idempotency-Key": f"return-{uuid4().hex}"}
    returned = client.post(url, headers=key_headers, json=payload)
    replay = client.post(url, headers=key_headers, json=payload)
    assert returned.status_code == 201, returned.text
    assert replay.status_code == 201, replay.text
    assert replay.json() == returned.json()
    assert returned.json()["total_minor"] == 900
    assert returned.json()["refunded_minor"] == 900
    assert returned.json()["invoice_total_minor"] == 900
    assert returned.json()["invoice_paid_minor"] == 900
    assert returned.json()["invoice_status"] == "paid"

    over_return = client.post(
        url,
        headers={**headers, "Idempotency-Key": f"over-return-{uuid4().hex}"},
        json={**payload, "return_number": f"RET-OVER-{uuid4().hex[:8]}",
              "lines": [{"invoice_line_id": invoice_line_id, "quantity": 2}]},
    )
    assert over_return.status_code == 409

    listed = client.get(url, headers=headers)
    assert listed.status_code == 200
    assert len(listed.json()) == 1

    stock = client.get(f"/api/v1/companies/{company_id}/stock", headers=headers)
    row = next(
        item for item in stock.json()
        if item["product_id"] == product_id and item["warehouse_id"] == warehouse_id
    )
    assert row["quantity"] == 4

    trial = client.get(
        f"/api/v1/companies/{company_id}/accounting/trial-balance",
        headers=headers,
    )
    assert trial.status_code == 200, trial.text
    assert trial.json()["is_balanced"] is True
