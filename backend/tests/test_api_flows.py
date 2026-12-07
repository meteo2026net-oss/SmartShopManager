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
        "organization_type": "institution",
        "business_activity": "education",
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
    companies = client.get("/api/v1/companies", headers=headers)
    assert companies.status_code == 200
    assert companies.json()[0]["organization_type"] == "institution"
    assert companies.json()[0]["business_activity"] == "education"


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
        "email": member_email, "role": "sales_manager",
    })
    assert added.status_code == 201, added.text
    listing = client.get(f"/api/v1/companies/{company_id}/members", headers=owner_headers)
    assert listing.status_code == 200
    member = next(row for row in listing.json() if row["email"] == member_email)
    assert member["role"] == "sales_manager"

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
    admin_email = f"{uuid4()}@example.com"
    target_email = f"{uuid4()}@example.com"
    register(admin_email)
    register(target_email)
    owner_headers = {"Authorization": f"Bearer {owner_token}"}
    added = client.post(f"/api/v1/companies/{company_id}/members", headers=owner_headers, json={
        "email": admin_email, "role": "admin",
    })
    assert added.status_code == 201, added.text

    admin_login = client.post("/api/v1/auth/token", json={
        "email": admin_email, "password": "safe-test-password-2026",
    })
    assert admin_login.status_code == 200
    admin_headers = {"Authorization": f"Bearer {admin_login.json()['access_token']}"}
    forbidden = client.post(f"/api/v1/companies/{company_id}/members", headers=admin_headers, json={
        "email": target_email, "role": "admin",
    })
    assert forbidden.status_code == 403


def test_owner_can_create_additional_warehouse_for_company_branch():
    token, company_id = register(f"{uuid4()}@example.com")
    headers = {"Authorization": f"Bearer {token}"}
    branch = client.get(
        f"/api/v1/companies/{company_id}/branches",
        headers=headers,
    ).json()[0]
    created = client.post(
        f"/api/v1/companies/{company_id}/warehouses",
        headers=headers,
        json={
            "branch_id": branch["id"],
            "name": "Secondary stockroom",
            "code": "SECONDARY",
        },
    )
    assert created.status_code == 201, created.text
    assert created.json()["code"] == "SECONDARY"
    listed = client.get(
        f"/api/v1/companies/{company_id}/warehouses?branch_id={branch['id']}",
        headers=headers,
    )
    assert listed.status_code == 200
    assert {row["code"] for row in listed.json()} >= {"MAIN-WH", "SECONDARY"}


def test_stock_adjustments_and_warehouse_transfers_preserve_balances():
    token, company_id = register(f"{uuid4()}@example.com")
    headers = {"Authorization": f"Bearer {token}"}
    branch = client.get(
        f"/api/v1/companies/{company_id}/branches", headers=headers
    ).json()[0]
    product = client.post(
        f"/api/v1/companies/{company_id}/products",
        headers=headers,
        json={"sku": "MOVE-001", "name": "Movable item", "unit_price_minor": 900, "cost_price_minor": 400},
    )
    assert product.status_code == 201, product.text
    product_id = product.json()["id"]

    from app.database import SessionLocal
    from app.models import Warehouse
    with SessionLocal() as db:
        main = db.query(Warehouse).filter_by(
            company_id=UUID(company_id), branch_id=UUID(branch["id"])
        ).one()
        main_id = str(main.id)

    second = client.post(
        f"/api/v1/companies/{company_id}/warehouses",
        headers=headers,
        json={"branch_id": branch["id"], "name": "Second store", "code": "SECOND"},
    )
    assert second.status_code == 201, second.text
    second_id = second.json()["id"]

    receipt = client.post(
        f"/api/v1/companies/{company_id}/stock/receipts",
        headers=headers,
        json={"branch_id": branch["id"], "warehouse_id": main_id, "product_id": product_id, "quantity": 8},
    )
    assert receipt.status_code == 201, receipt.text

    adjustment = client.post(
        f"/api/v1/companies/{company_id}/stock/adjustments",
        headers=headers,
        json={"branch_id": branch["id"], "warehouse_id": main_id, "product_id": product_id,
              "quantity_delta": 2, "reason": "Count correction"},
    )
    assert adjustment.status_code == 201, adjustment.text
    reduction = client.post(
        f"/api/v1/companies/{company_id}/stock/adjustments",
        headers=headers,
        json={"branch_id": branch["id"], "warehouse_id": main_id, "product_id": product_id,
              "quantity_delta": -1, "reason": "Damaged goods"},
    )
    assert reduction.status_code == 201, reduction.text

    rejected = client.post(
        f"/api/v1/companies/{company_id}/stock/adjustments",
        headers=headers,
        json={"branch_id": branch["id"], "warehouse_id": main_id, "product_id": product_id,
              "quantity_delta": -100, "reason": "Invalid reduction"},
    )
    assert rejected.status_code == 409

    transfer = client.post(
        f"/api/v1/companies/{company_id}/stock/transfers",
        headers=headers,
        json={"branch_id": branch["id"], "source_warehouse_id": main_id,
              "destination_warehouse_id": second_id, "product_id": product_id, "quantity": 3},
    )
    assert transfer.status_code == 201, transfer.text
    balances = client.get(
        f"/api/v1/companies/{company_id}/stock", headers=headers
    ).json()
    quantities = {row["warehouse_id"]: row["quantity"] for row in balances}
    assert quantities[main_id] == 6
    assert quantities[second_id] == 3

    history = client.get(
        f"/api/v1/companies/{company_id}/stock/movements?limit=50",
        headers=headers,
    )
    assert history.status_code == 200
    movement_types = {row["movement_type"] for row in history.json()}
    assert {"receipt", "adjustment", "transfer_out", "transfer_in"} <= movement_types
    assert all(row["product_name"] == "Movable item" for row in history.json())

    insufficient = client.post(
        f"/api/v1/companies/{company_id}/stock/transfers",
        headers=headers,
        json={"branch_id": branch["id"], "source_warehouse_id": main_id,
              "destination_warehouse_id": second_id, "product_id": product_id, "quantity": 99},
    )
    assert insufficient.status_code == 409
    unchanged = client.get(
        f"/api/v1/companies/{company_id}/stock", headers=headers
    ).json()
    unchanged_quantities = {row["warehouse_id"]: row["quantity"] for row in unchanged}
    assert unchanged_quantities[main_id] == 6
    assert unchanged_quantities[second_id] == 3

    same_warehouse = client.post(
        f"/api/v1/companies/{company_id}/stock/transfers",
        headers=headers,
        json={"branch_id": branch["id"], "source_warehouse_id": main_id,
              "destination_warehouse_id": main_id, "product_id": product_id, "quantity": 1},
    )
    assert same_warehouse.status_code == 422


def test_company_report_summary_is_scoped_and_handles_empty_company():
    token, company_id = register(f"{uuid4()}@example.com")
    headers = {"Authorization": f"Bearer {token}"}
    response = client.get(
        f"/api/v1/companies/{company_id}/reports/summary",
        headers=headers,
    )
    assert response.status_code == 200, response.text
    assert response.json() == {
        "sales_count": 0,
        "sales_total_minor": 0,
        "sales_paid_minor": 0,
        "sales_due_minor": 0,
        "expenses_count": 0,
        "expenses_total_minor": 0,
        "purchase_orders_count": 0,
        "stock_units_net": 0,
        "active_repairs_count": 0,
    }

    invalid_branch = client.get(
        f"/api/v1/companies/{company_id}/reports/summary?branch_id={uuid4()}",
        headers=headers,
    )
    assert invalid_branch.status_code == 404


def test_company_report_summary_aggregates_sales_expenses_and_stock():
    token, company_id = register(f"{uuid4()}@example.com")
    headers = {"Authorization": f"Bearer {token}"}
    branch = client.get(
        f"/api/v1/companies/{company_id}/branches", headers=headers
    ).json()[0]
    from app.database import SessionLocal
    from app.models import Warehouse
    with SessionLocal() as db:
        warehouse = db.query(Warehouse).filter_by(
            company_id=UUID(company_id), branch_id=UUID(branch["id"])
        ).one()
        warehouse_id = str(warehouse.id)

    product = client.post(
        f"/api/v1/companies/{company_id}/products",
        headers=headers,
        json={"sku": "REPORT-001", "name": "Report item",
              "unit_price_minor": 1000, "cost_price_minor": 400},
    )
    assert product.status_code == 201, product.text
    product_id = product.json()["id"]
    receipt = client.post(
        f"/api/v1/companies/{company_id}/stock/receipts",
        headers=headers,
        json={"branch_id": branch["id"], "warehouse_id": warehouse_id,
              "product_id": product_id, "quantity": 5},
    )
    assert receipt.status_code == 201, receipt.text

    sale = client.post(
        f"/api/v1/companies/{company_id}/sales",
        headers=headers,
        json={"branch_id": branch["id"], "warehouse_id": warehouse_id,
              "invoice_number": "REPORT-SALE-001", "initial_payment_minor": 400,
              "payment_method": "cash",
              "lines": [{"product_id": product_id, "quantity": 2, "unit_price_minor": 1000}]},
    )
    assert sale.status_code == 201, sale.text
    expense = client.post(
        f"/api/v1/companies/{company_id}/expenses",
        headers=headers,
        json={"category": "Utilities", "description": "Test electricity",
              "amount_minor": 250, "payment_method": "cash", "branch_id": branch["id"]},
    )
    assert expense.status_code == 201, expense.text

    summary = client.get(
        f"/api/v1/companies/{company_id}/reports/summary",
        headers=headers,
    )
    assert summary.status_code == 200, summary.text
    data = summary.json()
    assert data["sales_count"] == 1
    assert data["sales_total_minor"] == 2000
    assert data["sales_paid_minor"] == 400
    assert data["sales_due_minor"] == 1600
    assert data["expenses_count"] == 1
    assert data["expenses_total_minor"] == 250
    assert data["stock_units_net"] == 3


def test_owner_can_deactivate_and_reactivate_member_but_not_owner():
    owner_token, company_id = register(f"{uuid4()}@example.com")
    member_email = f"{uuid4()}@example.com"
    member_token, _ = register(member_email)
    owner_headers = {"Authorization": f"Bearer {owner_token}"}
    member_headers = {"Authorization": f"Bearer {member_token}"}
    added = client.post(
        f"/api/v1/companies/{company_id}/members",
        headers=owner_headers,
        json={"email": member_email, "role": "cashier"},
    )
    assert added.status_code == 201, added.text
    membership_id = added.json()["membership_id"]

    disabled = client.patch(
        f"/api/v1/companies/{company_id}/members/{membership_id}/active",
        headers=owner_headers,
        json={"is_active": False},
    )
    assert disabled.status_code == 200, disabled.text
    assert disabled.json()["is_active"] is False
    denied = client.get(
        f"/api/v1/companies/{company_id}/branches",
        headers=member_headers,
    )
    assert denied.status_code == 404

    reactivated = client.post(
        f"/api/v1/companies/{company_id}/members",
        headers=owner_headers,
        json={"email": member_email, "role": "cashier"},
    )
    assert reactivated.status_code == 201, reactivated.text
    assert reactivated.json()["is_active"] is True
    allowed = client.get(
        f"/api/v1/companies/{company_id}/branches",
        headers=member_headers,
    )
    assert allowed.status_code == 200

    owner = client.get(
        f"/api/v1/companies/{company_id}/members",
        headers=owner_headers,
    ).json()
    owner_membership = next(row for row in owner if row["role"] == "owner")
    forbidden = client.patch(
        f"/api/v1/companies/{company_id}/members/{owner_membership['membership_id']}/active",
        headers=owner_headers,
        json={"is_active": False},
    )
    assert forbidden.status_code == 409


def test_admin_cannot_deactivate_another_admin():
    owner_token, company_id = register(f"{uuid4()}@example.com")
    admin_one_email = f"{uuid4()}@example.com"
    admin_two_email = f"{uuid4()}@example.com"
    register(admin_one_email)
    register(admin_two_email)
    owner_headers = {"Authorization": f"Bearer {owner_token}"}
    first = client.post(
        f"/api/v1/companies/{company_id}/members",
        headers=owner_headers,
        json={"email": admin_one_email, "role": "admin"},
    )
    second = client.post(
        f"/api/v1/companies/{company_id}/members",
        headers=owner_headers,
        json={"email": admin_two_email, "role": "admin"},
    )
    assert first.status_code == 201 and second.status_code == 201

    login = client.post("/api/v1/auth/token", json={
        "email": admin_one_email,
        "password": "safe-test-password-2026",
    })
    assert login.status_code == 200
    admin_headers = {"Authorization": f"Bearer {login.json()['access_token']}"}
    denied = client.patch(
        f"/api/v1/companies/{company_id}/members/{second.json()['membership_id']}/active",
        headers=admin_headers,
        json={"is_active": False},
    )
    assert denied.status_code == 403



def test_sales_history_has_stable_offset_pagination_and_validates_bounds():
    token, company_id = register(f"{uuid4()}@example.com")
    headers = {"Authorization": f"Bearer {token}"}
    branch = client.get(
        f"/api/v1/companies/{company_id}/branches", headers=headers
    ).json()[0]
    product = client.post(
        f"/api/v1/companies/{company_id}/products",
        headers=headers,
        json={"sku": "SALES-PAGE-001", "name": "Paged sale item",
              "unit_price_minor": 100, "cost_price_minor": 50},
    )
    assert product.status_code == 201, product.text

    from app.database import SessionLocal
    from app.models import Warehouse
    with SessionLocal() as db:
        warehouse = db.query(Warehouse).filter_by(
            company_id=UUID(company_id), branch_id=UUID(branch["id"])
        ).one()
        warehouse_id = str(warehouse.id)

    receipt = client.post(
        f"/api/v1/companies/{company_id}/stock/receipts",
        headers=headers,
        json={"branch_id": branch["id"], "warehouse_id": warehouse_id,
              "product_id": product.json()["id"], "quantity": 3,
              "reference": "SALES-PAGE-RECEIPT"},
    )
    assert receipt.status_code == 201, receipt.text

    for number in ("PAGE-SALE-A", "PAGE-SALE-B", "PAGE-SALE-C"):
        created = client.post(
            f"/api/v1/companies/{company_id}/sales",
            headers=headers,
            json={"branch_id": branch["id"], "warehouse_id": warehouse_id,
                  "invoice_number": number, "initial_payment_minor": 0,
                  "payment_method": "cash",
                  "lines": [{"product_id": product.json()["id"],
                             "quantity": 1, "unit_price_minor": 100}]},
        )
        assert created.status_code == 201, created.text

    full = client.get(
        f"/api/v1/companies/{company_id}/sales?limit=10", headers=headers
    )
    first = client.get(
        f"/api/v1/companies/{company_id}/sales?limit=2&offset=0", headers=headers
    )
    second = client.get(
        f"/api/v1/companies/{company_id}/sales?limit=2&offset=2", headers=headers
    )
    assert full.status_code == first.status_code == second.status_code == 200
    assert len(full.json()) == 3
    assert [row["id"] for row in first.json()] == [row["id"] for row in full.json()[:2]]
    assert [row["id"] for row in second.json()] == [row["id"] for row in full.json()[2:]]
    assert set(row["id"] for row in first.json()).isdisjoint(
        row["id"] for row in second.json()
    )
    for query in ("limit=0", "limit=251", "offset=-1"):
        invalid = client.get(
            f"/api/v1/companies/{company_id}/sales?{query}", headers=headers
        )
        assert invalid.status_code == 422



def test_purchase_history_has_stable_offset_pagination_and_validates_bounds():
    token, company_id = register(f"{uuid4()}@example.com")
    headers = {"Authorization": f"Bearer {token}"}
    branch = client.get(
        f"/api/v1/companies/{company_id}/branches", headers=headers
    ).json()[0]
    product = client.post(
        f"/api/v1/companies/{company_id}/products",
        headers=headers,
        json={"sku": "PURCHASE-PAGE-001", "name": "Paged purchase item",
              "unit_price_minor": 150, "cost_price_minor": 75},
    )
    assert product.status_code == 201, product.text
    from app.database import SessionLocal
    from app.models import Warehouse
    with SessionLocal() as db:
        warehouse = db.query(Warehouse).filter_by(
            company_id=UUID(company_id), branch_id=UUID(branch["id"])
        ).one()
        warehouse_id = str(warehouse.id)

    for number in ("PAGE-PO-A", "PAGE-PO-B", "PAGE-PO-C"):
        created = client.post(
            f"/api/v1/companies/{company_id}/purchases",
            headers=headers,
            json={"branch_id": branch["id"], "warehouse_id": warehouse_id,
                  "order_number": number, "supplier_name": "Test Supplier",
                  "lines": [{"product_id": product.json()["id"],
                             "quantity": 2, "unit_cost_minor": 75}]},
        )
        assert created.status_code == 201, created.text

    full = client.get(
        f"/api/v1/companies/{company_id}/purchases?limit=10", headers=headers
    )
    first = client.get(
        f"/api/v1/companies/{company_id}/purchases?limit=2&offset=0", headers=headers
    )
    second = client.get(
        f"/api/v1/companies/{company_id}/purchases?limit=2&offset=2", headers=headers
    )
    assert full.status_code == first.status_code == second.status_code == 200
    assert len(full.json()) == 3
    assert [row["id"] for row in first.json()] == [row["id"] for row in full.json()[:2]]
    assert [row["id"] for row in second.json()] == [row["id"] for row in full.json()[2:]]
    assert set(row["id"] for row in first.json()).isdisjoint(
        row["id"] for row in second.json()
    )
    for query in ("limit=0", "limit=251", "offset=-1"):
        invalid = client.get(
            f"/api/v1/companies/{company_id}/purchases?{query}", headers=headers
        )
        assert invalid.status_code == 422


def test_stock_movement_history_has_stable_offset_pagination():
    token, company_id = register(f"{uuid4()}@example.com")
    headers = {"Authorization": f"Bearer {token}"}
    branch = client.get(
        f"/api/v1/companies/{company_id}/branches", headers=headers
    ).json()[0]
    product = client.post(
        f"/api/v1/companies/{company_id}/products",
        headers=headers,
        json={"sku": "PAGE-001", "name": "Paged item", "unit_price_minor": 100, "cost_price_minor": 50},
    )
    assert product.status_code == 201, product.text

    from app.database import SessionLocal
    from app.models import Warehouse
    with SessionLocal() as db:
        warehouse = db.query(Warehouse).filter_by(
            company_id=UUID(company_id), branch_id=UUID(branch["id"])
        ).one()
        warehouse_id = str(warehouse.id)

    for quantity, reference in [(3, "PAGE-A"), (2, "PAGE-B"), (1, "PAGE-C")]:
        receipt = client.post(
            f"/api/v1/companies/{company_id}/stock/receipts",
            headers=headers,
            json={
                "branch_id": branch["id"],
                "warehouse_id": warehouse_id,
                "product_id": product.json()["id"],
                "quantity": quantity,
                "reference": reference,
            },
        )
        assert receipt.status_code == 201, receipt.text

    full = client.get(
        f"/api/v1/companies/{company_id}/stock/movements?limit=10",
        headers=headers,
    )
    first = client.get(
        f"/api/v1/companies/{company_id}/stock/movements?limit=2&offset=0",
        headers=headers,
    )
    second = client.get(
        f"/api/v1/companies/{company_id}/stock/movements?limit=2&offset=2",
        headers=headers,
    )
    assert full.status_code == first.status_code == second.status_code == 200
    assert len(full.json()) == 3
    assert [row["id"] for row in first.json()] == [row["id"] for row in full.json()[:2]]
    assert [row["id"] for row in second.json()] == [row["id"] for row in full.json()[2:]]
    assert set(row["id"] for row in first.json()).isdisjoint(
        row["id"] for row in second.json()
    )

    no_product_matches = client.get(
        f"/api/v1/companies/{company_id}/stock/movements?product_id={uuid4()}",
        headers=headers,
    )
    no_warehouse_matches = client.get(
        f"/api/v1/companies/{company_id}/stock/movements?warehouse_id={uuid4()}",
        headers=headers,
    )
    assert no_product_matches.status_code == no_warehouse_matches.status_code == 200
    assert no_product_matches.json() == no_warehouse_matches.json() == []

    # A valid product or warehouse UUID from another tenant must not reveal
    # that tenant's movement records through the company-scoped filters.
    other_token, other_company_id = register(f"{uuid4()}@example.com")
    other_headers = {"Authorization": f"Bearer {other_token}"}
    other_branch = client.get(
        f"/api/v1/companies/{other_company_id}/branches",
        headers=other_headers,
    ).json()[0]
    other_product = client.post(
        f"/api/v1/companies/{other_company_id}/products",
        headers=other_headers,
        json={
            "sku": "OTHER-PAGE-001",
            "name": "Other tenant item",
            "unit_price_minor": 100,
            "cost_price_minor": 50,
        },
    )
    assert other_product.status_code == 201, other_product.text
    with SessionLocal() as db:
        other_warehouse = db.query(Warehouse).filter_by(
            company_id=UUID(other_company_id),
            branch_id=UUID(other_branch["id"]),
        ).one()
        other_warehouse_id = str(other_warehouse.id)
    cross_tenant_product_filter = client.get(
        f"/api/v1/companies/{company_id}/stock/movements?product_id={other_product.json()['id']}",
        headers=headers,
    )
    cross_tenant_warehouse_filter = client.get(
        f"/api/v1/companies/{company_id}/stock/movements?warehouse_id={other_warehouse_id}",
        headers=headers,
    )
    assert cross_tenant_product_filter.status_code == 200
    assert cross_tenant_warehouse_filter.status_code == 200
    assert cross_tenant_product_filter.json() == []
    assert cross_tenant_warehouse_filter.json() == []

    assert client.get(
        f"/api/v1/companies/{company_id}/stock/movements?limit=251",
        headers=headers,
    ).status_code == 422

    assert client.get(
        f"/api/v1/companies/{company_id}/stock/movements?limit=0",
        headers=headers,
    ).status_code == 422
    assert client.get(
        f"/api/v1/companies/{company_id}/stock/movements?offset=-1",
        headers=headers,
    ).status_code == 422



def test_repair_history_has_stable_offset_pagination_and_validates_bounds():
    token, company_id = register(f"{uuid4()}@example.com")
    headers = {"Authorization": f"Bearer {token}"}
    branch = client.get(
        f"/api/v1/companies/{company_id}/branches", headers=headers
    ).json()[0]
    for index in range(3):
        created = client.post(
            f"/api/v1/companies/{company_id}/repairs",
            headers=headers,
            json={
                "intake_branch_id": branch["id"],
                "ticket_number": f"PAGE-{index}-{uuid4().hex[:6]}",
                "customer_name": "Pagination Customer",
                "device_description": "Mobile phone",
                "reported_issue": "Screen issue",
            },
        )
        assert created.status_code == 201, created.text

    complete = client.get(
        f"/api/v1/companies/{company_id}/repairs?limit=10&offset=0",
        headers=headers,
    )
    first = client.get(
        f"/api/v1/companies/{company_id}/repairs?limit=2&offset=0",
        headers=headers,
    )
    second = client.get(
        f"/api/v1/companies/{company_id}/repairs?limit=2&offset=2",
        headers=headers,
    )
    assert complete.status_code == first.status_code == second.status_code == 200
    assert [row["id"] for row in first.json()] == [
        row["id"] for row in complete.json()[:2]
    ]
    assert [row["id"] for row in second.json()] == [
        row["id"] for row in complete.json()[2:4]
    ]
    assert not ({row["id"] for row in first.json()} &
                {row["id"] for row in second.json()})
    assert client.get(
        f"/api/v1/companies/{company_id}/repairs?limit=0",
        headers=headers,
    ).status_code == 422
    assert client.get(
        f"/api/v1/companies/{company_id}/repairs?limit=251",
        headers=headers,
    ).status_code == 422
    assert client.get(
        f"/api/v1/companies/{company_id}/repairs?offset=-1",
        headers=headers,
    ).status_code == 422

def test_expense_history_has_stable_offset_pagination_and_validates_bounds():
    token, company_id = register(f"{uuid4()}@example.com")
    headers = {"Authorization": f"Bearer {token}"}
    branch = client.get(
        f"/api/v1/companies/{company_id}/branches", headers=headers
    ).json()[0]
    for index in range(3):
        created = client.post(
            f"/api/v1/companies/{company_id}/expenses",
            headers=headers,
            json={
                "category": "Utilities",
                "description": f"Pagination expense {index}",
                "amount_minor": 100 + index,
                "payment_method": "cash",
                "branch_id": branch["id"],
            },
        )
        assert created.status_code == 201, created.text

    complete = client.get(
        f"/api/v1/companies/{company_id}/expenses?limit=10&offset=0",
        headers=headers,
    )
    first = client.get(
        f"/api/v1/companies/{company_id}/expenses?limit=2&offset=0",
        headers=headers,
    )
    second = client.get(
        f"/api/v1/companies/{company_id}/expenses?limit=2&offset=2",
        headers=headers,
    )
    assert complete.status_code == first.status_code == second.status_code == 200
    assert [row["id"] for row in first.json()] == [
        row["id"] for row in complete.json()[:2]
    ]
    assert [row["id"] for row in second.json()] == [
        row["id"] for row in complete.json()[2:4]
    ]
    assert not ({row["id"] for row in first.json()} &
                {row["id"] for row in second.json()})
    assert client.get(
        f"/api/v1/companies/{company_id}/expenses?limit=0",
        headers=headers,
    ).status_code == 422
    assert client.get(
        f"/api/v1/companies/{company_id}/expenses?limit=251",
        headers=headers,
    ).status_code == 422
    assert client.get(
        f"/api/v1/companies/{company_id}/expenses?offset=-1",
        headers=headers,
    ).status_code == 422


def test_product_archive_sync_endpoint_is_idempotent_and_company_scoped():
    token, company_id = register(f"{uuid4()}@example.com")
    headers = {
        "Authorization": f"Bearer {token}",
        "Idempotency-Key": "archive-product-1",
    }
    created = client.post(
        f"/api/v1/companies/{company_id}/products",
        headers={"Authorization": f"Bearer {token}"},
        json={
            "sku": "ARCHIVE-001",
            "name": "Archive test item",
            "unit_price_minor": 100,
            "cost_price_minor": 50,
        },
    )
    assert created.status_code == 201, created.text
    product_id = created.json()["id"]
    path = f"/api/v1/companies/{company_id}/products/{product_id}"

    archived = client.patch(path, headers=headers, json={"is_active": False})
    assert archived.status_code == 200, archived.text
    assert archived.json()["is_active"] is False

    replay = client.patch(path, headers=headers, json={"is_active": False})
    assert replay.status_code == 200
    assert replay.json() == archived.json()

    conflict = client.patch(path, headers=headers, json={"is_active": True})
    assert conflict.status_code == 409

    listed = client.get(
        f"/api/v1/companies/{company_id}/products",
        headers={"Authorization": f"Bearer {token}"},
    )
    assert listed.status_code == 200
    assert all(item["id"] != product_id for item in listed.json())


def test_product_archive_endpoint_rejects_cross_company_access():
    token, company_id = register(f"{uuid4()}@example.com")
    other_token, other_company_id = register(f"{uuid4()}@example.com")
    created = client.post(
        f"/api/v1/companies/{company_id}/products",
        headers={"Authorization": f"Bearer {token}"},
        json={"sku": "PRIVATE-001", "name": "Private item"},
    )
    assert created.status_code == 201, created.text
    response = client.patch(
        f"/api/v1/companies/{other_company_id}/products/{created.json()['id']}",
        headers={"Authorization": f"Bearer {other_token}"},
        json={"is_active": False},
    )
    assert response.status_code == 404
