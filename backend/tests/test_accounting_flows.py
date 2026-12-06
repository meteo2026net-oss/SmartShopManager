from uuid import uuid4

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def create_workspace():
    response = client.post("/api/v1/auth/register", json={
        "display_name": "Ledger Owner",
        "email": f"{uuid4()}@example.com",
        "password": "safe-test-password-2026",
        "company_name": "Ledger Shop",
        "base_currency": "GBP",
    })
    assert response.status_code == 201, response.text
    headers = {"Authorization": f"Bearer {response.json()['access_token']}"}
    company_id = client.get("/api/v1/companies", headers=headers).json()[0]["id"]
    return headers, company_id


def create_account(headers, company_id, code, account_type):
    response = client.post(f"/api/v1/companies/{company_id}/accounting/accounts", headers=headers, json={
        "code": code, "name": f"Account {code}", "account_type": account_type,
    })
    assert response.status_code == 201, response.text
    return response.json()["id"]


def test_double_entry_posting_and_trial_balance():
    headers, company_id = create_workspace()
    cash = create_account(headers, company_id, "1000", "asset")
    sales = create_account(headers, company_id, "4000", "revenue")
    posted = client.post(f"/api/v1/companies/{company_id}/accounting/journal", headers=headers, json={
        "entry_number": "JE-0001",
        "description": "Record a cash sale",
        "reference": "POS-0001",
        "lines": [
            {"account_id": cash, "debit_minor": 2500, "credit_minor": 0},
            {"account_id": sales, "debit_minor": 0, "credit_minor": 2500},
        ],
    })
    assert posted.status_code == 201, posted.text
    assert posted.json()["total_debit_minor"] == posted.json()["total_credit_minor"] == 2500

    trial = client.get(f"/api/v1/companies/{company_id}/accounting/trial-balance", headers=headers)
    assert trial.status_code == 200, trial.text
    assert trial.json()["is_balanced"] is True
    assert trial.json()["total_debit_minor"] == 2500
    assert trial.json()["total_credit_minor"] == 2500
    assert len(trial.json()["accounts"]) >= 2

    listing = client.get(f"/api/v1/companies/{company_id}/accounting/journal", headers=headers)
    assert listing.status_code == 200
    assert listing.json()[0]["entry_number"] == "JE-0001"


def test_journal_rejects_unbalanced_and_cross_company_accounts():
    headers, company_id = create_workspace()
    cash = create_account(headers, company_id, "1000", "asset")
    unbalanced = client.post(f"/api/v1/companies/{company_id}/accounting/journal", headers=headers, json={
        "entry_number": "JE-BAD",
        "description": "Unbalanced entry",
        "lines": [
            {"account_id": cash, "debit_minor": 1000, "credit_minor": 0},
            {"account_id": cash, "debit_minor": 0, "credit_minor": 900},
        ],
    })
    assert unbalanced.status_code == 422

    other_headers, other_company = create_workspace()
    foreign = client.post(f"/api/v1/companies/{other_company}/accounting/journal", headers=headers, json={
        "entry_number": "JE-FOREIGN",
        "description": "Foreign account",
        "lines": [
            {"account_id": cash, "debit_minor": 1000, "credit_minor": 0},
            {"account_id": cash, "debit_minor": 0, "credit_minor": 1000},
        ],
    })
    assert foreign.status_code == 404  # Tenant membership is checked before foreign account details are disclosed.


def test_accounting_reads_are_tenant_scoped():
    headers, company_id = create_workspace()
    other_headers, other_company = create_workspace()
    hidden = client.get(f"/api/v1/companies/{other_company}/accounting/accounts", headers=headers)
    assert hidden.status_code == 404


def test_posted_journal_can_be_reversed_once_without_mutating_original():
    headers, company_id = create_workspace()
    cash = create_account(headers, company_id, "1000", "asset")
    sales = create_account(headers, company_id, "4000", "revenue")
    original = client.post(f"/api/v1/companies/{company_id}/accounting/journal", headers=headers, json={
        "entry_number": "JE-REV-01",
        "description": "Original cash sale",
        "lines": [
            {"account_id": cash, "debit_minor": 3000, "credit_minor": 0},
            {"account_id": sales, "debit_minor": 0, "credit_minor": 3000},
        ],
    })
    assert original.status_code == 201, original.text

    reversal = client.post(
        f"/api/v1/companies/{company_id}/accounting/journal/{original.json()['id']}/reverse",
        headers=headers,
        json={"reversal_entry_number": "JE-REV-02", "reason": "Incorrect sale entry"},
    )
    assert reversal.status_code == 201, reversal.text
    assert reversal.json()["reversal_of_id"] == original.json()["id"]
    assert reversal.json()["total_debit_minor"] == 3000
    assert reversal.json()["total_credit_minor"] == 3000

    journal = client.get(f"/api/v1/companies/{company_id}/accounting/journal", headers=headers)
    assert journal.status_code == 200
    original_row = next(row for row in journal.json() if row["id"] == original.json()["id"])
    reversal_row = next(row for row in journal.json() if row["id"] == reversal.json()["id"])
    assert original_row["is_reversed"] is True
    assert original_row["reversal_of_id"] is None
    assert reversal_row["is_reversed"] is False
    assert reversal_row["reversal_of_id"] == original.json()["id"]

    duplicate = client.post(
        f"/api/v1/companies/{company_id}/accounting/journal/{original.json()['id']}/reverse",
        headers=headers,
        json={"reversal_entry_number": "JE-REV-03", "reason": "Second attempt"},
    )
    assert duplicate.status_code == 409

    trial = client.get(f"/api/v1/companies/{company_id}/accounting/trial-balance", headers=headers)
    assert trial.status_code == 200
    assert trial.json()["is_balanced"] is True
    assert all(row["net_debit_minor"] == 0 for row in trial.json()["accounts"])

def test_new_company_gets_default_chart_on_first_accounting_visit():
    headers, company_id = create_workspace()
    accounts = client.get(
        f"/api/v1/companies/{company_id}/accounting/accounts",
        headers=headers,
    )
    assert accounts.status_code == 200, accounts.text
    assert len(accounts.json()) >= 9
    codes = {row["code"] for row in accounts.json()}
    assert {"SYS-CASH", "SYS-BANK", "SYS-AR", "SYS-INVENTORY", "SYS-SALES"} <= codes
    trial = client.get(
        f"/api/v1/companies/{company_id}/accounting/trial-balance",
        headers=headers,
    )
    assert trial.status_code == 200
    assert trial.json()["is_balanced"] is True
    assert trial.json()["total_debit_minor"] == 0
    assert trial.json()["total_credit_minor"] == 0



def test_accounting_text_fields_reject_whitespace_only_values():
    headers, company_id = create_workspace()

    blank_account = client.post(
        f"/api/v1/companies/{company_id}/accounting/accounts",
        headers=headers,
        json={"code": "   ", "name": "   ", "account_type": "asset"},
    )
    assert blank_account.status_code == 422

    blank_entry = client.post(
        f"/api/v1/companies/{company_id}/accounting/journal",
        headers=headers,
        json={
            "entry_number": "   ",
            "description": "Valid description",
            "lines": [],
        },
    )
    assert blank_entry.status_code == 422

    cash = create_account(headers, company_id, "1000", "asset")
    sales = create_account(headers, company_id, "4000", "revenue")
    valid = client.post(
        f"/api/v1/companies/{company_id}/accounting/journal",
        headers=headers,
        json={
            "entry_number": "  JE-TRIM-01  ",
            "description": "  Trimmed journal description  ",
            "reference": "  POS-TRIM  ",
            "lines": [
                {"account_id": cash, "debit_minor": 1250, "credit_minor": 0},
                {"account_id": sales, "debit_minor": 0, "credit_minor": 1250},
            ],
        },
    )
    assert valid.status_code == 201, valid.text
    assert valid.json()["entry_number"] == "JE-TRIM-01"

def test_journal_detail_returns_lines_and_is_tenant_scoped():
    headers, company_id = create_workspace()
    cash = create_account(headers, company_id, "1000", "asset")
    sales = create_account(headers, company_id, "4000", "revenue")
    posted = client.post(
        f"/api/v1/companies/{company_id}/accounting/journal",
        headers=headers,
        json={
            "entry_number": "JE-DETAIL-01",
            "description": "Detailed cash sale",
            "reference": "POS-DETAIL-01",
            "lines": [
                {"account_id": cash, "debit_minor": 4750, "credit_minor": 0},
                {"account_id": sales, "debit_minor": 0, "credit_minor": 4750},
            ],
        },
    )
    assert posted.status_code == 201, posted.text
    detail = client.get(
        f"/api/v1/companies/{company_id}/accounting/journal/{posted.json()['id']}",
        headers=headers,
    )
    assert detail.status_code == 200, detail.text
    assert detail.json()["entry_number"] == "JE-DETAIL-01"
    assert detail.json()["reference"] == "POS-DETAIL-01"
    assert len(detail.json()["lines"]) == 2
    assert detail.json()["lines"][0]["account_code"] == "1000"
    assert detail.json()["lines"][0]["debit_minor"] == 4750
    assert detail.json()["lines"][1]["account_code"] == "4000"
    assert detail.json()["lines"][1]["credit_minor"] == 4750

    _, other_company = create_workspace()
    hidden = client.get(
        f"/api/v1/companies/{other_company}/accounting/journal/{posted.json()['id']}",
        headers=headers,
    )
    assert hidden.status_code == 404


def test_accounting_period_can_be_closed_once_and_blocks_new_journals():
    from datetime import date

    headers, company_id = create_workspace()
    cash = create_account(headers, company_id, "1000", "asset")
    revenue = create_account(headers, company_id, "4000", "revenue")
    original = client.post(
        f"/api/v1/companies/{company_id}/accounting/journal",
        headers=headers,
        json={
            "entry_number": "JE-BEFORE-CLOSE",
            "description": "Entry posted before close",
            "lines": [
                {"account_id": cash, "debit_minor": 100, "credit_minor": 0},
                {"account_id": revenue, "debit_minor": 0, "credit_minor": 100},
            ],
        },
    )
    assert original.status_code == 201, original.text
    today = date.today()
    start = today.replace(day=1)
    close = client.post(
        f"/api/v1/companies/{company_id}/accounting/periods/close",
        headers=headers,
        json={"starts_on": start.isoformat(), "ends_on": today.isoformat(), "reason": "Month-end close"},
    )
    assert close.status_code == 201, close.text
    assert close.json()["status"] == "closed"

    listing = client.get(
        f"/api/v1/companies/{company_id}/accounting/periods",
        headers=headers,
    )
    assert listing.status_code == 200
    assert listing.json()["items"][0]["id"] == close.json()["id"]

    repeated = client.post(
        f"/api/v1/companies/{company_id}/accounting/periods/close",
        headers=headers,
        json={"starts_on": start.isoformat(), "ends_on": today.isoformat(), "reason": "Duplicate close"},
    )
    assert repeated.status_code == 409

    reversal_blocked = client.post(
        f"/api/v1/companies/{company_id}/accounting/journal/{original.json()['id']}/reverse",
        headers=headers,
        json={"reversal_entry_number": "REV-CLOSED", "reason": "Period already closed"},
    )
    assert reversal_blocked.status_code == 409

    blocked = client.post(
        f"/api/v1/companies/{company_id}/accounting/journal",
        headers=headers,
        json={
            "entry_number": "JE-CLOSED-PERIOD",
            "description": "Must be rejected",
            "lines": [
                {"account_id": cash, "debit_minor": 100, "credit_minor": 0},
                {"account_id": revenue, "debit_minor": 0, "credit_minor": 100},
            ],
        },
    )
    assert blocked.status_code == 409


def test_accounting_period_rejects_future_end_and_cross_company_access():
    from datetime import date, timedelta

    headers, company_id = create_workspace()
    future = date.today() + timedelta(days=1)
    invalid = client.post(
        f"/api/v1/companies/{company_id}/accounting/periods/close",
        headers=headers,
        json={"starts_on": date.today().isoformat(), "ends_on": future.isoformat(), "reason": "Future close"},
    )
    assert invalid.status_code == 422

    _, other_company = create_workspace()
    hidden = client.get(
        f"/api/v1/companies/{other_company}/accounting/periods",
        headers=headers,
    )
    assert hidden.status_code == 404
