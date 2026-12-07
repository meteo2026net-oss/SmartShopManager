import uuid
from datetime import date, datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field, field_validator, model_validator
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..accounting_service import ensure_accounting_period_open, ensure_default_chart
from ..database import get_db
from ..dependencies import get_current_user, require_company_membership
from ..ledger_models import AccountingPeriod, JournalEntry, JournalEntryLine, LedgerAccount
from ..models import Company, User

router = APIRouter(tags=["accounting"])


class LedgerAccountCreate(BaseModel):
    code: str = Field(min_length=1, max_length=24, pattern="^[A-Za-z0-9._-]+$")
    name: str = Field(min_length=2, max_length=160)
    account_type: str = Field(pattern="^(asset|liability|equity|revenue|expense)$")

    @field_validator("code", "name", mode="before")
    @classmethod
    def trim_required_text(cls, value):
        if isinstance(value, str):
            value = value.strip()
        return value


class JournalLineInput(BaseModel):
    account_id: uuid.UUID
    debit_minor: int = Field(default=0, ge=0, le=1000000000000)
    credit_minor: int = Field(default=0, ge=0, le=1000000000000)
    description: str | None = Field(default=None, max_length=240)

    @model_validator(mode="after")
    def exactly_one_side(self):
        if (self.debit_minor > 0) == (self.credit_minor > 0):
            raise ValueError("Each journal line must contain either a debit or a credit")
        return self


class JournalReverseInput(BaseModel):
    reversal_entry_number: str = Field(min_length=1, max_length=80)
    reason: str = Field(min_length=3, max_length=500)

    @field_validator("reversal_entry_number", "reason", mode="before")
    @classmethod
    def trim_required_text(cls, value):
        if isinstance(value, str):
            value = value.strip()
        return value


class AccountingPeriodClose(BaseModel):
    starts_on: date
    ends_on: date
    reason: str = Field(min_length=3, max_length=500)

    @field_validator("reason", mode="before")
    @classmethod
    def trim_reason(cls, value):
        return value.strip() if isinstance(value, str) else value

    @model_validator(mode="after")
    def valid_range(self):
        if self.starts_on > self.ends_on:
            raise ValueError("Period start must not be after its end")
        if self.ends_on > datetime.now(timezone.utc).date():
            raise ValueError("Future accounting periods cannot be closed")
        return self


class JournalEntryCreate(BaseModel):
    entry_number: str = Field(min_length=1, max_length=80)
    description: str = Field(min_length=2, max_length=500)
    reference: str | None = Field(default=None, max_length=120)
    lines: list[JournalLineInput] = Field(min_length=2, max_length=100)

    @field_validator("entry_number", "description", "reference", mode="before")
    @classmethod
    def trim_text(cls, value):
        if isinstance(value, str):
            value = value.strip()
            return value or None
        return value

    @model_validator(mode="after")
    def balanced_entry(self):
        debit = sum(line.debit_minor for line in self.lines)
        credit = sum(line.credit_minor for line in self.lines)
        if debit <= 0 or debit != credit:
            raise ValueError("Journal entry debits and credits must be equal and greater than zero")
        return self


@router.get("/companies/{company_id}/accounting/accounts")
def list_ledger_accounts(company_id: uuid.UUID, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    ensure_default_chart(db, company_id)
    db.commit()
    rows = db.scalars(
        select(LedgerAccount).where(LedgerAccount.company_id == company_id)
        .order_by(LedgerAccount.code)
    ).all()
    return [{
        "id": str(row.id), "code": row.code, "name": row.name,
        "account_type": row.account_type, "is_active": row.is_active,
    } for row in rows]


@router.post("/companies/{company_id}/accounting/accounts", status_code=status.HTTP_201_CREATED)
def create_ledger_account(company_id: uuid.UUID, payload: LedgerAccountCreate,
                          user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db, {"owner", "admin", "accountant"})
    account = LedgerAccount(
        company_id=company_id, code=payload.code.strip().upper(),
        name=payload.name.strip(), account_type=payload.account_type,
    )
    db.add(account)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Account code already exists in this company") from None
    db.refresh(account)
    return {"id": str(account.id), "code": account.code, "name": account.name, "account_type": account.account_type}


@router.get("/companies/{company_id}/accounting/journal")
def list_journal_entries(company_id: uuid.UUID, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    rows = db.scalars(
        select(JournalEntry).where(JournalEntry.company_id == company_id)
        .order_by(JournalEntry.posted_at.desc(), JournalEntry.id.desc()).limit(250)
    ).all()
    reversed_ids = set(db.scalars(
        select(JournalEntry.reversal_of_id).where(
            JournalEntry.company_id == company_id,
            JournalEntry.reversal_of_id.is_not(None),
        )
    ).all())
    return [{
        "id": str(row.id), "entry_number": row.entry_number, "description": row.description,
        "reference": row.reference, "status": row.status,
        "reversal_of_id": str(row.reversal_of_id) if row.reversal_of_id else None,
        "is_reversed": row.id in reversed_ids,
        "total_debit_minor": row.total_debit_minor, "total_credit_minor": row.total_credit_minor,
        "posted_at": row.posted_at.isoformat(),
    } for row in rows]


@router.post("/companies/{company_id}/accounting/journal", status_code=status.HTTP_201_CREATED)
def post_journal_entry(company_id: uuid.UUID, payload: JournalEntryCreate,
                       user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db, {"owner", "admin", "accountant"})
    company = db.scalar(select(Company).where(Company.id == company_id, Company.is_active.is_(True)).with_for_update())
    if company is None:
        raise HTTPException(status_code=404, detail="Company not found")
    posting_day = datetime.now(timezone.utc).date()
    closed_period = db.scalar(select(AccountingPeriod.id).where(
        AccountingPeriod.company_id == company_id,
        AccountingPeriod.status == "closed",
        AccountingPeriod.starts_on <= posting_day,
        AccountingPeriod.ends_on >= posting_day,
    ))
    if closed_period is not None:
        raise HTTPException(status_code=409, detail="Accounting period is closed")
    account_ids = {line.account_id for line in payload.lines}
    accounts = db.scalars(select(LedgerAccount).where(
        LedgerAccount.company_id == company_id,
        LedgerAccount.id.in_(account_ids),
        LedgerAccount.is_active.is_(True),
    )).all()
    if len(accounts) != len(account_ids):
        raise HTTPException(status_code=422, detail="Every journal account must be active and belong to this company")

    total_debit = sum(line.debit_minor for line in payload.lines)
    total_credit = sum(line.credit_minor for line in payload.lines)
    entry = JournalEntry(
        company_id=company_id, entry_number=payload.entry_number.strip(),
        description=payload.description.strip(), reference=payload.reference,
        status="posted", total_debit_minor=total_debit, total_credit_minor=total_credit,
        posted_by=user.id,
    )
    db.add(entry)
    try:
        db.flush()
        for line in payload.lines:
            db.add(JournalEntryLine(
                entry_id=entry.id, company_id=company_id, account_id=line.account_id,
                description=line.description, debit_minor=line.debit_minor,
                credit_minor=line.credit_minor,
            ))
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Journal entry number already exists or a referenced record changed") from None
    db.refresh(entry)
    return {"id": str(entry.id), "entry_number": entry.entry_number, "status": entry.status,
            "total_debit_minor": total_debit, "total_credit_minor": total_credit}



@router.get("/companies/{company_id}/accounting/journal/{entry_id}")
def get_journal_entry(company_id: uuid.UUID, entry_id: uuid.UUID,
                      user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    entry = db.scalar(select(JournalEntry).where(
        JournalEntry.id == entry_id, JournalEntry.company_id == company_id,
    ))
    if entry is None:
        raise HTTPException(status_code=404, detail="Journal entry not found")
    lines = db.execute(
        select(JournalEntryLine, LedgerAccount)
        .join(LedgerAccount, LedgerAccount.id == JournalEntryLine.account_id)
        .where(
            JournalEntryLine.entry_id == entry.id,
            JournalEntryLine.company_id == company_id,
            LedgerAccount.company_id == company_id,
        )
        .order_by(LedgerAccount.code, JournalEntryLine.id)
    ).all()
    return {
        "id": str(entry.id),
        "entry_number": entry.entry_number,
        "description": entry.description,
        "reference": entry.reference,
        "status": entry.status,
        "reversal_of_id": str(entry.reversal_of_id) if entry.reversal_of_id else None,
        "total_debit_minor": entry.total_debit_minor,
        "total_credit_minor": entry.total_credit_minor,
        "posted_at": entry.posted_at.isoformat(),
        "lines": [{
            "account_id": str(line.account_id),
            "account_code": account.code,
            "account_name": account.name,
            "description": line.description,
            "debit_minor": line.debit_minor,
            "credit_minor": line.credit_minor,
        } for line, account in lines],
    }


@router.get("/companies/{company_id}/accounting/trial-balance")
def trial_balance(company_id: uuid.UUID, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    debit_total = func.coalesce(func.sum(JournalEntryLine.debit_minor), 0)
    credit_total = func.coalesce(func.sum(JournalEntryLine.credit_minor), 0)
    rows = db.execute(
        select(LedgerAccount, debit_total, credit_total)
        .outerjoin(JournalEntryLine, JournalEntryLine.account_id == LedgerAccount.id)
        .where(LedgerAccount.company_id == company_id, LedgerAccount.is_active.is_(True))
        .group_by(LedgerAccount.id)
        .order_by(LedgerAccount.code)
    ).all()
    accounts = [{
        "account_id": str(account.id), "code": account.code, "name": account.name,
        "account_type": account.account_type, "debit_minor": int(debit),
        "credit_minor": int(credit), "net_debit_minor": int(debit) - int(credit),
    } for account, debit, credit in rows]
    return {
        "accounts": accounts,
        "total_debit_minor": sum(row["debit_minor"] for row in accounts),
        "total_credit_minor": sum(row["credit_minor"] for row in accounts),
        "is_balanced": sum(row["debit_minor"] for row in accounts) == sum(row["credit_minor"] for row in accounts),
    }


@router.post("/companies/{company_id}/accounting/journal/{entry_id}/reverse", status_code=status.HTTP_201_CREATED)
def reverse_journal_entry(company_id: uuid.UUID, entry_id: uuid.UUID, payload: JournalReverseInput,
                          user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db, {"owner", "admin", "accountant"})
    ensure_accounting_period_open(db, company_id)
    original = db.scalar(select(JournalEntry).where(
        JournalEntry.id == entry_id, JournalEntry.company_id == company_id,
        JournalEntry.status == "posted",
    ).with_for_update())
    if original is None:
        raise HTTPException(status_code=404, detail="Posted journal entry not found")
    existing = db.scalar(select(JournalEntry.id).where(JournalEntry.reversal_of_id == original.id))
    if existing is not None:
        raise HTTPException(status_code=409, detail="Journal entry has already been reversed")
    original_lines = db.scalars(
        select(JournalEntryLine).where(
            JournalEntryLine.entry_id == original.id,
            JournalEntryLine.company_id == company_id,
        ).order_by(JournalEntryLine.id)
    ).all()
    reversal = JournalEntry(
        company_id=company_id,
        entry_number=payload.reversal_entry_number.strip(),
        description=f"Reversal of {original.entry_number}: {payload.reason.strip()}",
        reference=original.entry_number,
        reversal_of_id=original.id,
        status="posted",
        total_debit_minor=original.total_credit_minor,
        total_credit_minor=original.total_debit_minor,
        posted_by=user.id,
    )
    db.add(reversal)
    try:
        db.flush()
        for line in original_lines:
            db.add(JournalEntryLine(
                entry_id=reversal.id,
                company_id=company_id,
                account_id=line.account_id,
                description=f"Reversal: {line.description}" if line.description else "Reversal",
                debit_minor=line.credit_minor,
                credit_minor=line.debit_minor,
            ))
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Reversal already exists or reversal entry number is already used") from None
    db.refresh(reversal)
    return {
        "id": str(reversal.id),
        "entry_number": reversal.entry_number,
        "reversal_of_id": str(original.id),
        "status": reversal.status,
        "total_debit_minor": reversal.total_debit_minor,
        "total_credit_minor": reversal.total_credit_minor,
    }


@router.get("/companies/{company_id}/accounting/periods")
def list_accounting_periods(company_id: uuid.UUID,
                            user: User = Depends(get_current_user),
                            db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db)
    rows = db.scalars(
        select(AccountingPeriod).where(AccountingPeriod.company_id == company_id)
        .order_by(AccountingPeriod.starts_on.desc(), AccountingPeriod.ends_on.desc())
        .limit(100)
    ).all()
    return {"items": [{
        "id": str(row.id),
        "starts_on": row.starts_on.isoformat(),
        "ends_on": row.ends_on.isoformat(),
        "status": row.status,
        "reason": row.reason,
        "closed_at": row.closed_at.isoformat(),
    } for row in rows]}


@router.post("/companies/{company_id}/accounting/periods/close", status_code=status.HTTP_201_CREATED)
def close_accounting_period(company_id: uuid.UUID, payload: AccountingPeriodClose,
                            user: User = Depends(get_current_user),
                            db: Session = Depends(get_db)):
    require_company_membership(company_id, user, db, {"owner", "admin", "accountant"})
    company = db.scalar(
        select(Company).where(Company.id == company_id, Company.is_active.is_(True))
        .with_for_update()
    )
    if company is None:
        raise HTTPException(status_code=404, detail="Company not found")
    overlap = db.scalar(select(AccountingPeriod.id).where(
        AccountingPeriod.company_id == company_id,
        AccountingPeriod.status == "closed",
        AccountingPeriod.starts_on <= payload.ends_on,
        AccountingPeriod.ends_on >= payload.starts_on,
    ))
    if overlap is not None:
        raise HTTPException(status_code=409, detail="Accounting period overlaps an already closed period")
    debit = db.scalar(
        select(func.coalesce(func.sum(JournalEntry.total_debit_minor), 0)).where(
            JournalEntry.company_id == company_id,
            JournalEntry.status == "posted",
            JournalEntry.posted_at >= datetime.combine(payload.starts_on, datetime.min.time(), tzinfo=timezone.utc),
            JournalEntry.posted_at < datetime.combine(payload.ends_on.fromordinal(payload.ends_on.toordinal() + 1), datetime.min.time(), tzinfo=timezone.utc),
        )
    )
    credit = db.scalar(
        select(func.coalesce(func.sum(JournalEntry.total_credit_minor), 0)).where(
            JournalEntry.company_id == company_id,
            JournalEntry.status == "posted",
            JournalEntry.posted_at >= datetime.combine(payload.starts_on, datetime.min.time(), tzinfo=timezone.utc),
            JournalEntry.posted_at < datetime.combine(payload.ends_on.fromordinal(payload.ends_on.toordinal() + 1), datetime.min.time(), tzinfo=timezone.utc),
        )
    )
    if debit != credit:
        raise HTTPException(status_code=409, detail="Accounting period is not balanced")
    period = AccountingPeriod(
        company_id=company_id,
        starts_on=payload.starts_on,
        ends_on=payload.ends_on,
        reason=payload.reason,
        status="closed",
        closed_by=user.id,
    )
    db.add(period)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Accounting period is already closed") from None
    db.refresh(period)
    return {
        "id": str(period.id),
        "starts_on": period.starts_on.isoformat(),
        "ends_on": period.ends_on.isoformat(),
        "status": period.status,
        "reason": period.reason,
        "closed_at": period.closed_at.isoformat(),
    }
