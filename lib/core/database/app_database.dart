import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class AppDatabase {
  AppDatabase._();

  static final AppDatabase instance = AppDatabase._();
  static const int schemaVersion = 10;
  Database? _database;

  Future<Database> get database async {
    final current = _database;
    if (current != null) return current;
    final root = await getDatabasesPath();
    final db = await openDatabase(
      p.join(root, 'smart_shop_manager.db'),
      version: schemaVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
        await db.execute('PRAGMA journal_mode = WAL');
      },
      onCreate: (db, version) async {
        await _createSchema(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _createStockTransferSchema(db);
        if (oldVersion < 3) await _createContactSchema(db);
        if (oldVersion < 4) await _createPurchaseSchema(db);
        if (oldVersion < 5) await _createFinanceSchema(db);
        if (oldVersion < 6) await _upgradeSyncOutbox(db);
        if (oldVersion < 7) await _createSyncOutboxDefaultsTrigger(db);
        if (oldVersion < 8) await _createExpenseSchema(db);
        if (oldVersion < 9) await _createApiResponseCacheSchema(db);
        if (oldVersion < 10) {
          await db.execute("ALTER TABLE companies ADD COLUMN organization_type TEXT NOT NULL DEFAULT 'company'");
          await db.execute("ALTER TABLE companies ADD COLUMN business_activity TEXT NOT NULL DEFAULT 'general'");
        }
      },
    );
    _database = db;
    return db;
  }

  Future<void> close() async {
    await _database?.close();
    _database = null;
  }

  static const List<String> _stockTransferStatements = [
    '''CREATE TABLE stock_transfers (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id),
      source_branch_id TEXT NOT NULL REFERENCES branches(id),
      destination_branch_id TEXT NOT NULL REFERENCES branches(id),
      source_warehouse_id TEXT NOT NULL REFERENCES warehouses(id),
      destination_warehouse_id TEXT NOT NULL REFERENCES warehouses(id),
      status TEXT NOT NULL,
      notes TEXT,
      created_at TEXT NOT NULL,
      approved_at TEXT,
      dispatched_at TEXT,
      completed_at TEXT,
      created_by TEXT,
      CHECK(source_branch_id <> destination_branch_id)
    )''',
    '''CREATE TABLE stock_transfer_lines (
      id TEXT PRIMARY KEY,
      transfer_id TEXT NOT NULL REFERENCES stock_transfers(id) ON DELETE CASCADE,
      product_id TEXT NOT NULL REFERENCES products(id),
      quantity_sent INTEGER NOT NULL CHECK(quantity_sent > 0),
      quantity_received INTEGER NOT NULL DEFAULT 0
        CHECK(quantity_received >= 0 AND quantity_received <= quantity_sent)
    )''',
    '''CREATE TABLE stock_transfer_events (
      id TEXT PRIMARY KEY,
      transfer_id TEXT NOT NULL REFERENCES stock_transfers(id) ON DELETE CASCADE,
      previous_status TEXT,
      next_status TEXT NOT NULL,
      note TEXT,
      created_at TEXT NOT NULL,
      created_by TEXT
    )''',
    'CREATE INDEX idx_stock_transfers_company_status ON stock_transfers(company_id, status)',
    'CREATE INDEX idx_stock_transfer_lines_transfer ON stock_transfer_lines(transfer_id)',
    'CREATE INDEX idx_stock_transfer_events_transfer ON stock_transfer_events(transfer_id, created_at)',
  ];

  Future<void> _createStockTransferSchema(DatabaseExecutor db) async {
    for (final statement in _stockTransferStatements) {
      await db.execute(statement);
    }
  }

  static const List<String> _contactStatements = [
    '''CREATE TABLE customers (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id),
      name TEXT NOT NULL,
      phone TEXT,
      email TEXT,
      address TEXT,
      tax_number TEXT,
      notes TEXT,
      created_at TEXT NOT NULL,
      is_active INTEGER NOT NULL DEFAULT 1
    )''',
    '''CREATE TABLE suppliers (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id),
      name TEXT NOT NULL,
      phone TEXT,
      email TEXT,
      address TEXT,
      tax_number TEXT,
      notes TEXT,
      created_at TEXT NOT NULL,
      is_active INTEGER NOT NULL DEFAULT 1
    )''',
    'CREATE INDEX idx_customers_company_name ON customers(company_id, name COLLATE NOCASE)',
    'CREATE INDEX idx_suppliers_company_name ON suppliers(company_id, name COLLATE NOCASE)',
  ];

  Future<void> _createContactSchema(DatabaseExecutor db) async {
    for (final statement in _contactStatements) {
      await db.execute(statement);
    }
  }
  static const List<String> _financeStatements = [
    '''CREATE TABLE cash_accounts (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id),
      branch_id TEXT NOT NULL REFERENCES branches(id),
      name TEXT NOT NULL,
      account_type TEXT NOT NULL CHECK(account_type IN ('cash', 'bank')),
      currency_code TEXT NOT NULL,
      opening_balance_minor INTEGER NOT NULL DEFAULT 0,
      is_active INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL,
      UNIQUE(company_id, name, branch_id)
    )''',
    '''CREATE TABLE cash_transactions (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id),
      branch_id TEXT NOT NULL REFERENCES branches(id),
      account_id TEXT NOT NULL REFERENCES cash_accounts(id),
      direction TEXT NOT NULL CHECK(direction IN ('in', 'out')),
      category TEXT NOT NULL,
      amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
      currency_code TEXT NOT NULL,
      reference TEXT,
      notes TEXT,
      occurred_at TEXT NOT NULL,
      created_at TEXT NOT NULL
    )''',
    'CREATE INDEX idx_cash_accounts_company_branch ON cash_accounts(company_id, branch_id, is_active)',
    'CREATE INDEX idx_cash_transactions_company_date ON cash_transactions(company_id, occurred_at)',
    'CREATE INDEX idx_cash_transactions_account_date ON cash_transactions(account_id, occurred_at)',
  ];

  Future<void> _createFinanceSchema(DatabaseExecutor db) async {
    for (final statement in _financeStatements) {
      await db.execute(statement);
    }
  }

  static const List<String> _purchaseStatements = [
    '''CREATE TABLE purchase_orders (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL REFERENCES companies(id),
      branch_id TEXT NOT NULL REFERENCES branches(id),
      warehouse_id TEXT NOT NULL REFERENCES warehouses(id),
      supplier_id TEXT NOT NULL REFERENCES suppliers(id),
      order_number TEXT NOT NULL,
      status TEXT NOT NULL CHECK(status IN ('ordered', 'partially_received', 'received', 'cancelled')),
      currency_code TEXT NOT NULL,
      subtotal_minor INTEGER NOT NULL CHECK(subtotal_minor >= 0),
      notes TEXT,
      created_at TEXT NOT NULL,
      created_by TEXT,
      UNIQUE(company_id, order_number)
    )''',
    '''CREATE TABLE purchase_order_lines (
      id TEXT PRIMARY KEY,
      purchase_order_id TEXT NOT NULL REFERENCES purchase_orders(id) ON DELETE CASCADE,
      product_id TEXT NOT NULL REFERENCES products(id),
      quantity_ordered INTEGER NOT NULL CHECK(quantity_ordered > 0),
      quantity_received INTEGER NOT NULL DEFAULT 0
        CHECK(quantity_received >= 0 AND quantity_received <= quantity_ordered),
      unit_cost_minor INTEGER NOT NULL CHECK(unit_cost_minor >= 0),
      UNIQUE(purchase_order_id, product_id)
    )''',
    '''CREATE TABLE purchase_order_events (
      id TEXT PRIMARY KEY,
      purchase_order_id TEXT NOT NULL REFERENCES purchase_orders(id) ON DELETE CASCADE,
      previous_status TEXT,
      next_status TEXT NOT NULL,
      note TEXT,
      created_at TEXT NOT NULL,
      created_by TEXT
    )''',
    'CREATE INDEX idx_purchase_orders_company_status ON purchase_orders(company_id, status, created_at)',
    'CREATE INDEX idx_purchase_lines_order ON purchase_order_lines(purchase_order_id)',
    'CREATE INDEX idx_purchase_events_order ON purchase_order_events(purchase_order_id, created_at)',
  ];

  Future<void> _createPurchaseSchema(DatabaseExecutor db) async {
    for (final statement in _purchaseStatements) {
      await db.execute(statement);
    }
  }
  static const List<String> _expenseStatements = [
    '''CREATE TABLE operating_expenses_local (
      id TEXT PRIMARY KEY,
      company_id TEXT NOT NULL,
      branch_id TEXT,
      category TEXT NOT NULL,
      description TEXT NOT NULL,
      amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
      payment_method TEXT NOT NULL CHECK(payment_method IN ('cash', 'card', 'bank_transfer', 'other')),
      created_at TEXT NOT NULL,
      sync_state TEXT NOT NULL DEFAULT 'pending'
    )''',
    'CREATE INDEX idx_local_expenses_company_date ON operating_expenses_local(company_id, created_at)',
  ];

  Future<void> _createExpenseSchema(DatabaseExecutor db) async {
    for (final statement in _expenseStatements) {
      await db.execute(statement);
    }
  }

  Future<void> _createApiResponseCacheSchema(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE api_response_cache (
        cache_key TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        fetched_at TEXT NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX idx_api_response_cache_company ON api_response_cache(company_id)');
  }

  Future<void> _upgradeSyncOutbox(DatabaseExecutor db) async {
    await db.execute("ALTER TABLE sync_outbox ADD COLUMN state TEXT NOT NULL DEFAULT 'pending'");
    await db.execute('ALTER TABLE sync_outbox ADD COLUMN idempotency_key TEXT');
    await db.execute('ALTER TABLE sync_outbox ADD COLUMN next_attempt_at TEXT');
    await db.execute('ALTER TABLE sync_outbox ADD COLUMN updated_at TEXT');
    // Existing queued rows predate idempotency metadata. Backfill a stable key
    // from their immutable local operation ID before the worker can claim them.
    await db.execute('UPDATE sync_outbox SET idempotency_key = id WHERE idempotency_key IS NULL');
    await db.execute('UPDATE sync_outbox SET updated_at = created_at WHERE updated_at IS NULL');
    await db.execute('CREATE UNIQUE INDEX idx_sync_outbox_idempotency ON sync_outbox(idempotency_key)');
    await db.execute('CREATE INDEX idx_sync_outbox_state_retry ON sync_outbox(state, next_attempt_at, created_at)');
  }

  Future<void> _createSyncOutboxDefaultsTrigger(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_sync_outbox_defaults
      AFTER INSERT ON sync_outbox
      FOR EACH ROW
      WHEN NEW.idempotency_key IS NULL OR NEW.updated_at IS NULL
      BEGIN
        UPDATE sync_outbox
        SET idempotency_key = COALESCE(NEW.idempotency_key, NEW.id),
            updated_at = COALESCE(NEW.updated_at, NEW.created_at),
            state = COALESCE(NEW.state, 'pending'),
            attempt_count = COALESCE(NEW.attempt_count, 0)
        WHERE id = NEW.id;
      END
    ''');
  }

  Future<void> _createSchema(Database db) async {
    final statements = <String>[
      '''CREATE TABLE companies (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        base_currency TEXT NOT NULL DEFAULT 'USD',
        organization_type TEXT NOT NULL DEFAULT 'company',
        business_activity TEXT NOT NULL DEFAULT 'general',
        created_at TEXT NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 1
      )''',
      '''CREATE TABLE branches (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL REFERENCES companies(id),
        name TEXT NOT NULL,
        code TEXT NOT NULL,
        created_at TEXT NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 1,
        UNIQUE(company_id, code)
      )''',
      '''CREATE TABLE app_users (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL REFERENCES companies(id),
        display_name TEXT NOT NULL,
        email TEXT,
        role_code TEXT NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 1
      )''',
      '''CREATE TABLE products (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL REFERENCES companies(id),
        sku TEXT NOT NULL,
        name TEXT NOT NULL,
        barcode TEXT,
        unit_price_minor INTEGER NOT NULL DEFAULT 0,
        cost_price_minor INTEGER NOT NULL DEFAULT 0,
        track_serial INTEGER NOT NULL DEFAULT 0,
        is_active INTEGER NOT NULL DEFAULT 1,
        UNIQUE(company_id, sku)
      )''',
      '''CREATE TABLE warehouses (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL REFERENCES companies(id),
        branch_id TEXT NOT NULL REFERENCES branches(id),
        name TEXT NOT NULL,
        code TEXT NOT NULL,
        UNIQUE(branch_id, code)
      )''',
      '''CREATE TABLE stock_movements (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL REFERENCES companies(id),
        branch_id TEXT NOT NULL REFERENCES branches(id),
        warehouse_id TEXT NOT NULL REFERENCES warehouses(id),
        product_id TEXT NOT NULL REFERENCES products(id),
        quantity_delta INTEGER NOT NULL,
        movement_type TEXT NOT NULL,
        reference_id TEXT,
        occurred_at TEXT NOT NULL,
        created_by TEXT
      )''',
      '''CREATE TABLE sales (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL REFERENCES companies(id),
        branch_id TEXT NOT NULL REFERENCES branches(id),
        invoice_number TEXT NOT NULL,
        status TEXT NOT NULL,
        subtotal_minor INTEGER NOT NULL,
        discount_minor INTEGER NOT NULL DEFAULT 0,
        total_minor INTEGER NOT NULL,
        paid_minor INTEGER NOT NULL DEFAULT 0,
        currency_code TEXT NOT NULL,
        created_at TEXT NOT NULL,
        UNIQUE(company_id, invoice_number)
      )''',
      '''CREATE TABLE sale_lines (
        id TEXT PRIMARY KEY,
        sale_id TEXT NOT NULL REFERENCES sales(id),
        product_id TEXT NOT NULL REFERENCES products(id),
        quantity INTEGER NOT NULL CHECK(quantity > 0),
        unit_price_minor INTEGER NOT NULL,
        line_total_minor INTEGER NOT NULL
      )''',
      '''CREATE TABLE repair_orders (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL REFERENCES companies(id),
        intake_branch_id TEXT NOT NULL REFERENCES branches(id),
        ticket_number TEXT NOT NULL,
        customer_name TEXT NOT NULL,
        customer_phone TEXT,
        device_description TEXT NOT NULL,
        reported_issue TEXT NOT NULL,
        status TEXT NOT NULL,
        estimated_cost_minor INTEGER,
        approved_at TEXT,
        created_at TEXT NOT NULL,
        UNIQUE(company_id, ticket_number)
      )''',
      '''CREATE TABLE repair_events (
        id TEXT PRIMARY KEY,
        repair_order_id TEXT NOT NULL REFERENCES repair_orders(id),
        previous_status TEXT,
        next_status TEXT NOT NULL,
        note TEXT,
        created_by TEXT,
        created_at TEXT NOT NULL
      )''',
      '''CREATE TABLE sync_outbox (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        operation TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        attempt_count INTEGER NOT NULL DEFAULT 0,
        last_error TEXT,
        synced_at TEXT,
        state TEXT NOT NULL DEFAULT 'pending',
        idempotency_key TEXT UNIQUE,
        next_attempt_at TEXT,
        updated_at TEXT
      )''',
      '''CREATE TABLE file_attachments (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL REFERENCES companies(id),
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        local_path TEXT NOT NULL,
        drive_file_id TEXT,
        mime_type TEXT,
        created_at TEXT NOT NULL,
        sync_state TEXT NOT NULL DEFAULT 'pending'
      )''',
      ..._stockTransferStatements,
      ..._contactStatements,
      ..._purchaseStatements,
      ..._financeStatements,
      ..._expenseStatements,
      '''CREATE TABLE api_response_cache (
        cache_key TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        fetched_at TEXT NOT NULL
      )''',
      'CREATE INDEX idx_api_response_cache_company ON api_response_cache(company_id)',
      'CREATE INDEX idx_products_company ON products(company_id, is_active)',
      'CREATE INDEX idx_stock_product_warehouse ON stock_movements(product_id, warehouse_id)',
      'CREATE INDEX idx_sales_branch_date ON sales(branch_id, created_at)',
      'CREATE INDEX idx_repairs_branch_status ON repair_orders(intake_branch_id, status)',
      'CREATE INDEX idx_sync_outbox_created ON sync_outbox(created_at)',
      'CREATE INDEX idx_sync_outbox_state_retry ON sync_outbox(state, next_attempt_at, created_at)',
      '''
      CREATE TRIGGER IF NOT EXISTS trg_sync_outbox_defaults
      AFTER INSERT ON sync_outbox
      FOR EACH ROW
      WHEN NEW.idempotency_key IS NULL OR NEW.updated_at IS NULL
      BEGIN
        UPDATE sync_outbox
        SET idempotency_key = COALESCE(NEW.idempotency_key, NEW.id),
            updated_at = COALESCE(NEW.updated_at, NEW.created_at),
            state = COALESCE(NEW.state, 'pending'),
            attempt_count = COALESCE(NEW.attempt_count, 0)
        WHERE id = NEW.id;
      END
      ''',
      'CREATE INDEX idx_attachments_entity ON file_attachments(entity_type, entity_id)',
    ];
    await db.transaction((txn) async {
      for (final statement in statements) {
        await txn.execute(statement);
      }
    });
  }
}
