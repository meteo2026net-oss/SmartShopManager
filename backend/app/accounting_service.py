import uuid

from sqlalchemy import select
from sqlalchemy.orm import Session

from .ledger_models import JournalEntry, JournalEntryLine, LedgerAccount


DEFAULT_CHART = {
    "SYS-CASH": ("Cash on hand", "asset"),
    "SYS-BANK": ("Bank", "asset"),
    "SYS-AR": ("Accounts receivable", "asset"),
    "SYS-INVENTORY": ("Inventory", "asset"),
    "SYS-AP": ("Accounts payable", "liability"),
    "SYS-CASH-CLEARING": ("Unclassified cash movements — reconciliation required", "liability"),
    "SYS-EQUITY": ("Opening equity", "equity"),
    "SYS-SALES": ("Sales revenue", "revenue"),
    "SYS-SALES-RETURNS": ("Sales returns and allowances", "revenue"),
    "SYS-COGS": ("Cost of goods sold", "expense"),
    "SYS-EXPENSES": ("Operating expenses", "expense"),
}


def ensure_default_chart(db: Session, company_id: uuid.UUID) -> dict[str, LedgerAccount]:
    rows = db.scalars(select(LedgerAccount).where(
        LedgerAccount.company_id == company_id,
        LedgerAccount.code.in_(DEFAULT_CHART.keys()),
    )).all()
    accounts = {row.code: row for row in rows}
    for code, (name, account_type) in DEFAULT_CHART.items():
        if code not in accounts:
            account = LedgerAccount(
                company_id=company_id, code=code, name=name, account_type=account_type,
            )
            db.add(account)
            accounts[code] = account
    db.flush()
    return accounts


def post_system_journal(
    db: Session,
    *,
    company_id: uuid.UUID,
    user_id: uuid.UUID,
    entry_number: str,
    description: str,
    reference: str | None,
    lines: list[tuple[LedgerAccount, int, int]],
) -> JournalEntry | None:
    debit_total = sum(debit for _, debit, _ in lines)
    credit_total = sum(credit for _, _, credit in lines)
    if debit_total == 0 and credit_total == 0:
        return None
    if debit_total <= 0 or debit_total != credit_total:
        raise ValueError("System journal must be balanced and non-zero")
    entry = JournalEntry(
        company_id=company_id,
        entry_number=entry_number,
        description=description,
        reference=reference,
        status="posted",
        total_debit_minor=debit_total,
        total_credit_minor=credit_total,
        posted_by=user_id,
    )
    db.add(entry)
    db.flush()
    for account, debit, credit in lines:
        if debit == 0 and credit == 0:
            continue
        db.add(JournalEntryLine(
            entry_id=entry.id,
            company_id=company_id,
            account_id=account.id,
            debit_minor=debit,
            credit_minor=credit,
        ))
    return entry
