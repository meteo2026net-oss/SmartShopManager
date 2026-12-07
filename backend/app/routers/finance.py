import hashlib
import json
import uuid

from datetime import datetime, timezone

from fastapi import APIRouter, Depends, Header, HTTPException, Query, status
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import case, func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..accounting_service import ensure_default_chart, post_system_journal
from ..database import get_db
from ..idempotency import lock_idempotency_scope
from ..dependencies import get_current_user, require_company_membership
from ..finance_models import CashAccount, CashTransaction
from ..commerce_models import IdempotencyRecord
from ..ledger_models import LedgerAccount
from ..models import Branch, User

router = APIRouter(tags=["cash management"])


class CashAccountCreate(BaseModel):
    id: uuid.UUID | None = None
    branch_id: uuid.UUID
    name: str = Field(min_length=2, max_length=160)
    account_type: str = Field(pattern="^(cash|bank)$")
    currency_code: str = Field(min_length=3, max_length=3, pattern="^[A-Za-z]{3}$")
    opening_balance_minor: int = Field(default=0, ge=0, le=100000000000)

    @field_validator("name", "currency_code", mode="before")
    @classmethod
    def normalize_required_text(cls, value):
        if isinstance(value, str):
            value = value.strip()
        return value

    @field_validator("currency_code")
    @classmethod
    def uppercase_currency(cls, value):
        return value.upper()


class CashReconciliationCreate(BaseModel):
    target_account_id: uuid.UUID
    reason: str = Field(min_length=3, max_length=500)

    @field_validator("reason", mode="before")
    @classmethod
    def trim_reason(cls, value):
        return value.strip() if isinstance(value, str) else value


class CashTransactionCreate(BaseModel):
    id: uuid.UUID | None = None
    account_id: uuid.UUID
    direction: str = Field(pattern="^(in|out)$")
    category: str = Field(min_length=2, max_length=80)
    amount_minor: int = Field(gt=0, le=100000000000)
    currency_code: str = Field(min_length=3, max_length=3, pattern="^[A-Za-z]{3}$")
    reference: str | None = Field(default=None, max_length=120)
    notes: str | None = Field(default=None, max_length=2000)

    @field_validator("category", "currency_code", mode="before")
    @classmethod
    def normalize_required_text(cls, value):
        if isinstance(value, str):
            value = value.strip()
        return value

    @field_validator("reference", "notes", mode="before")
    @classmethod
    def normalize_optional_text(cls, value):
        if isinstance(value, str):
            value = value.strip()
            return value or None
        return value

    @field_validator("currency_code")
    @classmethod
    def uppercase_currency(cls, value):
        return value.upper()


def _balance_query(company_id: uuid.UUID):
    movement = case(
        (CashTransaction.direction == "in", CashTransaction.amount_minor),
        else_=-CashTransaction.amount_minor,
    )
    return (
        select(
            CashAccount,
            CashAccount.opening_balance_minor + func.coalesce(func.sum(movement), 0),
        )
        .outerjoin(CashTransaction, CashTransaction.account_id == CashAccount.id)
        .where(CashAccount.company_id == company_id, CashAccount.is_active.is_(True))
        .group_by(CashAccount.id)
        .order_by(CashAccount.name)
    )


@router.get("/companies/{company_id}/cash/accounts")
def list_cash_accounts(company_id: uuid.UUID, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    rows = db.execute(_balance_query(company_id)).all()
    return [{
        "id": str(account.id), "branch_id": str(account.branch_id), "name": account.name,
        "account_type": account.account_type, "currency_code": account.currency_code,
        "opening_balance_minor": account.opening_balance_minor, "balance_minor": int(balance),
    } for account, balance in rows]


@router.post("/companies/{company_id}/cash/accounts", status_code=status.HTTP_201_CREATED)
def create_cash_account(
    company_id: uuid.UUID,
    payload: CashAccountCreate,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "accountant"})
    endpoint = f"POST:/companies/{company_id}/cash/accounts"
    request_hash = hashlib.sha256(json.dumps(
        payload.model_dump(mode="json"), sort_keys=True, separators=(",", ":")
    ).encode("utf-8")).hexdigest() if idempotency_key else None
    if idempotency_key is not None:
        idempotency_key = idempotency_key.strip()
        if not idempotency_key or len(idempotency_key) > 128:
            raise HTTPException(status_code=422, detail="Idempotency-Key must contain 1 to 128 characters")
        lock_idempotency_scope(db, company_id, user.id, endpoint, idempotency_key)

    def replay_if_present():
        if idempotency_key is None:
            return None
        prior = db.scalar(select(IdempotencyRecord).where(
            IdempotencyRecord.company_id == company_id,
            IdempotencyRecord.user_id == user.id,
            IdempotencyRecord.endpoint == endpoint,
            IdempotencyRecord.key == idempotency_key,
        ))
        if prior is None:
            return None
        if prior.request_hash != request_hash:
            raise HTTPException(status_code=409, detail="Idempotency key was already used with a different request")
        if prior.response_json is None:
            raise HTTPException(status_code=409, detail="An identical request is still being processed")
        return prior.response_json

    replay = replay_if_present()
    if replay is not None:
        return replay
    branch = db.scalar(select(Branch).where(
        Branch.id == payload.branch_id, Branch.company_id == company_id, Branch.is_active.is_(True)
    ))
    if branch is None:
        raise HTTPException(status_code=404, detail="Branch not found")
    account = CashAccount(
        id=payload.id or uuid.uuid4(),
        company_id=company_id, branch_id=branch.id, name=payload.name.strip(),
        account_type=payload.account_type, currency_code=payload.currency_code.upper(),
        opening_balance_minor=payload.opening_balance_minor, created_by=user.id,
    )
    db.add(account)
    db.flush()
    if account.opening_balance_minor > 0:
        chart = ensure_default_chart(db, company_id)
        asset_account = chart["SYS-CASH"] if account.account_type == "cash" else chart["SYS-BANK"]
        post_system_journal(
            db,
            company_id=company_id,
            user_id=user.id,
            entry_number=f"SYS-CASH-OPEN-{account.id.hex}",
            description=f"Opening balance — {account.name}",
            reference=str(account.id),
            lines=[
                (asset_account, account.opening_balance_minor, 0),
                (chart["SYS-EQUITY"], 0, account.opening_balance_minor),
            ],
        )
    response = {"id": str(account.id), "name": account.name, "balance_minor": account.opening_balance_minor}
    if idempotency_key is not None:
        db.add(IdempotencyRecord(
            company_id=company_id, user_id=user.id, endpoint=endpoint,
            key=idempotency_key, request_hash=request_hash, response_json=response,
        ))
    try:
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        replay = replay_if_present()
        if replay is not None:
            return replay
        if "uq_cash_account_company_branch_name" in str(exc):
            raise HTTPException(status_code=409, detail="An account with this name already exists in the branch") from None
        raise HTTPException(status_code=409, detail="Cash account creation conflicts with an existing operation") from None
    return response


@router.get("/companies/{company_id}/cash/transactions")
def list_cash_transactions(
    company_id: uuid.UUID,
    account_id: uuid.UUID | None = None,
    direction: str | None = Query(default=None, pattern="^(in|out)$"),
    limit: int = Query(default=500, ge=1, le=500),
    offset: int = Query(default=0, ge=0),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db)
    statement = select(CashTransaction).where(CashTransaction.company_id == company_id)
    if account_id is not None:
        statement = statement.where(CashTransaction.account_id == account_id)
    if direction is not None:
        statement = statement.where(CashTransaction.direction == direction)
    rows = db.scalars(
        statement.order_by(CashTransaction.created_at.desc(), CashTransaction.id.desc())
        .offset(offset).limit(limit)
    ).all()
    return [{
        "id": str(row.id), "account_id": str(row.account_id), "branch_id": str(row.branch_id),
        "direction": row.direction, "category": row.category, "amount_minor": row.amount_minor,
        "currency_code": row.currency_code, "reference": row.reference, "notes": row.notes,
        "created_at": row.created_at.isoformat(),
        "reconciled_at": row.reconciled_at.isoformat() if row.reconciled_at else None,
        "reconciliation_entry_id": str(row.reconciliation_entry_id) if row.reconciliation_entry_id else None,
    } for row in rows]


@router.post("/companies/{company_id}/cash/transactions", status_code=status.HTTP_201_CREATED)
def create_cash_transaction(
    company_id: uuid.UUID,
    payload: CashTransactionCreate,
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "accountant", "cashier"})
    endpoint = f"POST:/companies/{company_id}/cash/transactions"
    request_hash = hashlib.sha256(json.dumps(
        payload.model_dump(mode="json"), sort_keys=True, separators=(",", ":")
    ).encode("utf-8")).hexdigest() if idempotency_key else None
    if idempotency_key is not None:
        idempotency_key = idempotency_key.strip()
        if not idempotency_key or len(idempotency_key) > 128:
            raise HTTPException(status_code=422, detail="Idempotency-Key must contain 1 to 128 characters")
        lock_idempotency_scope(db, company_id, user.id, endpoint, idempotency_key)

    def replay_if_present():
        if idempotency_key is None:
            return None
        prior = db.scalar(select(IdempotencyRecord).where(
            IdempotencyRecord.company_id == company_id,
            IdempotencyRecord.user_id == user.id,
            IdempotencyRecord.endpoint == endpoint,
            IdempotencyRecord.key == idempotency_key,
        ))
        if prior is None:
            return None
        if prior.request_hash != request_hash:
            raise HTTPException(status_code=409, detail="Idempotency key was already used with a different request")
        if prior.response_json is None:
            raise HTTPException(status_code=409, detail="An identical request is still being processed")
        return prior.response_json

    replay = replay_if_present()
    if replay is not None:
        return replay

    # Serialize balance checks for this account so concurrent withdrawals cannot overspend.
    account = db.scalar(select(CashAccount).where(
        CashAccount.id == payload.account_id,
        CashAccount.company_id == company_id,
        CashAccount.is_active.is_(True),
    ).with_for_update())
    if account is None:
        raise HTTPException(status_code=404, detail="Cash account not found")
    replay = replay_if_present()
    if replay is not None:
        return replay

    currency = payload.currency_code.upper()
    if currency != account.currency_code:
        raise HTTPException(status_code=422, detail="Transaction currency must match the account currency")
    balance_row = db.execute(_balance_query(company_id).where(CashAccount.id == account.id)).first()
    balance = int(balance_row[1]) if balance_row else 0
    if payload.direction == "out" and payload.amount_minor > balance:
        raise HTTPException(status_code=409, detail="Insufficient account balance")
    resulting_balance = balance + (payload.amount_minor if payload.direction == "in" else -payload.amount_minor)
    transaction = CashTransaction(
        id=payload.id or uuid.uuid4(),
        company_id=company_id, branch_id=account.branch_id, account_id=account.id,
        direction=payload.direction, category=payload.category.strip(),
        amount_minor=payload.amount_minor, currency_code=currency,
        reference=payload.reference, notes=payload.notes, created_by=user.id,
    )
    db.add(transaction)
    db.flush()

    # Keep every manual cash movement in the double-entry ledger. The
    # clearing account deliberately holds unclassified movements until
    # reconciliation assigns the proper receivable, income, payable or expense.
    chart = ensure_default_chart(db, company_id)
    cash_account = chart["SYS-CASH"] if account.account_type == "cash" else chart["SYS-BANK"]
    clearing_account = chart["SYS-CASH-CLEARING"]
    if payload.direction == "in":
        journal_lines = [
            (cash_account, payload.amount_minor, 0),
            (clearing_account, 0, payload.amount_minor),
        ]
    else:
        journal_lines = [
            (clearing_account, payload.amount_minor, 0),
            (cash_account, 0, payload.amount_minor),
        ]
    post_system_journal(
        db,
        company_id=company_id,
        user_id=user.id,
        entry_number=f"SYS-CASH-MOVE-{transaction.id.hex}",
        description=f"Cash movement — {transaction.category}",
        reference=str(transaction.id),
        lines=journal_lines,
    )
    response = {
        "id": str(transaction.id), "account_id": str(account.id),
        "direction": transaction.direction, "amount_minor": transaction.amount_minor,
        "balance_minor": resulting_balance,
    }
    if idempotency_key is not None:
        db.add(IdempotencyRecord(
            company_id=company_id, user_id=user.id, endpoint=endpoint,
            key=idempotency_key, request_hash=request_hash, response_json=response,
        ))
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        replay = replay_if_present()
        if replay is not None:
            return replay
        raise HTTPException(status_code=409, detail="Cash transaction conflicts with an existing operation") from None
    return response


@router.post("/companies/{company_id}/cash/transactions/{transaction_id}/reconcile", status_code=status.HTTP_201_CREATED)
def reconcile_bank_transaction(
    company_id: uuid.UUID,
    transaction_id: uuid.UUID,
    payload: CashReconciliationCreate,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    require_company_membership(company_id, user, db, {"owner", "admin", "accountant"})
    transaction = db.scalar(
        select(CashTransaction).where(
            CashTransaction.id == transaction_id,
            CashTransaction.company_id == company_id,
        ).with_for_update()
    )
    if transaction is None:
        raise HTTPException(status_code=404, detail="Cash transaction not found")
    if transaction.reconciled_at is not None:
        raise HTTPException(status_code=409, detail="Cash transaction has already been reconciled")

    cash_account = db.scalar(select(CashAccount).where(
        CashAccount.id == transaction.account_id,
        CashAccount.company_id == company_id,
    ))
    if cash_account is None or cash_account.account_type != "bank":
        raise HTTPException(status_code=422, detail="Only bank-account transactions can be reconciled")

    target = db.scalar(select(LedgerAccount).where(
        LedgerAccount.id == payload.target_account_id,
        LedgerAccount.company_id == company_id,
        LedgerAccount.is_active.is_(True),
    ))
    if target is None:
        raise HTTPException(status_code=422, detail="Target ledger account must be active and belong to this company")
    if target.code in {"SYS-CASH", "SYS-BANK", "SYS-CASH-CLEARING"}:
        raise HTTPException(status_code=422, detail="Choose a non-cash ledger account for reconciliation")

    chart = ensure_default_chart(db, company_id)
    clearing = chart["SYS-CASH-CLEARING"]
    if transaction.direction == "in":
        lines = [(clearing, transaction.amount_minor, 0), (target, 0, transaction.amount_minor)]
    else:
        lines = [(target, transaction.amount_minor, 0), (clearing, 0, transaction.amount_minor)]
    entry = post_system_journal(
        db, company_id=company_id, user_id=user.id,
        entry_number=f"SYS-BANK-RECON-{transaction.id.hex}",
        description=f"Bank reconciliation — {payload.reason.strip()}",
        reference=str(transaction.id), lines=lines,
    )
    transaction.reconciled_at = datetime.now(timezone.utc)
    transaction.reconciled_by = user.id
    transaction.reconciliation_entry_id = entry.id
    db.commit()
    return {
        "transaction_id": str(transaction.id),
        "reconciled_at": transaction.reconciled_at.isoformat(),
        "journal_entry_id": str(entry.id),
        "target_account_id": str(target.id),
        "amount_minor": transaction.amount_minor,
    }
