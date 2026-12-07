## PostgreSQL backup and restore operations

Run these scripts from `backend/` on the host where the Compose stack is running:

```bash
bash scripts/backup_postgres.sh
```

The script creates a custom-format PostgreSQL dump, validates that PostgreSQL can list its archive contents, writes a SHA-256 checksum, and restricts local file permissions. Set `BACKUP_DIR` to a mounted encrypted volume if available. Copy backups off-host to a separately protected storage location; this script does not upload or encrypt backups and does not schedule itself.

Restore is destructive and must be performed only during a maintenance window after stopping application writes and verifying the target environment:

```bash
sha256sum --check backups/smartshop-YYYYMMDDTHHMMSSZ.dump.sha256
CONFIRM_RESTORE=YES bash scripts/restore_postgres.sh backups/smartshop-YYYYMMDDTHHMMSSZ.dump
```

The restore script requires the adjacent checksum and an explicit confirmation environment variable. It uses `pg_restore --single-transaction --clean --if-exists --exit-on-error`; restore statements run in one PostgreSQL transaction, so a failed restore is rolled back instead of leaving a partially restored schema. Existing database objects can be replaced when the transaction commits. Test recovery regularly on a separate disposable PostgreSQL instance before relying on these procedures. A successful command is not a substitute for validating application health, migration state, critical business records, and reconciliation totals.

For production, configure a scheduler and off-host encrypted retention in the hosting environment, alert on failed backups, and periodically perform documented recovery drills. Never commit dump files, credentials, or `.env` files to Git.
