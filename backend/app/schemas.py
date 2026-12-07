import uuid
from typing import Annotated

from pydantic import BaseModel, ConfigDict, EmailStr, Field, StringConstraints, field_validator


Password = Annotated[str, StringConstraints(min_length=12, max_length=128)]


class RegisterRequest(BaseModel):
    display_name: str = Field(min_length=2, max_length=160)
    email: EmailStr
    password: Password
    company_name: str = Field(min_length=2, max_length=200)
    base_currency: str = Field(default="GBP", min_length=3, max_length=3, pattern=r"^[A-Za-z]{3}$")
    organization_type: str = Field(default="company", pattern=r"^(company|institution|center|store|clinic|other)$")
    business_activity: str = Field(default="general", min_length=2, max_length=80)

    @field_validator("display_name", "company_name", mode="before")
    @classmethod
    def normalize_required_names(cls, value):
        if isinstance(value, str):
            value = value.strip()
        return value

    @field_validator("email", mode="before")
    @classmethod
    def normalize_email(cls, value):
        if isinstance(value, str):
            return value.strip().lower()
        return value

    @field_validator("base_currency", mode="before")
    @classmethod
    def normalize_currency(cls, value):
        if isinstance(value, str):
            return value.strip().upper()
        return value


class LoginRequest(BaseModel):
    email: EmailStr
    password: str = Field(min_length=1, max_length=128)

    @field_validator("email", mode="before")
    @classmethod
    def normalize_email(cls, value):
        if isinstance(value, str):
            return value.strip().lower()
        return value


class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    expires_in: int


class BranchCreate(BaseModel):
    name: str = Field(min_length=2, max_length=160)
    code: str = Field(min_length=2, max_length=32, pattern=r"^[A-Za-z0-9_-]+$")
    address: str | None = Field(default=None, max_length=500)


class BranchRead(BaseModel):
    id: uuid.UUID
    company_id: uuid.UUID
    name: str
    code: str
    address: str | None
    is_active: bool
    model_config = ConfigDict(from_attributes=True)


class CompanyRead(BaseModel):
    id: uuid.UUID
    name: str
    base_currency: str
    organization_type: str
    business_activity: str
    is_active: bool
    model_config = ConfigDict(from_attributes=True)


class ProductCreate(BaseModel):
    id: uuid.UUID | None = None
    sku: str = Field(min_length=1, max_length=80)
    name: str = Field(min_length=1, max_length=200)
    barcode: str | None = Field(default=None, max_length=120)
    unit_price_minor: int = Field(default=0, ge=0)
    cost_price_minor: int = Field(default=0, ge=0)


class ProductActiveUpdate(BaseModel):
    is_active: bool


class ProductRead(BaseModel):
    id: uuid.UUID
    company_id: uuid.UUID
    sku: str
    name: str
    barcode: str | None
    unit_price_minor: int
    cost_price_minor: int
    is_active: bool
    model_config = ConfigDict(from_attributes=True)


class RepairCreate(BaseModel):
    intake_branch_id: uuid.UUID
    ticket_number: str = Field(min_length=1, max_length=60)
    customer_name: str = Field(min_length=2, max_length=160)
    customer_phone: str | None = Field(default=None, max_length=40)
    device_description: str = Field(min_length=2, max_length=240)
    reported_issue: str = Field(min_length=3, max_length=4000)
    estimated_cost_minor: int | None = Field(default=None, ge=0)


class RepairRead(BaseModel):
    id: uuid.UUID
    company_id: uuid.UUID
    intake_branch_id: uuid.UUID
    ticket_number: str
    customer_name: str
    customer_phone: str | None
    device_description: str
    reported_issue: str
    status: str
    estimated_cost_minor: int | None
    model_config = ConfigDict(from_attributes=True)
