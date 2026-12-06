import uuid

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy import case, func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..database import get_db
from ..dependencies import get_current_user, require_company_membership
from ..finance_models import CashAccount, CashTransaction
from ..models import Branch, User

router = APIRouter(tags=["cash management"])


class CashAccountCreate(BaseModel):
    branch_id: uuid.UUID
    name: str = Field(min_length=2, max_length=160)
    account_type: str = Field(pattern="^(cash|bank)$")
    currency_code: str = Field(min_length=3, max_length=3, pattern="^[A-Za-z]{3}$")
    opening_balance_minor: int = Field(default=0, ge=0, le=100000000000)


class CashTransactionCreate(BaseModel):
    account_id: uuid.UUID
    direction: str = Field(pattern="^(in|out)$")
    category: str = Field(min_length=2, max_length=80)
    amount_minor: int = Field(gt=0, le=100000000000)
    currency_code: str = Field(min_length=3, max_length=3, pattern="^[A-Za-z]{3}$")
    reference: str | None = Field(default=None, max_length=120)
    notes: str | None = Field(default=None, max_length=2000)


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
def create_cash_account(company_id: uuid.UUID, payload: CashAccountCreate,
                        user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "accountant"})
    branch = db.scalar(select(Branch).where(
        Branch.id == payload.branch_id, Branch.company_id == company_id, Branch.is_active.is_(True)
    ))
    if branch is None:
        raise HTTPException(status_code=404, detail="Branch not found")
    account = CashAccount(
        company_id=company_id, branch_id=branch.id, name=payload.name.strip(),
        account_type=payload.account_type, currency_code=payload.currency_code.upper(),
        opening_balance_minor=payload.opening_balance_minor, created_by=user.id,
    )
    db.add(account)
    try:
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        if "uq_cash_account_company_branch_name" in str(exc):
            raise HTTPException(status_code=409, detail="An account with this name already exists in the branch") from None
        raise
    db.refresh(account)
    return {"id": str(account.id), "name": account.name, "balance_minor": account.opening_balance_minor}


@router.get("/companies/{company_id}/cash/transactions")
def list_cash_transactions(company_id: uuid.UUID, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    rows = db.scalars(
        select(CashTransaction).where(CashTransaction.company_id == company_id)
        .order_by(CashTransaction.created_at.desc()).limit(500)
    ).all()
    return [{
        "id": str(row.id), "account_id": str(row.account_id), "branch_id": str(row.branch_id),
        "direction": row.direction, "category": row.category, "amount_minor": row.amount_minor,
        "currency_code": row.currency_code, "reference": row.reference, "notes": row.notes,
        "created_at": row.created_at.isoformat(),
    } for row in rows]


@router.post("/companies/{company_id}/cash/transactions", status_code=status.HTTP_201_CREATED)
def create_cash_transaction(company_id: uuid.UUID, payload: CashTransactionCreate,
                             user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db, {"owner", "admin", "manager", "accountant", "cashier"})
    account = db.scalar(select(CashAccount).where(
        CashAccount.id == payload.account_id,
        CashAccount.company_id == company_id,
        CashAccount.is_active.is_(True),
    ).with_for_update())
    if account is None:
        raise HTTPException(status_code=404, detail="Cash account not found")
    currency = payload.currency_code.upper()
    if currency != account.currency_code:
        raise HTTPException(status_code=422, detail="Transaction currency must match the account currency")
    balance_row = db.execute(_balance_query(company_id).where(CashAccount.id == account.id)).first()
    balance = int(balance_row[1]) if balance_row else 0
    if payload.direction == "out" and payload.amount_minor > balance:
        raise HTTPException(status_code=409, detail="Insufficient account balance")
    transaction = CashTransaction(
        company_id=company_id, branch_id=account.branch_id, account_id=account.id,
        direction=payload.direction, category=payload.category.strip(),
        amount_minor=payload.amount_minor, currency_code=currency,
        reference=payload.reference, notes=payload.notes, created_by=user.id,
    )
    db.add(transaction)
    db.commit()
    db.refresh(transaction)
    return {"id": str(transaction.id), "account_id": str(account.id),
            "direction": transaction.direction, "amount_minor": transaction.amount_minor,
            "balance_minor": balance + (transaction.amount_minor if payload.direction == "in" else -transaction.amount_minor)}
