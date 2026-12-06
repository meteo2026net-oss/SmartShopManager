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


def test_contacts_are_company_scoped_and_can_be_archived(client):
    headers, company_id = create_workspace(client, "contacts@example.com")
    scoped = {**headers, "X-Company-ID": company_id}
    created = client.post("/api/v1/contacts", headers=scoped, json={
        "contact_type": "customer",
        "name": "Customer One",
        "phone": "+44123456789",
        "email": "customer@example.com",
    })
    assert created.status_code == 201
    contact_id = created.json()["id"]
    assert client.get("/api/v1/contacts?contact_type=customer", headers=scoped).json()[0]["id"] == contact_id
    archived = client.post(f"/api/v1/contacts/{contact_id}/archive", headers=scoped)
    assert archived.status_code == 200
    assert archived.json()["is_active"] is False
    assert client.get("/api/v1/contacts", headers=scoped).json() == []


def test_contact_cannot_be_read_from_another_company(client):
    owner_headers, owner_company = create_workspace(client, "contact-owner@example.com")
    owner_scope = {**owner_headers, "X-Company-ID": owner_company}
    created = client.post("/api/v1/contacts", headers=owner_scope, json={
        "contact_type": "supplier", "name": "Supplier One"
    })
    assert created.status_code == 201

    other_headers, other_company = create_workspace(client, "contact-other@example.com")
    other_scope = {**other_headers, "X-Company-ID": other_company}
    assert client.get("/api/v1/contacts", headers=other_scope).json() == []
    hidden = client.post(f"/api/v1/contacts/{created.json()['id']}/archive", headers=other_scope)
    assert hidden.status_code == 404


def test_sales_invoice_draft_post_and_tenant_scope(client):
    headers, company_id = create_workspace(client, "sales-owner@example.com")
    scoped = {**headers, "X-Company-ID": company_id}
    product = client.post("/api/v1/products", headers=scoped, json={
        "sku": "SALE-PHONE-01", "name": "Phone A",
        "unit_price_minor": 12500, "cost_price_minor": 8000,
    })
    assert product.status_code == 201
    warehouse = client.post("/api/v1/warehouses", headers=scoped, json={
        "code": "SALES-MAIN", "name": "Sales warehouse"
    })
    assert warehouse.status_code == 201
    opening = client.post("/api/v1/inventory/movements", headers=scoped, json={
        "warehouse_id": warehouse.json()["id"],
        "product_id": product.json()["id"],
        "quantity_delta_milli": 3000,
        "movement_type": "receipt",
        "idempotency_key": "sales-test-opening",
    })
    assert opening.status_code == 201
    invoice = client.post("/api/v1/sales", headers=scoped, json={
        "invoice_number": "INV-0001",
        "warehouse_id": warehouse.json()["id"],
        "discount_minor": 500,
        "lines": [{"product_id": product.json()["id"], "quantity_milli": 2000}],
    })
    assert invoice.status_code == 201
    assert invoice.json()["status"] == "draft"
    assert invoice.json()["subtotal_minor"] == 25000
    assert invoice.json()["total_minor"] == 24500
    posted = client.post(f"/api/v1/sales/{invoice.json()['id']}/post", headers=scoped)
    assert posted.status_code == 200
    assert posted.json()["status"] == "posted"
    assert posted.json()["posted_at"] is not None
    balances = client.get("/api/v1/inventory/balances", headers=scoped).json()
    assert balances[0]["quantity_milli"] == 1000
    movements = client.get("/api/v1/inventory/movements", headers=scoped)
    assert movements.status_code == 200
    assert len(movements.json()) == 2
    excess_invoice = client.post("/api/v1/sales", headers=scoped, json={
        "invoice_number": "INV-INSUFFICIENT",
        "warehouse_id": warehouse.json()["id"],
        "lines": [{"product_id": product.json()["id"], "quantity_milli": 2000}],
    })
    assert excess_invoice.status_code == 201
    rejected_post = client.post(f"/api/v1/sales/{excess_invoice.json()['id']}/post", headers=scoped)
    assert rejected_post.status_code == 409
    listed_after_rejection = client.get("/api/v1/sales", headers=scoped).json()
    still_draft = next(item for item in listed_after_rejection if item["id"] == excess_invoice.json()["id"])
    assert still_draft["status"] == "draft"
    unchanged_balance = client.get("/api/v1/inventory/balances", headers=scoped).json()
    assert unchanged_balance[0]["quantity_milli"] == 1000
    repeated = client.post(f"/api/v1/sales/{invoice.json()['id']}/post", headers=scoped)
    assert repeated.status_code == 200
    assert client.get("/api/v1/inventory/balances", headers=scoped).json()[0]["quantity_milli"] == 1000
    listed = client.get("/api/v1/sales", headers=scoped)
    assert listed.status_code == 200
    posted_invoice = next(item for item in listed.json() if item["id"] == invoice.json()["id"])
    assert posted_invoice["invoice_number"] == "INV-0001"


def test_sales_reject_cross_company_products_and_excess_discount(client):
    owner_headers, owner_company = create_workspace(client, "sales-owner2@example.com")
    owner_scope = {**owner_headers, "X-Company-ID": owner_company}
    product = client.post("/api/v1/products", headers=owner_scope, json={
        "sku": "PRIVATE-PHONE", "name": "Private phone", "unit_price_minor": 10000
    })
    other_headers, other_company = create_workspace(client, "sales-other@example.com")
    other_scope = {**other_headers, "X-Company-ID": other_company}
    hidden_product = client.post("/api/v1/sales", headers=other_scope, json={
        "invoice_number": "OTHER-INV",
        "lines": [{"product_id": product.json()["id"], "quantity_milli": 1000}],
    })
    assert hidden_product.status_code == 422
    own_product = client.post("/api/v1/products", headers=other_scope, json={
        "sku": "OWN-PHONE", "name": "Own phone", "unit_price_minor": 1000
    })
    too_much_discount = client.post("/api/v1/sales", headers=other_scope, json={
        "invoice_number": "OTHER-INV-2",
        "discount_minor": 1001,
        "lines": [{"product_id": own_product.json()["id"], "quantity_milli": 1000}],
    })
    assert too_much_discount.status_code == 422


def test_stock_ledger_receipts_issues_balances_and_idempotency(client):
    headers, company_id = create_workspace(client, "inventory-owner@example.com")
    scoped = {**headers, "X-Company-ID": company_id}
    product = client.post("/api/v1/products", headers=scoped, json={
        "sku": "STOCK-001", "name": "Stock phone", "unit_price_minor": 10000
    })
    assert product.status_code == 201
    warehouse = client.post("/api/v1/warehouses", headers=scoped, json={
        "code": "MAIN", "name": "Main warehouse"
    })
    assert warehouse.status_code == 201
    payload = {
        "warehouse_id": warehouse.json()["id"],
        "product_id": product.json()["id"],
        "quantity_delta_milli": 5000,
        "movement_type": "receipt",
        "reference": "OPENING-001",
        "idempotency_key": "inventory-receipt-001",
    }
    received = client.post("/api/v1/inventory/movements", headers=scoped, json=payload)
    assert received.status_code == 201
    repeated = client.post("/api/v1/inventory/movements", headers=scoped, json=payload)
    assert repeated.status_code == 201
    assert repeated.json()["id"] == received.json()["id"]
    issue = client.post("/api/v1/inventory/movements", headers=scoped, json={
        "warehouse_id": warehouse.json()["id"],
        "product_id": product.json()["id"],
        "quantity_delta_milli": -2000,
        "movement_type": "issue",
        "idempotency_key": "inventory-issue-001",
    })
    assert issue.status_code == 201
    balances = client.get("/api/v1/inventory/balances", headers=scoped)
    assert balances.status_code == 200
    assert balances.json() == [{
        "warehouse_id": warehouse.json()["id"],
        "product_id": product.json()["id"],
        "quantity_milli": 3000,
    }]
    insufficient = client.post("/api/v1/inventory/movements", headers=scoped, json={
        "warehouse_id": warehouse.json()["id"],
        "product_id": product.json()["id"],
        "quantity_delta_milli": -4000,
        "movement_type": "issue",
    })
    assert insufficient.status_code == 409


def test_stock_ledger_rejects_cross_company_product_and_warehouse(client):
    first_headers, first_company = create_workspace(client, "inventory-first@example.com")
    first_scope = {**first_headers, "X-Company-ID": first_company}
    product = client.post("/api/v1/products", headers=first_scope, json={
        "sku": "PRIVATE-STOCK", "name": "Private stock"
    })
    warehouse = client.post("/api/v1/warehouses", headers=first_scope, json={
        "code": "PRIVATE", "name": "Private warehouse"
    })
    second_headers, second_company = create_workspace(client, "inventory-second@example.com")
    second_scope = {**second_headers, "X-Company-ID": second_company}
    response = client.post("/api/v1/inventory/movements", headers=second_scope, json={
        "warehouse_id": warehouse.json()["id"],
        "product_id": product.json()["id"],
        "quantity_delta_milli": 1000,
        "movement_type": "receipt",
    })
    assert response.status_code == 422


def test_cash_receipt_invoice_balance_and_cash_account_ledger(client):
    headers, company_id = create_workspace(client, "cash-ledger@example.com")
    scoped = {**headers, "X-Company-ID": company_id}
    customer = client.post("/api/v1/contacts", headers=scoped, json={
        "contact_type": "customer", "name": "Cash Customer"
    })
    product = client.post("/api/v1/products", headers=scoped, json={
        "sku": "CASH-PHONE", "name": "Cash phone", "unit_price_minor": 5000
    })
    warehouse = client.post("/api/v1/warehouses", headers=scoped, json={
        "code": "CASH-STOCK", "name": "Cash stock"
    })
    receipt = client.post("/api/v1/inventory/movements", headers=scoped, json={
        "warehouse_id": warehouse.json()["id"],
        "product_id": product.json()["id"],
        "quantity_delta_milli": 2000,
        "movement_type": "receipt",
        "idempotency_key": "cash-stock-opening",
    })
    assert customer.status_code == 201
    assert receipt.status_code == 201
    invoice = client.post("/api/v1/sales", headers=scoped, json={
        "invoice_number": "CASH-INV-01",
        "customer_id": customer.json()["id"],
        "warehouse_id": warehouse.json()["id"],
        "lines": [{"product_id": product.json()["id"], "quantity_milli": 2000}],
    })
    assert invoice.status_code == 201
    posted = client.post(f"/api/v1/sales/{invoice.json()['id']}/post", headers=scoped)
    assert posted.status_code == 200
    account = client.post("/api/v1/cash-accounts", headers=scoped, json={
        "code": "TILL-1", "name": "Main till", "currency_code": "GBP"
    })
    assert account.status_code == 201
    payment_payload = {
        "cash_account_id": account.json()["id"],
        "direction": "in",
        "amount_minor": 5000,
        "payment_method": "cash",
        "sale_id": invoice.json()["id"],
        "idempotency_key": "cash-invoice-payment-01",
    }
    payment = client.post("/api/v1/cash-transactions", headers=scoped, json=payment_payload)
    assert payment.status_code == 201
    repeated = client.post("/api/v1/cash-transactions", headers=scoped, json=payment_payload)
    assert repeated.status_code == 201
    assert repeated.json()["id"] == payment.json()["id"]
    overpayment = client.post("/api/v1/cash-transactions", headers=scoped, json={
        **payment_payload, "amount_minor": 5001, "idempotency_key": "cash-invoice-payment-02"
    })
    assert overpayment.status_code == 409
    account_balance = client.get("/api/v1/cash-accounts/balances", headers=scoped)
    assert account_balance.status_code == 200
    assert account_balance.json()[0]["balance_minor"] == 5000
    rejected_expense = client.post("/api/v1/cash-transactions", headers=scoped, json={
        "cash_account_id": account.json()["id"],
        "direction": "out",
        "amount_minor": 6000,
        "payment_method": "cash",
        "idempotency_key": "cash-overdraw-01",
    })
    assert rejected_expense.status_code == 409
    expense = client.post("/api/v1/cash-transactions", headers=scoped, json={
        "cash_account_id": account.json()["id"],
        "direction": "out",
        "amount_minor": 4000,
        "payment_method": "cash",
        "idempotency_key": "cash-expense-01",
    })
    assert expense.status_code == 201
    account_balance_after_expense = client.get("/api/v1/cash-accounts/balances", headers=scoped)
    assert account_balance_after_expense.json()[0]["balance_minor"] == 1000
    customer_balance = client.get("/api/v1/customer-balances", headers=scoped)
    assert customer_balance.status_code == 200
    assert customer_balance.json()[0]["invoiced_minor"] == 10000
    assert customer_balance.json()[0]["received_minor"] == 5000
    assert customer_balance.json()[0]["balance_minor"] == 5000


def test_purchase_partial_receiving_is_atomic_and_idempotent(client):
    headers, company_id = create_workspace(client, "purchase-ledger@example.com")
    scoped = {**headers, "X-Company-ID": company_id}
    supplier = client.post("/api/v1/contacts", headers=scoped, json={
        "contact_type": "supplier", "name": "Parts Supplier"
    })
    product = client.post("/api/v1/products", headers=scoped, json={
        "sku": "PURCHASE-PHONE", "name": "Purchase phone",
        "unit_price_minor": 10000, "cost_price_minor": 6000,
    })
    warehouse = client.post("/api/v1/warehouses", headers=scoped, json={
        "code": "PURCHASE-WH", "name": "Purchase warehouse"
    })
    assert supplier.status_code == 201
    assert product.status_code == 201
    assert warehouse.status_code == 201
    order = client.post("/api/v1/purchases", headers=scoped, json={
        "order_number": "PO-0001",
        "supplier_id": supplier.json()["id"],
        "warehouse_id": warehouse.json()["id"],
        "lines": [{"product_id": product.json()["id"], "quantity_ordered_milli": 3000}],
    })
    assert order.status_code == 201
    assert order.json()["status"] == "ordered"
    line_id = order.json()["lines"][0]["id"]
    first_receipt = {
        "idempotency_key": "po-0001-receipt-1",
        "lines": [{"purchase_line_id": line_id, "quantity_milli": 1000}],
    }
    partial = client.post(f"/api/v1/purchases/{order.json()['id']}/receive", headers=scoped, json=first_receipt)
    assert partial.status_code == 200
    assert partial.json()["status"] == "partial"
    repeated = client.post(f"/api/v1/purchases/{order.json()['id']}/receive", headers=scoped, json=first_receipt)
    assert repeated.status_code == 200
    assert repeated.json()["lines"][0]["quantity_received_milli"] == 1000
    conflict = client.post(f"/api/v1/purchases/{order.json()['id']}/receive", headers=scoped, json={
        "idempotency_key": "po-0001-receipt-1",
        "lines": [{"purchase_line_id": line_id, "quantity_milli": 2000}],
    })
    assert conflict.status_code == 409
    final_receipt = client.post(f"/api/v1/purchases/{order.json()['id']}/receive", headers=scoped, json={
        "idempotency_key": "po-0001-receipt-2",
        "lines": [{"purchase_line_id": line_id, "quantity_milli": 2000}],
    })
    assert final_receipt.status_code == 200
    assert final_receipt.json()["status"] == "received"
    assert final_receipt.json()["lines"][0]["quantity_received_milli"] == 3000
    balances = client.get("/api/v1/inventory/balances", headers=scoped)
    assert balances.json()[0]["quantity_milli"] == 3000
    movements = client.get("/api/v1/inventory/movements", headers=scoped)
    assert len(movements.json()) == 2
    account = client.post("/api/v1/cash-accounts", headers=scoped, json={
        "code": "SUPPLIER-TILL", "name": "Supplier payment account", "currency_code": "GBP"
    })
    assert account.status_code == 201
    funded = client.post("/api/v1/cash-transactions", headers=scoped, json={
        "cash_account_id": account.json()["id"],
        "direction": "in",
        "amount_minor": 20000,
        "payment_method": "bank",
        "idempotency_key": "supplier-funding-01",
    })
    assert funded.status_code == 201
    supplier_payment = client.post("/api/v1/cash-transactions", headers=scoped, json={
        "cash_account_id": account.json()["id"],
        "direction": "out",
        "amount_minor": 6000,
        "payment_method": "bank",
        "contact_id": supplier.json()["id"],
        "reference": "PO-0001",
        "idempotency_key": "supplier-payment-01",
    })
    assert supplier_payment.status_code == 201
    supplier_balances = client.get("/api/v1/supplier-balances", headers=scoped)
    assert supplier_balances.status_code == 200
    assert supplier_balances.json()[0]["received_cost_minor"] == 18000
    assert supplier_balances.json()[0]["paid_minor"] == 6000
    assert supplier_balances.json()[0]["balance_minor"] == 12000
    over_receive = client.post(f"/api/v1/purchases/{order.json()['id']}/receive", headers=scoped, json={
        "idempotency_key": "po-0001-receipt-3",
        "lines": [{"purchase_line_id": line_id, "quantity_milli": 1000}],
    })
    assert over_receive.status_code == 409


def test_purchase_orders_reject_cross_company_supplier_and_warehouse(client):
    first_headers, first_company = create_workspace(client, "purchase-first@example.com")
    first_scope = {**first_headers, "X-Company-ID": first_company}
    supplier = client.post("/api/v1/contacts", headers=first_scope, json={
        "contact_type": "supplier", "name": "Private supplier"
    })
    warehouse = client.post("/api/v1/warehouses", headers=first_scope, json={
        "code": "PRIVATE-WH", "name": "Private warehouse"
    })
    product = client.post("/api/v1/products", headers=first_scope, json={
        "sku": "PRIVATE-ITEM", "name": "Private item"
    })
    second_headers, second_company = create_workspace(client, "purchase-second@example.com")
    second_scope = {**second_headers, "X-Company-ID": second_company}
    response = client.post("/api/v1/purchases", headers=second_scope, json={
        "order_number": "PO-OTHER",
        "supplier_id": supplier.json()["id"],
        "warehouse_id": warehouse.json()["id"],
        "lines": [{"product_id": product.json()["id"], "quantity_ordered_milli": 1000}],
    })
    assert response.status_code == 422


def test_repair_work_order_consumes_parts_only_on_completion(client):
    headers, company_id = create_workspace(client, "repair-flow@example.com")
    scoped = {**headers, "X-Company-ID": company_id}
    customer = client.post("/api/v1/contacts", headers=scoped, json={
        "contact_type": "customer", "name": "Repair Customer"
    })
    product = client.post("/api/v1/products", headers=scoped, json={
        "sku": "REPAIR-PART", "name": "Replacement screen", "unit_price_minor": 3000
    })
    warehouse = client.post("/api/v1/warehouses", headers=scoped, json={
        "code": "REPAIR-WH", "name": "Repair parts warehouse"
    })
    opening = client.post("/api/v1/inventory/movements", headers=scoped, json={
        "warehouse_id": warehouse.json()["id"],
        "product_id": product.json()["id"],
        "quantity_delta_milli": 2000,
        "movement_type": "receipt",
        "idempotency_key": "repair-stock-opening",
    })
    assert customer.status_code == 201
    assert product.status_code == 201
    assert warehouse.status_code == 201
    assert opening.status_code == 201
    repair = client.post("/api/v1/repairs", headers=scoped, json={
        "ticket_number": "REP-0001",
        "customer_id": customer.json()["id"],
        "warehouse_id": warehouse.json()["id"],
        "device_type": "Mobile phone",
        "brand": "Example",
        "model": "X1",
        "issue_description": "Screen is not responding",
        "parts": [{"product_id": product.json()["id"], "quantity_milli": 1000}],
    })
    assert repair.status_code == 201
    assert repair.json()["status"] == "received"
    assert client.get("/api/v1/inventory/balances", headers=scoped).json()[0]["quantity_milli"] == 2000
    diagnosing = client.post(f"/api/v1/repairs/{repair.json()['id']}/transition", headers=scoped, json={
        "status": "diagnosing", "diagnosis": "Screen module needs replacement"
    })
    assert diagnosing.status_code == 200
    in_progress = client.post(f"/api/v1/repairs/{repair.json()['id']}/transition", headers=scoped, json={
        "status": "in_progress"
    })
    assert in_progress.status_code == 200
    completed = client.post(f"/api/v1/repairs/{repair.json()['id']}/transition", headers=scoped, json={
        "status": "completed", "final_cost_minor": 4500
    })
    assert completed.status_code == 200
    assert completed.json()["completed_at"] is not None
    assert client.get("/api/v1/inventory/balances", headers=scoped).json()[0]["quantity_milli"] == 1000
    repeated = client.post(f"/api/v1/repairs/{repair.json()['id']}/transition", headers=scoped, json={
        "status": "completed"
    })
    assert repeated.status_code == 200
    assert client.get("/api/v1/inventory/balances", headers=scoped).json()[0]["quantity_milli"] == 1000
    delivered = client.post(f"/api/v1/repairs/{repair.json()['id']}/transition", headers=scoped, json={
        "status": "delivered"
    })
    assert delivered.status_code == 200
    assert delivered.json()["status"] == "delivered"


def test_repair_completion_rejects_insufficient_parts_stock(client):
    headers, company_id = create_workspace(client, "repair-shortage@example.com")
    scoped = {**headers, "X-Company-ID": company_id}
    product = client.post("/api/v1/products", headers=scoped, json={
        "sku": "REPAIR-NO-STOCK", "name": "Battery"
    })
    warehouse = client.post("/api/v1/warehouses", headers=scoped, json={
        "code": "REPAIR-EMPTY", "name": "Empty repair warehouse"
    })
    repair = client.post("/api/v1/repairs", headers=scoped, json={
        "ticket_number": "REP-EMPTY-01",
        "warehouse_id": warehouse.json()["id"],
        "device_type": "Tablet",
        "issue_description": "Battery replacement requested",
        "parts": [{"product_id": product.json()["id"], "quantity_milli": 1000}],
    })
    assert repair.status_code == 201
    client.post(f"/api/v1/repairs/{repair.json()['id']}/transition", headers=scoped, json={"status": "diagnosing"})
    client.post(f"/api/v1/repairs/{repair.json()['id']}/transition", headers=scoped, json={"status": "in_progress"})
    rejected = client.post(f"/api/v1/repairs/{repair.json()['id']}/transition", headers=scoped, json={"status": "completed"})
    assert rejected.status_code == 409
    listed = client.get("/api/v1/repairs", headers=scoped).json()
    saved = next(item for item in listed if item["id"] == repair.json()["id"])
    assert saved["status"] == "in_progress"


def test_sales_return_restores_stock_and_refunds_cash_atomically(client):
    headers, company_id = create_workspace(client, "returns-ledger@example.com")
    scoped = {**headers, "X-Company-ID": company_id}
    customer = client.post("/api/v1/contacts", headers=scoped, json={
        "contact_type": "customer", "name": "Return Customer"
    })
    product = client.post("/api/v1/products", headers=scoped, json={
        "sku": "RETURN-PHONE", "name": "Return phone", "unit_price_minor": 5000
    })
    warehouse = client.post("/api/v1/warehouses", headers=scoped, json={
        "code": "RETURN-WH", "name": "Returns warehouse"
    })
    opening = client.post("/api/v1/inventory/movements", headers=scoped, json={
        "warehouse_id": warehouse.json()["id"],
        "product_id": product.json()["id"],
        "quantity_delta_milli": 3000,
        "movement_type": "receipt",
        "idempotency_key": "return-opening-stock",
    })
    account = client.post("/api/v1/cash-accounts", headers=scoped, json={
        "code": "RETURN-CASH", "name": "Returns till", "currency_code": "GBP"
    })
    assert customer.status_code == 201
    assert opening.status_code == 201
    assert account.status_code == 201
    invoice = client.post("/api/v1/sales", headers=scoped, json={
        "invoice_number": "RETURN-INV-01",
        "customer_id": customer.json()["id"],
        "warehouse_id": warehouse.json()["id"],
        "discount_minor": 1000,
        "lines": [{"product_id": product.json()["id"], "quantity_milli": 2000}],
    })
    assert invoice.status_code == 201
    posted = client.post(f"/api/v1/sales/{invoice.json()['id']}/post", headers=scoped)
    assert posted.status_code == 200
    sale_line_id = posted.json()["lines"][0]["id"]
    payment = client.post("/api/v1/cash-transactions", headers=scoped, json={
        "cash_account_id": account.json()["id"],
        "direction": "in",
        "amount_minor": 9000,
        "payment_method": "cash",
        "sale_id": invoice.json()["id"],
        "idempotency_key": "return-invoice-payment",
    })
    assert payment.status_code == 201
    return_payload = {
        "return_number": "RET-0001",
        "warehouse_id": warehouse.json()["id"],
        "reason": "Customer returned one unit",
        "idempotency_key": "return-idempotency-01",
        "lines": [{"sale_line_id": sale_line_id, "quantity_milli": 1000}],
        "refund_minor": 4500,
        "cash_account_id": account.json()["id"],
        "payment_method": "cash",
    }
    returned = client.post(f"/api/v1/sales/{invoice.json()['id']}/returns", headers=scoped, json=return_payload)
    assert returned.status_code == 201
    assert returned.json()["total_credit_minor"] == 4500
    repeated = client.post(f"/api/v1/sales/{invoice.json()['id']}/returns", headers=scoped, json=return_payload)
    assert repeated.status_code == 201
    assert repeated.json()["id"] == returned.json()["id"]
    balances = client.get("/api/v1/inventory/balances", headers=scoped)
    assert balances.json()[0]["quantity_milli"] == 2000
    account_balance = client.get("/api/v1/cash-accounts/balances", headers=scoped)
    assert account_balance.json()[0]["balance_minor"] == 4500
    customer_balance = client.get("/api/v1/customer-balances", headers=scoped)
    assert customer_balance.json()[0]["invoiced_minor"] == 4500
    assert customer_balance.json()[0]["received_minor"] == 4500
    assert customer_balance.json()[0]["balance_minor"] == 0
    over_return = client.post(f"/api/v1/sales/{invoice.json()['id']}/returns", headers=scoped, json={
        "return_number": "RET-0002",
        "warehouse_id": warehouse.json()["id"],
        "reason": "Attempt to return too many",
        "idempotency_key": "return-idempotency-02",
        "lines": [{"sale_line_id": sale_line_id, "quantity_milli": 2000}],
    })
    assert over_return.status_code == 409


def test_sales_return_rejects_refund_above_return_credit(client):
    headers, company_id = create_workspace(client, "return-refund-limit@example.com")
    scoped = {**headers, "X-Company-ID": company_id}
    customer = client.post("/api/v1/contacts", headers=scoped, json={
        "contact_type": "customer", "name": "Refund Limit Customer"
    })
    product = client.post("/api/v1/products", headers=scoped, json={
        "sku": "REFUND-LIMIT", "name": "Refund limit item", "unit_price_minor": 3000
    })
    warehouse = client.post("/api/v1/warehouses", headers=scoped, json={
        "code": "REFUND-LIMIT-WH", "name": "Refund limit warehouse"
    })
    client.post("/api/v1/inventory/movements", headers=scoped, json={
        "warehouse_id": warehouse.json()["id"], "product_id": product.json()["id"],
        "quantity_delta_milli": 1000, "movement_type": "receipt", "idempotency_key": "refund-limit-stock",
    })
    account = client.post("/api/v1/cash-accounts", headers=scoped, json={
        "code": "REFUND-LIMIT-CASH", "name": "Refund limit till", "currency_code": "GBP"
    })
    invoice = client.post("/api/v1/sales", headers=scoped, json={
        "invoice_number": "REFUND-LIMIT-INV", "customer_id": customer.json()["id"],
        "warehouse_id": warehouse.json()["id"],
        "lines": [{"product_id": product.json()["id"], "quantity_milli": 1000}],
    })
    client.post(f"/api/v1/sales/{invoice.json()['id']}/post", headers=scoped)
    sale_line_id = client.get("/api/v1/sales", headers=scoped).json()[0]["lines"][0]["id"]
    client.post("/api/v1/cash-transactions", headers=scoped, json={
        "cash_account_id": account.json()["id"], "direction": "in", "amount_minor": 3000,
        "payment_method": "cash", "sale_id": invoice.json()["id"], "idempotency_key": "refund-limit-paid",
    })
    response = client.post(f"/api/v1/sales/{invoice.json()['id']}/returns", headers=scoped, json={
        "return_number": "REFUND-LIMIT-RET", "warehouse_id": warehouse.json()["id"],
        "reason": "Refund exceeds credit", "idempotency_key": "refund-limit-return",
        "lines": [{"sale_line_id": sale_line_id, "quantity_milli": 1000}],
        "refund_minor": 3001, "cash_account_id": account.json()["id"],
    })
    assert response.status_code == 409


def test_client_generated_ids_make_offline_sync_retries_idempotent(client):
    headers, company_id = create_workspace(client, "offline-sync@example.com")
    scoped = {**headers, "X-Company-ID": company_id}
    branch_payload = {"id": "local-branch-0001", "name": "Local Branch", "code": "LOCAL-1"}
    branch = client.post("/api/v1/branches", headers=scoped, json=branch_payload)
    branch_retry = client.post("/api/v1/branches", headers=scoped, json=branch_payload)
    assert branch.status_code == 201
    assert branch_retry.status_code == 201
    assert branch_retry.json()["id"] == branch.json()["id"]

    product_payload = {
        "id": "local-product-0001",
        "sku": "LOCAL-SYNC-001",
        "name": "Offline product",
        "unit_price_minor": 2500,
        "cost_price_minor": 1500,
    }
    product = client.post("/api/v1/products", headers=scoped, json=product_payload)
    product_retry = client.post("/api/v1/products", headers=scoped, json=product_payload)
    assert product.status_code == 201
    assert product_retry.status_code == 201
    assert product_retry.json()["id"] == product.json()["id"]

    warehouse_payload = {
        "id": "local-warehouse-0001",
        "code": "LOCAL-WH",
        "name": "Offline warehouse",
        "branch_id": branch.json()["id"],
    }
    warehouse = client.post("/api/v1/warehouses", headers=scoped, json=warehouse_payload)
    warehouse_retry = client.post("/api/v1/warehouses", headers=scoped, json=warehouse_payload)
    assert warehouse.status_code == 201
    assert warehouse_retry.status_code == 201
    assert warehouse_retry.json()["id"] == warehouse.json()["id"]

    movement = client.post("/api/v1/inventory/movements", headers=scoped, json={
        "warehouse_id": warehouse.json()["id"],
        "product_id": product.json()["id"],
        "quantity_delta_milli": 2000,
        "movement_type": "receipt",
        "idempotency_key": "local-outbox-stock-0001",
    })
    movement_retry = client.post("/api/v1/inventory/movements", headers=scoped, json={
        "warehouse_id": warehouse.json()["id"],
        "product_id": product.json()["id"],
        "quantity_delta_milli": 2000,
        "movement_type": "receipt",
        "idempotency_key": "local-outbox-stock-0001",
    })
    assert movement.status_code == 201
    assert movement_retry.json()["id"] == movement.json()["id"]

    sale_payload = {
        "id": "local-sale-0001",
        "invoice_number": "LOCAL-SALE-001",
        "branch_id": branch.json()["id"],
        "warehouse_id": warehouse.json()["id"],
        "lines": [{
            "product_id": product.json()["id"],
            "quantity_milli": 1000,
            "unit_price_minor": 2500,
        }],
    }
    sale = client.post("/api/v1/sales", headers=scoped, json=sale_payload)
    sale_retry = client.post("/api/v1/sales", headers=scoped, json=sale_payload)
    assert sale.status_code == 201
    assert sale_retry.status_code == 201
    assert sale_retry.json()["id"] == sale.json()["id"]
    posted = client.post(f"/api/v1/sales/{sale.json()['id']}/post", headers=scoped)
    posted_retry = client.post(f"/api/v1/sales/{sale.json()['id']}/post", headers=scoped)
    assert posted.status_code == 200
    assert posted_retry.status_code == 200
    balance = client.get("/api/v1/inventory/balances", headers=scoped)
    assert balance.json()[0]["quantity_milli"] == 1000

    repair_payload = {
        "id": "local-repair-0001",
        "ticket_number": "LOCAL-REP-001",
        "branch_id": branch.json()["id"],
        "warehouse_id": warehouse.json()["id"],
        "device_type": "Mobile phone",
        "issue_description": "Offline repair intake",
        "notes": "Created while offline",
    }
    repair = client.post("/api/v1/repairs", headers=scoped, json=repair_payload)
    repair_retry = client.post("/api/v1/repairs", headers=scoped, json=repair_payload)
    assert repair.status_code == 201
    assert repair_retry.status_code == 201
    assert repair_retry.json()["id"] == repair.json()["id"]
