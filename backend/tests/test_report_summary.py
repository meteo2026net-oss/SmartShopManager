from datetime import date, timedelta
from uuid import UUID, uuid4

from fastapi.testclient import TestClient

from app.database import SessionLocal
from app.main import app
from app.models import Warehouse

client = TestClient(app)


def create_workspace():
    email = f"{uuid4()}@example.com"
    registered = client.post("/api/v1/auth/register", json={
        "display_name": "Report Owner",
        "email": email,
        "password": "safe-test-password-2026",
        "company_name": "Report Shop",
        "base_currency": "GBP",
    })
    assert registered.status_code == 201, registered.text
    headers = {"Authorization": f"Bearer {registered.json()['access_token']}"}
    company_id = client.get("/api/v1/companies", headers=headers).json()[0]["id"]
    branches = client.get(
        f"/api/v1/companies/{company_id}/branches", headers=headers
    )
    assert branches.status_code == 200, branches.text
    branch = branches.json()[0]
    with SessionLocal() as db:
        warehouse = db.query(Warehouse).filter_by(
            company_id=UUID(company_id),
            branch_id=UUID(branch["id"]),
        ).one()
        warehouse_id = str(warehouse.id)
    product = client.post(
        f"/api/v1/companies/{company_id}/products",
        headers=headers,
        json={
            "sku": f"REPORT-{uuid4().hex[:8]}",
            "name": "Report product",
            "unit_price_minor": 1000,
            "cost_price_minor": 400,
        },
    )
    assert product.status_code == 201, product.text
    return headers, company_id, branch, warehouse_id, product.json()["id"]


def test_report_summary_aggregates_company_commerce_and_branch_data():
    headers, company_id, branch, warehouse_id, product_id = create_workspace()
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
            "invoice_number": f"REPORT-{uuid4().hex[:8]}",
            "lines": [{
                "product_id": product_id,
                "quantity": 2,
                "unit_price_minor": 1000,
            }],
            "initial_payment_minor": 500,
            "payment_method": "cash",
        },
    )
    assert sale.status_code == 201, sale.text

    expense = client.post(
        f"/api/v1/companies/{company_id}/expenses",
        headers=headers,
        json={
            "branch_id": branch["id"],
            "category": "rent",
            "description": "Report test rent",
            "amount_minor": 3000,
            "payment_method": "bank_transfer",
        },
    )
    assert expense.status_code == 201, expense.text

    company_report = client.get(
        f"/api/v1/companies/{company_id}/reports/summary",
        headers=headers,
    )
    assert company_report.status_code == 200, company_report.text
    company_data = company_report.json()
    assert company_data["sales_count"] == 1
    assert company_data["sales_total_minor"] == 2000
    assert company_data["sales_paid_minor"] == 500
    assert company_data["sales_due_minor"] == 1500
    assert company_data["expenses_count"] == 1
    assert company_data["expenses_total_minor"] == 3000
    assert company_data["stock_units_net"] == 3

    branch_report = client.get(
        f"/api/v1/companies/{company_id}/reports/summary",
        params={"branch_id": branch["id"]},
        headers=headers,
    )
    assert branch_report.status_code == 200, branch_report.text
    assert branch_report.json() == company_data

    csv_report = client.get(
        f"/api/v1/companies/{company_id}/reports/summary.csv",
        params={"branch_id": branch["id"]},
        headers=headers,
    )
    assert csv_report.status_code == 200, csv_report.text
    assert "text/csv" in csv_report.headers["content-type"]
    assert csv_report.content.startswith(b"\\xef\\xbb\\xbf")
    assert "إجمالي المبيعات" in csv_report.text
    assert "2000" in csv_report.text
    assert "المبالغ المستحقة" in csv_report.text
    assert 'attachment; filename="report-summary.csv"' == csv_report.headers["content-disposition"]

    future_day = (date.today() + timedelta(days=1)).isoformat()
    future_report = client.get(
        f"/api/v1/companies/{company_id}/reports/summary",
        params={"date_from": future_day, "date_to": future_day},
        headers=headers,
    )
    assert future_report.status_code == 200, future_report.text
    assert future_report.json()["sales_count"] == 0
    assert future_report.json()["expenses_count"] == 0
    assert future_report.json()["purchase_orders_count"] == 0
    assert future_report.json()["stock_units_net"] == 0

    invalid_range = client.get(
        f"/api/v1/companies/{company_id}/reports/summary",
        params={"date_from": future_day, "date_to": date.today().isoformat()},
        headers=headers,
    )
    assert invalid_range.status_code == 422


def test_report_summary_rejects_unknown_branch_and_other_company_member():
    owner_headers, company_id, _, _, _ = create_workspace()
    other_headers, other_company_id, _, _, _ = create_workspace()

    unknown_branch = client.get(
        f"/api/v1/companies/{company_id}/reports/summary",
        params={"branch_id": str(uuid4())},
        headers=owner_headers,
    )
    assert unknown_branch.status_code == 404

    cross_company = client.get(
        f"/api/v1/companies/{company_id}/reports/summary",
        headers=other_headers,
    )
    assert cross_company.status_code == 404

    own_report = client.get(
        f"/api/v1/companies/{other_company_id}/reports/summary",
        headers=other_headers,
    )
    assert own_report.status_code == 200, own_report.text

    cross_company_csv = client.get(
        f"/api/v1/companies/{company_id}/reports/summary.csv",
        headers=other_headers,
    )
    assert cross_company_csv.status_code == 404
