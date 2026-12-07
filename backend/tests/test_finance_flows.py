from uuid import uuid4

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def workspace():
    email = f"{uuid4()}@example.com"
    response = client.post("/api/v1/auth/register", json={
        "display_name": "Cash Owner", "email": email,
        "password": "safe-test-password-2026", "company_name": "Cash Shop",
        "base_currency": "GBP",
    })
    assert response.status_code == 201, response.text
    headers = {"Authorization": f"Bearer {response.json()['access_token']}"}
    company_id = client.get("/api/v1/companies", headers=headers).json()[0]["id"]
    branch = client.get(f"/api/v1/companies/{company_id}/branches", headers=headers).json()[0]
    return headers, company_id, branch["id"]


def test_cash_account_transactions_update_balance_and_prevent_overdraft():
    headers, company_id, branch_id = workspace()
    created = client.post(f"/api/v1/companies/{company_id}/cash/accounts", headers=headers, json={
        "branch_id": branch_id, "name": "Main till", "account_type": "cash",
        "currency_code": "GBP", "opening_balance_minor": 1000,
    })
    assert created.status_code == 201, created.text
    account_id = created.json()["id"]
    journal = client.get(f"/api/v1/companies/{company_id}/accounting/journal", headers=headers)
    assert journal.status_code == 200, journal.text
    opening_entry = next(row for row in journal.json() if row["reference"] == account_id)
    assert opening_entry["total_debit_minor"] == 1000
    assert opening_entry["total_credit_minor"] == 1000
    incoming = client.post(f"/api/v1/companies/{company_id}/cash/transactions", headers=headers, json={
        "account_id": account_id, "direction": "in", "category": "sale",
        "amount_minor": 1000, "currency_code": "GBP",
    })
    assert incoming.status_code == 201, incoming.text
    journal_after_incoming = client.get(f"/api/v1/companies/{company_id}/accounting/journal", headers=headers)
    incoming_entry = next(row for row in journal_after_incoming.json() if row["reference"] == incoming.json()["id"])
    assert incoming_entry["total_debit_minor"] == 1000
    assert incoming_entry["total_credit_minor"] == 1000
    outgoing = client.post(f"/api/v1/companies/{company_id}/cash/transactions", headers=headers, json={
        "account_id": account_id, "direction": "out", "category": "rent",
        "amount_minor": 500, "currency_code": "GBP",
    })
    assert outgoing.status_code == 201, outgoing.text
    assert outgoing.json()["balance_minor"] == 1500
    journal_after_outgoing = client.get(f"/api/v1/companies/{company_id}/accounting/journal", headers=headers)
    outgoing_entry = next(row for row in journal_after_outgoing.json() if row["reference"] == outgoing.json()["id"])
    assert outgoing_entry["total_debit_minor"] == 500
    assert outgoing_entry["total_credit_minor"] == 500
    overdraft = client.post(f"/api/v1/companies/{company_id}/cash/transactions", headers=headers, json={
        "account_id": account_id, "direction": "out", "category": "large expense",
        "amount_minor": 1501, "currency_code": "GBP",
    })
    assert overdraft.status_code == 409
    accounts = client.get(f"/api/v1/companies/{company_id}/cash/accounts", headers=headers)
    assert accounts.status_code == 200
    assert accounts.json()[0]["balance_minor"] == 1500


def test_cash_account_rejects_wrong_currency_and_cross_company_access():
    headers, company_id, branch_id = workspace()
    created = client.post(f"/api/v1/companies/{company_id}/cash/accounts", headers=headers, json={
        "branch_id": branch_id, "name": "Bank", "account_type": "bank",
        "currency_code": "GBP", "opening_balance_minor": 5000,
    })
    assert created.status_code == 201
    wrong_currency = client.post(f"/api/v1/companies/{company_id}/cash/transactions", headers=headers, json={
        "account_id": created.json()["id"], "direction": "in", "category": "deposit",
        "amount_minor": 100, "currency_code": "USD",
    })
    assert wrong_currency.status_code == 422
    other_headers, other_company, _ = workspace()
    foreign = client.get(f"/api/v1/companies/{other_company}/cash/accounts", headers=headers)
    assert foreign.status_code == 404
    forbidden = client.post(f"/api/v1/companies/{other_company}/cash/transactions", headers=headers, json={
        "account_id": created.json()["id"], "direction": "in", "category": "deposit",
        "amount_minor": 100, "currency_code": "GBP",
    })
    assert forbidden.status_code == 404

def test_cash_transaction_idempotency_prevents_duplicate_balance_changes():
    headers, company_id, branch_id = workspace()
    created = client.post(f"/api/v1/companies/{company_id}/cash/accounts", headers=headers, json={
        "branch_id": branch_id, "name": "Retry-safe till", "account_type": "cash",
        "currency_code": "GBP", "opening_balance_minor": 1000,
    })
    assert created.status_code == 201, created.text
    account_id = created.json()["id"]
    request_headers = {**headers, "Idempotency-Key": "cash-in-transaction-retry-001"}
    url = f"/api/v1/companies/{company_id}/cash/transactions"
    payload = {
        "account_id": account_id, "direction": "in", "category": "sale",
        "amount_minor": 750, "currency_code": "GBP",
    }
    first = client.post(url, headers=request_headers, json=payload)
    replay = client.post(url, headers=request_headers, json=payload)
    assert first.status_code == 201, first.text
    assert replay.status_code == 201, replay.text
    assert replay.json() == first.json()
    changed = {**payload, "amount_minor": 800}
    conflict = client.post(url, headers=request_headers, json=changed)
    assert conflict.status_code == 409
    accounts = client.get(f"/api/v1/companies/{company_id}/cash/accounts", headers=headers)
    assert accounts.status_code == 200
    row = next(item for item in accounts.json() if item["id"] == account_id)
    assert row["balance_minor"] == 1750
    transactions = client.get(url, headers=headers)
    assert transactions.status_code == 200
    assert sum(item["account_id"] == account_id for item in transactions.json()) == 1
    journal = client.get(f"/api/v1/companies/{company_id}/accounting/journal", headers=headers)
    assert journal.status_code == 200, journal.text
    movement_entries = [item for item in journal.json() if item["reference"] == first.json()["id"]]
    assert len(movement_entries) == 1
    assert movement_entries[0]["total_debit_minor"] == 750
    assert movement_entries[0]["total_credit_minor"] == 750


def test_cash_account_creation_idempotency_prevents_duplicate_opening_journal():
    headers, company_id, branch_id = workspace()
    request_headers = {**headers, "Idempotency-Key": "cash-account-create-retry-001"}
    url = f"/api/v1/companies/{company_id}/cash/accounts"
    payload = {
        "branch_id": branch_id, "name": "Idempotent till", "account_type": "cash",
        "currency_code": "GBP", "opening_balance_minor": 2500,
    }
    first = client.post(url, headers=request_headers, json=payload)
    replay = client.post(url, headers=request_headers, json=payload)
    assert first.status_code == 201, first.text
    assert replay.status_code == 201, replay.text
    assert replay.json() == first.json()
    changed = {**payload, "opening_balance_minor": 2600}
    conflict = client.post(url, headers=request_headers, json=changed)
    assert conflict.status_code == 409
    accounts = client.get(url, headers=headers)
    assert accounts.status_code == 200
    assert sum(item["id"] == first.json()["id"] for item in accounts.json()) == 1
    journal = client.get(f"/api/v1/companies/{company_id}/accounting/journal", headers=headers)
    assert journal.status_code == 200, journal.text
    entries = [item for item in journal.json() if item["reference"] == first.json()["id"]]
    assert len(entries) == 1
    assert entries[0]["total_debit_minor"] == 2500
    assert entries[0]["total_credit_minor"] == 2500


def test_cash_account_sync_preserves_client_generated_identifier():
    headers, company_id, branch_id = workspace()
    local_account_id = str(uuid4())
    created = client.post(
        f"/api/v1/companies/{company_id}/cash/accounts",
        headers={**headers, "Idempotency-Key": "offline-cash-account-id-001"},
        json={
            "id": local_account_id,
            "branch_id": branch_id,
            "name": "Offline-created till",
            "account_type": "cash",
            "currency_code": "GBP",
            "opening_balance_minor": 0,
        },
    )
    assert created.status_code == 201, created.text
    assert created.json()["id"] == local_account_id

    local_transaction_id = str(uuid4())
    movement = client.post(
        f"/api/v1/companies/{company_id}/cash/transactions",
        headers={**headers, "Idempotency-Key": "offline-cash-transaction-id-001"},
        json={
            "id": local_transaction_id,
            "account_id": local_account_id,
            "direction": "in",
            "category": "offline sale",
            "amount_minor": 1250,
            "currency_code": "GBP",
        },
    )
    assert movement.status_code == 201, movement.text
    assert movement.json()["account_id"] == local_account_id
    assert movement.json()["id"] == local_transaction_id



def test_cash_inputs_reject_whitespace_and_normalize_currency_and_optional_text():
    headers, company_id, branch_id = workspace()
    base_url = f"/api/v1/companies/{company_id}/cash"
    blank_account = client.post(
        f"{base_url}/accounts",
        headers=headers,
        json={
            "branch_id": branch_id,
            "name": "   ",
            "account_type": "cash",
            "currency_code": "GBP",
            "opening_balance_minor": 0,
        },
    )
    assert blank_account.status_code == 422

    account = client.post(
        f"{base_url}/accounts",
        headers=headers,
        json={
            "branch_id": branch_id,
            "name": "  Till  ",
            "account_type": "cash",
            "currency_code": "gbp",
            "opening_balance_minor": 500,
        },
    )
    assert account.status_code == 201, account.text
    listed = client.get(f"{base_url}/accounts", headers=headers)
    assert listed.status_code == 200
    assert listed.json()[0]["name"] == "Till"
    assert listed.json()[0]["currency_code"] == "GBP"

    blank_category = client.post(
        f"{base_url}/transactions",
        headers=headers,
        json={
            "account_id": account.json()["id"],
            "direction": "in",
            "category": "   ",
            "amount_minor": 100,
            "currency_code": "GBP",
        },
    )
    assert blank_category.status_code == 422

    movement = client.post(
        f"{base_url}/transactions",
        headers=headers,
        json={
            "account_id": account.json()["id"],
            "direction": "in",
            "category": "  deposit  ",
            "amount_minor": 100,
            "currency_code": "gbp",
            "reference": "   ",
            "notes": "  received at counter  ",
        },
    )
    assert movement.status_code == 201, movement.text
    assert movement.json()["balance_minor"] == 600
    transactions = client.get(f"{base_url}/transactions", headers=headers)
    assert transactions.status_code == 200
    row = transactions.json()[0]
    assert row["category"] == "deposit"
    assert row["currency_code"] == "GBP"
    assert row["reference"] is None
    assert row["notes"] == "received at counter"



def test_cash_transaction_listing_supports_account_direction_and_pagination():
    headers, company_id, branch_id = workspace()
    base_url = f"/api/v1/companies/{company_id}/cash"
    account_ids = []
    for name in ("Till A", "Till B"):
        response = client.post(
            f"{base_url}/accounts",
            headers=headers,
            json={
                "branch_id": branch_id,
                "name": name,
                "account_type": "cash",
                "currency_code": "GBP",
                "opening_balance_minor": 0,
            },
        )
        assert response.status_code == 201, response.text
        account_ids.append(response.json()["id"])

    def add_movement(account_id, direction, category, amount):
        response = client.post(
            f"{base_url}/transactions",
            headers=headers,
            json={
                "account_id": account_id,
                "direction": direction,
                "category": category,
                "amount_minor": amount,
                "currency_code": "GBP",
            },
        )
        assert response.status_code == 201, response.text

    add_movement(account_ids[0], "in", "sale-one", 100)
    add_movement(account_ids[0], "out", "expense", 20)
    add_movement(account_ids[1], "in", "sale-two", 200)

    all_rows = client.get(f"{base_url}/transactions", headers=headers)
    assert all_rows.status_code == 200, all_rows.text
    assert len(all_rows.json()) == 3

    first_page = client.get(
        f"{base_url}/transactions?limit=2&offset=0", headers=headers
    )
    second_page = client.get(
        f"{base_url}/transactions?limit=2&offset=2", headers=headers
    )
    assert len(first_page.json()) == 2
    assert len(second_page.json()) == 1
    assert first_page.json()[0]["id"] != second_page.json()[0]["id"]

    account_incoming = client.get(
        f"{base_url}/transactions?account_id={account_ids[0]}&direction=in",
        headers=headers,
    )
    assert account_incoming.status_code == 200
    assert len(account_incoming.json()) == 1
    assert account_incoming.json()[0]["category"] == "sale-one"

    invalid_direction = client.get(
        f"{base_url}/transactions?direction=sideways", headers=headers
    )
    assert invalid_direction.status_code == 422



def test_bank_transaction_reconciliation_posts_balanced_classification_once():
    headers, company_id, branch_id = workspace()
    base = f"/api/v1/companies/{company_id}"
    bank = client.post(f"{base}/cash/accounts", headers=headers, json={
        "branch_id": branch_id, "name": "Operating bank", "account_type": "bank",
        "currency_code": "GBP", "opening_balance_minor": 5000,
    })
    assert bank.status_code == 201, bank.text
    movement = client.post(f"{base}/cash/transactions", headers=headers, json={
        "account_id": bank.json()["id"], "direction": "in", "category": "unclassified receipt",
        "amount_minor": 1200, "currency_code": "GBP",
    })
    assert movement.status_code == 201, movement.text
    accounts = client.get(f"{base}/accounting/accounts", headers=headers)
    revenue = next(row for row in accounts.json() if row["code"] == "SYS-SALES")
    reconcile = client.post(
        f"{base}/cash/transactions/{movement.json()['id']}/reconcile",
        headers=headers,
        json={"target_account_id": revenue["id"], "reason": "Classify bank receipt"},
    )
    assert reconcile.status_code == 201, reconcile.text
    assert reconcile.json()["amount_minor"] == 1200
    history = client.get(f"{base}/cash/transactions?account_id={bank.json()['id']}", headers=headers)
    assert history.status_code == 200, history.text
    row = history.json()[0]
    assert row["reconciled_at"] is not None
    assert row["reconciliation_entry_id"] == reconcile.json()["journal_entry_id"]
    repeated = client.post(
        f"{base}/cash/transactions/{movement.json()['id']}/reconcile",
        headers=headers,
        json={"target_account_id": revenue["id"], "reason": "Retry"},
    )
    assert repeated.status_code == 409
    journal = client.get(f"{base}/accounting/journal", headers=headers)
    classified = next(item for item in journal.json() if item["id"] == reconcile.json()["journal_entry_id"])
    assert classified["total_debit_minor"] == 1200
    assert classified["total_credit_minor"] == 1200


def test_bank_reconciliation_rejects_cash_accounts_and_foreign_ledger_accounts():
    headers, company_id, branch_id = workspace()
    base = f"/api/v1/companies/{company_id}"
    cash = client.post(f"{base}/cash/accounts", headers=headers, json={
        "branch_id": branch_id, "name": "Till for reconciliation test", "account_type": "cash",
        "currency_code": "GBP", "opening_balance_minor": 500,
    })
    movement = client.post(f"{base}/cash/transactions", headers=headers, json={
        "account_id": cash.json()["id"], "direction": "out", "category": "test expense",
        "amount_minor": 100, "currency_code": "GBP",
    })
    accounts = client.get(f"{base}/accounting/accounts", headers=headers)
    target = next(row for row in accounts.json() if row["code"] == "SYS-EXPENSES")
    response = client.post(
        f"{base}/cash/transactions/{movement.json()['id']}/reconcile",
        headers=headers,
        json={"target_account_id": target["id"], "reason": "Invalid cash reconciliation"},
    )
    assert response.status_code == 422
    foreign_headers, foreign_company, _ = workspace()
    foreign_accounts = client.get(
        f"/api/v1/companies/{foreign_company}/accounting/accounts", headers=foreign_headers,
    )
    foreign_target = next(row for row in foreign_accounts.json() if row["code"] == "SYS-EXPENSES")
    bank = client.post(f"{base}/cash/accounts", headers=headers, json={
        "branch_id": branch_id, "name": "Foreign target test bank", "account_type": "bank",
        "currency_code": "GBP", "opening_balance_minor": 0,
    })
    bank_movement = client.post(f"{base}/cash/transactions", headers=headers, json={
        "account_id": bank.json()["id"], "direction": "in", "category": "test payment",
        "amount_minor": 100, "currency_code": "GBP",
    })
    foreign_response = client.post(
        f"{base}/cash/transactions/{bank_movement.json()['id']}/reconcile",
        headers=headers,
        json={"target_account_id": foreign_target["id"], "reason": "Foreign account"},
    )
    assert foreign_response.status_code == 422


def test_closed_period_blocks_system_generated_cash_journal_and_rolls_back_movement():
    from datetime import date

    headers, company_id, branch_id = workspace()
    created = client.post(
        f"/api/v1/companies/{company_id}/cash/accounts",
        headers=headers,
        json={
            "branch_id": branch_id,
            "name": "Closed period bank",
            "account_type": "bank",
            "currency_code": "GBP",
            "opening_balance_minor": 0,
        },
    )
    assert created.status_code == 201, created.text

    today = date.today()
    closed = client.post(
        f"/api/v1/companies/{company_id}/accounting/periods/close",
        headers=headers,
        json={
            "starts_on": today.replace(day=1).isoformat(),
            "ends_on": today.isoformat(),
            "reason": "Close before bank movement",
        },
    )
    assert closed.status_code == 201, closed.text

    movement = client.post(
        f"/api/v1/companies/{company_id}/cash/transactions",
        headers=headers,
        json={
            "account_id": created.json()["id"],
            "direction": "in",
            "category": "deposit",
            "amount_minor": 500,
            "currency_code": "GBP",
        },
    )
    assert movement.status_code == 409
    assert "closed" in movement.json()["detail"].lower()

    history = client.get(
        f"/api/v1/companies/{company_id}/cash/transactions",
        headers=headers,
    )
    assert history.status_code == 200
    assert history.json() == []
