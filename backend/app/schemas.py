from datetime import datetime

from pydantic import BaseModel, ConfigDict, EmailStr, Field, model_validator


class WorkspaceCreate(BaseModel):
    full_name: str = Field(min_length=2, max_length=160)
    email: EmailStr
    password: str = Field(min_length=12, max_length=128)
    company_name: str = Field(min_length=2, max_length=180)
    currency_code: str = Field(default="USD", min_length=3, max_length=3)


class LoginRequest(BaseModel):
    email: EmailStr
    password: str = Field(min_length=1, max_length=128)


class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    expires_in: int


class UserResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    email: EmailStr
    full_name: str


class CompanyResponse(BaseModel):
    id: str
    name: str
    base_currency: str
    role: str


class BranchCreate(BaseModel):
    id: str | None = Field(default=None, min_length=1, max_length=36)
    name: str = Field(min_length=2, max_length=160)
    code: str = Field(min_length=2, max_length=32)


class BranchResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    company_id: str
    name: str
    code: str


class ProductCreate(BaseModel):
    id: str | None = Field(default=None, min_length=1, max_length=36)
    sku: str = Field(min_length=1, max_length=80)
    name: str = Field(min_length=1, max_length=180)
    barcode: str | None = Field(default=None, max_length=100)
    unit_price_minor: int = Field(default=0, ge=0)
    cost_price_minor: int = Field(default=0, ge=0)


class ProductResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    company_id: str
    sku: str
    name: str
    barcode: str | None
    unit_price_minor: int
    cost_price_minor: int
    is_active: bool


from typing import Literal


class ContactCreate(BaseModel):
    contact_type: Literal["customer", "supplier", "both"]
    name: str = Field(min_length=2, max_length=180)
    phone: str | None = Field(default=None, max_length=40)
    email: EmailStr | None = None
    address: str | None = Field(default=None, max_length=500)
    tax_number: str | None = Field(default=None, max_length=80)
    notes: str | None = Field(default=None, max_length=2000)


class ContactResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    company_id: str
    contact_type: str
    name: str
    phone: str | None
    email: str | None
    address: str | None
    tax_number: str | None
    notes: str | None
    is_active: bool


class SaleLineCreate(BaseModel):
    product_id: str = Field(min_length=1, max_length=36)
    quantity_milli: int = Field(gt=0, le=1000000000)
    unit_price_minor: int | None = Field(default=None, ge=0)


class SaleCreate(BaseModel):
    id: str | None = Field(default=None, min_length=1, max_length=36)
    invoice_number: str = Field(min_length=1, max_length=64)
    customer_id: str | None = Field(default=None, max_length=36)
    branch_id: str | None = Field(default=None, max_length=36)
    warehouse_id: str | None = Field(default=None, max_length=36)
    discount_minor: int = Field(default=0, ge=0)
    notes: str | None = Field(default=None, max_length=2000)
    lines: list[SaleLineCreate] = Field(min_length=1, max_length=200)


class SaleLineResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    product_id: str
    description: str
    quantity_milli: int
    unit_price_minor: int
    line_total_minor: int


class SaleResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    company_id: str
    invoice_number: str
    customer_id: str | None
    branch_id: str | None
    warehouse_id: str | None
    status: str
    subtotal_minor: int
    discount_minor: int
    total_minor: int
    notes: str | None
    created_at: datetime
    posted_at: datetime | None
    lines: list[SaleLineResponse]


class WarehouseCreate(BaseModel):
    id: str | None = Field(default=None, min_length=1, max_length=36)
    name: str = Field(min_length=2, max_length=160)
    code: str = Field(min_length=2, max_length=32)
    branch_id: str | None = Field(default=None, max_length=36)


class WarehouseResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    company_id: str
    branch_id: str | None
    code: str
    name: str
    is_active: bool


class StockMovementCreate(BaseModel):
    warehouse_id: str = Field(min_length=1, max_length=36)
    product_id: str = Field(min_length=1, max_length=36)
    quantity_delta_milli: int = Field(le=1000000000, ge=-1000000000)
    movement_type: Literal["receipt", "issue", "adjustment", "return"]
    reference: str | None = Field(default=None, max_length=100)
    idempotency_key: str | None = Field(default=None, min_length=1, max_length=100)
    notes: str | None = Field(default=None, max_length=1000)

    @model_validator(mode="after")
    def quantity_must_be_nonzero(self):
        if self.quantity_delta_milli == 0:
            raise ValueError("quantity_delta_milli must not be zero")
        return self


class StockMovementResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    company_id: str
    warehouse_id: str
    product_id: str
    quantity_delta_milli: int
    movement_type: str
    reference: str | None
    idempotency_key: str | None
    notes: str | None
    created_at: datetime


class StockBalanceResponse(BaseModel):
    warehouse_id: str
    product_id: str
    quantity_milli: int


class CashAccountCreate(BaseModel):
    code: str = Field(min_length=2, max_length=32)
    name: str = Field(min_length=2, max_length=160)
    currency_code: str = Field(default="USD", min_length=3, max_length=3)


class CashAccountResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    company_id: str
    code: str
    name: str
    currency_code: str
    is_active: bool


class CashTransactionCreate(BaseModel):
    cash_account_id: str = Field(min_length=1, max_length=36)
    direction: Literal["in", "out"]
    amount_minor: int = Field(gt=0, le=1000000000000)
    payment_method: Literal["cash", "card", "bank", "other"] = "cash"
    sale_id: str | None = Field(default=None, max_length=36)
    sales_return_id: str | None = Field(default=None, max_length=36)
    contact_id: str | None = Field(default=None, max_length=36)
    reference: str | None = Field(default=None, max_length=100)
    idempotency_key: str | None = Field(default=None, min_length=1, max_length=100)
    notes: str | None = Field(default=None, max_length=1000)


class CashTransactionResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    company_id: str
    cash_account_id: str
    sale_id: str | None
    sales_return_id: str | None
    contact_id: str | None
    direction: str
    amount_minor: int
    payment_method: str
    reference: str | None
    idempotency_key: str | None
    notes: str | None
    created_at: datetime


class CashAccountBalanceResponse(BaseModel):
    cash_account_id: str
    currency_code: str
    balance_minor: int


class CustomerBalanceResponse(BaseModel):
    contact_id: str
    customer_name: str
    invoiced_minor: int
    received_minor: int
    balance_minor: int


class PurchaseLineCreate(BaseModel):
    product_id: str = Field(min_length=1, max_length=36)
    quantity_ordered_milli: int = Field(gt=0, le=1000000000)
    unit_cost_minor: int | None = Field(default=None, ge=0)


class PurchaseCreate(BaseModel):
    order_number: str = Field(min_length=1, max_length=64)
    supplier_id: str = Field(min_length=1, max_length=36)
    warehouse_id: str = Field(min_length=1, max_length=36)
    notes: str | None = Field(default=None, max_length=2000)
    lines: list[PurchaseLineCreate] = Field(min_length=1, max_length=200)


class PurchaseLineResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    product_id: str
    description: str
    quantity_ordered_milli: int
    quantity_received_milli: int
    unit_cost_minor: int
    line_total_minor: int


class PurchaseResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    company_id: str
    order_number: str
    supplier_id: str
    warehouse_id: str
    status: str
    subtotal_minor: int
    notes: str | None
    created_at: datetime
    received_at: datetime | None
    lines: list[PurchaseLineResponse]


class PurchaseReceiveLine(BaseModel):
    purchase_line_id: str = Field(min_length=1, max_length=36)
    quantity_milli: int = Field(gt=0, le=1000000000)


class PurchaseReceiveCreate(BaseModel):
    idempotency_key: str = Field(min_length=1, max_length=100)
    lines: list[PurchaseReceiveLine] = Field(min_length=1, max_length=200)


class SupplierBalanceResponse(BaseModel):
    contact_id: str
    supplier_name: str
    received_cost_minor: int
    paid_minor: int
    balance_minor: int


class RepairPartCreate(BaseModel):
    product_id: str = Field(min_length=1, max_length=36)
    quantity_milli: int = Field(gt=0, le=1000000000)
    unit_price_minor: int | None = Field(default=None, ge=0)


class RepairCreate(BaseModel):
    id: str | None = Field(default=None, min_length=1, max_length=36)
    ticket_number: str = Field(min_length=1, max_length=64)
    customer_id: str | None = Field(default=None, max_length=36)
    branch_id: str | None = Field(default=None, max_length=36)
    warehouse_id: str = Field(min_length=1, max_length=36)
    device_type: str = Field(min_length=2, max_length=80)
    brand: str | None = Field(default=None, max_length=100)
    model: str | None = Field(default=None, max_length=120)
    serial_number: str | None = Field(default=None, max_length=120)
    imei: str | None = Field(default=None, min_length=8, max_length=32)
    issue_description: str = Field(min_length=3, max_length=2000)
    estimated_cost_minor: int = Field(default=0, ge=0)
    notes: str | None = Field(default=None, max_length=2000)
    parts: list[RepairPartCreate] = Field(default_factory=list, max_length=100)


class RepairTransition(BaseModel):
    status: Literal["diagnosing", "waiting_parts", "in_progress", "completed", "delivered", "cancelled"]
    diagnosis: str | None = Field(default=None, max_length=2000)
    final_cost_minor: int | None = Field(default=None, ge=0)


class RepairPartResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    product_id: str
    description: str
    quantity_milli: int
    unit_price_minor: int
    line_total_minor: int


class RepairResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    company_id: str
    ticket_number: str
    customer_id: str | None
    branch_id: str | None
    warehouse_id: str
    device_type: str
    brand: str | None
    model: str | None
    serial_number: str | None
    imei: str | None
    issue_description: str
    diagnosis: str | None
    status: str
    estimated_cost_minor: int
    final_cost_minor: int | None
    notes: str | None
    created_at: datetime
    completed_at: datetime | None
    delivered_at: datetime | None
    parts: list[RepairPartResponse]


class SalesReturnLineCreate(BaseModel):
    sale_line_id: str = Field(min_length=1, max_length=36)
    quantity_milli: int = Field(gt=0, le=1000000000)


class SalesReturnCreate(BaseModel):
    return_number: str = Field(min_length=1, max_length=64)
    warehouse_id: str = Field(min_length=1, max_length=36)
    reason: str = Field(min_length=3, max_length=1000)
    idempotency_key: str = Field(min_length=1, max_length=100)
    lines: list[SalesReturnLineCreate] = Field(min_length=1, max_length=200)
    refund_minor: int = Field(default=0, ge=0)
    cash_account_id: str | None = Field(default=None, max_length=36)
    payment_method: Literal["cash", "card", "bank", "other"] = "cash"


class SalesReturnLineResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    sale_line_id: str
    product_id: str
    quantity_milli: int
    unit_price_minor: int
    line_credit_minor: int


class SalesReturnResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: str
    company_id: str
    sale_id: str
    return_number: str
    warehouse_id: str
    reason: str
    total_credit_minor: int
    created_at: datetime
    lines: list[SalesReturnLineResponse]
