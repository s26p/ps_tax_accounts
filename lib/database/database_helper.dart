import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../services/tax_calculator_service.dart';
import '../utils/financial_year.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._internal();

  static Database? _database;
  static Future<Database>? _databaseOpenFuture;
  static Future<void>? _lifecycleFuture;
  static int _placeholderSeq = 0;
  static Future<void> _remoteSyncChain = Future<void>.value();

  static Future<T> _runWithLifecycleLock<T>(Future<T> Function() action) async {
    while (_lifecycleFuture != null) {
      try {
        await _lifecycleFuture;
      } catch (_) {}
    }
    final completer = Completer<void>();
    _lifecycleFuture = completer.future;
    try {
      return await action();
    } finally {
      if (identical(_lifecycleFuture, completer.future)) {
        _lifecycleFuture = null;
      }
      completer.complete();
    }
  }

  static Future<T> _runRemoteSyncSerialized<T>(Future<T> Function() action) {
    final next = _remoteSyncChain.catchError((_) {}).then((_) => action());
    _remoteSyncChain = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  static double _safeDouble(dynamic value, [double fallback = 0.0]) {
    if (value == null) return fallback;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString().trim()) ?? fallback;
  }

  static int _safeInt(dynamic value, [int fallback = 0]) {
    if (value == null) return fallback;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString().trim()) ?? fallback;
  }

  static double _round2(double value) => (value * 100.0).roundToDouble() / 100.0;

  static String _nowUtcIso() => DateTime.now().toUtc().toIso8601String();

  static int _compareTimestamps(String a, String b) {
    final dtA = DateTime.tryParse(a.trim())?.toUtc();
    final dtB = DateTime.tryParse(b.trim())?.toUtc();
    if (dtA != null && dtB != null) {
      return dtA.compareTo(dtB);
    }
    return a.compareTo(b);
  }

  static String? _safeIsoString(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value.toUtc().toIso8601String();
    if (value is String) return value;
    try {
      final dynamic converted = (value as dynamic).toDate();
      if (converted is DateTime) return converted.toUtc().toIso8601String();
    } catch (_) {}
    return value.toString();
  }

  @visibleForTesting
  static String? testDatabaseDirectory;

  @visibleForTesting
  static Future<void> resetForTesting() async {
    _databaseOpenFuture = null;
    await _database?.close();
    _database = null;
  }

  DatabaseHelper._internal();

  // ============================================================
  // DATABASE GETTER
  // ============================================================

  Future<Database> get database async {
    while (_lifecycleFuture != null) {
      try {
        await _lifecycleFuture;
      } catch (_) {}
    }
    if (_database != null) {
      return _database!;
    }

    if (_databaseOpenFuture != null) {
      return await _databaseOpenFuture!;
    }

    final future = _openAndVerifyDatabase();
    _databaseOpenFuture = future;
    try {
      return await future;
    } finally {
      if (identical(_databaseOpenFuture, future)) {
        _databaseOpenFuture = null;
      }
    }
  }

  Future<Database> _openAndVerifyDatabase() async {
    if (_database != null) return _database!;

    final db = await _initDatabase();

    try {
      // Repair old / existing invoice_items table.
      await _repairInvoiceItemsTable(db);

      // Make sure permanent invoice sequence table exists.
      await _ensureInvoiceSequenceTable(db);

      // Ensure extended business fields & Vyapar/MyBillBook tables exist first
      // so cloud sync schema attaches cleanly to all tables.
      await _ensureExtendedBusinessColumns(db);

      // Install idempotent local cloud-sync metadata and queue.
      await _ensureCloudSyncSchema(db);

      _database = db;
      return db;
    } catch (_) {
      _database = null;
      await db.close();
      rethrow;
    }
  }

  // ============================================================
  // CLOUD SYNC FOUNDATION (VERSION 13)
  // ============================================================

  static const String _uuidSql =
      "lower(hex(randomblob(4))) || '-' || "
      "lower(hex(randomblob(2))) || '-4' || "
      "substr(lower(hex(randomblob(2))), 2) || '-' || "
      "substr('89ab', abs(random()) % 4 + 1, 1) || "
      "substr(lower(hex(randomblob(2))), 2) || '-' || "
      "lower(hex(randomblob(6)))";

  Future<void> _ensureCloudSyncSchema(Database db) async {
    const tableNames = <String>[
      'firm_profiles',
      'customers',
      'invoices',
      'invoice_items',
      'payments',
      'expenses',
      'catalog_items',
      'compliance_filings',
      'recurring_retainers',
      'client_documents',
      'cheque_pdc_entries',
      'advance_tax_challans',
      'staff_tasks',
      'client_credentials',
      'tax_notices',
      'purchase_bills',
      'fixed_assets',
      'time_logs',
      'tds_returns',
      'audit_checklists',
      'contra_transfers',
      'service_jobs',
      'client_enquiries',
      'client_licenses',
      'govt_fee_entries',
      'physical_documents',
      'staff_payroll',
      'whatsapp_templates',
    ];

    const columnDefinitions = <String, String>{
      'sync_id': 'TEXT',
      'cloud_id': 'INTEGER',
      'sync_status': "TEXT NOT NULL DEFAULT 'pending'",
      'created_at': 'TEXT',
      'updated_at': 'TEXT',
      'deleted_at': 'TEXT',
      'version': 'INTEGER NOT NULL DEFAULT 1',
    };

    const uuidSql = _uuidSql;

    await db.transaction((txn) async {
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS sync_queue (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          entity_type TEXT NOT NULL,
          local_id INTEGER NOT NULL,
          sync_id TEXT NOT NULL,
          operation TEXT NOT NULL CHECK (operation IN ('upsert', 'delete')),
          record_version INTEGER NOT NULL DEFAULT 1,
          created_at TEXT NOT NULL,
          attempts INTEGER NOT NULL DEFAULT 0,
          last_error TEXT,
          UNIQUE (entity_type, sync_id)
        )
      ''');

      for (final table in tableNames) {
        final info = await txn.rawQuery('PRAGMA table_info($table)');
        if (info.isEmpty) {
          throw StateError('Required SQLite table is missing: $table');
        }

        final columns = info
            .map((row) => row['name']?.toString())
            .whereType<String>()
            .toSet();

        for (final entry in columnDefinitions.entries) {
          if (!columns.contains(entry.key)) {
            await txn.execute(
              'ALTER TABLE $table ADD COLUMN ${entry.key} ${entry.value}',
            );
          }
        }
        if (table == 'customers' && !columns.contains('is_placeholder')) {
          await txn.execute(
            'ALTER TABLE customers ADD COLUMN is_placeholder INTEGER NOT NULL DEFAULT 0',
          );
        }

        // Give every existing local non-placeholder row a stable ID and queue it
        // for the first explicit cloud upload. Existing business fields are untouched.
        final placeholderGuard =
            table == 'customers' ? ' AND COALESCE(is_placeholder, 0) = 0' : '';
        await txn.execute('''
          UPDATE $table
          SET sync_id = COALESCE(NULLIF(sync_id, ''), $uuidSql),
              created_at = COALESCE(created_at, strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
              updated_at = COALESCE(updated_at, created_at, strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
              sync_status = COALESCE(NULLIF(sync_status, ''), 'pending'),
              version = CASE WHEN version IS NULL OR version < 1 THEN 1 ELSE version END
          WHERE (sync_id IS NULL OR sync_id = ''
             OR created_at IS NULL OR updated_at IS NULL
             OR sync_status IS NULL OR sync_status = ''
             OR version IS NULL OR version < 1)$placeholderGuard
        ''');

        await txn.execute('''
          CREATE UNIQUE INDEX IF NOT EXISTS idx_${table}_sync_id
          ON $table(sync_id)
        ''');

        await txn.execute('''
          CREATE INDEX IF NOT EXISTS idx_${table}_sync_status
          ON $table(sync_status, updated_at)
        ''');

        // invoice_items are synced nested inside invoices.items, so do not
        // enqueue standalone invoice_items rows or triggers into sync_queue.
        if (table == 'invoice_items') {
          await txn.execute('DROP TRIGGER IF EXISTS trg_invoice_items_sync_after_insert');
          await txn.execute('DROP TRIGGER IF EXISTS trg_invoice_items_sync_after_update');
          await txn.execute('DROP TRIGGER IF EXISTS trg_invoice_items_sync_before_delete');
          await txn.delete('sync_queue', where: "entity_type = 'invoice_items'");
          continue;
        }

        // First migration queue: all records not yet acknowledged by cloud.
        await txn.execute('''
          INSERT OR IGNORE INTO sync_queue (
            entity_type, local_id, sync_id, operation,
            record_version, created_at
          )
          SELECT '$table', id, sync_id,
                 CASE WHEN deleted_at IS NULL THEN 'upsert' ELSE 'delete' END,
                 version,
                 COALESCE(updated_at, strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
          FROM $table
          WHERE sync_status <> 'synced'
            AND sync_id IS NOT NULL
            AND sync_id <> ''
        ''');

        // New local inserts automatically receive sync metadata and enter
        // the queue. A remote pull may set sync_status='synced' to avoid echo.
        await txn.execute('DROP TRIGGER IF EXISTS trg_${table}_sync_after_insert');
        await txn.execute('''
          CREATE TRIGGER IF NOT EXISTS trg_${table}_sync_after_insert
          AFTER INSERT ON $table
          WHEN COALESCE(NEW.sync_status, 'pending') <> 'synced'
          BEGIN
            UPDATE $table
            SET sync_id = COALESCE(NULLIF(NEW.sync_id, ''), $uuidSql),
                created_at = COALESCE(NEW.created_at, strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                updated_at = COALESCE(NEW.updated_at, strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                sync_status = 'pending',
                version = CASE WHEN NEW.version IS NULL OR NEW.version < 1 THEN 1 ELSE NEW.version END
            WHERE id = NEW.id;

            INSERT OR REPLACE INTO sync_queue (
              entity_type, local_id, sync_id, operation,
              record_version, created_at, attempts, last_error
            )
            SELECT '$table', id, sync_id,
                   CASE WHEN deleted_at IS NULL THEN 'upsert' ELSE 'delete' END,
                   version, updated_at, 0, NULL
            FROM $table
            WHERE id = NEW.id AND sync_status = 'pending';
          END;
        ''');

        // Existing app UPDATE statements are automatically tracked. Sync
        // acknowledgements change sync_status, so they do not re-enqueue.
        await txn.execute('DROP TRIGGER IF EXISTS trg_${table}_sync_after_update');
        await txn.execute('''
          CREATE TRIGGER IF NOT EXISTS trg_${table}_sync_after_update
          AFTER UPDATE ON $table
          WHEN NEW.sync_status IS OLD.sync_status
           AND NEW.updated_at IS OLD.updated_at
           AND NEW.version IS OLD.version
          BEGIN
            UPDATE $table
            SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now'),
                sync_status = 'pending',
                version = COALESCE(OLD.version, 0) + 1
            WHERE id = NEW.id;

            INSERT OR REPLACE INTO sync_queue (
              entity_type, local_id, sync_id, operation,
              record_version, created_at, attempts, last_error
            )
            SELECT '$table', id, sync_id,
                   CASE WHEN deleted_at IS NULL THEN 'upsert' ELSE 'delete' END,
                   version, updated_at, 0, NULL
            FROM $table
            WHERE id = NEW.id AND sync_id IS NOT NULL;
          END;
        ''');

        // Preserve a tombstone in the queue when existing app code performs
        // a physical delete. The server can then archive by sync_id.
        await txn.execute('DROP TRIGGER IF EXISTS trg_${table}_sync_before_delete');
        await txn.execute('''
          CREATE TRIGGER IF NOT EXISTS trg_${table}_sync_before_delete
          BEFORE DELETE ON $table
          WHEN OLD.sync_id IS NOT NULL AND OLD.sync_id <> ''
          BEGIN
            INSERT OR REPLACE INTO sync_queue (
              entity_type, local_id, sync_id, operation,
              record_version, created_at, attempts, last_error
            ) VALUES (
              '$table', OLD.id, OLD.sync_id, 'delete',
              OLD.version + 1,
              strftime('%Y-%m-%dT%H:%M:%fZ', 'now'),
              0, NULL
            );
          END;
        ''');
      }

      // Ensure payments supports tracking invoice_sync_id for out-of-order pulls
      final payCols = await txn.rawQuery('PRAGMA table_info(payments)');
      if (!payCols.any((c) => c['name'] == 'invoice_sync_id')) {
        await txn.execute('ALTER TABLE payments ADD COLUMN invoice_sync_id TEXT');
      }

      await txn.execute('''
        CREATE INDEX IF NOT EXISTS idx_sync_queue_created
        ON sync_queue(id)
      ''');

      // Lookup & join indexes for scale
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_invoices_customer_id ON invoices(customer_id)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_invoices_number ON invoices(invoice_number)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_invoice_items_invoice_id ON invoice_items(invoice_id)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_payments_customer_id ON payments(customer_id)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_payments_invoice_id ON payments(invoice_id)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_payments_invoice_sync_id ON payments(invoice_sync_id)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_compliance_customer_id ON compliance_filings(customer_id)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_retainers_customer_id ON recurring_retainers(customer_id)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_catalog_active_stock ON catalog_items(is_active, track_stock)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_client_docs_customer ON client_documents(customer_id, fy_label)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_cheques_customer_status ON cheque_pdc_entries(customer_id, status, deposit_date)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_advance_tax_customer ON advance_tax_challans(customer_id, fy_label)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_staff_tasks_status ON staff_tasks(assigned_to, status, due_date)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_credentials_customer ON client_credentials(customer_id, portal_name)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_tax_notices_customer_due ON tax_notices(customer_id, status, due_date)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_purchase_bills_date ON purchase_bills(bill_date, payment_status)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_fixed_assets_fy ON fixed_assets(fy_label, asset_block)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_time_logs_customer_billed ON time_logs(customer_id, is_billed, work_date)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_tds_returns_fy_form ON tds_returns(fy_label, form_type, quarter)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_audit_checklists_cust ON audit_checklists(customer_id, fy_label, engagement_type)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_contra_transfers_date ON contra_transfers(transfer_date)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_staff_payroll_month ON staff_payroll(salary_month, payment_status)');
      await txn.execute(
          'CREATE INDEX IF NOT EXISTS idx_wa_tpl_cat ON whatsapp_templates(category, lang)');
    });
  }

  static const String _realInvoiceFilter =
      "COALESCE(NULLIF(UPPER(doc_type), ''), 'INVOICE') = 'INVOICE'";

  // Ensure extended business fields & Vyapar/MyBillBook billing tables exist.
  Future<void> _ensureExtendedBusinessColumns(Database db) async {
    Future<void> safeAlter(String sql) async {
      try {
        await db.execute(sql);
      } catch (_) {}
    }

    final customerInfo = await db.rawQuery('PRAGMA table_info(customers)');
    final customerCols = customerInfo
        .map((row) => row['name']?.toString())
        .whereType<String>()
        .toSet();
    if (!customerCols.contains('dsc_expiry_date')) {
      await safeAlter('ALTER TABLE customers ADD COLUMN dsc_expiry_date TEXT');
    }
    if (!customerCols.contains('dob')) {
      await safeAlter('ALTER TABLE customers ADD COLUMN dob TEXT');
    }
    if (!customerCols.contains('gst_scheme')) {
      await safeAlter(
        "ALTER TABLE customers ADD COLUMN gst_scheme TEXT NOT NULL DEFAULT 'REGULAR_MONTHLY'",
      );
    }

    final invoiceInfo = await db.rawQuery('PRAGMA table_info(invoices)');
    final invoiceCols = invoiceInfo
        .map((row) => row['name']?.toString())
        .whereType<String>()
        .toSet();
    if (!invoiceCols.contains('prepared_by')) {
      await safeAlter('ALTER TABLE invoices ADD COLUMN prepared_by TEXT');
    }
    if (!invoiceCols.contains('doc_type')) {
      await safeAlter(
        "ALTER TABLE invoices ADD COLUMN doc_type TEXT NOT NULL DEFAULT 'INVOICE'",
      );
    }
    if (!invoiceCols.contains('discount_amount')) {
      await safeAlter(
        'ALTER TABLE invoices ADD COLUMN discount_amount REAL NOT NULL DEFAULT 0',
      );
    }
    if (!invoiceCols.contains('discount_percent')) {
      await safeAlter(
        'ALTER TABLE invoices ADD COLUMN discount_percent REAL NOT NULL DEFAULT 0',
      );
    }
    if (!invoiceCols.contains('round_off')) {
      await safeAlter(
        'ALTER TABLE invoices ADD COLUMN round_off REAL NOT NULL DEFAULT 0',
      );
    }
    if (!invoiceCols.contains('tax_inclusive')) {
      await safeAlter(
        'ALTER TABLE invoices ADD COLUMN tax_inclusive INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (!invoiceCols.contains('due_date')) {
      await safeAlter('ALTER TABLE invoices ADD COLUMN due_date TEXT');
    }
    if (!invoiceCols.contains('notes')) {
      await safeAlter('ALTER TABLE invoices ADD COLUMN notes TEXT');
    }
    if (!invoiceCols.contains('converted_from_id')) {
      await safeAlter('ALTER TABLE invoices ADD COLUMN converted_from_id INTEGER');
    }
    if (!invoiceCols.contains('converted_from_sync_id')) {
      await safeAlter('ALTER TABLE invoices ADD COLUMN converted_from_sync_id TEXT');
    }
    if (!invoiceCols.contains('firm_id')) {
      await safeAlter('ALTER TABLE invoices ADD COLUMN firm_id INTEGER');
    }
    if (!invoiceCols.contains('govt_fee_reimbursement')) {
      await safeAlter(
        'ALTER TABLE invoices ADD COLUMN govt_fee_reimbursement REAL NOT NULL DEFAULT 0',
      );
    }

    final payInfo = await db.rawQuery('PRAGMA table_info(payments)');
    final payColNames = payInfo
        .map((row) => row['name']?.toString())
        .whereType<String>()
        .toSet();
    if (!payColNames.contains('tds_amount')) {
      await safeAlter(
        'ALTER TABLE payments ADD COLUMN tds_amount REAL NOT NULL DEFAULT 0',
      );
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS expenses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        category TEXT NOT NULL DEFAULT 'Office Rent',
        vendor_name TEXT,
        amount REAL NOT NULL DEFAULT 0,
        gst_amount REAL NOT NULL DEFAULT 0,
        gst_type TEXT NOT NULL DEFAULT 'LOCAL',
        payment_mode TEXT NOT NULL DEFAULT 'Cash',
        expense_date TEXT NOT NULL,
        receipt_ref TEXT,
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    final expenseInfo = await db.rawQuery('PRAGMA table_info(expenses)');
    final expenseCols = expenseInfo
        .map((row) => row['name']?.toString())
        .whereType<String>()
        .toSet();
    if (!expenseCols.contains('gst_type')) {
      await safeAlter(
        "ALTER TABLE expenses ADD COLUMN gst_type TEXT NOT NULL DEFAULT 'LOCAL'",
      );
    }
    if (!expenseCols.contains('vendor_gstin')) {
      await safeAlter('ALTER TABLE expenses ADD COLUMN vendor_gstin TEXT');
    }
    if (!expenseCols.contains('invoice_no')) {
      await safeAlter('ALTER TABLE expenses ADD COLUMN invoice_no TEXT');
    }
    if (!expenseCols.contains('receipt_path')) {
      await safeAlter('ALTER TABLE expenses ADD COLUMN receipt_path TEXT');
    }
    if (!expenseCols.contains('receipt_name')) {
      await safeAlter('ALTER TABLE expenses ADD COLUMN receipt_name TEXT');
    }
    if (!expenseCols.contains('receipt_b64')) {
      await safeAlter('ALTER TABLE expenses ADD COLUMN receipt_b64 TEXT');
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS catalog_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        item_type TEXT NOT NULL DEFAULT 'SERVICE',
        hsn_sac TEXT NOT NULL DEFAULT '998233',
        unit TEXT NOT NULL DEFAULT 'Nos',
        rate REAL NOT NULL DEFAULT 0,
        purchase_price REAL NOT NULL DEFAULT 0,
        gst_percent REAL NOT NULL DEFAULT 18,
        track_stock INTEGER NOT NULL DEFAULT 0,
        stock_qty REAL NOT NULL DEFAULT 0,
        low_stock_alert REAL NOT NULL DEFAULT 5,
        description TEXT,
        is_active INTEGER NOT NULL DEFAULT 1,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    final catalogInfo = await db.rawQuery('PRAGMA table_info(catalog_items)');
    final catalogCols = catalogInfo
        .map((row) => row['name']?.toString())
        .whereType<String>()
        .toSet();
    if (!catalogCols.contains('purchase_price')) {
      await safeAlter(
        'ALTER TABLE catalog_items ADD COLUMN purchase_price REAL NOT NULL DEFAULT 0',
      );
    }
    if (!catalogCols.contains('track_stock')) {
      await safeAlter(
        'ALTER TABLE catalog_items ADD COLUMN track_stock INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (!catalogCols.contains('stock_qty')) {
      await safeAlter(
        'ALTER TABLE catalog_items ADD COLUMN stock_qty REAL NOT NULL DEFAULT 0',
      );
    }
    if (!catalogCols.contains('low_stock_alert')) {
      await safeAlter(
        'ALTER TABLE catalog_items ADD COLUMN low_stock_alert REAL NOT NULL DEFAULT 5',
      );
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS compliance_filings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        filing_type TEXT NOT NULL DEFAULT 'GSTR-3B',
        period_label TEXT NOT NULL DEFAULT '',
        due_date TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL DEFAULT 'PENDING',
        filed_date TEXT,
        arn_ack_no TEXT,
        fee_amount REAL NOT NULL DEFAULT 0,
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS recurring_retainers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        service_name TEXT NOT NULL DEFAULT 'GST Monthly Retainer',
        hsn_sac TEXT NOT NULL DEFAULT '998233',
        rate REAL NOT NULL DEFAULT 0,
        gst_percent REAL NOT NULL DEFAULT 18,
        gst_type TEXT NOT NULL DEFAULT 'LOCAL',
        frequency TEXT NOT NULL DEFAULT 'MONTHLY',
        next_due_date TEXT NOT NULL DEFAULT '',
        last_billed_date TEXT,
        is_active INTEGER NOT NULL DEFAULT 1,
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    final existingCatalog = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM catalog_items'),
        ) ??
        0;
    if (existingCatalog == 0) {
      final nowIso = _nowUtcIso();
      const defaultCatalog = [
        ('Income Tax Return (ITR) Filing', 'SERVICE', '998233', 'Filing', 1500.0, 18.0, 'Individual / Business ITR computation and e-filing'),
        ('GST Monthly Return (GSTR-1 / 3B)', 'SERVICE', '998233', 'Month', 2000.0, 18.0, 'Monthly GST reconciliation and return submission'),
        ('GST New Registration', 'SERVICE', '998239', 'Filing', 2500.0, 18.0, 'GSTIN application & TRN verification'),
        ('Tax Audit u/s 44AB', 'SERVICE', '998232', 'Audit', 12000.0, 18.0, 'Statutory tax audit & Form 3CA/3CB-3CD certification'),
        ('Accounting & Bookkeeping', 'SERVICE', '998231', 'Month', 5000.0, 18.0, 'Monthly ledger, reconciliation & trial balance'),
        ('TDS Return Filing (24Q/26Q)', 'SERVICE', '998233', 'Quarter', 1500.0, 18.0, 'Quarterly TDS statement & Form 16 generation'),
        ('Digital Signature Certificate (DSC)', 'SERVICE', '998239', 'Nos', 1800.0, 18.0, 'Class 3 DSC issuance & USB token activation'),
        ('MSME / Udyam Registration', 'SERVICE', '998311', 'Filing', 1000.0, 18.0, 'Udyam certificate & NIC classification'),
        ('Company / LLP Incorporation', 'SERVICE', '998239', 'Filing', 15000.0, 18.0, 'SPICe+ / FiLLiP incorporation, PAN, TAN & MOA/AOA'),
      ];
      var idx = 0;
      for (final item in defaultCatalog) {
        idx++;
        await db.insert('catalog_items', {
          'name': item.$1,
          'item_type': item.$2,
          'hsn_sac': item.$3,
          'unit': item.$4,
          'rate': item.$5,
          'gst_percent': item.$6,
          'description': item.$7,
          'is_active': 1,
          'sync_id': 'default_catalog_$idx',
          'sync_status': 'synced',
          'version': 1,
          'created_at': nowIso,
          'updated_at': nowIso,
        });
      }
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS firm_profiles (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        firm_name TEXT NOT NULL,
        gstin TEXT,
        pan TEXT,
        mobile TEXT,
        email TEXT,
        address TEXT,
        bank_name TEXT,
        bank_account TEXT,
        bank_ifsc TEXT,
        upi_id TEXT,
        invoice_prefix TEXT NOT NULL DEFAULT 'PSTC-INV-',
        is_default INTEGER NOT NULL DEFAULT 0,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'synced',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    final existingFirms = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM firm_profiles'),
        ) ??
        0;
    if (existingFirms == 0) {
      SharedPreferences? prefs;
      try {
        prefs = await SharedPreferences.getInstance();
      } catch (_) {}
      final nowIso = _nowUtcIso();
      final bizName = (prefs?.getString('business_name') ?? '').trim();
      final invPrefix = (prefs?.getString('invoice_prefix') ?? '').trim();
      await db.insert('firm_profiles', {
        'firm_name': bizName.isNotEmpty ? bizName : 'PS TAX CONSULTANCY',
        'gstin': prefs?.getString('business_gstin') ?? '',
        'pan': prefs?.getString('business_pan') ?? '',
        'mobile': prefs?.getString('business_mobile') ??
            prefs?.getString('business_phone') ??
            '',
        'email': prefs?.getString('business_email') ?? '',
        'address': prefs?.getString('business_address') ?? '',
        'bank_name': prefs?.getString('bank_name') ?? '',
        'bank_account': prefs?.getString('bank_account_number') ??
            prefs?.getString('account_number') ??
            prefs?.getString('bank_account') ??
            '',
        'bank_ifsc': prefs?.getString('bank_ifsc') ??
            prefs?.getString('ifsc_code') ??
            '',
        'upi_id': prefs?.getString('upi_id') ??
            prefs?.getString('bank_upi') ??
            prefs?.getString('business_upi') ??
            '',
        'invoice_prefix': invPrefix.isNotEmpty ? invPrefix : 'PSTC-INV-',
        'is_default': 1,
        'sync_id': 'default_firm_1',
        'sync_status': 'synced',
        'version': 1,
        'created_at': nowIso,
        'updated_at': nowIso,
      });
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS staff_members (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        role TEXT NOT NULL DEFAULT 'STAFF',
        pin_code TEXT,
        is_active INTEGER NOT NULL DEFAULT 1,
        can_delete INTEGER NOT NULL DEFAULT 1,
        can_view_profit INTEGER NOT NULL DEFAULT 1,
        can_edit_settings INTEGER NOT NULL DEFAULT 1,
        created_at TEXT
      )
    ''');

    final staffCols = (await db.rawQuery('PRAGMA table_info(staff_members)'))
        .map((r) => r['name']?.toString())
        .whereType<String>()
        .toSet();
    if (!staffCols.contains('can_delete')) {
      await safeAlter(
        'ALTER TABLE staff_members ADD COLUMN can_delete INTEGER NOT NULL DEFAULT 1',
      );
    }
    if (!staffCols.contains('can_view_profit')) {
      await safeAlter(
        'ALTER TABLE staff_members ADD COLUMN can_view_profit INTEGER NOT NULL DEFAULT 1',
      );
    }
    if (!staffCols.contains('can_edit_settings')) {
      await safeAlter(
        'ALTER TABLE staff_members ADD COLUMN can_edit_settings INTEGER NOT NULL DEFAULT 1',
      );
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS client_documents (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        fy_label TEXT NOT NULL DEFAULT 'FY 2026-27',
        doc_category TEXT NOT NULL DEFAULT 'OTHER',
        title TEXT NOT NULL,
        file_name TEXT NOT NULL DEFAULT '',
        file_path TEXT NOT NULL DEFAULT '',
        mime_type TEXT NOT NULL DEFAULT 'application/octet-stream',
        file_size_bytes INTEGER NOT NULL DEFAULT 0,
        file_data_b64 TEXT,
        notes TEXT,
        uploaded_by TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS cheque_pdc_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        invoice_id INTEGER,
        payment_id INTEGER,
        cheque_number TEXT NOT NULL,
        bank_name TEXT NOT NULL DEFAULT '',
        amount REAL NOT NULL DEFAULT 0,
        issue_date TEXT NOT NULL DEFAULT '',
        deposit_date TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL DEFAULT 'PENDING',
        bounce_reason TEXT,
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS advance_tax_challans (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        fy_label TEXT NOT NULL DEFAULT 'FY 2026-27',
        quarter TEXT NOT NULL DEFAULT 'Q1_JUN15',
        estimated_total_tax REAL NOT NULL DEFAULT 0,
        challan_amount REAL NOT NULL DEFAULT 0,
        bsr_code TEXT,
        challan_no TEXT,
        payment_date TEXT,
        status TEXT NOT NULL DEFAULT 'PLANNED',
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS staff_tasks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER,
        title TEXT NOT NULL,
        task_type TEXT NOT NULL DEFAULT 'GST',
        assigned_to TEXT NOT NULL DEFAULT 'Admin / Proprietor',
        priority TEXT NOT NULL DEFAULT 'NORMAL',
        due_date TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL DEFAULT 'PENDING',
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS bank_transactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        batch_name TEXT NOT NULL DEFAULT 'Statement',
        txn_date TEXT NOT NULL DEFAULT '',
        description TEXT NOT NULL DEFAULT '',
        reference_no TEXT NOT NULL DEFAULT '',
        credit_amount REAL NOT NULL DEFAULT 0,
        debit_amount REAL NOT NULL DEFAULT 0,
        balance REAL,
        match_status TEXT NOT NULL DEFAULT 'UNMATCHED',
        matched_entity_type TEXT,
        matched_entity_id INTEGER,
        matched_label TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS client_credentials (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        portal_name TEXT NOT NULL DEFAULT 'INCOME_TAX',
        login_id TEXT NOT NULL DEFAULT '',
        password_secret TEXT NOT NULL DEFAULT '',
        portal_url TEXT,
        recovery_hint TEXT,
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS tax_notices (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        authority TEXT NOT NULL DEFAULT 'INCOME_TAX',
        section_code TEXT NOT NULL DEFAULT '',
        din_number TEXT,
        notice_date TEXT NOT NULL DEFAULT '',
        due_date TEXT NOT NULL DEFAULT '',
        hearing_date TEXT,
        demand_amount REAL NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'RECEIVED',
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS purchase_bills (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER,
        vendor_name TEXT NOT NULL DEFAULT '',
        vendor_gstin TEXT,
        bill_number TEXT NOT NULL DEFAULT '',
        bill_date TEXT NOT NULL DEFAULT '',
        due_date TEXT,
        doc_type TEXT NOT NULL DEFAULT 'PURCHASE',
        gst_type TEXT NOT NULL DEFAULT 'LOCAL',
        taxable_amount REAL NOT NULL DEFAULT 0,
        cgst REAL NOT NULL DEFAULT 0,
        sgst REAL NOT NULL DEFAULT 0,
        igst REAL NOT NULL DEFAULT 0,
        gst_amount REAL NOT NULL DEFAULT 0,
        total REAL NOT NULL DEFAULT 0,
        paid_amount REAL NOT NULL DEFAULT 0,
        is_rcm INTEGER NOT NULL DEFAULT 0,
        itc_eligible INTEGER NOT NULL DEFAULT 1,
        is_msme INTEGER NOT NULL DEFAULT 0,
        msme_udyam_no TEXT,
        payment_status TEXT NOT NULL DEFAULT 'PENDING',
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    final pbCols = (await db.rawQuery('PRAGMA table_info(purchase_bills)'))
        .map((r) => r['name']?.toString())
        .whereType<String>()
        .toSet();
    if (!pbCols.contains('is_msme')) {
      await safeAlter(
        'ALTER TABLE purchase_bills ADD COLUMN is_msme INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (!pbCols.contains('msme_udyam_no')) {
      await safeAlter(
        'ALTER TABLE purchase_bills ADD COLUMN msme_udyam_no TEXT',
      );
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS fixed_assets (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER,
        asset_name TEXT NOT NULL,
        asset_block TEXT NOT NULL DEFAULT 'COMPUTER_40',
        rate_percent REAL NOT NULL DEFAULT 40,
        put_to_use_date TEXT NOT NULL DEFAULT '',
        opening_wdv REAL NOT NULL DEFAULT 0,
        additions_more_180 REAL NOT NULL DEFAULT 0,
        additions_less_180 REAL NOT NULL DEFAULT 0,
        deletions REAL NOT NULL DEFAULT 0,
        fy_label TEXT NOT NULL DEFAULT 'FY 2026-27',
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS time_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        staff_name TEXT NOT NULL DEFAULT 'Admin / Proprietor',
        task_title TEXT NOT NULL,
        work_date TEXT NOT NULL DEFAULT '',
        duration_minutes INTEGER NOT NULL DEFAULT 0,
        hourly_rate REAL NOT NULL DEFAULT 0,
        billable_amount REAL NOT NULL DEFAULT 0,
        is_billed INTEGER NOT NULL DEFAULT 0,
        invoice_id INTEGER,
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS tds_returns (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        fy_label TEXT NOT NULL DEFAULT 'FY 2026-27',
        quarter TEXT NOT NULL DEFAULT 'Q1',
        form_type TEXT NOT NULL DEFAULT '26Q',
        bsr_code TEXT,
        challan_serial_no TEXT,
        challan_date TEXT,
        challan_amount REAL NOT NULL DEFAULT 0,
        deductee_pan TEXT,
        deductee_name TEXT,
        section_code TEXT NOT NULL DEFAULT '194J',
        gross_paid REAL NOT NULL DEFAULT 0,
        tds_deducted REAL NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'DRAFT',
        ack_token_no TEXT,
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS audit_checklists (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        fy_label TEXT NOT NULL DEFAULT 'FY 2026-27',
        engagement_type TEXT NOT NULL DEFAULT 'ITR',
        item_title TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'PENDING',
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS contra_transfers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        transfer_date TEXT NOT NULL DEFAULT '',
        from_account TEXT NOT NULL DEFAULT 'Cash',
        to_account TEXT NOT NULL DEFAULT 'Bank',
        amount REAL NOT NULL DEFAULT 0,
        reference_no TEXT,
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS service_jobs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER,
        client_name TEXT NOT NULL DEFAULT '',
        client_mobile TEXT,
        job_type TEXT NOT NULL DEFAULT 'GST_REG',
        job_title TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'DOCS_PENDING',
        arn_reference TEXT,
        applied_date TEXT,
        target_date TEXT,
        completed_date TEXT,
        fee_quoted REAL NOT NULL DEFAULT 0,
        govt_fee REAL NOT NULL DEFAULT 0,
        invoice_id INTEGER,
        assigned_staff TEXT,
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS client_enquiries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        prospect_name TEXT NOT NULL,
        business_name TEXT,
        mobile TEXT NOT NULL DEFAULT '',
        email TEXT,
        service_needed TEXT NOT NULL DEFAULT 'GST Registration',
        quoted_fee REAL NOT NULL DEFAULT 0,
        follow_up_date TEXT,
        status TEXT NOT NULL DEFAULT 'NEW',
        converted_customer_id INTEGER,
        source TEXT,
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS client_licenses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        license_type TEXT NOT NULL DEFAULT 'FSSAI',
        license_number TEXT,
        issuing_authority TEXT,
        issue_date TEXT,
        expiry_date TEXT NOT NULL DEFAULT '',
        renewal_fee REAL NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'ACTIVE',
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS govt_fee_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        fee_date TEXT NOT NULL DEFAULT '',
        fee_type TEXT NOT NULL DEFAULT 'GST_CHALLAN',
        description TEXT NOT NULL,
        challan_ref TEXT,
        paid_by_office REAL NOT NULL DEFAULT 0,
        recovered_from_client REAL NOT NULL DEFAULT 0,
        payment_mode TEXT NOT NULL DEFAULT 'UPI',
        invoice_id INTEGER,
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS physical_documents (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        doc_item TEXT NOT NULL,
        doc_category TEXT NOT NULL DEFAULT 'ORIGINAL_DOCS',
        rack_location TEXT,
        received_date TEXT NOT NULL DEFAULT '',
        returned_date TEXT,
        status TEXT NOT NULL DEFAULT 'IN_OFFICE',
        handed_by TEXT,
        received_by_staff TEXT,
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS staff_payroll (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        staff_name TEXT NOT NULL,
        role TEXT NOT NULL DEFAULT 'STAFF',
        salary_month TEXT NOT NULL DEFAULT '',
        working_days REAL NOT NULL DEFAULT 26,
        present_days REAL NOT NULL DEFAULT 26,
        leave_days REAL NOT NULL DEFAULT 0,
        basic_salary REAL NOT NULL DEFAULT 0,
        filing_commission REAL NOT NULL DEFAULT 0,
        bonus REAL NOT NULL DEFAULT 0,
        deductions REAL NOT NULL DEFAULT 0,
        net_payable REAL NOT NULL DEFAULT 0,
        payment_status TEXT NOT NULL DEFAULT 'UNPAID',
        paid_date TEXT,
        payment_mode TEXT NOT NULL DEFAULT 'Bank',
        expense_id INTEGER,
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS whatsapp_templates (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        category TEXT NOT NULL DEFAULT 'GENERAL',
        lang TEXT NOT NULL DEFAULT 'EN',
        body TEXT NOT NULL,
        is_default INTEGER NOT NULL DEFAULT 0,
        notes TEXT,
        sync_id TEXT,
        cloud_id INTEGER,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT,
        updated_at TEXT,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )
    ''');

    final existingWaTpl = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM whatsapp_templates'),
        ) ??
        0;
    if (existingWaTpl == 0) {
      final nowIso = _nowUtcIso();
      const defaultTemplates = [
        (
          'GSTR-3B Monthly Reminder (EN)',
          'REGULAR_MONTHLY',
          'EN',
          'Dear {name} ({business}), kindly share your purchase bills & sales invoices for this month before 15th for timely GSTR-1 / GSTR-3B filing. Ignore if already sent. Regards, {office}',
        ),
        (
          'GSTR-3B மாதாந்திர நினைவூட்டல் (தமிழ்)',
          'REGULAR_MONTHLY',
          'TA',
          'வணக்கம் {name} ({business}), இந்த மாத GSTR-1 / GSTR-3B வரி தாக்கல் செய்ய விற்பனை & கொள்முதல் பில்களை 15-ம் தேதிக்குள் அனுப்பி வைக்கவும். நன்றி — {office}',
        ),
        (
          'QRMP Quarterly PMT-06 / IFF Reminder',
          'QRMP_QUARTERLY',
          'EN',
          'Dear {name}, under GST QRMP scheme please forward B2B invoices for IFF & confirm monthly PMT-06 tax challan payment before 25th. Regards, {office}',
        ),
        (
          'Composition CMP-08 Quarterly Tax Reminder',
          'COMPOSITION_CMP08',
          'EN',
          'Dear {name}, your quarterly GST Composition (CMP-08) due date is approaching (18th). Please share quarterly total turnover details for tax challan preparation. — {office}',
        ),
        (
          'ITR Filing & 26AS Docs Request',
          'PENDING_ITR',
          'EN',
          'Dear {name}, kindly share Form 16, Bank Statements (Apr-Mar), LIC/Mediclaim/Home Loan proofs for your ITR computation & AIS/26AS verification. Regards, {office}',
        ),
        (
          'License / DSC Renewal Alert (EN & தமிழ்)',
          'EXPIRING_LICENSES',
          'TA',
          'வணக்கம் {name}, உங்கள் FSSAI / Trade License / DSC புதுப்பிக்கும் தேதி நெருங்குகிறது. அபராதம் தவிர்க்க உடனடியாக ஆவணங்களைப் பகிரவும். — {office}',
        ),
      ];
      var idx = 0;
      for (final t in defaultTemplates) {
        idx++;
        await db.insert('whatsapp_templates', {
          'title': t.$1,
          'category': t.$2,
          'lang': t.$3,
          'body': t.$4,
          'is_default': 1,
          'sync_id': 'default_wa_tpl_$idx',
          'sync_status': 'synced',
          'version': 1,
          'created_at': nowIso,
          'updated_at': nowIso,
        });
      }
    }

    final existingStaff = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM staff_members'),
        ) ??
        0;
    if (existingStaff == 0) {
      await db.insert('staff_members', {
        'name': 'Admin / Proprietor',
        'role': 'OWNER',
        'pin_code': '',
        'is_active': 1,
        'created_at': _nowUtcIso(),
      });
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS audit_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        staff_name TEXT NOT NULL DEFAULT 'System',
        action TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id INTEGER,
        summary TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_audit_logs_created ON audit_logs(created_at DESC)',
    );
  }

  static const Set<String> _syncEntityTables = <String>{
    'firm_profiles',
    'customers',
    'invoices',
    'invoice_items',
    'payments',
    'expenses',
    'catalog_items',
    'compliance_filings',
    'recurring_retainers',
    'client_documents',
    'cheque_pdc_entries',
    'advance_tax_challans',
    'staff_tasks',
    'client_credentials',
    'tax_notices',
    'purchase_bills',
    'fixed_assets',
    'time_logs',
    'tds_returns',
    'audit_checklists',
    'contra_transfers',
    'service_jobs',
    'client_enquiries',
    'client_licenses',
    'govt_fee_entries',
    'physical_documents',
    'staff_payroll',
    'whatsapp_templates',
  };

  // Build a server-ready snapshot for one local sync queue item.
  // Parent relationships are represented by sync_id, never by local SQLite IDs.
  Future<Map<String, dynamic>?> buildSyncQueuePayload(
    Map<String, dynamic> queueItem,
  ) async {
    final db = await database;

    final entityType = queueItem['entity_type']?.toString() ?? '';
    final operation = queueItem['operation']?.toString() ?? '';
    final localId = (queueItem['local_id'] as num?)?.toInt();
    final syncId = queueItem['sync_id']?.toString() ?? '';

    if (!_syncEntityTables.contains(entityType) ||
        localId == null ||
        localId < 1 ||
        syncId.isEmpty ||
        !<String>{'upsert', 'delete'}.contains(operation)) {
      throw StateError('Invalid local sync queue item.');
    }

    final payload = <String, dynamic>{
      'queue_id': (queueItem['id'] as num).toInt(),
      'entity_type': entityType,
      'local_id': localId,
      'sync_id': syncId,
      'operation': operation,
      'record_version': (queueItem['record_version'] as num).toInt(),
    };

    // Physical deletes have already removed the local row. The queue keeps
    // the stable sync_id tombstone needed by the cloud archive endpoint.
    if (operation == 'delete') {
      return payload;
    }

    List<Map<String, Object?>> rows;

    switch (entityType) {
      case 'firm_profiles':
        rows = await db.rawQuery(
          '''
          SELECT firm_name, gstin, pan, mobile, email, address,
                 bank_name, bank_account, bank_ifsc, upi_id,
                 invoice_prefix, is_default, created_at, updated_at, version
          FROM firm_profiles
          WHERE id = ? AND sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'customers':
        rows = await db.rawQuery(
          '''
          SELECT name, business_name, mobile, email, address, gstin, pan,
                 dsc_expiry_date, dob, gst_scheme, created_at, updated_at, version
          FROM customers
          WHERE id = ? AND sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'invoices':
        rows = await db.rawQuery(
          '''
          SELECT i.invoice_number, i.invoice_date,
                 i.customer_id,
                 c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 c.email AS customer_email,
                 c.address AS customer_address,
                 c.gstin AS customer_gstin,
                 c.pan AS customer_pan,
                 i.firm_id,
                 fp.sync_id AS firm_sync_id,
                 i.service, i.quantity, i.rate, i.gst_percent, i.gst_type,
                 i.subtotal, i.cgst, i.sgst, i.igst, i.gst_amount, i.total,
                 i.doc_type, i.discount_amount, i.discount_percent, i.round_off,
                 i.tax_inclusive, i.govt_fee_reimbursement, i.due_date, i.notes, i.converted_from_id,
                 COALESCE(conv.sync_id, i.converted_from_sync_id) AS converted_from_sync_id,
                 i.payment_status, i.paid_amount, i.payment_date, i.payment_mode,
                 i.prepared_by, i.created_at, i.updated_at, i.version
          FROM invoices i
          LEFT JOIN customers c ON c.id = i.customer_id
          LEFT JOIN firm_profiles fp ON fp.id = i.firm_id
          LEFT JOIN invoices conv ON conv.id = i.converted_from_id
          WHERE i.id = ? AND i.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'invoice_items':
        rows = await db.rawQuery(
          '''
          SELECT i.sync_id AS invoice_sync_id,
                 it.description, it.service, it.sac_code,
                 it.quantity, it.rate, it.gst_percent, it.gst_type,
                 it.subtotal, it.cgst, it.sgst, it.igst,
                 it.gst_amount, it.total, it.amount,
                 it.created_at, it.updated_at, it.version
          FROM invoice_items it
          INNER JOIN invoices i ON i.id = it.invoice_id
          WHERE it.id = ? AND it.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'payments':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 i.sync_id AS invoice_sync_id,
                 p.amount, COALESCE(p.tds_amount, 0) AS tds_amount,
                 p.payment_date, p.payment_mode, p.notes,
                 p.created_at, p.updated_at, p.version
          FROM payments p
          LEFT JOIN customers c ON c.id = p.customer_id
          LEFT JOIN invoices i ON i.id = p.invoice_id
          WHERE p.id = ? AND p.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'expenses':
        rows = await db.rawQuery(
          '''
          SELECT title, category, vendor_name, vendor_gstin, invoice_no,
                 amount, gst_amount, gst_type,
                 payment_mode, expense_date, receipt_ref, receipt_name,
                 receipt_b64, notes,
                 created_at, updated_at, version
          FROM expenses
          WHERE id = ? AND sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'catalog_items':
        rows = await db.rawQuery(
          '''
          SELECT name, item_type, hsn_sac, unit, rate, purchase_price, gst_percent,
                 track_stock, stock_qty, low_stock_alert,
                 description, is_active, created_at, updated_at, version
          FROM catalog_items
          WHERE id = ? AND sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'compliance_filings':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 c.email AS customer_email,
                 c.gstin AS customer_gstin,
                 c.pan AS customer_pan,
                 cf.customer_id, cf.filing_type, cf.period_label, cf.due_date,
                 cf.status, cf.filed_date, cf.arn_ack_no, cf.fee_amount, cf.notes,
                 cf.created_at, cf.updated_at, cf.version
          FROM compliance_filings cf
          LEFT JOIN customers c ON c.id = cf.customer_id
          WHERE cf.id = ? AND cf.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'recurring_retainers':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 c.email AS customer_email,
                 c.gstin AS customer_gstin,
                 c.pan AS customer_pan,
                 rr.customer_id, rr.service_name, rr.hsn_sac, rr.rate,
                 rr.gst_percent, rr.gst_type, rr.frequency, rr.next_due_date,
                 rr.last_billed_date, rr.is_active, rr.notes,
                 rr.created_at, rr.updated_at, rr.version
          FROM recurring_retainers rr
          LEFT JOIN customers c ON c.id = rr.customer_id
          WHERE rr.id = ? AND rr.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'client_documents':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 c.email AS customer_email,
                 c.gstin AS customer_gstin,
                 c.pan AS customer_pan,
                 cd.customer_id, cd.fy_label, cd.doc_category, cd.title,
                 cd.file_name, cd.mime_type, cd.file_size_bytes,
                 cd.file_data_b64, cd.notes, cd.uploaded_by,
                 cd.created_at, cd.updated_at, cd.version
          FROM client_documents cd
          LEFT JOIN customers c ON c.id = cd.customer_id
          WHERE cd.id = ? AND cd.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'cheque_pdc_entries':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 i.sync_id AS invoice_sync_id,
                 p.sync_id AS payment_sync_id,
                 cp.customer_id, cp.invoice_id, cp.payment_id,
                 cp.cheque_number, cp.bank_name, cp.amount,
                 cp.issue_date, cp.deposit_date, cp.status,
                 cp.bounce_reason, cp.notes,
                 cp.created_at, cp.updated_at, cp.version
          FROM cheque_pdc_entries cp
          LEFT JOIN customers c ON c.id = cp.customer_id
          LEFT JOIN invoices i ON i.id = cp.invoice_id
          LEFT JOIN payments p ON p.id = cp.payment_id
          WHERE cp.id = ? AND cp.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'advance_tax_challans':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 atx.customer_id, atx.fy_label, atx.quarter,
                 atx.estimated_total_tax, atx.challan_amount,
                 atx.bsr_code, atx.challan_no, atx.payment_date,
                 atx.status, atx.notes,
                 atx.created_at, atx.updated_at, atx.version
          FROM advance_tax_challans atx
          LEFT JOIN customers c ON c.id = atx.customer_id
          WHERE atx.id = ? AND atx.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'staff_tasks':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 st.customer_id, st.title, st.task_type,
                 st.assigned_to, st.priority, st.due_date,
                 st.status, st.notes,
                 st.created_at, st.updated_at, st.version
          FROM staff_tasks st
          LEFT JOIN customers c ON c.id = st.customer_id
          WHERE st.id = ? AND st.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'client_credentials':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 cc.customer_id, cc.portal_name, cc.login_id,
                 cc.password_secret, cc.portal_url, cc.recovery_hint,
                 cc.notes, cc.created_at, cc.updated_at, cc.version
          FROM client_credentials cc
          LEFT JOIN customers c ON c.id = cc.customer_id
          WHERE cc.id = ? AND cc.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'tax_notices':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 tn.customer_id, tn.authority, tn.section_code, tn.din_number,
                 tn.notice_date, tn.due_date, tn.hearing_date, tn.demand_amount,
                 tn.status, tn.notes, tn.created_at, tn.updated_at, tn.version
          FROM tax_notices tn
          LEFT JOIN customers c ON c.id = tn.customer_id
          WHERE tn.id = ? AND tn.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'purchase_bills':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 pb.customer_id, pb.vendor_name, pb.vendor_gstin,
                 pb.bill_number, pb.bill_date, pb.due_date, pb.doc_type,
                 pb.gst_type, pb.taxable_amount, pb.cgst, pb.sgst, pb.igst,
                 pb.gst_amount, pb.total, pb.paid_amount, pb.is_rcm,
                 pb.itc_eligible, pb.is_msme, pb.msme_udyam_no,
                 pb.payment_status, pb.notes,
                 pb.created_at, pb.updated_at, pb.version
          FROM purchase_bills pb
          LEFT JOIN customers c ON c.id = pb.customer_id
          WHERE pb.id = ? AND pb.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'fixed_assets':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 fa.customer_id, fa.asset_name, fa.asset_block, fa.rate_percent,
                 fa.put_to_use_date, fa.opening_wdv, fa.additions_more_180,
                 fa.additions_less_180, fa.deletions, fa.fy_label, fa.notes,
                 fa.created_at, fa.updated_at, fa.version
          FROM fixed_assets fa
          LEFT JOIN customers c ON c.id = fa.customer_id
          WHERE fa.id = ? AND fa.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'time_logs':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 i.sync_id AS invoice_sync_id,
                 tl.customer_id, tl.staff_name, tl.task_title, tl.work_date,
                 tl.duration_minutes, tl.hourly_rate, tl.billable_amount,
                 tl.is_billed, tl.invoice_id, tl.notes,
                 tl.created_at, tl.updated_at, tl.version
          FROM time_logs tl
          LEFT JOIN customers c ON c.id = tl.customer_id
          LEFT JOIN invoices i ON i.id = tl.invoice_id
          WHERE tl.id = ? AND tl.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'tds_returns':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 tr.customer_id, tr.fy_label, tr.quarter, tr.form_type,
                 tr.bsr_code, tr.challan_serial_no, tr.challan_date,
                 tr.challan_amount, tr.deductee_pan, tr.deductee_name,
                 tr.section_code, tr.gross_paid, tr.tds_deducted,
                 tr.status, tr.ack_token_no, tr.notes,
                 tr.created_at, tr.updated_at, tr.version
          FROM tds_returns tr
          LEFT JOIN customers c ON c.id = tr.customer_id
          WHERE tr.id = ? AND tr.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'audit_checklists':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 ac.customer_id, ac.fy_label, ac.engagement_type,
                 ac.item_title, ac.status, ac.notes,
                 ac.created_at, ac.updated_at, ac.version
          FROM audit_checklists ac
          LEFT JOIN customers c ON c.id = ac.customer_id
          WHERE ac.id = ? AND ac.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'contra_transfers':
        rows = await db.rawQuery(
          '''
          SELECT transfer_date, from_account, to_account, amount,
                 reference_no, notes, created_at, updated_at, version
          FROM contra_transfers
          WHERE id = ? AND sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'service_jobs':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 i.sync_id AS invoice_sync_id,
                 sj.customer_id, sj.client_name, sj.client_mobile,
                 sj.job_type, sj.job_title, sj.status, sj.arn_reference,
                 sj.applied_date, sj.target_date, sj.completed_date,
                 sj.fee_quoted, sj.govt_fee, sj.invoice_id,
                 sj.assigned_staff, sj.notes,
                 sj.created_at, sj.updated_at, sj.version
          FROM service_jobs sj
          LEFT JOIN customers c ON c.id = sj.customer_id
          LEFT JOIN invoices i ON i.id = sj.invoice_id
          WHERE sj.id = ? AND sj.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'client_enquiries':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS converted_customer_sync_id,
                 ce.prospect_name, ce.business_name, ce.mobile, ce.email,
                 ce.service_needed, ce.quoted_fee, ce.follow_up_date,
                 ce.status, ce.converted_customer_id, ce.source, ce.notes,
                 ce.created_at, ce.updated_at, ce.version
          FROM client_enquiries ce
          LEFT JOIN customers c ON c.id = ce.converted_customer_id
          WHERE ce.id = ? AND ce.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'client_licenses':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 cl.customer_id, cl.license_type, cl.license_number,
                 cl.issuing_authority, cl.issue_date, cl.expiry_date,
                 cl.renewal_fee, cl.status, cl.notes,
                 cl.created_at, cl.updated_at, cl.version
          FROM client_licenses cl
          LEFT JOIN customers c ON c.id = cl.customer_id
          WHERE cl.id = ? AND cl.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'govt_fee_entries':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 i.sync_id AS invoice_sync_id,
                 gf.customer_id, gf.fee_date, gf.fee_type, gf.description,
                 gf.challan_ref, gf.paid_by_office, gf.recovered_from_client,
                 gf.payment_mode, gf.invoice_id, gf.notes,
                 gf.created_at, gf.updated_at, gf.version
          FROM govt_fee_entries gf
          LEFT JOIN customers c ON c.id = gf.customer_id
          LEFT JOIN invoices i ON i.id = gf.invoice_id
          WHERE gf.id = ? AND gf.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'physical_documents':
        rows = await db.rawQuery(
          '''
          SELECT c.sync_id AS customer_sync_id,
                 c.name AS customer_name,
                 c.business_name AS business_name,
                 c.mobile AS customer_mobile,
                 pd.customer_id, pd.doc_item, pd.doc_category,
                 pd.rack_location, pd.received_date, pd.returned_date,
                 pd.status, pd.handed_by, pd.received_by_staff, pd.notes,
                 pd.created_at, pd.updated_at, pd.version
          FROM physical_documents pd
          LEFT JOIN customers c ON c.id = pd.customer_id
          WHERE pd.id = ? AND pd.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'staff_payroll':
        rows = await db.rawQuery(
          '''
          SELECT ex.sync_id AS expense_sync_id,
                 sp.staff_name, sp.role, sp.salary_month, sp.working_days,
                 sp.present_days, sp.leave_days, sp.basic_salary,
                 sp.filing_commission, sp.bonus, sp.deductions,
                 sp.net_payable, sp.payment_status, sp.paid_date,
                 sp.payment_mode, sp.expense_id, sp.notes,
                 sp.created_at, sp.updated_at, sp.version
          FROM staff_payroll sp
          LEFT JOIN expenses ex ON ex.id = sp.expense_id
          WHERE sp.id = ? AND sp.sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      case 'whatsapp_templates':
        rows = await db.rawQuery(
          '''
          SELECT title, category, lang, body, is_default, notes,
                 created_at, updated_at, version
          FROM whatsapp_templates
          WHERE id = ? AND sync_id = ?
          LIMIT 1
          ''',
          [localId, syncId],
        );
        break;

      default:
        throw StateError('Unsupported local sync entity.');
    }

    if (rows.isEmpty) {
      return null;
    }

    final dataMap = Map<String, dynamic>.from(rows.first);
    if (entityType == 'invoices') {
      final items = await getInvoiceItems(localId);
      dataMap['items'] = items.map((e) {
        final clean = Map<String, dynamic>.from(e)
          ..remove('id')
          ..remove('invoice_id')
          ..remove('cloud_id')
          ..remove('sync_status');
        return clean;
      }).toList();
    }
    payload['data'] = dataMap;
    return payload;
  }

  /// Ensures local records across customers, invoices, and payments are
  /// assigned a valid sync_id and enqueued into sync_queue so they are pushed to Firestore.
  Future<int> queueAllLocalRecordsForSync() async {
    final db = await database;
    return _enqueueTablesForSync(db, forceAll: false);
  }

  /// Marks all local records across customers, invoices, and payments as pending
  /// and enqueues them into sync_queue for a complete Cloud re-upload.
  Future<int> forceQueueAllLocalRecordsForSync() async {
    final db = await database;
    return _enqueueTablesForSync(db, forceAll: true);
  }

  Future<int> _enqueueTablesForSync(
    Database db, {
    required bool forceAll,
  }) async {
    int queued = 0;
    const tables = [
      'firm_profiles',
      'customers',
      'invoices',
      'payments',
      'expenses',
      'catalog_items',
      'compliance_filings',
      'recurring_retainers',
      'client_documents',
      'cheque_pdc_entries',
      'advance_tax_challans',
      'staff_tasks',
      'client_credentials',
      'tax_notices',
      'purchase_bills',
      'fixed_assets',
      'time_logs',
      'tds_returns',
      'audit_checklists',
      'contra_transfers',
      'service_jobs',
      'client_enquiries',
      'client_licenses',
      'govt_fee_entries',
      'physical_documents',
      'staff_payroll',
      'whatsapp_templates',
    ];

    for (final table in tables) {
      try {
        final placeholderGuard =
            table == 'customers' ? ' AND COALESCE(is_placeholder, 0) = 0' : '';
        await db.execute('''
          UPDATE $table
          SET sync_id = COALESCE(NULLIF(sync_id, ''), $_uuidSql),
              created_at = COALESCE(created_at, strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
              updated_at = COALESCE(updated_at, created_at, strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
              sync_status = 'pending',
              version = CASE WHEN version IS NULL OR version < 1 THEN 1 ELSE version END
          WHERE (sync_id IS NULL OR sync_id = ''
             OR (sync_status IS NULL OR sync_status <> 'pending')
                ${forceAll ? '' : "AND COALESCE(sync_status, '') <> 'synced'"}
             OR version IS NULL OR version < 1)$placeholderGuard
        ''');

        if (forceAll) {
          // Reset previous failed attempts in sync_queue so forced re-upload retries
          await db.execute('''
            UPDATE sync_queue
            SET attempts = 0, last_error = NULL
            WHERE entity_type = '$table';
          ''');
        }

        final int inserted = await db.rawInsert('''
          INSERT ${forceAll ? 'OR REPLACE' : 'OR IGNORE'} INTO sync_queue (
            entity_type, local_id, sync_id, operation,
            record_version, created_at, attempts, last_error
          )
          SELECT '$table', id, sync_id,
                 CASE WHEN deleted_at IS NULL THEN 'upsert' ELSE 'delete' END,
                 version,
                 COALESCE(updated_at, strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
                 0,
                 NULL
          FROM $table
          WHERE sync_id IS NOT NULL AND sync_id <> ''
            $placeholderGuard
            ${forceAll ? '' : "AND COALESCE(sync_status, 'pending') <> 'synced'"}
        ''');
        queued += inserted;
      } catch (_) {}
    }
    return queued;
  }

  /// Resets failed sync_queue items (attempts >= 5) so they can be retried.
  Future<int> resetFailedSyncQueueItems() async {
    final db = await database;
    return db.rawUpdate(
      'UPDATE sync_queue SET attempts = 0, last_error = NULL WHERE attempts >= 5',
    );
  }

  /// Returns per-entity pending upload counts and failed item count from sync_queue.
  Future<Map<String, int>> getPendingBreakdownByEntity() async {
    final db = await database;
    final counts = <String, int>{
      'firm_profiles': 0,
      'customers': 0,
      'invoices': 0,
      'payments': 0,
      'expenses': 0,
      'catalog_items': 0,
      'compliance_filings': 0,
      'recurring_retainers': 0,
      'client_documents': 0,
      'cheque_pdc_entries': 0,
      'advance_tax_challans': 0,
      'staff_tasks': 0,
      'client_credentials': 0,
      'tax_notices': 0,
      'purchase_bills': 0,
      'fixed_assets': 0,
      'time_logs': 0,
      'tds_returns': 0,
      'audit_checklists': 0,
      'contra_transfers': 0,
      'service_jobs': 0,
      'client_enquiries': 0,
      'client_licenses': 0,
      'govt_fee_entries': 0,
      'physical_documents': 0,
      'staff_payroll': 0,
      'whatsapp_templates': 0,
      'failed': 0,
    };

    const activeTypesSql =
        "('firm_profiles', 'customers', 'invoices', 'payments', 'expenses', 'catalog_items', 'compliance_filings', 'recurring_retainers', 'client_documents', 'cheque_pdc_entries', 'advance_tax_challans', 'staff_tasks', 'client_credentials', 'tax_notices', 'purchase_bills', 'fixed_assets', 'time_logs', 'tds_returns', 'audit_checklists', 'contra_transfers', 'service_jobs', 'client_enquiries', 'client_licenses', 'govt_fee_entries', 'physical_documents', 'staff_payroll', 'whatsapp_templates')";

    final pendingRows = await db.rawQuery('''
      SELECT entity_type, COUNT(*) AS cnt
      FROM sync_queue
      WHERE attempts < 5 AND entity_type IN $activeTypesSql
      GROUP BY entity_type
    ''');
    for (final row in pendingRows) {
      final type = row['entity_type']?.toString() ?? '';
      if (counts.containsKey(type)) {
        counts[type] = (row['cnt'] as num?)?.toInt() ?? 0;
      }
    }

    counts['failed'] = Sqflite.firstIntValue(
          await db.rawQuery(
            "SELECT COUNT(*) FROM sync_queue WHERE attempts >= 5 AND entity_type IN $activeTypesSql",
          ),
        ) ??
        0;
    return counts;
  }

  /// Returns human-readable pending and failed sync_queue entries for inspection.
  Future<List<Map<String, dynamic>>> getSyncQueuePreview({
    int limit = 40,
  }) async {
    final db = await database;
    final safeLimit = limit < 1 ? 1 : (limit > 200 ? 200 : limit);
    final rows = await db.rawQuery(
      '''
      SELECT sq.id,
             sq.entity_type,
             sq.local_id,
             sq.sync_id,
             sq.operation,
             sq.record_version,
             sq.attempts,
             sq.last_error,
             sq.created_at,
             CASE sq.entity_type
               WHEN 'firm_profiles' THEN COALESCE(NULLIF(fp.firm_name, ''), 'Firm #' || sq.local_id)
               WHEN 'customers' THEN COALESCE(
                 NULLIF(c.business_name, ''),
                 NULLIF(c.name, ''),
                 'Client #' || sq.local_id
               )
               WHEN 'invoices' THEN COALESCE(
                 NULLIF(i.invoice_number, ''),
                 'Invoice #' || sq.local_id
               )
               WHEN 'payments' THEN 'Payment ₹' || printf('%.2f', COALESCE(p.amount, 0)) || ' (' || COALESCE(NULLIF(p.payment_mode, ''), 'CASH') || ')'
               WHEN 'expenses' THEN COALESCE(NULLIF(ex.title, ''), 'Expense #' || sq.local_id)
               WHEN 'catalog_items' THEN COALESCE(NULLIF(ci.name, ''), 'Item #' || sq.local_id)
               WHEN 'compliance_filings' THEN COALESCE(NULLIF(cf.filing_type, ''), 'Filing') || ' • ' || COALESCE(cf.period_label, '')
               WHEN 'recurring_retainers' THEN COALESCE(NULLIF(rr.service_name, ''), 'Retainer #' || sq.local_id)
               WHEN 'client_documents' THEN COALESCE(NULLIF(cd.title, ''), 'Doc #' || sq.local_id)
               WHEN 'cheque_pdc_entries' THEN 'Cheque #' || COALESCE(NULLIF(cp.cheque_number, ''), sq.local_id || '')
               WHEN 'advance_tax_challans' THEN COALESCE(NULLIF(atx.quarter, ''), 'Advance Tax')
               WHEN 'staff_tasks' THEN COALESCE(NULLIF(st.title, ''), 'Task #' || sq.local_id)
               WHEN 'client_credentials' THEN COALESCE(NULLIF(cc.portal_name, ''), 'Portal Cred')
               WHEN 'tax_notices' THEN COALESCE(NULLIF(tn.section_code, ''), 'Tax Notice')
               WHEN 'purchase_bills' THEN COALESCE(NULLIF(pb.bill_number, ''), 'Purchase #' || sq.local_id)
               WHEN 'fixed_assets' THEN COALESCE(NULLIF(fa.asset_name, ''), 'Asset #' || sq.local_id)
               WHEN 'time_logs' THEN COALESCE(NULLIF(tl.task_title, ''), 'Time #' || sq.local_id)
               WHEN 'tds_returns' THEN COALESCE(tr.form_type, '26Q') || ' • ' || COALESCE(tr.quarter, 'Q1')
               WHEN 'audit_checklists' THEN COALESCE(NULLIF(ac.item_title, ''), 'Checklist #' || sq.local_id)
               WHEN 'contra_transfers' THEN COALESCE(ct.from_account, 'Cash') || ' -> ' || COALESCE(ct.to_account, 'Bank')
               WHEN 'service_jobs' THEN COALESCE(NULLIF(sj.job_title, ''), 'Job #' || sq.local_id)
               WHEN 'client_enquiries' THEN COALESCE(NULLIF(ce.prospect_name, ''), 'Lead #' || sq.local_id)
               WHEN 'client_licenses' THEN COALESCE(cl.license_type, 'License') || ' #' || COALESCE(NULLIF(cl.license_number, ''), sq.local_id || '')
               WHEN 'govt_fee_entries' THEN COALESCE(NULLIF(gf.description, ''), 'Govt Fee #' || sq.local_id)
               WHEN 'physical_documents' THEN COALESCE(NULLIF(pd.doc_item, ''), 'Doc #' || sq.local_id)
               WHEN 'staff_payroll' THEN COALESCE(NULLIF(sp.staff_name, ''), 'Payroll #' || sq.local_id)
               WHEN 'whatsapp_templates' THEN COALESCE(NULLIF(wt.title, ''), 'Template #' || sq.local_id)
               ELSE sq.entity_type || ' #' || sq.local_id
             END AS display_label,
             CASE sq.entity_type
               WHEN 'firm_profiles' THEN COALESCE(fp.invoice_prefix, '')
               WHEN 'customers' THEN COALESCE(c.mobile, '')
               WHEN 'invoices' THEN COALESCE(NULLIF(ic.business_name, ''), NULLIF(ic.name, ''), '')
               WHEN 'payments' THEN COALESCE(NULLIF(pc.business_name, ''), NULLIF(pc.name, ''), '')
               WHEN 'expenses' THEN COALESCE(ex.category, '')
               WHEN 'catalog_items' THEN COALESCE(ci.hsn_sac, '')
               WHEN 'compliance_filings' THEN COALESCE(NULLIF(cfc.business_name, ''), NULLIF(cfc.name, ''), '')
               WHEN 'recurring_retainers' THEN COALESCE(NULLIF(rrc.business_name, ''), NULLIF(rrc.name, ''), '')
               WHEN 'client_documents' THEN COALESCE(cd.doc_category, '')
               WHEN 'cheque_pdc_entries' THEN COALESCE(cp.status, '')
               WHEN 'advance_tax_challans' THEN COALESCE(atx.fy_label, '')
               WHEN 'staff_tasks' THEN COALESCE(st.assigned_to, '')
               WHEN 'client_credentials' THEN COALESCE(cc.login_id, '')
               WHEN 'tax_notices' THEN COALESCE(tn.status, '')
               WHEN 'purchase_bills' THEN COALESCE(pb.vendor_name, '')
               WHEN 'fixed_assets' THEN COALESCE(fa.asset_block, '')
               WHEN 'time_logs' THEN COALESCE(tl.staff_name, '')
               WHEN 'tds_returns' THEN COALESCE(tr.status, '')
               WHEN 'audit_checklists' THEN COALESCE(ac.engagement_type, '')
               WHEN 'contra_transfers' THEN COALESCE(ct.transfer_date, '')
               WHEN 'service_jobs' THEN COALESCE(sj.status, '')
               WHEN 'client_enquiries' THEN COALESCE(ce.status, '')
               WHEN 'client_licenses' THEN COALESCE(cl.expiry_date, '')
               WHEN 'govt_fee_entries' THEN COALESCE(gf.fee_type, '')
               WHEN 'physical_documents' THEN COALESCE(pd.status, '')
               WHEN 'staff_payroll' THEN COALESCE(sp.salary_month, '')
               WHEN 'whatsapp_templates' THEN COALESCE(wt.category, '')
               ELSE ''
             END AS secondary_label
      FROM sync_queue sq
      LEFT JOIN firm_profiles fp ON sq.entity_type = 'firm_profiles' AND fp.id = sq.local_id
      LEFT JOIN customers c ON sq.entity_type = 'customers' AND c.id = sq.local_id
      LEFT JOIN invoices i ON sq.entity_type = 'invoices' AND i.id = sq.local_id
      LEFT JOIN customers ic ON sq.entity_type = 'invoices' AND ic.id = i.customer_id
      LEFT JOIN payments p ON sq.entity_type = 'payments' AND p.id = sq.local_id
      LEFT JOIN customers pc ON sq.entity_type = 'payments' AND pc.id = p.customer_id
      LEFT JOIN expenses ex ON sq.entity_type = 'expenses' AND ex.id = sq.local_id
      LEFT JOIN catalog_items ci ON sq.entity_type = 'catalog_items' AND ci.id = sq.local_id
      LEFT JOIN compliance_filings cf ON sq.entity_type = 'compliance_filings' AND cf.id = sq.local_id
      LEFT JOIN customers cfc ON sq.entity_type = 'compliance_filings' AND cfc.id = cf.customer_id
      LEFT JOIN recurring_retainers rr ON sq.entity_type = 'recurring_retainers' AND rr.id = sq.local_id
      LEFT JOIN customers rrc ON sq.entity_type = 'recurring_retainers' AND rrc.id = rr.customer_id
      LEFT JOIN client_documents cd ON sq.entity_type = 'client_documents' AND cd.id = sq.local_id
      LEFT JOIN cheque_pdc_entries cp ON sq.entity_type = 'cheque_pdc_entries' AND cp.id = sq.local_id
      LEFT JOIN advance_tax_challans atx ON sq.entity_type = 'advance_tax_challans' AND atx.id = sq.local_id
      LEFT JOIN staff_tasks st ON sq.entity_type = 'staff_tasks' AND st.id = sq.local_id
      LEFT JOIN client_credentials cc ON sq.entity_type = 'client_credentials' AND cc.id = sq.local_id
      LEFT JOIN tax_notices tn ON sq.entity_type = 'tax_notices' AND tn.id = sq.local_id
      LEFT JOIN purchase_bills pb ON sq.entity_type = 'purchase_bills' AND pb.id = sq.local_id
      LEFT JOIN fixed_assets fa ON sq.entity_type = 'fixed_assets' AND fa.id = sq.local_id
      LEFT JOIN time_logs tl ON sq.entity_type = 'time_logs' AND tl.id = sq.local_id
      LEFT JOIN tds_returns tr ON sq.entity_type = 'tds_returns' AND tr.id = sq.local_id
      LEFT JOIN audit_checklists ac ON sq.entity_type = 'audit_checklists' AND ac.id = sq.local_id
      LEFT JOIN contra_transfers ct ON sq.entity_type = 'contra_transfers' AND ct.id = sq.local_id
      LEFT JOIN service_jobs sj ON sq.entity_type = 'service_jobs' AND sj.id = sq.local_id
      LEFT JOIN client_enquiries ce ON sq.entity_type = 'client_enquiries' AND ce.id = sq.local_id
      LEFT JOIN client_licenses cl ON sq.entity_type = 'client_licenses' AND cl.id = sq.local_id
      LEFT JOIN govt_fee_entries gf ON sq.entity_type = 'govt_fee_entries' AND gf.id = sq.local_id
      LEFT JOIN physical_documents pd ON sq.entity_type = 'physical_documents' AND pd.id = sq.local_id
      LEFT JOIN staff_payroll sp ON sq.entity_type = 'staff_payroll' AND sp.id = sq.local_id
      LEFT JOIN whatsapp_templates wt ON sq.entity_type = 'whatsapp_templates' AND wt.id = sq.local_id
      WHERE sq.entity_type IN ('firm_profiles', 'customers', 'invoices', 'payments', 'expenses', 'catalog_items', 'compliance_filings', 'recurring_retainers', 'client_documents', 'cheque_pdc_entries', 'advance_tax_challans', 'staff_tasks', 'client_credentials', 'tax_notices', 'purchase_bills', 'fixed_assets', 'time_logs', 'tds_returns', 'audit_checklists', 'contra_transfers', 'service_jobs', 'client_enquiries', 'client_licenses', 'govt_fee_entries', 'physical_documents', 'staff_payroll', 'whatsapp_templates')
      ORDER BY sq.attempts DESC, sq.id ASC
      LIMIT ?
      ''',
      [safeLimit],
    );
    return rows;
  }

  // Return a bounded, dependency-ordered batch for sync push.
  Future<List<Map<String, dynamic>>> getPendingSyncQueue({
    int limit = 100,
    List<String>? entityTypes,
  }) async {
    final db = await database;
    final safeLimit = limit < 1 ? 1 : (limit > 500 ? 500 : limit);
    final filteredTypes = entityTypes
        ?.map((e) => e.trim())
        .where((e) => e.isNotEmpty && e != 'invoice_items')
        .toList();
    String whereClause = "attempts < 5 AND entity_type <> 'invoice_items'";
    List<Object?>? whereArgs;
    if (filteredTypes != null && filteredTypes.isNotEmpty) {
      final placeholders = List.filled(filteredTypes.length, '?').join(', ');
      whereClause =
          'attempts < 5 AND entity_type IN ($placeholders)';
      whereArgs = filteredTypes;
    }
    return db.query(
      'sync_queue',
      where: whereClause,
      whereArgs: whereArgs,
      orderBy: '''CASE entity_type
        WHEN 'firm_profiles' THEN 0
        WHEN 'customers' THEN 1
        WHEN 'invoices' THEN 2
        WHEN 'catalog_items' THEN 3
        WHEN 'expenses' THEN 4
        WHEN 'compliance_filings' THEN 5
        WHEN 'recurring_retainers' THEN 6
        WHEN 'payments' THEN 7
        WHEN 'client_documents' THEN 8
        WHEN 'cheque_pdc_entries' THEN 9
        WHEN 'advance_tax_challans' THEN 10
        WHEN 'staff_tasks' THEN 11
        WHEN 'client_credentials' THEN 12
        WHEN 'tax_notices' THEN 13
        WHEN 'purchase_bills' THEN 14
        WHEN 'fixed_assets' THEN 15
        WHEN 'time_logs' THEN 16
        WHEN 'tds_returns' THEN 17
        WHEN 'audit_checklists' THEN 18
        WHEN 'contra_transfers' THEN 19
        WHEN 'service_jobs' THEN 20
        WHEN 'client_enquiries' THEN 21
        WHEN 'client_licenses' THEN 22
        WHEN 'govt_fee_entries' THEN 23
        WHEN 'physical_documents' THEN 24
        WHEN 'staff_payroll' THEN 25
        WHEN 'whatsapp_templates' THEN 26
        ELSE 27
      END ASC, id ASC''',
      limit: safeLimit,
    );
  }

  // Call only after the server confirms this exact queue item was accepted.
  // If a newer local edit occurred while the request was in flight, keep it.
  Future<void> acknowledgeSyncQueueItem({
    required int queueId,
    required String entityType,
    required int localId,
    required String syncId,
    required int recordVersion,
    required int cloudId,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      await _acknowledgeQueueItemTxn(
        txn,
        queueId: queueId,
        entityType: entityType,
        localId: localId,
        syncId: syncId,
        recordVersion: recordVersion,
        cloudId: cloudId,
      );
    });
  }

  /// Acknowledges multiple committed queue items inside a single SQLite
  /// transaction to minimize disk fsync overhead during batch uploads.
  Future<void> acknowledgeSyncQueueBatch(
    List<Map<String, dynamic>> items, {
    int cloudId = 1,
  }) async {
    if (items.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      for (final item in items) {
        final queueId = (item['id'] as num?)?.toInt();
        final entityType = item['entity_type']?.toString() ?? '';
        final localId = (item['local_id'] as num?)?.toInt();
        final syncId = item['sync_id']?.toString() ?? '';
        final recordVersion = (item['record_version'] as num?)?.toInt();
        if (queueId == null || localId == null || recordVersion == null) {
          continue;
        }
        await _acknowledgeQueueItemTxn(
          txn,
          queueId: queueId,
          entityType: entityType,
          localId: localId,
          syncId: syncId,
          recordVersion: recordVersion,
          cloudId: cloudId,
        );
      }
    });
  }

  Future<void> _acknowledgeQueueItemTxn(
    Transaction txn, {
    required int queueId,
    required String entityType,
    required int localId,
    required String syncId,
    required int recordVersion,
    required int cloudId,
  }) async {
    final currentQueue = await txn.query(
      'sync_queue',
      where: 'id = ? AND entity_type = ? AND sync_id = ?',
      whereArgs: [queueId, entityType, syncId],
      limit: 1,
    );
    if (currentQueue.isEmpty) return;

    final currentVersion =
        (currentQueue.first['record_version'] as num?)?.toInt() ?? -1;
    if (currentVersion != recordVersion) return;

    if (!_syncEntityTables.contains(entityType)) {
      throw ArgumentError('Unsupported sync entity: $entityType');
    }

    final operation = currentQueue.first['operation']?.toString() ?? 'upsert';
    if (operation != 'delete') {
      await txn.update(
        entityType,
        {'cloud_id': cloudId, 'sync_status': 'synced'},
        where: "id = ? AND sync_id = ? AND version = ? AND sync_status = 'pending'",
        whereArgs: [localId, syncId, recordVersion],
      );
    }

    await txn.delete(
      'sync_queue',
      where: 'id = ? AND record_version = ?',
      whereArgs: [queueId, recordVersion],
    );
  }

  Future<void> recordSyncFailure({
    required int queueId,
    required String message,
  }) async {
    final db = await database;
    await db.rawUpdate(
      '''
      UPDATE sync_queue
      SET attempts = attempts + 1,
          last_error = ?
      WHERE id = ?
      ''',
      [message.length > 500 ? message.substring(0, 500) : message, queueId],
    );
  }

  // ============================================================
  // REMOTE CLOUD SYNC APPLY & LOOKUP METHODS
  // ============================================================

  Future<int?> getCustomerIdBySyncId(String syncId) async {
    final db = await database;
    final rows = await db.query(
      'customers',
      columns: ['id'],
      where: 'sync_id = ?',
      whereArgs: [syncId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return (rows.first['id'] as num).toInt();
  }

  Future<int?> getInvoiceIdBySyncId(String syncId) async {
    final db = await database;
    final rows = await db.query(
      'invoices',
      columns: ['id'],
      where: 'sync_id = ?',
      whereArgs: [syncId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return (rows.first['id'] as num).toInt();
  }

  Future<bool> _hasPendingDeleteTombstone(
    DatabaseExecutor db,
    String entityType,
    String syncId,
  ) async {
    final rows = await db.query(
      'sync_queue',
      columns: ['id'],
      where: "entity_type = ? AND sync_id = ? AND operation = 'delete'",
      whereArgs: [entityType, syncId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<bool> _prepareRemoteUpdate(
    DatabaseExecutor db, {
    required String entityType,
    required String syncId,
    required Map<String, dynamic> existingRow,
    required Map<String, dynamic> incomingData,
  }) async {
    final localStatus = existingRow['sync_status']?.toString() ?? '';
    final localVersion = _safeInt(existingRow['version']);
    final remoteVersion = _safeInt(incomingData['version'], 1);
    final localUpdated = existingRow['updated_at']?.toString() ?? '';
    final remoteUpdated = incomingData['updated_at']?.toString() ?? '';

    if (localVersion == 0) {
      return true;
    }

    if (localStatus == 'pending') {
      if (localVersion > remoteVersion) return false;
      if (localVersion == remoteVersion &&
          _compareTimestamps(localUpdated, remoteUpdated) >= 0) {
        return false;
      }
      await db.delete(
        'sync_queue',
        where: "entity_type = ? AND sync_id = ? AND operation = 'upsert'",
        whereArgs: [entityType, syncId],
      );
      return true;
    }

    if (localStatus == 'synced' &&
        localVersion == remoteVersion &&
        _compareTimestamps(localUpdated, remoteUpdated) == 0) {
      return false;
    }
    return true;
  }

  bool _shouldApplyRemoteDelete(
    Map<String, dynamic> existingRow,
    Map<String, dynamic> remote,
    String deletedAt,
  ) {
    final localStatus = existingRow['sync_status']?.toString() ?? '';
    final localVersion = _safeInt(existingRow['version']);
    if (localVersion == 0 || localStatus != 'pending') {
      return true;
    }
    final remoteVersion = _safeInt(remote['version'], 0);
    if (remoteVersion <= 0) {
      return false;
    }
    if (localVersion > remoteVersion) {
      return false;
    }
    if (localVersion == remoteVersion) {
      final localUpdated = existingRow['updated_at']?.toString() ?? '';
      if (_compareTimestamps(localUpdated, deletedAt) >= 0) {
        return false;
      }
    }
    return true;
  }

  Future<int?> _resolveOrCreateCustomerForRemoteTxn(
    Transaction txn,
    Map<String, dynamic> remote,
    String nowIso, {
    int? fallbackCustomerIdFromInvoice,
  }) async {
    final customerSyncId = remote['customer_sync_id']?.toString().trim() ?? '';
    if (customerSyncId.isNotEmpty) {
      if (await _hasPendingDeleteTombstone(txn, 'customers', customerSyncId)) {
        return null;
      }
      final rows = await txn.query(
        'customers',
        columns: ['id'],
        where: 'sync_id = ?',
        whereArgs: [customerSyncId],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        return _safeInt(rows.first['id']);
      }
    }

    if (fallbackCustomerIdFromInvoice != null &&
        fallbackCustomerIdFromInvoice > 0) {
      return fallbackCustomerIdFromInvoice;
    }

    final custName = (remote['customer_name']?.toString() ??
            remote['name']?.toString() ??
            '')
        .trim();
    final custMobile = (remote['customer_mobile']?.toString() ??
            remote['mobile']?.toString() ??
            '')
        .trim();

    if (customerSyncId.isEmpty) {
      if (custMobile.isNotEmpty) {
        final existingByMobile = await txn.query(
          'customers',
          columns: ['id'],
          where: 'mobile = ? AND COALESCE(is_placeholder, 0) = 0',
          whereArgs: [custMobile],
          limit: 1,
        );
        if (existingByMobile.isNotEmpty) {
          return _safeInt(existingByMobile.first['id']);
        }
      }
      if (custMobile.isEmpty && custName.isNotEmpty) {
        final existingByName = await txn.query(
          'customers',
          columns: ['id'],
          where: 'LOWER(TRIM(name)) = LOWER(?) AND COALESCE(is_placeholder, 0) = 0',
          whereArgs: [custName],
          limit: 1,
        );
        if (existingByName.isNotEmpty) {
          return _safeInt(existingByName.first['id']);
        }
      }
    }

    return await txn.insert('customers', {
      'sync_id': customerSyncId.isNotEmpty
          ? customerSyncId
          : 'cust_${DateTime.now().microsecondsSinceEpoch}_${++_placeholderSeq}',
      'name': custName.isNotEmpty ? custName : 'Customer',
      'mobile': custMobile,
      'business_name': remote['business_name']?.toString() ?? '',
      'email': remote['customer_email']?.toString() ??
          remote['email']?.toString() ??
          '',
      'address': remote['customer_address']?.toString() ??
          remote['address']?.toString() ??
          '',
      'gstin': remote['customer_gstin']?.toString() ??
          remote['gstin']?.toString() ??
          '',
      'pan': remote['customer_pan']?.toString() ??
          remote['pan']?.toString() ??
          '',
      'is_placeholder': 1,
      'version': 0,
      'sync_status': 'synced',
      'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
      'updated_at': '',
    });
  }

  Future<void> _advanceSequenceForNumberTxn(
    DatabaseExecutor db,
    String invoiceNumber, {
    String? activePrefix,
  }) async {
    final clean = invoiceNumber.trim();
    if (clean.isEmpty) return;
    final prefix = activePrefix ?? 'PSTC-INV-';
    final prefixMatch = RegExp(
      '^${RegExp.escape(prefix)}(\\d+)\$',
      caseSensitive: false,
    ).firstMatch(clean);
    final fyMatch = RegExp(
      r'^(.+/\d{2}-\d{2}/)(\d+)$',
      caseSensitive: false,
    ).firstMatch(clean);
    final defaultMatch = RegExp(
      r'^PSTC-INV-(\d+)$',
      caseSensitive: false,
    ).firstMatch(clean);
    final m = prefixMatch ?? fyMatch ?? defaultMatch;
    if (m == null) return;

    final String matchedPrefix;
    final int? numVal;
    if (prefixMatch != null) {
      matchedPrefix = prefix;
      numVal = int.tryParse(prefixMatch.group(1) ?? '');
    } else if (fyMatch != null) {
      matchedPrefix = fyMatch.group(1) ?? prefix;
      numVal = int.tryParse(fyMatch.group(2) ?? '');
    } else {
      matchedPrefix = 'PSTC-INV-';
      numVal = int.tryParse(defaultMatch!.group(1) ?? '');
    }
    if (numVal == null || numVal < 1 || numVal >= 999999) return;

    if (matchedPrefix.contains('/')) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS invoice_fy_sequence (
          prefix TEXT PRIMARY KEY,
          next_number INTEGER NOT NULL
        )
      ''');
      final rows = await db.query(
        'invoice_fy_sequence',
        where: 'prefix = ?',
        whereArgs: [matchedPrefix],
        limit: 1,
      );
      if (rows.isEmpty) {
        await db.insert('invoice_fy_sequence', {
          'prefix': matchedPrefix,
          'next_number': numVal + 1,
        });
      } else {
        final currentNext = (rows.first['next_number'] as num?)?.toInt() ?? 1;
        if (numVal >= currentNext) {
          await db.update(
            'invoice_fy_sequence',
            {'next_number': numVal + 1},
            where: 'prefix = ?',
            whereArgs: [matchedPrefix],
          );
        }
      }
      return;
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS invoice_sequence (
        id INTEGER PRIMARY KEY,
        next_number INTEGER NOT NULL
      )
    ''');
    final rows = await db.query('invoice_sequence', where: 'id = 1', limit: 1);
    if (rows.isEmpty) {
      await db.insert('invoice_sequence', {'id': 1, 'next_number': numVal + 1});
    } else {
      final currentNext = (rows.first['next_number'] as num?)?.toInt() ?? 1;
      if (numVal >= currentNext) {
        await db.update(
          'invoice_sequence',
          {'next_number': numVal + 1},
          where: 'id = 1',
        );
      }
    }
  }

  Future<void> _clearTargetedSyncQueue(
    DatabaseExecutor db,
    String entityType,
    Iterable<String> syncIds,
  ) async {
    final cleanIds = syncIds.where((s) => s.isNotEmpty).toSet().toList();
    if (cleanIds.isEmpty) return;
    final placeholders = List.filled(cleanIds.length, '?').join(', ');
    await db.delete(
      'sync_queue',
      where: 'entity_type = ? AND sync_id IN ($placeholders)',
      whereArgs: [entityType, ...cleanIds],
    );
  }

  Future<void> applyRemoteFirmProfile(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'firm_profiles',
            columns: ['id', 'sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) {
            return;
          }
          final totalFirms = Sqflite.firstIntValue(
                await txn.rawQuery('SELECT COUNT(*) FROM firm_profiles'),
              ) ??
              0;
          if (totalFirms <= 1) return;
          await txn.delete('firm_profiles', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'firm_profiles', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();
      final isDefault = _safeInt(remote['is_default'], 0) == 1 ? 1 : 0;
      final firmData = <String, dynamic>{
        'firm_name': remote['firm_name']?.toString() ?? 'PS TAX CONSULTANCY',
        'gstin': remote['gstin']?.toString() ?? '',
        'pan': remote['pan']?.toString() ?? '',
        'mobile': remote['mobile']?.toString() ?? '',
        'email': remote['email']?.toString() ?? '',
        'address': remote['address']?.toString() ?? '',
        'bank_name': remote['bank_name']?.toString() ?? '',
        'bank_account': remote['bank_account']?.toString() ?? '',
        'bank_ifsc': remote['bank_ifsc']?.toString() ?? '',
        'upi_id': remote['upi_id']?.toString() ?? '',
        'invoice_prefix': (remote['invoice_prefix']?.toString() ?? '').trim().isNotEmpty
            ? remote['invoice_prefix'].toString().trim()
            : 'PSTC-INV-',
        'is_default': isDefault,
        'sync_id': syncId,
        'version': remoteVersion,
        'sync_status': 'synced',
        'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
        'updated_at': _safeIsoString(remote['updated_at']) ?? nowIso,
        'deleted_at': null,
      };

      await db.transaction((txn) async {
        final existing = await txn.query(
          'firm_profiles',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'firm_profiles',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: firmData,
          )) {
            return;
          }
          if (isDefault == 1) {
            await txn.update(
              'firm_profiles',
              {'is_default': 0},
              where: 'sync_id <> ? AND COALESCE(sync_status, \'\') = \'synced\'',
              whereArgs: [syncId],
            );
          }
          await txn.update(
            'firm_profiles',
            firmData,
            where: 'sync_id = ?',
            whereArgs: [syncId],
          );
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'firm_profiles', syncId)) {
            return;
          }
          if (isDefault == 1) {
            await txn.update(
              'firm_profiles',
              {'is_default': 0},
              where: "COALESCE(sync_status, '') = 'synced'",
            );
          }
          await txn.insert('firm_profiles', firmData);
        }
      });

      if (isDefault == 1) {
        final prefs = await SharedPreferences.getInstance();
        final dirtyProfile = prefs.getBool('business_profile_dirty') ?? false;
        final dirtyBank = prefs.getBool('bank_details_dirty') ?? false;
        final saved = await db.query(
          'firm_profiles',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        if (saved.isNotEmpty && !dirtyProfile && !dirtyBank) {
          await syncActiveFirmToPrefs(saved.first);
        }
      }
    });
  }

  /// Keeps the pre-seeded placeholder firm row synchronized with pulled company
  /// profile & bank preferences when no custom firm sync overrides it.
  Future<void> syncDefaultPlaceholderFirmFromPrefs() async {
    final db = await database;
    final prefs = await SharedPreferences.getInstance();
    final rows = await db.query(
      'firm_profiles',
      where: "sync_id = 'default_firm_1' AND COALESCE(sync_status, 'synced') = 'synced'",
      limit: 1,
    );
    if (rows.isEmpty) return;
    final bizName = (prefs.getString('business_name') ?? '').trim();
    if (bizName.isEmpty) return;
    final invPrefix = (prefs.getString('invoice_prefix') ?? '').trim();
    await db.update(
      'firm_profiles',
      {
        'firm_name': bizName,
        'gstin': prefs.getString('business_gstin') ?? '',
        'pan': prefs.getString('business_pan') ?? '',
        'mobile': prefs.getString('business_mobile') ??
            prefs.getString('business_phone') ??
            '',
        'email': prefs.getString('business_email') ?? '',
        'address': prefs.getString('business_address') ?? '',
        'bank_name': prefs.getString('bank_name') ?? '',
        'bank_account': prefs.getString('bank_account_number') ??
            prefs.getString('account_number') ??
            prefs.getString('bank_account') ??
            '',
        'bank_ifsc': prefs.getString('bank_ifsc') ??
            prefs.getString('ifsc_code') ??
            '',
        'upi_id': prefs.getString('upi_id') ??
            prefs.getString('bank_upi') ??
            prefs.getString('business_upi') ??
            '',
        if (invPrefix.isNotEmpty) 'invoice_prefix': invPrefix,
      },
      where: 'id = ?',
      whereArgs: [(rows.first['id'] as num).toInt()],
    );
  }

  /// Resolves out-of-order converted quotation links and advances invoice
  /// numbering sequences after a batch pull from Firestore.
  Future<void> reconcileRemoteInvoiceLinksAndSequences() async {
    final db = await database;
    final activePrefix = await _resolveInvoicePrefix();
    await db.transaction((txn) async {
      await txn.rawUpdate('''
        UPDATE invoices
        SET converted_from_id = (
          SELECT src.id FROM invoices src
          WHERE src.sync_id = invoices.converted_from_sync_id
          LIMIT 1
        )
        WHERE converted_from_sync_id IS NOT NULL
          AND converted_from_sync_id <> ''
          AND converted_from_id IS NULL
      ''');

      final invRows = await txn.query(
        'invoices',
        columns: ['invoice_number', 'doc_type'],
        where: _realInvoiceFilter,
      );
      for (final row in invRows) {
        final numStr = row['invoice_number']?.toString() ?? '';
        await _advanceSequenceForNumberTxn(
          txn,
          numStr,
          activePrefix: activePrefix,
        );
      }
    });
  }

  Future<void> applyRemoteCustomer(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existingCust = await txn.query(
            'customers',
            columns: ['id', 'sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existingCust.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existingCust.first, remote, deletedAt)) {
            return;
          }
          final custId = _safeInt(existingCust.first['id']);
          const childTables = <String>[
            'payments',
            'invoices',
            'compliance_filings',
            'recurring_retainers',
            'client_documents',
            'cheque_pdc_entries',
            'advance_tax_challans',
            'staff_tasks',
            'client_credentials',
            'tax_notices',
            'purchase_bills',
            'fixed_assets',
            'time_logs',
            'tds_returns',
            'audit_checklists',
            'service_jobs',
            'client_licenses',
            'govt_fee_entries',
            'physical_documents',
          ];
          final childSyncs = <String, List<String>>{};
          for (final tbl in childTables) {
            final rows = await txn.query(
              tbl,
              columns: ['sync_id'],
              where: 'customer_id = ?',
              whereArgs: [custId],
            );
            childSyncs[tbl] =
                rows.map((r) => r['sync_id']?.toString() ?? '').toList();
          }

          await _deleteCustomerCascade(txn, custId, restoreStock: false);

          for (final entry in childSyncs.entries) {
            await _clearTargetedSyncQueue(txn, entry.key, entry.value);
          }
          await _clearTargetedSyncQueue(txn, 'customers', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      final customerData = <String, dynamic>{
        'name': remote['name']?.toString() ?? '',
        'business_name': remote['business_name']?.toString(),
        'mobile': remote['mobile']?.toString() ?? '',
        'email': remote['email']?.toString(),
        'address': remote['address']?.toString(),
        'gstin': remote['gstin']?.toString(),
        'pan': remote['pan']?.toString(),
        'dsc_expiry_date': _safeIsoString(remote['dsc_expiry_date']),
        'dob': _safeIsoString(remote['dob']),
        if (remote['gst_scheme'] != null)
          'gst_scheme': remote['gst_scheme'].toString(),
        'is_placeholder': 0,
        'sync_id': syncId,
        'version': remoteVersion,
        'sync_status': 'synced',
        'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
        'updated_at': _safeIsoString(remote['updated_at']) ?? nowIso,
        'deleted_at': null,
      };

      await db.transaction((txn) async {
        final existing = await txn.query(
          'customers',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );

        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'customers',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: customerData,
          )) {
            return;
          }
          await txn.update(
            'customers',
            customerData,
            where: 'sync_id = ?',
            whereArgs: [syncId],
          );
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'customers', syncId)) {
            return;
          }
          await txn.insert('customers', customerData);
        }
      });
    });
  }

  Future<void> applyRemoteInvoice(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existingInv = await txn.query(
            'invoices',
            columns: ['id', 'sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existingInv.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existingInv.first, remote, deletedAt)) {
            return;
          }
          final invId = _safeInt(existingInv.first['id']);
          final payRows = await txn.query(
            'payments',
            columns: ['sync_id'],
            where: 'invoice_id = ?',
            whereArgs: [invId],
          );
          final chequeRows = await txn.query(
            'cheque_pdc_entries',
            columns: ['sync_id'],
            where: 'invoice_id = ?',
            whereArgs: [invId],
          );
          await _deleteInvoiceCascade(txn, invId, restoreStock: false);
          await _clearTargetedSyncQueue(
            txn,
            'payments',
            payRows.map((r) => r['sync_id']?.toString() ?? ''),
          );
          await _clearTargetedSyncQueue(
            txn,
            'cheque_pdc_entries',
            chequeRows.map((r) => r['sync_id']?.toString() ?? ''),
          );
          await _clearTargetedSyncQueue(txn, 'invoices', [syncId]);
        });
        return;
      }

      final activePrefix = await _resolveInvoicePrefix();
      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();
      final convertedFromSyncId =
          remote['converted_from_sync_id']?.toString() ?? '';
      final firmSyncId = remote['firm_sync_id']?.toString().trim() ?? '';
      int? convertedFromId;
      if (convertedFromSyncId.isNotEmpty) {
        convertedFromId = await getInvoiceIdBySyncId(convertedFromSyncId);
      }

      final rawDocType =
          (remote['doc_type']?.toString() ?? 'INVOICE').trim().toUpperCase();
      final docType = rawDocType.isEmpty ? 'INVOICE' : rawDocType;

      final hasItemsList = remote.containsKey('items') && remote['items'] is List;
      final itemsRaw = hasItemsList ? remote['items'] as List : null;
      final items = itemsRaw != null
          ? itemsRaw
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : <Map<String, dynamic>>[];

      await db.transaction((txn) async {
        final existing = await txn.query(
          'invoices',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );

        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          final checkData = <String, dynamic>{
            'version': remoteVersion,
            'updated_at': baseUpdated,
          };
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'invoices',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: checkData,
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'invoices', syncId)) {
            return;
          }
        }

        final localCustomerId =
            await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        if (localCustomerId == null) return;

        int? localFirmId;
        if (firmSyncId.isNotEmpty) {
          final firmRows = await txn.query(
            'firm_profiles',
            columns: ['id'],
            where: 'sync_id = ?',
            whereArgs: [firmSyncId],
            limit: 1,
          );
          if (firmRows.isNotEmpty) {
            localFirmId = _safeInt(firmRows.first['id']);
          }
        }

        final invoiceData = <String, dynamic>{
          'invoice_number': remote['invoice_number']?.toString() ?? '',
          'invoice_date': _safeIsoString(remote['invoice_date']) ?? '',
          'due_date': _safeIsoString(remote['due_date']),
          'customer_id': localCustomerId,
          if (localFirmId != null && localFirmId > 0) 'firm_id': localFirmId,
          'service': remote['service']?.toString() ?? '',
          'quantity': _safeDouble(remote['quantity'], 1.0),
          'rate': _safeDouble(remote['rate']),
          'gst_percent': _safeDouble(remote['gst_percent']),
          'gst_type': remote['gst_type']?.toString() ?? 'LOCAL',
          'subtotal': _safeDouble(remote['subtotal']),
          'cgst': _safeDouble(remote['cgst']),
          'sgst': _safeDouble(remote['sgst']),
          'igst': _safeDouble(remote['igst']),
          'gst_amount': _safeDouble(remote['gst_amount']),
          'discount_amount': _safeDouble(remote['discount_amount']),
          'discount_percent': _safeDouble(remote['discount_percent']),
          'round_off': _safeDouble(remote['round_off']),
          'tax_inclusive': _safeInt(remote['tax_inclusive'], 0),
          if (remote.containsKey('govt_fee_reimbursement'))
            'govt_fee_reimbursement':
                _safeDouble(remote['govt_fee_reimbursement']),
          'total': _safeDouble(remote['total']),
          'doc_type': docType,
          'notes': remote['notes']?.toString(),
          'converted_from_id': convertedFromId,
          'converted_from_sync_id':
              convertedFromSyncId.isNotEmpty ? convertedFromSyncId : null,
          'payment_status': remote['payment_status']?.toString() ?? 'PENDING',
          'paid_amount': _safeDouble(remote['paid_amount']),
          'payment_date': _safeIsoString(remote['payment_date']),
          'payment_mode': remote['payment_mode']?.toString(),
          'prepared_by': remote['prepared_by']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        int invoiceId;
        if (existing.isNotEmpty) {
          invoiceId = _safeInt(existing.first['id']);
          await txn.update(
            'invoices',
            invoiceData,
            where: 'id = ?',
            whereArgs: [invoiceId],
          );
          if (hasItemsList) {
            final oldItemRows = await txn.query(
              'invoice_items',
              columns: ['id'],
              where: 'invoice_id = ?',
              whereArgs: [invoiceId],
            );
            await txn.delete(
              'invoice_items',
              where: 'invoice_id = ?',
              whereArgs: [invoiceId],
            );
            final oldItemIds = oldItemRows
                .map((e) => (e['id'] as num?)?.toInt())
                .whereType<int>()
                .toList();
            if (oldItemIds.isNotEmpty) {
              final placeholders = List.filled(oldItemIds.length, '?').join(', ');
              await txn.delete(
                'sync_queue',
                where: "entity_type = 'invoice_items' AND local_id IN ($placeholders)",
                whereArgs: oldItemIds,
              );
            }
          }
        } else {
          invoiceId = await txn.insert('invoices', invoiceData);
        }

        if (hasItemsList) {
          for (final item in items) {
            final service =
                item['service']?.toString() ??
                item['description']?.toString() ??
                '';
            final desc = item['description']?.toString() ?? service;
            final totalVal = _safeDouble(item['total']);
            await txn.insert('invoice_items', {
              'invoice_id': invoiceId,
              'description': desc,
              'service': service,
              'sac_code': item['sac_code']?.toString() ?? '',
              'quantity': _safeDouble(item['quantity'], 1.0),
              'rate': _safeDouble(item['rate']),
              'gst_percent': _safeDouble(item['gst_percent']),
              'gst_type': item['gst_type']?.toString() ?? 'LOCAL',
              'subtotal': _safeDouble(item['subtotal']),
              'cgst': _safeDouble(item['cgst']),
              'sgst': _safeDouble(item['sgst']),
              'igst': _safeDouble(item['igst']),
              'gst_amount': _safeDouble(item['gst_amount']),
              'total': totalVal,
              'amount': _safeDouble(item['amount'], totalVal),
              'sync_status': 'synced',
            });
          }
        }

        if (docType == 'INVOICE') {
          await _advanceSequenceForNumberTxn(
            txn,
            invoiceData['invoice_number']?.toString() ?? '',
            activePrefix: activePrefix,
          );
        }

        // Link any out-of-order remote payments referencing this invoice_sync_id
        final relinked = await txn.update(
          'payments',
          {
            'invoice_id': invoiceId,
            'customer_id': localCustomerId,
            'sync_status': 'synced',
            'updated_at': nowIso,
          },
          where: 'invoice_sync_id = ? AND (invoice_id IS NULL OR invoice_id <= 0)',
          whereArgs: [syncId],
        );
        if (relinked > 0) {
          await _recalculateInvoiceFromPayments(
            txn,
            invoiceId,
            enqueueSync: false,
          );
        }
      });
    });
  }

  Future<void> applyRemotePayment(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existingPay = await txn.query(
            'payments',
            columns: ['invoice_id', 'sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existingPay.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existingPay.first, remote, deletedAt)) {
            return;
          }
          final linkedInvoiceId =
              (existingPay.first['invoice_id'] as num?)?.toInt();
          await txn.delete('payments', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'payments', [syncId]);
          if (linkedInvoiceId != null && linkedInvoiceId > 0) {
            await _recalculateInvoiceFromPayments(
              txn,
              linkedInvoiceId,
              enqueueSync: false,
            );
          }
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();
      final invoiceSyncId = remote['invoice_sync_id']?.toString().trim();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'payments',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );

        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'payments',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {
              'version': remoteVersion,
              'updated_at': baseUpdated,
            },
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'payments', syncId)) {
            return;
          }
        }

        int? localInvoiceId;
        int? invCustId;
        if (invoiceSyncId != null && invoiceSyncId.isNotEmpty) {
          if (await _hasPendingDeleteTombstone(txn, 'invoices', invoiceSyncId)) {
            return;
          }
          final invRows = await txn.query(
            'invoices',
            columns: ['id', 'customer_id'],
            where: 'sync_id = ?',
            whereArgs: [invoiceSyncId],
            limit: 1,
          );
          if (invRows.isNotEmpty) {
            localInvoiceId = _safeInt(invRows.first['id']);
            invCustId = (invRows.first['customer_id'] as num?)?.toInt();
          }
        }

        final localCustomerId = await _resolveOrCreateCustomerForRemoteTxn(
          txn,
          remote,
          nowIso,
          fallbackCustomerIdFromInvoice: invCustId,
        );
        if (localCustomerId == null) return;

        final paymentData = <String, dynamic>{
          'customer_id': localCustomerId,
          'invoice_id': localInvoiceId,
          'invoice_sync_id':
              (invoiceSyncId != null && invoiceSyncId.isNotEmpty)
                  ? invoiceSyncId
                  : null,
          'amount': _safeDouble(remote['amount']),
          'tds_amount': _safeDouble(remote['tds_amount']),
          'payment_date': _safeIsoString(remote['payment_date']) ?? '',
          'payment_mode': remote['payment_mode']?.toString() ?? 'CASH',
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update(
            'payments',
            paymentData,
            where: 'sync_id = ?',
            whereArgs: [syncId],
          );
        } else {
          await txn.insert('payments', paymentData);
        }

        if (localInvoiceId != null && localInvoiceId > 0) {
          await _recalculateInvoiceFromPayments(
            txn,
            localInvoiceId,
            enqueueSync: false,
          );
        }
      });
    });
  }

  Future<void> applyRemoteExpense(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'expenses',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) {
            return;
          }
          await txn.delete('expenses', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'expenses', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();
      final expenseData = <String, dynamic>{
        'title': remote['title']?.toString() ?? '',
        'category': remote['category']?.toString() ?? 'Office Rent',
        'vendor_name': remote['vendor_name']?.toString(),
        'vendor_gstin': remote['vendor_gstin']?.toString(),
        'invoice_no': remote['invoice_no']?.toString(),
        'amount': _safeDouble(remote['amount']),
        'gst_amount': _safeDouble(remote['gst_amount']),
        'gst_type': remote['gst_type']?.toString() ?? 'LOCAL',
        'payment_mode': remote['payment_mode']?.toString() ?? 'Cash',
        'expense_date': _safeIsoString(remote['expense_date']) ?? '',
        'receipt_ref': remote['receipt_ref']?.toString(),
        'receipt_name': remote['receipt_name']?.toString(),
        'receipt_b64': remote['receipt_b64']?.toString(),
        'notes': remote['notes']?.toString(),
        'sync_id': syncId,
        'version': remoteVersion,
        'sync_status': 'synced',
        'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
        'updated_at': _safeIsoString(remote['updated_at']) ?? nowIso,
        'deleted_at': null,
      };

      await db.transaction((txn) async {
        final existing = await txn.query(
          'expenses',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'expenses',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: expenseData,
          )) {
            return;
          }
          await txn.update(
            'expenses',
            expenseData,
            where: 'sync_id = ?',
            whereArgs: [syncId],
          );
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'expenses', syncId)) {
            return;
          }
          await txn.insert('expenses', expenseData);
        }
      });
    });
  }

  Future<void> applyRemoteCatalogItem(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'catalog_items',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) {
            return;
          }
          await txn.delete('catalog_items', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'catalog_items', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();
      final itemData = <String, dynamic>{
        'name': remote['name']?.toString() ?? '',
        'item_type': remote['item_type']?.toString() ?? 'SERVICE',
        'hsn_sac': remote['hsn_sac']?.toString() ?? '998233',
        'unit': remote['unit']?.toString() ?? 'Nos',
        'rate': _safeDouble(remote['rate']),
        'purchase_price': _safeDouble(remote['purchase_price']),
        'gst_percent': _safeDouble(remote['gst_percent'], 18.0),
        'track_stock': _safeInt(remote['track_stock'], 0),
        'stock_qty': _safeDouble(remote['stock_qty']),
        'low_stock_alert': _safeDouble(remote['low_stock_alert'], 5.0),
        'description': remote['description']?.toString(),
        'is_active': _safeInt(remote['is_active'], 1),
        'sync_id': syncId,
        'version': remoteVersion,
        'sync_status': 'synced',
        'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
        'updated_at': _safeIsoString(remote['updated_at']) ?? nowIso,
        'deleted_at': null,
      };

      await db.transaction((txn) async {
        final existing = await txn.query(
          'catalog_items',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'catalog_items',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: itemData,
          )) {
            return;
          }
          await txn.update(
            'catalog_items',
            itemData,
            where: 'sync_id = ?',
            whereArgs: [syncId],
          );
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'catalog_items', syncId)) {
            return;
          }
          await txn.insert('catalog_items', itemData);
        }
      });
    });
  }

  Future<void> applyRemoteComplianceFiling(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'compliance_filings',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) {
            return;
          }
          await txn.delete('compliance_filings', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'compliance_filings', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'compliance_filings',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'compliance_filings',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {
              'version': remoteVersion,
              'updated_at': baseUpdated,
            },
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(
              txn, 'compliance_filings', syncId)) {
            return;
          }
        }

        final localCustomerId =
            await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        if (localCustomerId == null) return;

        final filingData = <String, dynamic>{
          'customer_id': localCustomerId,
          'filing_type': remote['filing_type']?.toString() ?? 'GSTR-3B',
          'period_label': remote['period_label']?.toString() ?? '',
          'due_date': _safeIsoString(remote['due_date']) ?? '',
          'status': remote['status']?.toString() ?? 'PENDING',
          'filed_date': _safeIsoString(remote['filed_date']),
          'arn_ack_no': remote['arn_ack_no']?.toString(),
          'fee_amount': _safeDouble(remote['fee_amount']),
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update(
            'compliance_filings',
            filingData,
            where: 'sync_id = ?',
            whereArgs: [syncId],
          );
        } else {
          await txn.insert('compliance_filings', filingData);
        }
      });
    });
  }

  Future<void> applyRemoteRecurringRetainer(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'recurring_retainers',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) {
            return;
          }
          await txn.delete('recurring_retainers', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'recurring_retainers', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'recurring_retainers',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'recurring_retainers',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {
              'version': remoteVersion,
              'updated_at': baseUpdated,
            },
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(
              txn, 'recurring_retainers', syncId)) {
            return;
          }
        }

        final localCustomerId =
            await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        if (localCustomerId == null) return;

        final retainerData = <String, dynamic>{
          'customer_id': localCustomerId,
          'service_name': remote['service_name']?.toString() ?? 'GST Monthly Retainer',
          'hsn_sac': remote['hsn_sac']?.toString() ?? '998233',
          'rate': _safeDouble(remote['rate']),
          'gst_percent': _safeDouble(remote['gst_percent'], 18.0),
          'gst_type': remote['gst_type']?.toString() ?? 'LOCAL',
          'frequency': remote['frequency']?.toString() ?? 'MONTHLY',
          'next_due_date': _safeIsoString(remote['next_due_date']) ?? '',
          'last_billed_date': _safeIsoString(remote['last_billed_date']),
          'is_active': _safeInt(remote['is_active'], 1),
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update(
            'recurring_retainers',
            retainerData,
            where: 'sync_id = ?',
            whereArgs: [syncId],
          );
        } else {
          await txn.insert('recurring_retainers', retainerData);
        }
      });
    });
  }

  Future<void> applyRemoteClientDocument(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'client_documents',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) {
            return;
          }
          await txn.delete('client_documents', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'client_documents', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'client_documents',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'client_documents',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {
              'version': remoteVersion,
              'updated_at': baseUpdated,
            },
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'client_documents', syncId)) {
            return;
          }
        }

        final localCustomerId =
            await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        if (localCustomerId == null) return;

        final existingPath = existing.isNotEmpty
            ? (existing.first['file_path']?.toString() ?? '')
            : '';

        final docData = <String, dynamic>{
          'customer_id': localCustomerId,
          'fy_label': remote['fy_label']?.toString() ?? FinancialYear.current,
          'doc_category': remote['doc_category']?.toString() ?? 'OTHER',
          'title': remote['title']?.toString() ?? 'Document',
          'file_name': remote['file_name']?.toString() ?? '',
          'file_path': existingPath,
          'mime_type': remote['mime_type']?.toString() ?? 'application/octet-stream',
          'file_size_bytes': _safeInt(remote['file_size_bytes'], 0),
          'file_data_b64': remote['file_data_b64']?.toString(),
          'notes': remote['notes']?.toString(),
          'uploaded_by': remote['uploaded_by']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update(
            'client_documents',
            docData,
            where: 'sync_id = ?',
            whereArgs: [syncId],
          );
        } else {
          await txn.insert('client_documents', docData);
        }
      });
    });
  }

  Future<void> applyRemoteChequePdc(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'cheque_pdc_entries',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) {
            return;
          }
          await txn.delete('cheque_pdc_entries', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'cheque_pdc_entries', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'cheque_pdc_entries',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'cheque_pdc_entries',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {
              'version': remoteVersion,
              'updated_at': baseUpdated,
            },
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'cheque_pdc_entries', syncId)) {
            return;
          }
        }

        final localCustomerId =
            await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        if (localCustomerId == null) return;

        int? localInvoiceId;
        final invSyncId = remote['invoice_sync_id']?.toString().trim() ?? '';
        if (invSyncId.isNotEmpty) {
          final invRows = await txn.query(
            'invoices',
            columns: ['id'],
            where: 'sync_id = ?',
            whereArgs: [invSyncId],
            limit: 1,
          );
          if (invRows.isNotEmpty) {
            localInvoiceId = _safeInt(invRows.first['id']);
          }
        }

        int? localPaymentId;
        final paySyncId = remote['payment_sync_id']?.toString().trim() ?? '';
        if (paySyncId.isNotEmpty) {
          final payRows = await txn.query(
            'payments',
            columns: ['id'],
            where: 'sync_id = ?',
            whereArgs: [paySyncId],
            limit: 1,
          );
          if (payRows.isNotEmpty) {
            localPaymentId = _safeInt(payRows.first['id']);
          }
        }

        final chequeData = <String, dynamic>{
          'customer_id': localCustomerId,
          'invoice_id': localInvoiceId,
          'payment_id': localPaymentId,
          'cheque_number': remote['cheque_number']?.toString() ?? '',
          'bank_name': remote['bank_name']?.toString() ?? '',
          'amount': _safeDouble(remote['amount']),
          'issue_date': _safeIsoString(remote['issue_date']) ?? '',
          'deposit_date': _safeIsoString(remote['deposit_date']) ?? '',
          'status': remote['status']?.toString() ?? 'PENDING',
          'bounce_reason': remote['bounce_reason']?.toString(),
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update(
            'cheque_pdc_entries',
            chequeData,
            where: 'sync_id = ?',
            whereArgs: [syncId],
          );
        } else {
          await txn.insert('cheque_pdc_entries', chequeData);
        }
      });
    });
  }

  Future<void> applyRemoteAdvanceTaxChallan(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'advance_tax_challans',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) {
            return;
          }
          await txn.delete('advance_tax_challans', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'advance_tax_challans', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'advance_tax_challans',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'advance_tax_challans',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {
              'version': remoteVersion,
              'updated_at': baseUpdated,
            },
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'advance_tax_challans', syncId)) {
            return;
          }
        }

        final localCustomerId =
            await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        if (localCustomerId == null) return;

        final challanData = <String, dynamic>{
          'customer_id': localCustomerId,
          'fy_label': remote['fy_label']?.toString() ?? FinancialYear.current,
          'quarter': remote['quarter']?.toString() ?? 'Q1_JUN15',
          'estimated_total_tax': _safeDouble(remote['estimated_total_tax']),
          'challan_amount': _safeDouble(remote['challan_amount']),
          'bsr_code': remote['bsr_code']?.toString(),
          'challan_no': remote['challan_no']?.toString(),
          'payment_date': _safeIsoString(remote['payment_date']),
          'status': remote['status']?.toString() ?? 'PLANNED',
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update(
            'advance_tax_challans',
            challanData,
            where: 'sync_id = ?',
            whereArgs: [syncId],
          );
        } else {
          await txn.insert('advance_tax_challans', challanData);
        }
      });
    });
  }

  Future<void> applyRemoteStaffTask(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'staff_tasks',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) {
            return;
          }
          await txn.delete('staff_tasks', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'staff_tasks', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'staff_tasks',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'staff_tasks',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {
              'version': remoteVersion,
              'updated_at': baseUpdated,
            },
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'staff_tasks', syncId)) {
            return;
          }
        }

        int? localCustomerId;
        final custSyncId = remote['customer_sync_id']?.toString().trim() ?? '';
        if (custSyncId.isNotEmpty) {
          localCustomerId =
              await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        }

        final taskData = <String, dynamic>{
          'customer_id': localCustomerId,
          'title': remote['title']?.toString() ?? 'Task',
          'task_type': remote['task_type']?.toString() ?? 'GST',
          'assigned_to': remote['assigned_to']?.toString() ?? 'Admin / Proprietor',
          'priority': remote['priority']?.toString() ?? 'NORMAL',
          'due_date': _safeIsoString(remote['due_date']) ?? '',
          'status': remote['status']?.toString() ?? 'PENDING',
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update(
            'staff_tasks',
            taskData,
            where: 'sync_id = ?',
            whereArgs: [syncId],
          );
        } else {
          await txn.insert('staff_tasks', taskData);
        }
      });
    });
  }

  Future<void> applyRemoteClientCredential(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'client_credentials',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('client_credentials', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'client_credentials', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'client_credentials',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'client_credentials',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'client_credentials', syncId)) {
            return;
          }
        }

        final localCustomerId =
            await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        if (localCustomerId == null) return;

        final credData = <String, dynamic>{
          'customer_id': localCustomerId,
          'portal_name': remote['portal_name']?.toString() ?? 'INCOME_TAX',
          'login_id': remote['login_id']?.toString() ?? '',
          'password_secret': remote['password_secret']?.toString() ?? '',
          'portal_url': remote['portal_url']?.toString(),
          'recovery_hint': remote['recovery_hint']?.toString(),
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('client_credentials', credData, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('client_credentials', credData);
        }
      });
    });
  }

  Future<void> applyRemoteTaxNotice(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'tax_notices',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('tax_notices', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'tax_notices', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'tax_notices',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'tax_notices',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'tax_notices', syncId)) {
            return;
          }
        }

        final localCustomerId =
            await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        if (localCustomerId == null) return;

        final noticeData = <String, dynamic>{
          'customer_id': localCustomerId,
          'authority': remote['authority']?.toString() ?? 'INCOME_TAX',
          'section_code': remote['section_code']?.toString() ?? '',
          'din_number': remote['din_number']?.toString(),
          'notice_date': _safeIsoString(remote['notice_date']) ?? '',
          'due_date': _safeIsoString(remote['due_date']) ?? '',
          'hearing_date': _safeIsoString(remote['hearing_date']),
          'demand_amount': _safeDouble(remote['demand_amount']),
          'status': remote['status']?.toString() ?? 'RECEIVED',
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('tax_notices', noticeData, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('tax_notices', noticeData);
        }
      });
    });
  }

  Future<void> applyRemotePurchaseBill(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'purchase_bills',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('purchase_bills', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'purchase_bills', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'purchase_bills',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'purchase_bills',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'purchase_bills', syncId)) {
            return;
          }
        }

        int? localCustomerId;
        final custSyncId = remote['customer_sync_id']?.toString().trim() ?? '';
        if (custSyncId.isNotEmpty) {
          localCustomerId =
              await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        }

        final billData = <String, dynamic>{
          'customer_id': localCustomerId,
          'vendor_name': remote['vendor_name']?.toString() ?? '',
          'vendor_gstin': remote['vendor_gstin']?.toString(),
          'bill_number': remote['bill_number']?.toString() ?? '',
          'bill_date': _safeIsoString(remote['bill_date']) ?? '',
          'due_date': _safeIsoString(remote['due_date']),
          'doc_type': remote['doc_type']?.toString() ?? 'PURCHASE',
          'gst_type': remote['gst_type']?.toString() ?? 'LOCAL',
          'taxable_amount': _safeDouble(remote['taxable_amount']),
          'cgst': _safeDouble(remote['cgst']),
          'sgst': _safeDouble(remote['sgst']),
          'igst': _safeDouble(remote['igst']),
          'gst_amount': _safeDouble(remote['gst_amount']),
          'total': _safeDouble(remote['total']),
          'paid_amount': _safeDouble(remote['paid_amount']),
          'is_rcm': _safeInt(remote['is_rcm'], 0),
          'itc_eligible': _safeInt(remote['itc_eligible'], 1),
          'is_msme': _safeInt(remote['is_msme'], 0),
          'msme_udyam_no': remote['msme_udyam_no']?.toString(),
          'payment_status': remote['payment_status']?.toString() ?? 'PENDING',
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('purchase_bills', billData, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('purchase_bills', billData);
        }
      });
    });
  }

  Future<void> applyRemoteFixedAsset(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'fixed_assets',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('fixed_assets', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'fixed_assets', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'fixed_assets',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'fixed_assets',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'fixed_assets', syncId)) {
            return;
          }
        }

        int? localCustomerId;
        final custSyncId = remote['customer_sync_id']?.toString().trim() ?? '';
        if (custSyncId.isNotEmpty) {
          localCustomerId =
              await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        }

        final assetData = <String, dynamic>{
          'customer_id': localCustomerId,
          'asset_name': remote['asset_name']?.toString() ?? 'Asset',
          'asset_block': remote['asset_block']?.toString() ?? 'COMPUTER_40',
          'rate_percent': _safeDouble(remote['rate_percent'], 40.0),
          'put_to_use_date': _safeIsoString(remote['put_to_use_date']) ?? '',
          'opening_wdv': _safeDouble(remote['opening_wdv']),
          'additions_more_180': _safeDouble(remote['additions_more_180']),
          'additions_less_180': _safeDouble(remote['additions_less_180']),
          'deletions': _safeDouble(remote['deletions']),
          'fy_label': remote['fy_label']?.toString() ?? FinancialYear.current,
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('fixed_assets', assetData, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('fixed_assets', assetData);
        }
      });
    });
  }

  Future<void> applyRemoteTimeLog(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'time_logs',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('time_logs', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'time_logs', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'time_logs',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'time_logs',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'time_logs', syncId)) return;
        }

        final localCustomerId =
            await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        if (localCustomerId == null) return;

        int? localInvId;
        final invSyncId = remote['invoice_sync_id']?.toString().trim() ?? '';
        if (invSyncId.isNotEmpty) {
          final invRows = await txn.query(
            'invoices',
            columns: ['id'],
            where: 'sync_id = ?',
            whereArgs: [invSyncId],
            limit: 1,
          );
          if (invRows.isNotEmpty) localInvId = _safeInt(invRows.first['id']);
        }

        final data = <String, dynamic>{
          'customer_id': localCustomerId,
          'staff_name': remote['staff_name']?.toString() ?? 'Admin / Proprietor',
          'task_title': remote['task_title']?.toString() ?? 'Work Log',
          'work_date': _safeIsoString(remote['work_date']) ?? '',
          'duration_minutes': _safeInt(remote['duration_minutes'], 0),
          'hourly_rate': _safeDouble(remote['hourly_rate']),
          'billable_amount': _safeDouble(remote['billable_amount']),
          'is_billed': _safeInt(remote['is_billed'], 0),
          'invoice_id': localInvId,
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('time_logs', data, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('time_logs', data);
        }
      });
    });
  }

  Future<void> applyRemoteTdsReturn(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'tds_returns',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('tds_returns', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'tds_returns', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'tds_returns',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'tds_returns',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'tds_returns', syncId)) return;
        }

        final localCustomerId =
            await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        if (localCustomerId == null) return;

        final data = <String, dynamic>{
          'customer_id': localCustomerId,
          'fy_label': remote['fy_label']?.toString() ?? FinancialYear.current,
          'quarter': remote['quarter']?.toString() ?? 'Q1',
          'form_type': remote['form_type']?.toString() ?? '26Q',
          'bsr_code': remote['bsr_code']?.toString(),
          'challan_serial_no': remote['challan_serial_no']?.toString(),
          'challan_date': _safeIsoString(remote['challan_date']),
          'challan_amount': _safeDouble(remote['challan_amount']),
          'deductee_pan': remote['deductee_pan']?.toString(),
          'deductee_name': remote['deductee_name']?.toString(),
          'section_code': remote['section_code']?.toString() ?? '194J',
          'gross_paid': _safeDouble(remote['gross_paid']),
          'tds_deducted': _safeDouble(remote['tds_deducted']),
          'status': remote['status']?.toString() ?? 'DRAFT',
          'ack_token_no': remote['ack_token_no']?.toString(),
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('tds_returns', data, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('tds_returns', data);
        }
      });
    });
  }

  Future<void> applyRemoteAuditChecklist(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'audit_checklists',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('audit_checklists', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'audit_checklists', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'audit_checklists',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'audit_checklists',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'audit_checklists', syncId)) return;
        }

        final localCustomerId =
            await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        if (localCustomerId == null) return;

        final data = <String, dynamic>{
          'customer_id': localCustomerId,
          'fy_label': remote['fy_label']?.toString() ?? FinancialYear.current,
          'engagement_type': remote['engagement_type']?.toString() ?? 'ITR',
          'item_title': remote['item_title']?.toString() ?? 'Document',
          'status': remote['status']?.toString() ?? 'PENDING',
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('audit_checklists', data, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('audit_checklists', data);
        }
      });
    });
  }

  Future<void> applyRemoteContraTransfer(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'contra_transfers',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('contra_transfers', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'contra_transfers', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'contra_transfers',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'contra_transfers',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'contra_transfers', syncId)) return;
        }

        final data = <String, dynamic>{
          'transfer_date': _safeIsoString(remote['transfer_date']) ?? '',
          'from_account': remote['from_account']?.toString() ?? 'Cash',
          'to_account': remote['to_account']?.toString() ?? 'Bank',
          'amount': _safeDouble(remote['amount']),
          'reference_no': remote['reference_no']?.toString(),
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('contra_transfers', data, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('contra_transfers', data);
        }
      });
    });
  }

  Future<void> applyRemoteServiceJob(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'service_jobs',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('service_jobs', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'service_jobs', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'service_jobs',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'service_jobs',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'service_jobs', syncId)) return;
        }

        int? localCustomerId;
        final custSyncId = remote['customer_sync_id']?.toString().trim() ?? '';
        if (custSyncId.isNotEmpty) {
          localCustomerId =
              await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        }

        int? localInvoiceId;
        final invSyncId = remote['invoice_sync_id']?.toString().trim() ?? '';
        if (invSyncId.isNotEmpty) {
          final invRows = await txn.query(
            'invoices',
            columns: ['id'],
            where: 'sync_id = ?',
            whereArgs: [invSyncId],
            limit: 1,
          );
          if (invRows.isNotEmpty) {
            localInvoiceId = _safeInt(invRows.first['id']);
          }
        }

        final data = <String, dynamic>{
          'customer_id': localCustomerId,
          'client_name': remote['client_name']?.toString() ?? '',
          'client_mobile': remote['client_mobile']?.toString(),
          'job_type': remote['job_type']?.toString() ?? 'GST_REG',
          'job_title': remote['job_title']?.toString() ?? 'Service Job',
          'status': remote['status']?.toString() ?? 'DOCS_PENDING',
          'arn_reference': remote['arn_reference']?.toString(),
          'applied_date': _safeIsoString(remote['applied_date']),
          'target_date': _safeIsoString(remote['target_date']),
          'completed_date': _safeIsoString(remote['completed_date']),
          'fee_quoted': _safeDouble(remote['fee_quoted']),
          'govt_fee': _safeDouble(remote['govt_fee']),
          'invoice_id': localInvoiceId,
          'assigned_staff': remote['assigned_staff']?.toString(),
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('service_jobs', data, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('service_jobs', data);
        }
      });
    });
  }

  Future<void> applyRemoteClientEnquiry(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'client_enquiries',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('client_enquiries', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'client_enquiries', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'client_enquiries',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'client_enquiries',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'client_enquiries', syncId)) return;
        }

        int? convCustId;
        final convSync = remote['converted_customer_sync_id']?.toString().trim() ?? '';
        if (convSync.isNotEmpty) {
          final rows = await txn.query(
            'customers',
            columns: ['id'],
            where: 'sync_id = ?',
            whereArgs: [convSync],
            limit: 1,
          );
          if (rows.isNotEmpty) convCustId = _safeInt(rows.first['id']);
        }

        final data = <String, dynamic>{
          'prospect_name': remote['prospect_name']?.toString() ?? 'Prospect',
          'business_name': remote['business_name']?.toString(),
          'mobile': remote['mobile']?.toString() ?? '',
          'email': remote['email']?.toString(),
          'service_needed': remote['service_needed']?.toString() ?? 'GST Registration',
          'quoted_fee': _safeDouble(remote['quoted_fee']),
          'follow_up_date': _safeIsoString(remote['follow_up_date']),
          'status': remote['status']?.toString() ?? 'NEW',
          'converted_customer_id': convCustId,
          'source': remote['source']?.toString(),
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('client_enquiries', data, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('client_enquiries', data);
        }
      });
    });
  }

  Future<void> applyRemoteClientLicense(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'client_licenses',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('client_licenses', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'client_licenses', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'client_licenses',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'client_licenses',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'client_licenses', syncId)) return;
        }

        final localCustomerId =
            await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        if (localCustomerId == null) return;

        final data = <String, dynamic>{
          'customer_id': localCustomerId,
          'license_type': remote['license_type']?.toString() ?? 'FSSAI',
          'license_number': remote['license_number']?.toString(),
          'issuing_authority': remote['issuing_authority']?.toString(),
          'issue_date': _safeIsoString(remote['issue_date']),
          'expiry_date': _safeIsoString(remote['expiry_date']) ?? '',
          'renewal_fee': _safeDouble(remote['renewal_fee']),
          'status': remote['status']?.toString() ?? 'ACTIVE',
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('client_licenses', data, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('client_licenses', data);
        }
      });
    });
  }

  Future<void> applyRemoteGovtFeeEntry(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'govt_fee_entries',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('govt_fee_entries', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'govt_fee_entries', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'govt_fee_entries',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'govt_fee_entries',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'govt_fee_entries', syncId)) return;
        }

        final localCustomerId =
            await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        if (localCustomerId == null) return;

        int? localInvoiceId;
        final invSyncId = remote['invoice_sync_id']?.toString().trim() ?? '';
        if (invSyncId.isNotEmpty) {
          final invRows = await txn.query(
            'invoices',
            columns: ['id'],
            where: 'sync_id = ?',
            whereArgs: [invSyncId],
            limit: 1,
          );
          if (invRows.isNotEmpty) {
            localInvoiceId = _safeInt(invRows.first['id']);
          }
        }

        final data = <String, dynamic>{
          'customer_id': localCustomerId,
          'fee_date': _safeIsoString(remote['fee_date']) ?? '',
          'fee_type': remote['fee_type']?.toString() ?? 'GST_CHALLAN',
          'description': remote['description']?.toString() ?? 'Govt Fee',
          'challan_ref': remote['challan_ref']?.toString(),
          'paid_by_office': _safeDouble(remote['paid_by_office']),
          'recovered_from_client': _safeDouble(remote['recovered_from_client']),
          'payment_mode': remote['payment_mode']?.toString() ?? 'UPI',
          'invoice_id': localInvoiceId,
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('govt_fee_entries', data, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('govt_fee_entries', data);
        }
      });
    });
  }

  Future<void> applyRemotePhysicalDocument(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'physical_documents',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('physical_documents', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'physical_documents', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'physical_documents',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'physical_documents',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'physical_documents', syncId)) return;
        }

        final localCustomerId =
            await _resolveOrCreateCustomerForRemoteTxn(txn, remote, nowIso);
        if (localCustomerId == null) return;

        final data = <String, dynamic>{
          'customer_id': localCustomerId,
          'doc_item': remote['doc_item']?.toString() ?? 'Document',
          'doc_category': remote['doc_category']?.toString() ?? 'ORIGINAL_DOCS',
          'rack_location': remote['rack_location']?.toString(),
          'received_date': _safeIsoString(remote['received_date']) ?? '',
          'returned_date': _safeIsoString(remote['returned_date']),
          'status': remote['status']?.toString() ?? 'IN_OFFICE',
          'handed_by': remote['handed_by']?.toString(),
          'received_by_staff': remote['received_by_staff']?.toString(),
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('physical_documents', data, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('physical_documents', data);
        }
      });
    });
  }

  Future<void> applyRemoteStaffPayroll(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'staff_payroll',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('staff_payroll', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'staff_payroll', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'staff_payroll',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'staff_payroll',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'staff_payroll', syncId)) return;
        }

        int? localExpenseId;
        final expSyncId = remote['expense_sync_id']?.toString().trim() ?? '';
        if (expSyncId.isNotEmpty) {
          final expRows = await txn.query(
            'expenses',
            columns: ['id'],
            where: 'sync_id = ?',
            whereArgs: [expSyncId],
            limit: 1,
          );
          if (expRows.isNotEmpty) {
            localExpenseId = _safeInt(expRows.first['id']);
          }
        }

        final data = <String, dynamic>{
          'staff_name': remote['staff_name']?.toString() ?? 'Staff',
          'role': remote['role']?.toString() ?? 'STAFF',
          'salary_month': remote['salary_month']?.toString() ?? '',
          'working_days': (remote['working_days'] as num?)?.toDouble() ?? 26.0,
          'present_days': (remote['present_days'] as num?)?.toDouble() ?? 26.0,
          'leave_days': (remote['leave_days'] as num?)?.toDouble() ?? 0.0,
          'basic_salary': (remote['basic_salary'] as num?)?.toDouble() ?? 0.0,
          'filing_commission': (remote['filing_commission'] as num?)?.toDouble() ?? 0.0,
          'bonus': (remote['bonus'] as num?)?.toDouble() ?? 0.0,
          'deductions': (remote['deductions'] as num?)?.toDouble() ?? 0.0,
          'net_payable': (remote['net_payable'] as num?)?.toDouble() ?? 0.0,
          'payment_status': remote['payment_status']?.toString() ?? 'UNPAID',
          'paid_date': _safeIsoString(remote['paid_date']),
          'payment_mode': remote['payment_mode']?.toString() ?? 'Bank',
          'expense_id': localExpenseId,
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('staff_payroll', data, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('staff_payroll', data);
        }
      });
    });
  }

  Future<void> applyRemoteWhatsappTemplate(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        await db.transaction((txn) async {
          final existing = await txn.query(
            'whatsapp_templates',
            columns: ['sync_status', 'version', 'updated_at'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          if (existing.isEmpty) return;
          if (!_shouldApplyRemoteDelete(existing.first, remote, deletedAt)) return;
          await txn.delete('whatsapp_templates', where: 'sync_id = ?', whereArgs: [syncId]);
          await _clearTargetedSyncQueue(txn, 'whatsapp_templates', [syncId]);
        });
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = _nowUtcIso();

      await db.transaction((txn) async {
        final existing = await txn.query(
          'whatsapp_templates',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        final baseUpdated = _safeIsoString(remote['updated_at']) ?? nowIso;
        if (existing.isNotEmpty) {
          if (!await _prepareRemoteUpdate(
            txn,
            entityType: 'whatsapp_templates',
            syncId: syncId,
            existingRow: existing.first,
            incomingData: {'version': remoteVersion, 'updated_at': baseUpdated},
          )) {
            return;
          }
        } else {
          if (await _hasPendingDeleteTombstone(txn, 'whatsapp_templates', syncId)) return;
        }

        final data = <String, dynamic>{
          'title': remote['title']?.toString() ?? 'Template',
          'category': remote['category']?.toString() ?? 'GENERAL',
          'lang': remote['lang']?.toString() ?? 'EN',
          'body': remote['body']?.toString() ?? '',
          'is_default': _safeInt(remote['is_default'], 0),
          'notes': remote['notes']?.toString(),
          'sync_id': syncId,
          'version': remoteVersion,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': baseUpdated,
          'deleted_at': null,
        };

        if (existing.isNotEmpty) {
          await txn.update('whatsapp_templates', data, where: 'sync_id = ?', whereArgs: [syncId]);
        } else {
          await txn.insert('whatsapp_templates', data);
        }
      });
    });
  }
  // ============================================================
  // REPAIR INVOICE ITEMS TABLE
  // ============================================================

  Future<void> _repairInvoiceItemsTable(Database db) async {
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master "
      "WHERE type='table' AND name='invoice_items'",
    );

    if (tables.isEmpty) {
      return;
    }

    var columns = await db.rawQuery('PRAGMA table_info(invoice_items)');

    var columnNames = columns
        .map((column) => column['name']?.toString())
        .whereType<String>()
        .toSet();

    // ------------------------------------------------------------
    // DESCRIPTION
    // ------------------------------------------------------------

    if (!columnNames.contains('description')) {
      await db.execute('''
        ALTER TABLE invoice_items
        ADD COLUMN description TEXT NOT NULL DEFAULT ''
      ''');
    }

    // ------------------------------------------------------------
    // SERVICE
    // ------------------------------------------------------------

    if (!columnNames.contains('service')) {
      await db.execute('''
        ALTER TABLE invoice_items
        ADD COLUMN service TEXT NOT NULL DEFAULT ''
      ''');
    }

    // ------------------------------------------------------------
    // QUANTITY
    // ------------------------------------------------------------

    if (!columnNames.contains('quantity')) {
      await db.execute('''
        ALTER TABLE invoice_items
        ADD COLUMN quantity REAL NOT NULL DEFAULT 1
      ''');
    }

    // ------------------------------------------------------------
    // RATE
    // ------------------------------------------------------------

    if (!columnNames.contains('rate')) {
      await db.execute('''
        ALTER TABLE invoice_items
        ADD COLUMN rate REAL NOT NULL DEFAULT 0
      ''');
    }

    // ------------------------------------------------------------
    // GST PERCENT
    // ------------------------------------------------------------

    if (!columnNames.contains('gst_percent')) {
      await db.execute('''
        ALTER TABLE invoice_items
        ADD COLUMN gst_percent REAL NOT NULL DEFAULT 0
      ''');
    }

    // ------------------------------------------------------------
    // GST TYPE
    // ------------------------------------------------------------

    if (!columnNames.contains('gst_type')) {
      await db.execute('''
        ALTER TABLE invoice_items
        ADD COLUMN gst_type TEXT NOT NULL DEFAULT 'LOCAL'
      ''');
    }

    // ------------------------------------------------------------
    // SUBTOTAL
    // ------------------------------------------------------------

    if (!columnNames.contains('subtotal')) {
      await db.execute('''
        ALTER TABLE invoice_items
        ADD COLUMN subtotal REAL NOT NULL DEFAULT 0
      ''');
    }

    // ------------------------------------------------------------
    // CGST
    // ------------------------------------------------------------

    if (!columnNames.contains('cgst')) {
      await db.execute('''
        ALTER TABLE invoice_items
        ADD COLUMN cgst REAL NOT NULL DEFAULT 0
      ''');
    }

    // ------------------------------------------------------------
    // SGST
    // ------------------------------------------------------------

    if (!columnNames.contains('sgst')) {
      await db.execute('''
        ALTER TABLE invoice_items
        ADD COLUMN sgst REAL NOT NULL DEFAULT 0
      ''');
    }

    // ------------------------------------------------------------
    // IGST
    // ------------------------------------------------------------

    if (!columnNames.contains('igst')) {
      await db.execute('''
        ALTER TABLE invoice_items
        ADD COLUMN igst REAL NOT NULL DEFAULT 0
      ''');
    }

    // ------------------------------------------------------------
    // GST AMOUNT
    // ------------------------------------------------------------

    if (!columnNames.contains('gst_amount')) {
      await db.execute('''
        ALTER TABLE invoice_items
        ADD COLUMN gst_amount REAL NOT NULL DEFAULT 0
      ''');
    }

    // ------------------------------------------------------------
    // TOTAL
    // ------------------------------------------------------------

    if (!columnNames.contains('total')) {
      await db.execute('''
        ALTER TABLE invoice_items
        ADD COLUMN total REAL NOT NULL DEFAULT 0
      ''');
    }

    // ------------------------------------------------------------
    // AMOUNT
    // ------------------------------------------------------------

    if (!columnNames.contains('amount')) {
      await db.execute('''
        ALTER TABLE invoice_items
        ADD COLUMN amount REAL NOT NULL DEFAULT 0
      ''');
    }

    // ------------------------------------------------------------
    // ------------------------------------------------------------
    // SAC CODE
    // ------------------------------------------------------------

    if (!columnNames.contains('sac_code')) {
      await db.execute('''
        ALTER TABLE invoice_items
        ADD COLUMN sac_code TEXT NOT NULL DEFAULT ''
      ''');
    }
    // REFRESH COLUMNS
    // ------------------------------------------------------------

    columns = await db.rawQuery('PRAGMA table_info(invoice_items)');

    columnNames = columns
        .map((column) => column['name']?.toString())
        .whereType<String>()
        .toSet();

    // ------------------------------------------------------------
    // COPY SERVICE -> DESCRIPTION FOR OLD RECORDS
    // ------------------------------------------------------------

    if (columnNames.contains('description') &&
        columnNames.contains('service')) {
      await db.execute('''
        UPDATE invoice_items
        SET description = service
        WHERE description IS NULL
           OR TRIM(description) = ''
      ''');
    }

    // ------------------------------------------------------------
    // COPY TOTAL -> AMOUNT FOR OLD RECORDS
    // ------------------------------------------------------------

    if (columnNames.contains('amount') && columnNames.contains('total')) {
      await db.execute('''
        UPDATE invoice_items
        SET amount = total
        WHERE amount IS NULL
           OR amount = 0
      ''');
    }
  }

  // ============================================================
  // PERMANENT INVOICE SEQUENCE TABLE
  //
  // This table remembers the next invoice number.
  //
  // Example:
  //
  // PSTC-INV-0001
  // PSTC-INV-0002
  // PSTC-INV-0003
  //
  // If PSTC-INV-0003 is deleted,
  // PSTC-INV-0003 will NOT be reused.
  // Next number will be PSTC-INV-0004.
  // ============================================================

  Future<void> _ensureInvoiceSequenceTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS invoice_sequence (
        id INTEGER PRIMARY KEY,
        next_number INTEGER NOT NULL
      )
    ''');

    final sequenceResult = await db.query(
      'invoice_sequence',
      where: 'id = 1',
      limit: 1,
    );

    // ------------------------------------------------------------
    // If sequence already exists, do nothing.
    // ------------------------------------------------------------

    if (sequenceResult.isNotEmpty) {
      return;
    }

    // ------------------------------------------------------------
    // Existing database:
    // Find the highest PSTC-INV number already used.
    // ------------------------------------------------------------

    final invoices = await db.query('invoices', columns: ['invoice_number']);

    int highestNumber = 0;

    for (final row in invoices) {
      final invoiceNumber = row['invoice_number']?.toString().trim() ?? '';

      if (invoiceNumber.isEmpty) {
        continue;
      }

      final match = RegExp(
        r'^PSTC-INV-(\d+)$',
        caseSensitive: false,
      ).firstMatch(invoiceNumber);

      if (match != null) {
        final number = int.tryParse(match.group(1) ?? '') ?? 0;

        if (number > highestNumber) {
          highestNumber = number;
        }
      }
    }

    // ------------------------------------------------------------
    // Store the NEXT number.
    // ------------------------------------------------------------

    await db.insert('invoice_sequence', {
      'id': 1,
      'next_number': highestNumber + 1,
    });
  }

  // ============================================================
  // INITIALIZE DATABASE
  // ============================================================

  Future<String> _resolveDatabaseDirectory() async {
    if (testDatabaseDirectory != null) {
      final testDir = Directory(testDatabaseDirectory!);
      if (!await testDir.exists()) {
        await testDir.create(recursive: true);
      }
      return testDir.path;
    }
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      try {
        final supportDir = await getApplicationSupportDirectory();
        if (!await supportDir.exists()) {
          await supportDir.create(recursive: true);
        }
        final targetDb = File(join(supportDir.path, 'ps_tax_accounts.db'));
        if (!await targetDb.exists()) {
          final legacyDir = await getDatabasesPath();
          final legacyDb = File(join(legacyDir, 'ps_tax_accounts.db'));
          if (await legacyDb.exists()) {
            await legacyDb.copy(targetDb.path);
          }
        }
        return supportDir.path;
      } catch (_) {
        // Fallback to default FFI databases directory if support dir unavailable.
      }
    }
    return await getDatabasesPath();
  }

  Future<Database> _initDatabase() async {
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final databasePath = await _resolveDatabaseDirectory();

    final dbPath = join(databasePath, 'ps_tax_accounts.db');

    return await openDatabase(
      dbPath,

      // Existing database version retained.
      version: 18,

      // ==========================================================
      // CREATE DATABASE
      // ==========================================================
      onCreate: (db, version) async {
        // --------------------------------------------------------
        // CUSTOMERS
        // --------------------------------------------------------

        await db.execute('''
          CREATE TABLE customers (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            business_name TEXT,
            mobile TEXT NOT NULL,
            email TEXT,
            address TEXT,
            gstin TEXT,
            pan TEXT,
            dsc_expiry_date TEXT
          )
        ''');

        // --------------------------------------------------------
        // INVOICES
        // --------------------------------------------------------

        await db.execute('''
          CREATE TABLE invoices (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            invoice_number TEXT NOT NULL,
            invoice_date TEXT NOT NULL,
            customer_id INTEGER NOT NULL,
            service TEXT NOT NULL,
            quantity REAL NOT NULL,
            rate REAL NOT NULL,
            gst_percent REAL NOT NULL,
            gst_type TEXT NOT NULL DEFAULT 'LOCAL',
            subtotal REAL NOT NULL,
            cgst REAL NOT NULL DEFAULT 0,
            sgst REAL NOT NULL DEFAULT 0,
            igst REAL NOT NULL DEFAULT 0,
            gst_amount REAL NOT NULL,
            total REAL NOT NULL,
            payment_status TEXT NOT NULL DEFAULT 'PENDING',
            paid_amount REAL NOT NULL DEFAULT 0,
            payment_date TEXT,
            payment_mode TEXT,
            prepared_by TEXT
          )
        ''');

        // --------------------------------------------------------
        // INVOICE ITEMS
        // --------------------------------------------------------

        await db.execute('''
          CREATE TABLE invoice_items (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            invoice_id INTEGER NOT NULL,
            description TEXT NOT NULL DEFAULT '',
            service TEXT NOT NULL DEFAULT '',
            quantity REAL NOT NULL DEFAULT 1,
            rate REAL NOT NULL DEFAULT 0,
            gst_percent REAL NOT NULL DEFAULT 0,
            gst_type TEXT NOT NULL DEFAULT 'LOCAL',
            subtotal REAL NOT NULL DEFAULT 0,
            cgst REAL NOT NULL DEFAULT 0,
            sgst REAL NOT NULL DEFAULT 0,
            igst REAL NOT NULL DEFAULT 0,
            gst_amount REAL NOT NULL DEFAULT 0,
            total REAL NOT NULL DEFAULT 0,
            amount REAL NOT NULL DEFAULT 0
          )
        ''');

        // --------------------------------------------------------
        // PAYMENTS
        // --------------------------------------------------------

        await db.execute('''
          CREATE TABLE payments (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            customer_id INTEGER NOT NULL,
            invoice_id INTEGER,
            amount REAL NOT NULL,
            payment_date TEXT NOT NULL,
            payment_mode TEXT NOT NULL,
            notes TEXT
          )
        ''');

        // --------------------------------------------------------
        // PERMANENT INVOICE SEQUENCE
        // --------------------------------------------------------

        await db.execute('''
          CREATE TABLE invoice_sequence (
            id INTEGER PRIMARY KEY,
            next_number INTEGER NOT NULL
          )
        ''');

        await db.insert('invoice_sequence', {'id': 1, 'next_number': 1});
      },

      // ==========================================================
      // DATABASE UPGRADE
      // ==========================================================
      onUpgrade: (db, oldVersion, newVersion) async {
        // --------------------------------------------------------
        // VERSION 2 -> 3
        // --------------------------------------------------------

        if (oldVersion < 3) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS invoices (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              invoice_number TEXT NOT NULL,
              invoice_date TEXT NOT NULL,
              customer_id INTEGER NOT NULL,
              service TEXT NOT NULL,
              quantity REAL NOT NULL,
              rate REAL NOT NULL,
              gst_percent REAL NOT NULL,
              subtotal REAL NOT NULL,
              gst_amount REAL NOT NULL,
              total REAL NOT NULL
            )
          ''');
        }

        // --------------------------------------------------------
        // VERSION 3 -> 4
        // --------------------------------------------------------

        if (oldVersion < 4) {
          final columns = await db.rawQuery('PRAGMA table_info(invoices)');

          final columnNames = columns
              .map((column) => column['name'])
              .whereType<String>()
              .toSet();

          if (!columnNames.contains('gst_type')) {
            await db.execute('''
              ALTER TABLE invoices
              ADD COLUMN gst_type TEXT NOT NULL DEFAULT 'LOCAL'
            ''');
          }

          if (!columnNames.contains('cgst')) {
            await db.execute('''
              ALTER TABLE invoices
              ADD COLUMN cgst REAL NOT NULL DEFAULT 0
            ''');
          }

          if (!columnNames.contains('sgst')) {
            await db.execute('''
              ALTER TABLE invoices
              ADD COLUMN sgst REAL NOT NULL DEFAULT 0
            ''');
          }

          if (!columnNames.contains('igst')) {
            await db.execute('''
              ALTER TABLE invoices
              ADD COLUMN igst REAL NOT NULL DEFAULT 0
            ''');
          }
        }

        // --------------------------------------------------------
        // VERSION 4 -> 5
        // --------------------------------------------------------

        if (oldVersion < 5) {
          final columns = await db.rawQuery('PRAGMA table_info(invoices)');

          final columnNames = columns
              .map((column) => column['name'])
              .whereType<String>()
              .toSet();

          if (!columnNames.contains('gst_type')) {
            await db.execute('''
              ALTER TABLE invoices
              ADD COLUMN gst_type TEXT NOT NULL DEFAULT 'LOCAL'
            ''');
          }

          if (!columnNames.contains('cgst')) {
            await db.execute('''
              ALTER TABLE invoices
              ADD COLUMN cgst REAL NOT NULL DEFAULT 0
            ''');
          }

          if (!columnNames.contains('sgst')) {
            await db.execute('''
              ALTER TABLE invoices
              ADD COLUMN sgst REAL NOT NULL DEFAULT 0
            ''');
          }

          if (!columnNames.contains('igst')) {
            await db.execute('''
              ALTER TABLE invoices
              ADD COLUMN igst REAL NOT NULL DEFAULT 0
            ''');
          }
        }

        // --------------------------------------------------------
        // VERSION 5 -> 6
        // --------------------------------------------------------

        if (oldVersion < 6) {
          final columns = await db.rawQuery('PRAGMA table_info(invoices)');

          final columnNames = columns
              .map((column) => column['name'])
              .whereType<String>()
              .toSet();

          if (!columnNames.contains('payment_status')) {
            await db.execute('''
              ALTER TABLE invoices
              ADD COLUMN payment_status TEXT NOT NULL DEFAULT 'PENDING'
            ''');
          }

          if (!columnNames.contains('paid_amount')) {
            await db.execute('''
              ALTER TABLE invoices
              ADD COLUMN paid_amount REAL NOT NULL DEFAULT 0
            ''');
          }

          if (!columnNames.contains('payment_date')) {
            await db.execute('''
              ALTER TABLE invoices
              ADD COLUMN payment_date TEXT
            ''');
          }

          if (!columnNames.contains('payment_mode')) {
            await db.execute('''
              ALTER TABLE invoices
              ADD COLUMN payment_mode TEXT
            ''');
          }
        }

        // --------------------------------------------------------
        // VERSION 6 -> 7
        // --------------------------------------------------------

        if (oldVersion < 7) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS payments (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              customer_id INTEGER NOT NULL,
              invoice_id INTEGER,
              amount REAL NOT NULL,
              payment_date TEXT NOT NULL,
              payment_mode TEXT NOT NULL,
              notes TEXT
            )
          ''');
        }

        // --------------------------------------------------------
        // VERSION 7 -> 8
        // --------------------------------------------------------

        if (oldVersion < 8) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS invoice_items (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              invoice_id INTEGER NOT NULL,
              description TEXT NOT NULL DEFAULT '',
              service TEXT NOT NULL DEFAULT '',
              quantity REAL NOT NULL DEFAULT 1,
              rate REAL NOT NULL DEFAULT 0,
              gst_percent REAL NOT NULL DEFAULT 0,
              gst_type TEXT NOT NULL DEFAULT 'LOCAL',
              subtotal REAL NOT NULL DEFAULT 0,
              cgst REAL NOT NULL DEFAULT 0,
              sgst REAL NOT NULL DEFAULT 0,
              igst REAL NOT NULL DEFAULT 0,
              gst_amount REAL NOT NULL DEFAULT 0,
              total REAL NOT NULL DEFAULT 0
            )
          ''');
        }

        // --------------------------------------------------------
        // VERSION 8 -> 9
        // --------------------------------------------------------

        if (oldVersion < 9) {
          // No new columns.
        }

        // --------------------------------------------------------
        // VERSION 9 -> 10
        // --------------------------------------------------------

        if (oldVersion < 10) {
          // Automatic repair.
        }

        // --------------------------------------------------------
        // VERSION 10 -> 11
        // --------------------------------------------------------

        if (oldVersion < 11) {
          // Automatic repair.
        }

        // --------------------------------------------------------
        // VERSION 11 -> 12
        // --------------------------------------------------------

        if (oldVersion < 12) {
          final tables = await db.rawQuery(
            "SELECT name FROM sqlite_master "
            "WHERE type='table' AND name='invoice_items'",
          );

          if (tables.isNotEmpty) {
            final columns = await db.rawQuery(
              'PRAGMA table_info(invoice_items)',
            );

            final columnNames = columns
                .map((column) => column['name'])
                .whereType<String>()
                .toSet();

            if (!columnNames.contains('amount')) {
              await db.execute('''
                ALTER TABLE invoice_items
                ADD COLUMN amount REAL NOT NULL DEFAULT 0
              ''');
            }

            await db.execute('''
              UPDATE invoice_items
              SET amount = total
              WHERE amount = 0
            ''');
          }
        }
      },
      onOpen: (db) async {
        try {
          final custCols = await db.rawQuery('PRAGMA table_info(customers)');
          final custColNames = custCols.map((c) => c['name']?.toString() ?? '').toSet();
          if (!custColNames.contains('dob')) {
            await db.execute('ALTER TABLE customers ADD COLUMN dob TEXT');
          }
        } catch (_) {}
      },
    );
  }

  // ============================================================
  // CUSTOMER
  // ============================================================

  Future<int> insertCustomer(Map<String, dynamic> customer) async {
    final db = await database;

    return await db.insert('customers', customer);
  }

  Future<List<Map<String, dynamic>>> getCustomers({
    bool includePlaceholders = false,
  }) async {
    final db = await database;

    return await db.query(
      'customers',
      where: includePlaceholders ? null : 'COALESCE(is_placeholder, 0) = 0',
      orderBy: 'id DESC',
    );
  }

  Future<Map<String, dynamic>?> getCustomerById(int customerId) async {
    final db = await database;

    final result = await db.query(
      'customers',
      where: 'id = ?',
      whereArgs: [customerId],
      limit: 1,
    );

    if (result.isEmpty) {
      return null;
    }

    return result.first;
  }

  /// Returns customers whose birthday (MM-DD) is today
  Future<List<Map<String, dynamic>>> getTodayBirthdays() async {
    final db = await database;
    final now = DateTime.now();
    try {
      final rows = await db.query(
        'customers',
        where: "COALESCE(is_placeholder, 0) = 0 AND dob IS NOT NULL AND TRIM(dob) != ''",
        orderBy: 'name ASC',
      );
      return rows.where((row) {
        final dt = FinancialYear.parseDate(row['dob']);
        return dt != null && dt.month == now.month && dt.day == now.day;
      }).toList();
    } catch (_) {
      return [];
    }
  }

  /// Returns customers who have birthdays in the next [days] days
  Future<List<Map<String, dynamic>>> getUpcomingBirthdays({int days = 7}) async {
    final db = await database;
    try {
      final all = await db.query(
        'customers',
        where: "COALESCE(is_placeholder, 0) = 0 AND dob IS NOT NULL AND dob != ''",
      );
      final now = DateTime.now();
      final todayDate = DateTime(now.year, now.month, now.day);
      final List<Map<String, dynamic>> upcoming = [];

      for (final cust in all) {
        final dobStr = cust['dob']?.toString();
        if (dobStr == null || dobStr.isEmpty) continue;
        final parsedDob = FinancialYear.parseDate(dobStr);
        if (parsedDob != null) {
          DateTime birthdayThisYear = DateTime(now.year, parsedDob.month, parsedDob.day);
          if (birthdayThisYear.isBefore(todayDate)) {
            birthdayThisYear = DateTime(now.year + 1, parsedDob.month, parsedDob.day);
          }
          final diff = birthdayThisYear.difference(todayDate).inDays;
          if (diff >= 0 && diff <= days) {
            final map = Map<String, dynamic>.from(cust);
            map['days_until_birthday'] = diff;
            upcoming.add(map);
          }
        }
      }
      upcoming.sort((a, b) =>
          ((a['days_until_birthday'] as num?) ?? 0)
              .compareTo((b['days_until_birthday'] as num?) ?? 0));
      return upcoming;
    } catch (_) {
      return [];
    }
  }

  Future<int> updateCustomer(
    int customerId,
    Map<String, dynamic> customer,
  ) async {
    final db = await database;
    final data = Map<String, dynamic>.from(customer)
      ..remove('updated_at')
      ..remove('sync_status')
      ..remove('version')
      ..remove('is_placeholder');
    data['is_placeholder'] = 0;

    return await db.update(
      'customers',
      data,
      where: 'id = ?',
      whereArgs: [customerId],
    );
  }

  Future<int> _deleteCustomerCascade(
    DatabaseExecutor db,
    int customerId, {
    bool restoreStock = true,
  }) async {
    await db.delete(
      'payments',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    final invoices = await db.query(
      'invoices',
      columns: ['id', 'doc_type'],
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    for (final invoice in invoices) {
      final invoiceId = (invoice['id'] as num?)?.toInt() ??
          int.tryParse(invoice['id']?.toString() ?? '') ??
          0;
      if (restoreStock) {
        final oldDocType = (invoice['doc_type'] ?? 'INVOICE').toString();
        final oldItems = await db.query(
          'invoice_items',
          columns: ['service', 'quantity'],
          where: 'invoice_id = ?',
          whereArgs: [invoiceId],
        );
        await _adjustStockInTxn(
          db,
          items: oldItems,
          docType: oldDocType,
          reverse: true,
        );
      }

      await db.delete(
        'invoice_items',
        where: 'invoice_id = ?',
        whereArgs: [invoiceId],
      );
    }

    await db.delete(
      'compliance_filings',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'recurring_retainers',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'client_documents',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'cheque_pdc_entries',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'advance_tax_challans',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'staff_tasks',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'client_credentials',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'tax_notices',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'purchase_bills',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'fixed_assets',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'time_logs',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'tds_returns',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'audit_checklists',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'service_jobs',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'client_licenses',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'govt_fee_entries',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'physical_documents',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    await db.update(
      'client_enquiries',
      {'converted_customer_id': null, 'status': 'FOLLOW_UP'},
      where: 'converted_customer_id = ?',
      whereArgs: [customerId],
    );

    await db.delete(
      'invoices',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    return await db.delete(
      'customers',
      where: 'id = ?',
      whereArgs: [customerId],
    );
  }

  Future<int> _deleteInvoiceCascade(
    DatabaseExecutor db,
    int invoiceId, {
    bool restoreStock = true,
  }) async {
    if (restoreStock) {
      final invRows = await db.query(
        'invoices',
        columns: ['doc_type'],
        where: 'id = ?',
        whereArgs: [invoiceId],
        limit: 1,
      );
      if (invRows.isNotEmpty) {
        final oldDocType = (invRows.first['doc_type'] ?? 'INVOICE').toString();
        final oldItems = await db.query(
          'invoice_items',
          columns: ['service', 'quantity'],
          where: 'invoice_id = ?',
          whereArgs: [invoiceId],
        );
        await _adjustStockInTxn(
          db,
          items: oldItems,
          docType: oldDocType,
          reverse: true,
        );
      }
    }

    await db.delete(
      'payments',
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
    );

    await db.delete(
      'cheque_pdc_entries',
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
    );

    await db.update(
      'time_logs',
      {'is_billed': 0, 'invoice_id': null},
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
    );

    await db.update(
      'service_jobs',
      {'invoice_id': null},
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
    );

    await db.update(
      'govt_fee_entries',
      {'invoice_id': null},
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
    );

    await db.update(
      'invoices',
      {'converted_from_id': null},
      where: 'converted_from_id = ?',
      whereArgs: [invoiceId],
    );

    await db.delete(
      'invoice_items',
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
    );

    return await db.delete(
      'invoices',
      where: 'id = ?',
      whereArgs: [invoiceId],
    );
  }

  Future<void> _recalculateInvoiceFromPayments(
    DatabaseExecutor db,
    int invoiceId, {
    double? invoiceTotalOverride,
    bool enqueueSync = true,
    bool splitOverpaymentToAdvance = false,
  }) async {
    final invList = await db.query(
      'invoices',
      columns: ['customer_id', 'total', 'doc_type', 'updated_at', 'sync_status', 'invoice_number'],
      where: 'id = ?',
      whereArgs: [invoiceId],
      limit: 1,
    );
    if (invList.isEmpty) return;
    final invRow = invList.first;
    final customerId = (invRow['customer_id'] as num?)?.toInt() ?? 0;
    final docType = (invRow['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
    final invoiceTotal = _round2(
      invoiceTotalOverride ?? ((invRow['total'] as num?)?.toDouble() ?? 0.0),
    );
    final oldUpdatedAt = invRow['updated_at']?.toString() ?? '';
    final oldSyncStatus = invRow['sync_status']?.toString() ?? '';

    final payResult = await db.rawQuery(
      'SELECT COALESCE(SUM(COALESCE(amount, 0.0) + COALESCE(tds_amount, 0.0)), 0.0) as total_paid FROM payments WHERE invoice_id = ?',
      [invoiceId],
    );
    double actualPaid = _round2(
      (payResult.first['total_paid'] as num?)?.toDouble() ?? 0.0,
    );

    // If an invoice total was edited downward below previously linked payments,
    // convert the excess portion to an unallocated customer advance so the excess
    // remains tracked on the customer ledger and reduces other pending bills.
    if (splitOverpaymentToAdvance &&
        (docType.isEmpty || docType == 'INVOICE') &&
        actualPaid > invoiceTotal + 0.01 &&
        customerId > 0) {
      double excessRemaining = _round2(actualPaid - invoiceTotal);
      final linkedPayments = await db.query(
        'payments',
        where: 'invoice_id = ?',
        whereArgs: [invoiceId],
        orderBy: 'id DESC',
      );
      final nowIso = _nowUtcIso();
      for (final p in linkedPayments) {
        if (excessRemaining <= 0.01) break;
        final pid = (p['id'] as num).toInt();
        final pAmt = _round2((p['amount'] as num?)?.toDouble() ?? 0.0);
        final pTds = _round2((p['tds_amount'] as num?)?.toDouble() ?? 0.0);
        final pEff = _round2(pAmt + pTds);
        if (pEff <= 0) continue;
        if (pEff <= excessRemaining + 0.01) {
          await db.update(
            'payments',
            {
              'invoice_id': null,
              'invoice_sync_id': null,
              'notes': '${(p['notes'] ?? '').toString().trim()} (Unallocated after bill revision)'
                  .trim(),
            },
            where: 'id = ?',
            whereArgs: [pid],
          );
          excessRemaining = _round2(excessRemaining - pEff);
        } else {
          final advCash =
              excessRemaining <= pAmt ? excessRemaining : pAmt;
          final advTds = _round2(
            (excessRemaining - advCash).clamp(0.0, pTds),
          );
          final keepCash = _round2(pAmt - advCash);
          final keepTds = _round2(pTds - advTds);
          await db.update(
            'payments',
            {'amount': keepCash, 'tds_amount': keepTds},
            where: 'id = ?',
            whereArgs: [pid],
          );
          await db.insert('payments', {
            'customer_id': customerId,
            'invoice_id': null,
            'invoice_sync_id': null,
            'amount': advCash,
            'tds_amount': advTds,
            'payment_date': p['payment_date']?.toString() ?? nowIso,
            'payment_mode': p['payment_mode']?.toString() ?? 'CASH',
            'notes':
                'Advance credit from revised ${invRow['invoice_number'] ?? 'invoice'}',
            'created_at': nowIso,
            'updated_at': nowIso,
            'sync_status': 'pending',
          });
          excessRemaining = 0.0;
        }
      }
      final postSplitRes = await db.rawQuery(
        'SELECT COALESCE(SUM(COALESCE(amount, 0.0) + COALESCE(tds_amount, 0.0)), 0.0) as total_paid FROM payments WHERE invoice_id = ?',
        [invoiceId],
      );
      actualPaid = _round2(
        (postSplitRes.first['total_paid'] as num?)?.toDouble() ?? 0.0,
      );
    }

    String newStatus = 'PENDING';
    if (docType.isEmpty || docType == 'INVOICE') {
      if ((invoiceTotal <= 0.005) || (actualPaid >= invoiceTotal - 0.01 && invoiceTotal > 0)) {
        newStatus = 'PAID';
      } else if (actualPaid > 0.01) {
        newStatus = 'PARTIAL';
      }
    }

    final cappedPaid = _round2(
      actualPaid > invoiceTotal ? invoiceTotal : actualPaid,
    );
    final updateData = <String, dynamic>{
      'paid_amount': cappedPaid,
      'payment_status': newStatus,
    };
    if (actualPaid <= 0.01) {
      updateData['payment_date'] = null;
      updateData['payment_mode'] = null;
    }
    if (!enqueueSync && oldSyncStatus != 'pending') {
      var ts = _nowUtcIso();
      if (ts == oldUpdatedAt) {
        ts = DateTime.now()
            .toUtc()
            .add(const Duration(microseconds: 1))
            .toIso8601String();
      }
      updateData['sync_status'] = 'synced';
      updateData['updated_at'] = ts;
    }

    await db.update(
      'invoices',
      updateData,
      where: 'id = ?',
      whereArgs: [invoiceId],
    );
  }

  Future<int> deleteCustomer(int customerId) async {
    final db = await database;

    return await db.transaction<int>((txn) async {
      return await _deleteCustomerCascade(txn, customerId);
    });
  }

  Future<Map<String, int>> getSyncDiagnosticsCounts() async {
    final db = await database;
    Future<int> countTable(String table) async {
      try {
        return Sqflite.firstIntValue(
              await db.rawQuery('SELECT COUNT(*) FROM $table'),
            ) ??
            0;
      } catch (_) {
        return 0;
      }
    }

    final custCount = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM customers WHERE COALESCE(is_placeholder, 0) = 0',
          ),
        ) ??
        0;
    final invCount = await countTable('invoices');
    final payCount = await countTable('payments');
    final expCount = await countTable('expenses');
    final catCount = await countTable('catalog_items');
    final compCount = await countTable('compliance_filings');
    final retCount = await countTable('recurring_retainers');
    final queueCount = Sqflite.firstIntValue(
          await db.rawQuery(
            "SELECT COUNT(*) FROM sync_queue WHERE attempts < 5 AND entity_type <> 'invoice_items'",
          ),
        ) ??
        0;
    final pbCount = await countTable('purchase_bills');
    final noticeCount = await countTable('tax_notices');
    final jobCount = await countTable('service_jobs');
    final credCount = await countTable('client_credentials');
    final payrollCount = await countTable('staff_payroll');
    final vaultCount = await countTable('client_documents');
    final otherPracticeCount = pbCount +
        noticeCount +
        jobCount +
        credCount +
        payrollCount +
        vaultCount +
        await countTable('cheque_pdc_entries') +
        await countTable('advance_tax_challans') +
        await countTable('staff_tasks') +
        await countTable('fixed_assets') +
        await countTable('time_logs') +
        await countTable('tds_returns') +
        await countTable('audit_checklists') +
        await countTable('contra_transfers') +
        await countTable('client_enquiries') +
        await countTable('client_licenses') +
        await countTable('govt_fee_entries') +
        await countTable('physical_documents') +
        await countTable('whatsapp_templates');
    return {
      'customers': custCount,
      'invoices': invCount,
      'payments': payCount,
      'expenses': expCount,
      'catalog_items': catCount,
      'compliance_filings': compCount,
      'recurring_retainers': retCount,
      'purchase_bills': pbCount,
      'tax_notices': noticeCount,
      'service_jobs': jobCount,
      'client_credentials': credCount,
      'staff_payroll': payrollCount,
      'client_documents': vaultCount,
      'practice_modules': otherPracticeCount,
      'pending_queue': queueCount,
    };
  }

  Future<int> getCustomerCount() async {
    final db = await database;

    final result = await db.rawQuery(
      'SELECT COUNT(*) as count FROM customers WHERE COALESCE(is_placeholder, 0) = 0',
    );

    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<int> getPaymentCount() async {
    final db = await database;
    final result = await db.rawQuery('SELECT COUNT(*) as count FROM payments');
    return Sqflite.firstIntValue(result) ?? 0;
  }

  // ============================================================
  // INVOICE
  // ============================================================

  Future<int> insertInvoice(Map<String, dynamic> invoice) async {
    final db = await database;

    return await db.insert('invoices', invoice);
  }

  // ============================================================
  // INSERT INVOICE WITH ITEMS
  // ============================================================

  Future<int> insertInvoiceWithItems({
    required Map<String, dynamic> invoice,
    required List<Map<String, dynamic>> items,
    bool adjustStock = false,
    String? docTypeForStock,
    double initialPaymentAmount = 0.0,
    double initialTdsAmount = 0.0,
    String initialPaymentMode = 'UPI',
    String initialPaymentNotes = 'Received at billing',
    DateTime? initialPaymentDate,
    String? syncSequenceNumber,
  }) async {
    final db = await database;
    final actor = await getActiveStaffName();

    final insertedId = await db.transaction<int>((txn) async {
      final invoiceId = await txn.insert('invoices', invoice);

      for (final item in items) {
        final service =
            item['service']?.toString() ??
            item['description']?.toString() ??
            '';
        final sacCode = item['sac_code']?.toString().trim() ?? '';

        final description =
            item['description']?.toString().trim().isNotEmpty == true
            ? item['description'].toString()
            : service;

        final quantity = (item['quantity'] as num?)?.toDouble() ?? 1.0;

        final rate = (item['rate'] as num?)?.toDouble() ?? 0.0;

        final gstPercent = (item['gst_percent'] as num?)?.toDouble() ?? 0.0;

        final gstType = item['gst_type']?.toString() ?? 'LOCAL';

        final subtotal = (item['subtotal'] as num?)?.toDouble() ?? 0.0;

        final cgst = (item['cgst'] as num?)?.toDouble() ?? 0.0;

        final sgst = (item['sgst'] as num?)?.toDouble() ?? 0.0;

        final igst = (item['igst'] as num?)?.toDouble() ?? 0.0;

        final gstAmount = (item['gst_amount'] as num?)?.toDouble() ?? 0.0;

        final total = (item['total'] as num?)?.toDouble() ?? 0.0;

        final amount = (item['amount'] as num?)?.toDouble() ?? total;

        await txn.rawInsert(
          '''
          INSERT INTO invoice_items (
            invoice_id,
            description,
            service,
            sac_code,
            quantity,
            rate,
            gst_percent,
            gst_type,
            subtotal,
            cgst,
            sgst,
            igst,
            gst_amount,
            total,
            amount
          )
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            invoiceId,
            description,
            service,
            sacCode,
            quantity,
            rate,
            gstPercent,
            gstType,
            subtotal,
            cgst,
            sgst,
            igst,
            gstAmount,
            total,
            amount,
          ],
        );
      }

      if (adjustStock) {
        await _adjustStockInTxn(
          txn,
          items: items,
          docType: docTypeForStock ?? (invoice['doc_type']?.toString() ?? 'INVOICE'),
        );
      }

      if (syncSequenceNumber != null && syncSequenceNumber.trim().isNotEmpty) {
        final activePrefix = await _resolveInvoicePrefix();
        await _advanceSequenceForNumberTxn(
          txn,
          syncSequenceNumber.trim(),
          activePrefix: activePrefix,
        );
      }

      final docTypeNorm =
          (invoice['doc_type']?.toString() ?? 'INVOICE').trim().toUpperCase();
      if (docTypeNorm.isEmpty || docTypeNorm == 'INVOICE') {
        final totalVal = (invoice['total'] as num?)?.toDouble() ?? 0.0;
        if (totalVal <= 0.005) {
          await txn.update(
            'invoices',
            {'payment_status': 'PAID', 'paid_amount': 0.0},
            where: 'id = ?',
            whereArgs: [invoiceId],
          );
        } else if (initialPaymentAmount > 0) {
          final customerId = (invoice['customer_id'] as num?)?.toInt() ?? 0;
          if (customerId > 0) {
            final effectivePaid = initialPaymentAmount > totalVal
                ? totalVal
                : initialPaymentAmount;
            if (effectivePaid > 0) {
              final pDate = initialPaymentDate ?? DateTime.now();
              final pDateStr = pDate.toIso8601String();
              final nowIso = _nowUtcIso();
              await txn.insert('payments', {
                'customer_id': customerId,
                'invoice_id': invoiceId,
                'amount': _round2(effectivePaid),
                'tds_amount': _round2(initialTdsAmount < 0 ? 0.0 : initialTdsAmount),
                'payment_date': pDateStr,
                'payment_mode': initialPaymentMode,
                'notes': initialPaymentNotes,
                'created_at': nowIso,
                'updated_at': nowIso,
                'sync_status': 'pending',
              });
              await _recalculateInvoiceFromPayments(
                txn,
                invoiceId,
                invoiceTotalOverride: totalVal,
              );
            }
          }
        }
      }

      return invoiceId;
    });

    if (insertedId > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'invoice',
        entityId: insertedId,
        staffName: actor,
        summary:
            'Created ${invoice['doc_type'] ?? 'INVOICE'} ${invoice['invoice_number'] ?? '#$insertedId'} (Rs ${invoice['total'] ?? 0})',
      );
    }
    return insertedId;
  }

  // ============================================================
  // GET INVOICES
  // ============================================================

  Future<List<Map<String, dynamic>>> getInvoices() async {
    final db = await database;

    return await db.rawQuery(
      '''
      SELECT i.*, 
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Customer') as customer_name,
             c.name as person_name,
             c.business_name,
             c.mobile as customer_mobile,
             c.mobile as mobile,
             c.email as customer_email,
             c.email as email,
             c.gstin as customer_gstin,
             c.gstin as gstin,
             c.pan as customer_pan,
             c.pan as pan,
             c.address as customer_address,
             c.address as address
      FROM invoices i
      LEFT JOIN customers c ON i.customer_id = c.id
      ORDER BY i.id DESC
      ''',
    );
  }

  Future<Map<String, dynamic>?> getInvoiceById(int invoiceId) async {
    final db = await database;

    final result = await db.rawQuery(
      '''
      SELECT i.*, 
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Customer') as customer_name,
             c.name as person_name,
             c.business_name,
             c.mobile as customer_mobile,
             c.mobile as mobile,
             c.email as customer_email,
             c.email as email,
             c.gstin as customer_gstin,
             c.gstin as gstin,
             c.pan as customer_pan,
             c.pan as pan,
             c.address as customer_address,
             c.address as address
      FROM invoices i
      LEFT JOIN customers c ON i.customer_id = c.id
      WHERE i.id = ?
      LIMIT 1
      ''',
      [invoiceId],
    );

    if (result.isEmpty) {
      return null;
    }

    return result.first;
  }

  // ============================================================
  // GET INVOICE ITEMS
  // ============================================================

  Future<List<Map<String, dynamic>>> getInvoiceItems(int invoiceId) async {
    final db = await database;

    return await db.query(
      'invoice_items',
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
      orderBy: 'id ASC',
    );
  }

  // ============================================================
  // UPDATE INVOICE
  // ============================================================

  Future<int> updateInvoice(int invoiceId, Map<String, dynamic> invoice) async {
    final db = await database;
    final data = Map<String, dynamic>.from(invoice)
      ..remove('updated_at')
      ..remove('sync_status')
      ..remove('version');

    return await db.update(
      'invoices',
      data,
      where: 'id = ?',
      whereArgs: [invoiceId],
    );
  }

  // ============================================================
  // UPDATE INVOICE WITH ITEMS
  // ============================================================

  Future<int> updateInvoiceWithItems({
    required int invoiceId,
    required Map<String, dynamic> invoice,
    required List<Map<String, dynamic>> items,
  }) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final cleanInvoice = Map<String, dynamic>.from(invoice)
      ..remove('updated_at')
      ..remove('sync_status')
      ..remove('version');

    final updatedId = await db.transaction<int>((txn) async {
      final oldInvRows = await txn.query(
        'invoices',
        columns: ['doc_type'],
        where: 'id = ?',
        whereArgs: [invoiceId],
        limit: 1,
      );
      if (oldInvRows.isEmpty) {
        throw StateError('Invoice #$invoiceId not found.');
      }
      final oldDocType =
          (oldInvRows.first['doc_type'] ?? 'INVOICE').toString();
      final oldItems = await txn.query(
        'invoice_items',
        columns: ['id', 'service', 'quantity'],
        where: 'invoice_id = ?',
        whereArgs: [invoiceId],
      );
      if (oldItems.isNotEmpty) {
        await _adjustStockInTxn(
          txn,
          items: oldItems,
          docType: oldDocType,
          reverse: true,
        );
      }

      await txn.update(
        'invoices',
        cleanInvoice,
        where: 'id = ?',
        whereArgs: [invoiceId],
      );

      await txn.delete(
        'invoice_items',
        where: 'invoice_id = ?',
        whereArgs: [invoiceId],
      );
      final oldItemIds = oldItems
          .map((e) => (e['id'] as num?)?.toInt())
          .whereType<int>()
          .toList();
      if (oldItemIds.isNotEmpty) {
        final placeholders = List.filled(oldItemIds.length, '?').join(', ');
        await txn.delete(
          'sync_queue',
          where: "entity_type = 'invoice_items' AND local_id IN ($placeholders)",
          whereArgs: oldItemIds,
        );
      }

      for (final item in items) {
        final service =
            item['service']?.toString() ??
            item['description']?.toString() ??
            '';
        final sacCode = item['sac_code']?.toString().trim() ?? '';

        final description =
            item['description']?.toString().trim().isNotEmpty == true
            ? item['description'].toString()
            : service;

        final quantity = (item['quantity'] as num?)?.toDouble() ?? 1.0;

        final rate = (item['rate'] as num?)?.toDouble() ?? 0.0;

        final gstPercent = (item['gst_percent'] as num?)?.toDouble() ?? 0.0;

        final gstType = item['gst_type']?.toString() ?? 'LOCAL';

        final subtotal = (item['subtotal'] as num?)?.toDouble() ?? 0.0;

        final cgst = (item['cgst'] as num?)?.toDouble() ?? 0.0;

        final sgst = (item['sgst'] as num?)?.toDouble() ?? 0.0;

        final igst = (item['igst'] as num?)?.toDouble() ?? 0.0;

        final gstAmount = (item['gst_amount'] as num?)?.toDouble() ?? 0.0;

        final total = (item['total'] as num?)?.toDouble() ?? 0.0;

        final amount = (item['amount'] as num?)?.toDouble() ?? total;

        await txn.rawInsert(
          '''
          INSERT INTO invoice_items (
            invoice_id,
            description,
            service,
            sac_code,
            quantity,
            rate,
            gst_percent,
            gst_type,
            subtotal,
            cgst,
            sgst,
            igst,
            gst_amount,
            total,
            amount
          )
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            invoiceId,
            description,
            service,
            sacCode,
            quantity,
            rate,
            gstPercent,
            gstType,
            subtotal,
            cgst,
            sgst,
            igst,
            gstAmount,
            total,
            amount,
          ],
        );
      }

      final newDocType = (invoice['doc_type'] ?? 'INVOICE').toString();
      await _adjustStockInTxn(
        txn,
        items: items,
        docType: newDocType,
      );

      final invoiceTotal = (cleanInvoice['total'] as num?)?.toDouble() ?? 0.0;
      await _recalculateInvoiceFromPayments(
        txn,
        invoiceId,
        invoiceTotalOverride: invoiceTotal,
        splitOverpaymentToAdvance: true,
      );

      return invoiceId;
    });

    await logAuditAction(
      action: 'UPDATE',
      entityType: 'invoice',
      entityId: updatedId,
      staffName: actor,
      summary:
          'Updated ${invoice['doc_type'] ?? 'INVOICE'} ${invoice['invoice_number'] ?? '#$updatedId'} (Rs ${invoice['total'] ?? 0})',
    );
    return updatedId;
  }

  // ============================================================
  // DELETE INVOICE
  // ============================================================

  Future<int> deleteInvoice(int invoiceId) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final invRows = await db.query(
      'invoices',
      columns: ['invoice_number', 'doc_type', 'total'],
      where: 'id = ?',
      whereArgs: [invoiceId],
      limit: 1,
    );

    final count = await db.transaction<int>((txn) async {
      return await _deleteInvoiceCascade(txn, invoiceId);
    });
    if (count > 0 && invRows.isNotEmpty) {
      final inv = invRows.first;
      await logAuditAction(
        action: 'DELETE',
        entityType: 'invoice',
        entityId: invoiceId,
        staffName: actor,
        summary:
            'Deleted ${inv['doc_type'] ?? 'INVOICE'} ${inv['invoice_number'] ?? '#$invoiceId'} (Rs ${inv['total'] ?? 0})',
      );
    }
    return count;
  }

  Future<int> deleteInvoiceItems(int invoiceId) async {
    final db = await database;

    return await db.delete(
      'invoice_items',
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
    );
  }

  Future<int> getInvoiceCount() async {
    final db = await database;

    final result = await db.rawQuery(
      'SELECT COUNT(*) as count FROM invoices WHERE $_realInvoiceFilter',
    );

    return Sqflite.firstIntValue(result) ?? 0;
  }

  // ============================================================
  // TOTAL BILLING
  // ============================================================

  Future<double> getTotalInvoiceAmount() async {
    final db = await database;

    final invRes = await db.rawQuery(
      'SELECT COALESCE(SUM(total), 0) as total FROM invoices WHERE $_realInvoiceFilter',
    );
    final cnRes = await db.rawQuery(
      "SELECT COALESCE(SUM(total), 0) as total FROM invoices WHERE UPPER(COALESCE(doc_type, '')) = 'CREDIT_NOTE'",
    );

    final gross = (invRes.first['total'] as num?)?.toDouble() ?? 0.0;
    final cn = (cnRes.first['total'] as num?)?.toDouble() ?? 0.0;
    return (gross - cn).clamp(0.0, double.infinity);
  }

  // ============================================================
  // TOTAL PAID
  // ============================================================

  Future<double> getTotalPaidAmount() async {
    final db = await database;

    final result = await db.rawQuery(
      'SELECT SUM(amount) as total FROM payments',
    );

    if (result.isEmpty || result.first['total'] == null) {
      return 0.0;
    }

    return (result.first['total'] as num).toDouble();
  }

  // ============================================================
  // TOTAL OUTSTANDING
  // ============================================================

  Future<double> getTotalOutstandingAmount() async {
    final summaries = await getAllCustomerAccountSummaries();
    double total = 0.0;
    for (final s in summaries.values) {
      total += s['outstanding'] ?? 0.0;
    }
    return total;
  }

  // ============================================================
  // PROFESSIONAL METRICS (TODAY & THIS MONTH)
  // ============================================================

  Future<double> getTodaySales() async {
    final db = await database;
    final now = DateTime.now();
    final rows = await db.query(
      'invoices',
      columns: ['total', 'doc_type', 'invoice_date', 'created_at'],
    );
    double total = 0.0;
    for (final row in rows) {
      final dt = FinancialYear.parseDate(row['invoice_date']) ??
          FinancialYear.parseDate(row['created_at']);
      if (dt == null ||
          dt.year != now.year ||
          dt.month != now.month ||
          dt.day != now.day) {
        continue;
      }
      final docType = (row['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
      final val = (row['total'] as num?)?.toDouble() ?? 0.0;
      if (docType == 'CREDIT_NOTE') {
        total -= val;
      } else if (docType.isEmpty || docType == 'INVOICE') {
        total += val;
      }
    }
    return total.clamp(0.0, double.infinity);
  }

  Future<double> getThisMonthSales() async {
    final db = await database;
    final now = DateTime.now();
    final rows = await db.query(
      'invoices',
      columns: ['total', 'doc_type', 'invoice_date', 'created_at'],
    );
    double total = 0.0;
    for (final row in rows) {
      final dt = FinancialYear.parseDate(row['invoice_date']) ??
          FinancialYear.parseDate(row['created_at']);
      if (dt == null || dt.year != now.year || dt.month != now.month) {
        continue;
      }
      final docType = (row['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
      final val = (row['total'] as num?)?.toDouble() ?? 0.0;
      if (docType == 'CREDIT_NOTE') {
        total -= val;
      } else if (docType.isEmpty || docType == 'INVOICE') {
        total += val;
      }
    }
    return total.clamp(0.0, double.infinity);
  }

  Future<double> getTodayCollected() async {
    final db = await database;
    final now = DateTime.now();
    final rows = await db.query(
      'payments',
      columns: ['amount', 'payment_date', 'created_at'],
    );
    double total = 0.0;
    for (final row in rows) {
      final dt = FinancialYear.parseDate(row['payment_date']) ??
          FinancialYear.parseDate(row['created_at']);
      if (dt == null ||
          dt.year != now.year ||
          dt.month != now.month ||
          dt.day != now.day) {
        continue;
      }
      total += (row['amount'] as num?)?.toDouble() ?? 0.0;
    }
    return total;
  }

  Future<List<Map<String, dynamic>>> getRecentInvoices({int limit = 5}) async {
    final db = await database;
    return await db.rawQuery(
      '''
      SELECT i.*, 
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Customer') as customer_name,
             c.business_name,
             c.mobile as customer_mobile
      FROM invoices i
      LEFT JOIN customers c ON i.customer_id = c.id
      WHERE $_realInvoiceFilter
      ORDER BY i.id DESC
      LIMIT ?
      ''',
      [limit],
    );
  }

  // ============================================================
  // OLD INVOICE PAYMENT UPDATE
  // ============================================================

  @Deprecated('Use recordInvoicePayment instead')
  Future<int> updateInvoicePayment({
    required int invoiceId,
    required double paidAmount,
    required String paymentDate,
    required String paymentMode,
  }) async {
    if (paidAmount <= 0) return 0;
    return await recordInvoicePayment(
      invoiceId: invoiceId,
      amount: paidAmount,
      paymentMode: paymentMode,
      paymentDate: FinancialYear.parseDate(paymentDate),
    );
  }

  // ============================================================
  // PAYMENTS
  // ============================================================

  Future<int> insertPayment(Map<String, dynamic> payment) async {
    final db = await database;

    return await db.insert('payments', payment);
  }

  Future<List<Map<String, dynamic>>> getCustomerInvoices(int customerId) async {
    final db = await database;

    return await db.query(
      'invoices',
      where: 'customer_id = ?',
      whereArgs: [customerId],
      orderBy: 'invoice_date DESC, id DESC',
    );
  }

  Future<List<Map<String, dynamic>>> getCustomerPayments(int customerId) async {
    final db = await database;

    return await db.query(
      'payments',
      where: 'customer_id = ?',
      whereArgs: [customerId],
      orderBy: 'payment_date DESC, id DESC',
    );
  }

  Future<List<Map<String, dynamic>>> getInvoicePayments(int invoiceId) async {
    final db = await database;

    return await db.query(
      'payments',
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
      orderBy: 'payment_date DESC, id DESC',
    );
  }

  Future<double> getCustomerTotalPaid(int customerId) async {
    final db = await database;

    final result = await db.rawQuery(
      '''
      SELECT SUM(amount) as total
      FROM payments
      WHERE customer_id = ?
      ''',
      [customerId],
    );

    if (result.isEmpty || result.first['total'] == null) {
      return 0.0;
    }

    return (result.first['total'] as num).toDouble();
  }

  Future<double> getCustomerTotalTds(int customerId) async {
    final db = await database;

    final result = await db.rawQuery(
      '''
      SELECT COALESCE(SUM(COALESCE(tds_amount, 0)), 0) as total
      FROM payments
      WHERE customer_id = ?
      ''',
      [customerId],
    );

    if (result.isEmpty || result.first['total'] == null) {
      return 0.0;
    }

    return (result.first['total'] as num).toDouble();
  }

  Future<double> getCustomerTotalInvoiced(int customerId) async {
    final db = await database;

    final result = await db.rawQuery(
      '''
      SELECT SUM(total) as total
      FROM invoices
      WHERE customer_id = ? AND $_realInvoiceFilter
      ''',
      [customerId],
    );

    if (result.isEmpty || result.first['total'] == null) {
      return 0.0;
    }

    return (result.first['total'] as num).toDouble();
  }

  Future<double> getCustomerTotalCreditNotes(int customerId) async {
    final db = await database;
    final result = await db.rawQuery(
      '''
      SELECT SUM(total) as total
      FROM invoices
      WHERE customer_id = ? AND UPPER(COALESCE(doc_type, '')) = 'CREDIT_NOTE'
      ''',
      [customerId],
    );
    if (result.isEmpty || result.first['total'] == null) {
      return 0.0;
    }
    return (result.first['total'] as num).toDouble();
  }

  Future<double> getCustomerNetBalance(int customerId) async {
    final db = await database;
    final result = await db.rawQuery(
      '''
      SELECT SUM(
        CASE 
          WHEN UPPER(COALESCE(payment_status, '')) = 'PAID' THEN 0 
          ELSE MAX(0, total - COALESCE(paid_amount, 0)) 
        END
      ) as due
      FROM invoices
      WHERE customer_id = ? AND $_realInvoiceFilter
      ''',
      [customerId],
    );

    final rawDue = (result.isEmpty || result.first['due'] == null)
        ? 0.0
        : (result.first['due'] as num).toDouble();
    final creditNotes = await getCustomerTotalCreditNotes(customerId);
    final unallocRes = await db.rawQuery(
      'SELECT COALESCE(SUM(COALESCE(amount, 0) + COALESCE(tds_amount, 0)), 0) as total FROM payments WHERE customer_id = ? AND invoice_id IS NULL',
      [customerId],
    );
    final unallocPaid =
        (unallocRes.first['total'] as num?)?.toDouble() ?? 0.0;
    return _round2(rawDue - creditNotes - unallocPaid);
  }

  Future<double> getCustomerOutstanding(int customerId) async {
    final net = await getCustomerNetBalance(customerId);
    return net.clamp(0.0, double.infinity);
  }

  /// Returns a map of customerId -> {'invoiced', 'paid', 'credit_notes', 'outstanding', 'net_balance', 'advance_credit'}
  /// in grouped SQL queries instead of N+1 per-customer queries.
  Future<Map<int, Map<String, double>>> getAllCustomerAccountSummaries() async {
    final db = await database;

    final invoiceRows = await db.rawQuery('''
      SELECT customer_id,
             COALESCE(SUM(total), 0) AS total_invoiced,
             COALESCE(SUM(
               CASE
                 WHEN UPPER(COALESCE(payment_status, '')) = 'PAID' THEN 0
                 ELSE MAX(0, total - COALESCE(paid_amount, 0))
               END
             ), 0) AS outstanding
      FROM invoices
      WHERE customer_id IS NOT NULL AND $_realInvoiceFilter
      GROUP BY customer_id
    ''');

    final paymentRows = await db.rawQuery('''
      SELECT customer_id,
             COALESCE(SUM(amount), 0) AS total_paid,
             COALESCE(SUM(COALESCE(tds_amount, 0)), 0) AS total_tds,
             COALESCE(SUM(CASE WHEN invoice_id IS NULL THEN COALESCE(amount, 0) + COALESCE(tds_amount, 0) ELSE 0 END), 0) AS unallocated_paid
      FROM payments
      WHERE customer_id IS NOT NULL
      GROUP BY customer_id
    ''');

    final creditNoteRows = await db.rawQuery('''
      SELECT customer_id,
             COALESCE(SUM(total), 0) AS total_cn
      FROM invoices
      WHERE customer_id IS NOT NULL
        AND UPPER(COALESCE(doc_type, '')) = 'CREDIT_NOTE'
      GROUP BY customer_id
    ''');

    final rawDueByCust = <int, double>{};
    final unallocByCust = <int, double>{};
    final cnByCust = <int, double>{};
    final summaries = <int, Map<String, double>>{};

    for (final row in invoiceRows) {
      final customerId = (row['customer_id'] as num?)?.toInt() ?? 0;
      if (customerId <= 0) continue;
      final due = (row['outstanding'] as num?)?.toDouble() ?? 0.0;
      rawDueByCust[customerId] = due;
      summaries[customerId] = {
        'invoiced': (row['total_invoiced'] as num?)?.toDouble() ?? 0.0,
        'paid': 0.0,
        'tds': 0.0,
        'credit_notes': 0.0,
        'outstanding': due,
        'net_balance': due,
        'advance_credit': 0.0,
      };
    }

    for (final row in paymentRows) {
      final customerId = (row['customer_id'] as num?)?.toInt() ?? 0;
      if (customerId <= 0) continue;
      final existing = summaries.putIfAbsent(
        customerId,
        () => {
          'invoiced': 0.0,
          'paid': 0.0,
          'tds': 0.0,
          'credit_notes': 0.0,
          'outstanding': 0.0,
          'net_balance': 0.0,
          'advance_credit': 0.0,
        },
      );
      existing['paid'] = (row['total_paid'] as num?)?.toDouble() ?? 0.0;
      existing['tds'] = (row['total_tds'] as num?)?.toDouble() ?? 0.0;
      unallocByCust[customerId] =
          (row['unallocated_paid'] as num?)?.toDouble() ?? 0.0;
    }

    for (final row in creditNoteRows) {
      final customerId = (row['customer_id'] as num?)?.toInt() ?? 0;
      if (customerId <= 0) continue;
      final cnAmt = (row['total_cn'] as num?)?.toDouble() ?? 0.0;
      cnByCust[customerId] = cnAmt;
      final existing = summaries.putIfAbsent(
        customerId,
        () => {
          'invoiced': 0.0,
          'paid': 0.0,
          'tds': 0.0,
          'credit_notes': 0.0,
          'outstanding': 0.0,
          'net_balance': 0.0,
          'advance_credit': 0.0,
        },
      );
      existing['credit_notes'] = cnAmt;
    }

    for (final entry in summaries.entries) {
      final cid = entry.key;
      final net = _round2(
        (rawDueByCust[cid] ?? 0.0) -
            (unallocByCust[cid] ?? 0.0) -
            (cnByCust[cid] ?? 0.0),
      );
      entry.value['net_balance'] = net;
      entry.value['outstanding'] = net > 0.0 ? net : 0.0;
      entry.value['advance_credit'] = net < -0.005 ? _round2(-net) : 0.0;
    }

    return summaries;
  }

  /// Computes dashboard totals ('billing', 'paid', 'outstanding') for either
  /// All Time (direct SQL aggregates) or a specific Financial Year (lightweight
  /// column-only queries).
  Future<Map<String, double>> getDashboardTotals({String? fyLabel}) async {
    if (fyLabel == null || fyLabel == FinancialYear.allTime) {
      final results = await Future.wait([
        getTotalInvoiceAmount(),
        getTotalPaidAmount(),
        getTotalOutstandingAmount(),
        getInvoiceCount(),
      ]);
      return {
        'billing': results[0] as double,
        'paid': results[1] as double,
        'outstanding': results[2] as double,
        'invoiceCount': (results[3] as int).toDouble(),
      };
    }

    final db = await database;
    final invRows = await db.query(
      'invoices',
      columns: [
        'customer_id',
        'invoice_date',
        'total',
        'paid_amount',
        'payment_status',
        'doc_type',
      ],
    );
    final payRows = await db.query(
      'payments',
      columns: ['customer_id', 'invoice_id', 'payment_date', 'amount', 'tds_amount'],
    );

    double billing = 0.0;
    double fyCreditNotes = 0.0;
    int fyInvoiceCount = 0;
    final perCustDue = <int, double>{};
    final perCustCn = <int, double>{};
    final perCustUnalloc = <int, double>{};

    for (final row in invRows) {
      final docType = (row['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
      if (!FinancialYear.matches(row['invoice_date'], fyLabel)) continue;
      final custId = (row['customer_id'] as num?)?.toInt() ?? 0;
      final total = (row['total'] as num?)?.toDouble() ?? 0.0;

      if (docType == 'CREDIT_NOTE') {
        fyCreditNotes += total;
        if (custId > 0) {
          perCustCn[custId] = (perCustCn[custId] ?? 0.0) + total;
        }
        continue;
      }
      if (docType.isNotEmpty && docType != 'INVOICE') continue;

      fyInvoiceCount++;
      final paidAmt = (row['paid_amount'] as num?)?.toDouble() ?? 0.0;
      final status = row['payment_status']?.toString().toUpperCase() ?? '';
      billing += total;
      if (status != 'PAID') {
        final due = total - paidAmt;
        if (due > 0) {
          perCustDue[custId] = (perCustDue[custId] ?? 0.0) + due;
        }
      }
    }

    double paid = 0.0;
    for (final row in payRows) {
      if (FinancialYear.matches(row['payment_date'], fyLabel)) {
        final amt = (row['amount'] as num?)?.toDouble() ?? 0.0;
        final tds = (row['tds_amount'] as num?)?.toDouble() ?? 0.0;
        paid += amt;
        final invId = (row['invoice_id'] as num?)?.toInt() ?? 0;
        final custId = (row['customer_id'] as num?)?.toInt() ?? 0;
        if (invId <= 0 && custId > 0) {
          perCustUnalloc[custId] =
              (perCustUnalloc[custId] ?? 0.0) + amt + tds;
        }
      }
    }

    final allCustIds = <int>{...perCustDue.keys, ...perCustCn.keys, ...perCustUnalloc.keys};
    double outstanding = 0.0;
    for (final cid in allCustIds) {
      final due = perCustDue[cid] ?? 0.0;
      final cn = perCustCn[cid] ?? 0.0;
      final unalloc = perCustUnalloc[cid] ?? 0.0;
      outstanding += (due - cn - unalloc).clamp(0.0, double.infinity);
    }

    return {
      'billing': (billing - fyCreditNotes).clamp(0.0, double.infinity),
      'paid': paid,
      'outstanding': outstanding,
      'invoiceCount': fyInvoiceCount.toDouble(),
    };
  }

  Future<List<Map<String, dynamic>>> getAllPayments() async {
    final db = await database;

    return await db.query('payments', orderBy: 'payment_date DESC, id DESC');
  }

  Future<int> deletePayment(int paymentId) async {
    final db = await database;
    final actor = await getActiveStaffName();

    final deleted = await db.transaction<Map<String, dynamic>?>((txn) async {
      // 1. Fetch the payment record before deletion
      final payments = await txn.query(
        'payments',
        where: 'id = ?',
        whereArgs: [paymentId],
        limit: 1,
      );

      if (payments.isEmpty) return null;

      final payment = payments.first;
      final invoiceId = (payment['invoice_id'] as num?)?.toInt();

      // 2. Delete the payment
      final count = await txn.delete(
        'payments',
        where: 'id = ?',
        whereArgs: [paymentId],
      );

      // 3. If this payment was allocated to an invoice, recalculate invoice paid_amount & status
      if (invoiceId != null && invoiceId > 0) {
        await _recalculateInvoiceFromPayments(txn, invoiceId);
      }

      return count > 0 ? payment : null;
    });

    if (deleted != null) {
      await logAuditAction(
        action: 'DELETE',
        entityType: 'payment',
        entityId: paymentId,
        staffName: actor,
        summary:
            'Deleted payment #${deleted['id']} (Rs ${deleted['amount'] ?? 0}, TDS Rs ${deleted['tds_amount'] ?? 0})',
      );
      return 1;
    }
    return 0;
  }

  // ============================================================
  // QUICK PAYMENT RECORDING (WITH AUTO-SETTLEMENT)
  // ============================================================

  Future<int> recordQuickPayment({
    required int customerId,
    required double amount,
    double tdsAmount = 0.0,
    required String paymentMode,
    String? notes,
    DateTime? paymentDate,
    int? specificInvoiceId,
  }) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final dateStr = (paymentDate ?? DateTime.now()).toIso8601String();
    final safeAmount = _round2(amount < 0 ? 0.0 : amount);
    final safeTds = _round2(tdsAmount < 0 ? 0.0 : tdsAmount);

    final resultId = await db.transaction<int>((txn) async {
      // 1. If a specific invoice was chosen:
      if (specificInvoiceId != null && specificInvoiceId > 0) {
        final invList = await txn.query(
          'invoices',
          where: 'id = ? AND customer_id = ? AND $_realInvoiceFilter',
          whereArgs: [specificInvoiceId, customerId],
          limit: 1,
        );

        if (invList.isNotEmpty) {
          final inv = invList.first;
          final total = _round2((inv['total'] as num?)?.toDouble() ?? 0.0);
          final currentPaid =
              _round2((inv['paid_amount'] as num?)?.toDouble() ?? 0.0);
          final due = _round2((total - currentPaid).clamp(0.0, double.infinity));

          int? firstPid;
          double cashRem = safeAmount;
          double tdsRem = safeTds;
          final totalReceipt = _round2(safeAmount + safeTds);

          if (due > 0.01 && totalReceipt > 0.01) {
            final allocTotal = totalReceipt >= due ? due : totalReceipt;
            final allocTds = tdsRem >= allocTotal ? allocTotal : tdsRem;
            final allocCash = _round2(allocTotal - allocTds);
            tdsRem = _round2((tdsRem - allocTds).clamp(0.0, double.infinity));
            cashRem = _round2((cashRem - allocCash).clamp(0.0, double.infinity));

            final newPaid = _round2(currentPaid + allocTotal);
            final status = (newPaid >= total - 0.01)
                ? 'PAID'
                : (newPaid > 0.01 ? 'PARTIAL' : 'PENDING');

            await txn.update(
              'invoices',
              {
                'paid_amount': newPaid > total ? total : newPaid,
                'payment_status': status,
                'payment_date': dateStr,
                'payment_mode': paymentMode,
              },
              where: 'id = ?',
              whereArgs: [specificInvoiceId],
            );

            firstPid = await txn.insert('payments', {
              'customer_id': customerId,
              'invoice_id': specificInvoiceId,
              'amount': allocCash,
              'tds_amount': allocTds,
              'payment_date': dateStr,
              'payment_mode': paymentMode,
              'notes': notes ?? '',
              'created_at': nowIso,
              'updated_at': nowIso,
              'sync_status': 'pending',
            });
          }

          if (cashRem + tdsRem > 0.01 || firstPid == null) {
            final advCash = firstPid == null ? safeAmount : cashRem;
            final advTds = firstPid == null ? safeTds : tdsRem;
            final advPid = await txn.insert('payments', {
              'customer_id': customerId,
              'invoice_id': null,
              'amount': advCash,
              'tds_amount': advTds,
              'payment_date': dateStr,
              'payment_mode': paymentMode,
              'notes': (notes ?? '').trim().isNotEmpty
                  ? '${notes!.trim()} (Advance)'
                  : 'Advance / Excess receipt',
              'created_at': nowIso,
              'updated_at': nowIso,
              'sync_status': 'pending',
            });
            firstPid ??= advPid;
          }
          return firstPid;
        }
      }

      // 2. Auto-settle oldest pending invoices for this customer & record per-invoice payments
      double cashRem = safeAmount;
      double tdsRem = safeTds;
      int? firstPaymentId;

      final invoices = await txn.query(
        'invoices',
        where: "customer_id = ? AND $_realInvoiceFilter AND (payment_status IS NULL OR UPPER(payment_status) <> 'PAID')",
        whereArgs: [customerId],
        orderBy: 'invoice_date ASC, id ASC',
      );

      for (final inv in invoices) {
        final avail = _round2(cashRem + tdsRem);
        if (avail <= 0.01) break;
        final invId = (inv['id'] as num).toInt();
        final total = _round2((inv['total'] as num?)?.toDouble() ?? 0.0);
        final currentPaid =
            _round2((inv['paid_amount'] as num?)?.toDouble() ?? 0.0);
        final due = _round2(total - currentPaid);

        if (due <= 0.01) continue;

        final allocTotal = avail >= due - 0.01
            ? (avail >= due ? due : avail)
            : avail;
        final allocTds = tdsRem >= allocTotal ? allocTotal : tdsRem;
        final allocCash = _round2(allocTotal - allocTds);
        tdsRem = _round2((tdsRem - allocTds).clamp(0.0, double.infinity));
        cashRem = _round2((cashRem - allocCash).clamp(0.0, double.infinity));

        final newPaid = _round2(currentPaid + allocTotal);
        final status = newPaid >= total - 0.01 ? 'PAID' : 'PARTIAL';

        await txn.update(
          'invoices',
          {
            'paid_amount': newPaid > total ? total : newPaid,
            'payment_status': status,
            'payment_date': dateStr,
            'payment_mode': paymentMode,
          },
          where: 'id = ?',
          whereArgs: [invId],
        );

        final pid = await txn.insert('payments', {
          'customer_id': customerId,
          'invoice_id': invId,
          'amount': allocCash,
          'tds_amount': allocTds,
          'payment_date': dateStr,
          'payment_mode': paymentMode,
          'notes': notes ?? '',
          'created_at': nowIso,
          'updated_at': nowIso,
          'sync_status': 'pending',
        });
        firstPaymentId ??= pid;
      }

      // 3. Record any unallocated advance payment balance
      if (cashRem + tdsRem > 0.01 || firstPaymentId == null) {
        final pid = await txn.insert('payments', {
          'customer_id': customerId,
          'invoice_id': null,
          'amount': firstPaymentId == null ? safeAmount : cashRem,
          'tds_amount': firstPaymentId == null ? safeTds : tdsRem,
          'payment_date': dateStr,
          'payment_mode': paymentMode,
          'notes': notes ?? '',
          'created_at': nowIso,
          'updated_at': nowIso,
          'sync_status': 'pending',
        });
        firstPaymentId ??= pid;
      }

      return firstPaymentId;
    });

    if (resultId > 0) {
      await logAuditAction(
        action: 'PAYMENT',
        entityType: 'payment',
        entityId: resultId,
        staffName: actor,
        summary:
            'Recorded quick payment Rs $safeAmount${safeTds > 0 ? ' + TDS Rs $safeTds' : ''} via $paymentMode (Customer #$customerId)',
      );
    }
    return resultId;
  }

  // ============================================================
  // DIRECT INVOICE PAYMENT RECORDING
  // ============================================================

  Future<int> recordInvoicePayment({
    required int invoiceId,
    required double amount,
    double tdsAmount = 0.0,
    required String paymentMode,
    String? notes,
    DateTime? paymentDate,
  }) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final dateStr = (paymentDate ?? DateTime.now()).toIso8601String();
    final safeAmount = _round2(amount < 0 ? 0.0 : amount);
    final safeTds = _round2(tdsAmount < 0 ? 0.0 : tdsAmount);

    final resultId = await db.transaction<int>((txn) async {
      final invoiceResult = await txn.query(
        'invoices',
        where: 'id = ? AND $_realInvoiceFilter',
        whereArgs: [invoiceId],
        limit: 1,
      );

      if (invoiceResult.isEmpty) return 0;
      final invoice = invoiceResult.first;
      final customerId = (invoice['customer_id'] as num).toInt();
      final total = _round2((invoice['total'] as num?)?.toDouble() ?? 0.0);
      final currentPaid =
          _round2((invoice['paid_amount'] as num?)?.toDouble() ?? 0.0);
      final due = _round2((total - currentPaid).clamp(0.0, double.infinity));

      int? primaryPid;
      double cashRem = safeAmount;
      double tdsRem = safeTds;
      final totalReceipt = _round2(safeAmount + safeTds);

      if (due > 0.01 && totalReceipt > 0.01) {
        final allocTotal = totalReceipt >= due ? due : totalReceipt;
        final allocTds = tdsRem >= allocTotal ? allocTotal : tdsRem;
        final allocCash = _round2(allocTotal - allocTds);
        tdsRem = _round2((tdsRem - allocTds).clamp(0.0, double.infinity));
        cashRem = _round2((cashRem - allocCash).clamp(0.0, double.infinity));

        final newPaid = _round2(currentPaid + allocTotal);

        String status;
        if (newPaid >= total - 0.01) {
          status = 'PAID';
        } else if (newPaid > 0.01) {
          status = 'PARTIAL';
        } else {
          status = 'PENDING';
        }

        await txn.update(
          'invoices',
          {
            'paid_amount': newPaid > total ? total : newPaid,
            'payment_status': status,
            'payment_date': dateStr,
            'payment_mode': paymentMode,
          },
          where: 'id = ?',
          whereArgs: [invoiceId],
        );

        primaryPid = await txn.insert('payments', {
          'customer_id': customerId,
          'invoice_id': invoiceId,
          'amount': allocCash,
          'tds_amount': allocTds,
          'payment_date': dateStr,
          'payment_mode': paymentMode,
          'notes': notes ?? '',
          'created_at': nowIso,
          'updated_at': nowIso,
          'sync_status': 'pending',
        });
      }

      if (cashRem + tdsRem > 0.01 || primaryPid == null) {
        final advPid = await txn.insert('payments', {
          'customer_id': customerId,
          'invoice_id': null,
          'amount': primaryPid == null ? safeAmount : cashRem,
          'tds_amount': primaryPid == null ? safeTds : tdsRem,
          'payment_date': dateStr,
          'payment_mode': paymentMode,
          'notes': (notes ?? '').trim().isNotEmpty
              ? '${notes!.trim()} (Advance)'
              : 'Advance / Excess receipt',
          'created_at': nowIso,
          'updated_at': nowIso,
          'sync_status': 'pending',
        });
        primaryPid ??= advPid;
      }

      return primaryPid;
    });

    if (resultId > 0) {
      await logAuditAction(
        action: 'PAYMENT',
        entityType: 'payment',
        entityId: resultId,
        staffName: actor,
        summary:
            'Recorded invoice #$invoiceId payment Rs $safeAmount${safeTds > 0 ? ' + TDS Rs $safeTds' : ''} via $paymentMode',
      );
    }
    return resultId;
  }

  // ============================================================
  // DSC EXPIRY TRACKER
  // ============================================================

  Future<List<Map<String, dynamic>>> getExpiringDscCustomers({
    int daysThreshold = 30,
  }) async {
    final customers = await getCustomers();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final cutoff = today.add(Duration(days: daysThreshold));

    final expiring = <Map<String, dynamic>>[];
    for (final c in customers) {
      final dscStr = c['dsc_expiry_date']?.toString().trim();
      if (dscStr == null || dscStr.isEmpty) continue;

      final date = FinancialYear.parseDate(dscStr);
      if (date != null) {
        final dscDay = DateTime(date.year, date.month, date.day);
        if (dscDay.isBefore(cutoff) || dscDay.isAtSameMomentAs(cutoff)) {
          final copy = Map<String, dynamic>.from(c);
          copy['days_remaining'] = dscDay.difference(today).inDays;
          copy['is_expired'] = dscDay.isBefore(today);
          expiring.add(copy);
        }
      }
    }

    expiring.sort((a, b) =>
        ((a['days_remaining'] as num?)?.toInt() ?? 0)
            .compareTo((b['days_remaining'] as num?)?.toInt() ?? 0));
    return expiring;
  }

  // ============================================================
  // CUSTOMER LEDGER STATEMENT DATA
  // ============================================================

  Future<Map<String, dynamic>> getCustomerLedgerData(int customerId) async {
    final customer = await getCustomerById(customerId);
    final invoices = await getCustomerInvoices(customerId);
    final payments = await getCustomerPayments(customerId);

    final totalInvoiced = await getCustomerTotalInvoiced(customerId);
    final totalPaid = await getCustomerTotalPaid(customerId);
    final totalTds = await getCustomerTotalTds(customerId);
    final totalCreditNotes = await getCustomerTotalCreditNotes(customerId);
    final netBalance = await getCustomerNetBalance(customerId);
    final outstanding = netBalance.clamp(0.0, double.infinity);

    final transactions = <Map<String, dynamic>>[];

    for (final inv in invoices) {
      final dt = (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
      if (dt == 'CREDIT_NOTE') {
        final date = FinancialYear.parseDate(inv['invoice_date']) ??
            DateTime(2000);
        transactions.add({
          'type': 'CREDIT_NOTE',
          'date': date,
          'date_str': inv['invoice_date']?.toString() ?? '',
          'ref_no': inv['invoice_number']?.toString() ?? 'Credit Note',
          'particulars': 'Credit Note: ${inv['service']?.toString() ?? 'Adjustment'}',
          'debit': 0.0,
          'credit': (inv['total'] as num?)?.toDouble() ?? 0.0,
          'data': inv,
        });
        continue;
      }
      if (dt.isNotEmpty && dt != 'INVOICE') continue;
      final date = FinancialYear.parseDate(inv['invoice_date']) ??
          DateTime(2000);
      transactions.add({
        'type': 'INVOICE',
        'date': date,
        'date_str': inv['invoice_date']?.toString() ?? '',
        'ref_no': inv['invoice_number']?.toString() ?? 'Invoice',
        'particulars': 'Tax Invoice: ${inv['service']?.toString() ?? 'Services'}',
        'debit': (inv['total'] as num?)?.toDouble() ?? 0.0,
        'credit': 0.0,
        'data': inv,
      });
    }

    for (final pay in payments) {
      final date = FinancialYear.parseDate(pay['payment_date']) ??
          DateTime(2000);
      final mode = pay['payment_mode']?.toString() ?? 'Payment';
      final notes = pay['notes']?.toString() ?? '';
      final cashAmt = (pay['amount'] as num?)?.toDouble() ?? 0.0;
      final tdsAmt = (pay['tds_amount'] as num?)?.toDouble() ?? 0.0;
      final tdsTag = tdsAmt > 0.005
          ? ' [Cash ${cashAmt.toStringAsFixed(0)} + TDS ${tdsAmt.toStringAsFixed(0)}]'
          : '';
      transactions.add({
        'type': 'PAYMENT',
        'date': date,
        'date_str': pay['payment_date']?.toString() ?? '',
        'ref_no': mode.toUpperCase(),
        'particulars':
            'Payment Received (${mode.toUpperCase()})$tdsTag${notes.isNotEmpty ? ' - $notes' : ''}',
        'debit': 0.0,
        'credit': _round2(cashAmt + tdsAmt),
        'data': pay,
      });
    }

    transactions
        .sort((a, b) => (a['date'] as DateTime).compareTo(b['date'] as DateTime));

    double running = 0.0;
    for (final tx in transactions) {
      running += ((tx['debit'] as num?)?.toDouble() ?? 0.0) -
          ((tx['credit'] as num?)?.toDouble() ?? 0.0);
      tx['running_balance'] = running;
    }

    return {
      'customer': customer,
      'invoices': invoices,
      'payments': payments,
      'total_invoiced': totalInvoiced,
      'total_paid': totalPaid,
      'total_tds': totalTds,
      'total_credit_notes': totalCreditNotes,
      'outstanding': outstanding,
      'net_balance': netBalance,
      'advance_credit': netBalance < -0.005 ? _round2(-netBalance) : 0.0,
      'transactions': transactions,
    };
  }

  // ============================================================
  // NEXT INVOICE NUMBER
  //
  // PERMANENT SEQUENCE
  //
  // PSTC-INV-0001
  // PSTC-INV-0002
  // PSTC-INV-0003
  //
  // IMPORTANT:
  // Once a number is issued, it is never reused.
  // Even if that invoice is deleted.
  // ============================================================

  static String currentShortFyTag([DateTime? date]) {
    final dt = date ?? DateTime.now();
    final fyStartYear = dt.month >= 4 ? dt.year : dt.year - 1;
    final y1 = (fyStartYear % 100).toString().padLeft(2, '0');
    final y2 = ((fyStartYear + 1) % 100).toString().padLeft(2, '0');
    return '$y1-$y2';
  }

  Future<String> _resolveInvoicePrefix() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = (prefs.getString('invoice_prefix') ?? '').trim().toUpperCase();
      final fySeriesEnabled =
          prefs.getBool('invoice_fy_series_enabled') ?? false;
      if (fySeriesEnabled) {
        final fyTag = currentShortFyTag();
        if (raw.isEmpty || raw == 'PSTC-INV' || raw == 'PSTC-INV-' || raw == 'PSTC') {
          return 'PSTC/$fyTag/';
        }
        final cleanBase = raw.replaceAll(RegExp(r'[-/]+$'), '');
        return cleanBase.isEmpty ? 'PSTC/$fyTag/' : '$cleanBase/$fyTag/';
      }
      if (raw.isEmpty || raw == 'PSTC-INV' || raw == 'PSTC-INV-') {
        return 'PSTC-INV-';
      }
      final sanitized = raw.replaceAll(RegExp(r'-+$'), '');
      return sanitized.isEmpty ? 'PSTC-INV-' : '$sanitized-';
    } catch (_) {
      return 'PSTC-INV-';
    }
  }

  Future<String> getNextInvoiceNumber() async {
    final prefix = await _resolveInvoicePrefix();
    final db = await database;

    return await db.transaction<String>((txn) async {
      if (prefix.contains('/')) {
        await txn.execute('''
          CREATE TABLE IF NOT EXISTS invoice_fy_sequence (
            prefix TEXT PRIMARY KEY,
            next_number INTEGER NOT NULL
          )
        ''');
        final fyRows = await txn.query(
          'invoice_fy_sequence',
          where: 'prefix = ?',
          whereArgs: [prefix],
          limit: 1,
        );
        int nextNumber = 1;
        bool repair = fyRows.isEmpty;
        if (fyRows.isNotEmpty) {
          final stored = (fyRows.first['next_number'] as num?)?.toInt() ?? 1;
          if (stored < 1 || stored > 999999) {
            repair = true;
          } else {
            nextNumber = stored;
          }
        }
        if (repair) {
          final invoices = await txn.query('invoices', columns: ['invoice_number']);
          int highest = 0;
          final customRegex = RegExp(
            '^${RegExp.escape(prefix)}(\\d+)\$',
            caseSensitive: false,
          );
          for (final row in invoices) {
            final value = row['invoice_number']?.toString().trim() ?? '';
            final match = customRegex.firstMatch(value);
            if (match != null) {
              final number = int.tryParse(match.group(1) ?? '') ?? 0;
              if (number >= 1 && number <= 999999 && number > highest) {
                highest = number;
              }
            }
          }
          nextNumber = highest + 1;
        }
        if (fyRows.isEmpty) {
          await txn.insert('invoice_fy_sequence', {
            'prefix': prefix,
            'next_number': nextNumber + 1,
          });
        } else {
          await txn.update(
            'invoice_fy_sequence',
            {'next_number': nextNumber + 1},
            where: 'prefix = ?',
            whereArgs: [prefix],
          );
        }
        return '$prefix${nextNumber.toString().padLeft(4, '0')}';
      }

      await txn.execute('''
        CREATE TABLE IF NOT EXISTS invoice_sequence (
          id INTEGER PRIMARY KEY,
          next_number INTEGER NOT NULL
        )
      ''');

      final sequenceRows = await txn.query(
        'invoice_sequence',
        where: 'id = 1',
        limit: 1,
      );

      int nextNumber = 1;
      bool repairSequence = sequenceRows.isEmpty;

      if (sequenceRows.isNotEmpty) {
        final storedValue =
            (sequenceRows.first['next_number'] as num?)?.toInt() ?? 1;

        // Repair a timestamp-sized or invalid sequence value.
        if (storedValue < 1 || storedValue > 999999) {
          repairSequence = true;
        } else {
          nextNumber = storedValue;
        }
      }

      if (repairSequence) {
        final invoices = await txn.query(
          'invoices',
          columns: ['invoice_number'],
        );

        int highestNumber = 0;
        final customRegex = RegExp(
          '^${RegExp.escape(prefix)}(\\d+)\$',
          caseSensitive: false,
        );

        for (final row in invoices) {
          final value = row['invoice_number']?.toString().trim() ?? '';

          final match = customRegex.firstMatch(value) ??
              RegExp(
                r'^PSTC-INV-(\d+)$',
                caseSensitive: false,
              ).firstMatch(value);

          if (match != null) {
            final number = int.tryParse(match.group(1) ?? '') ?? 0;

            // Ignore old timestamp-style numbers.
            if (number >= 1 && number <= 999999 && number > highestNumber) {
              highestNumber = number;
            }
          }
        }

        nextNumber = highestNumber + 1;
      }

      if (sequenceRows.isEmpty) {
        await txn.insert('invoice_sequence', {
          'id': 1,
          'next_number': nextNumber + 1,
        });
      } else {
        await txn.update('invoice_sequence', {
          'next_number': nextNumber + 1,
        }, where: 'id = 1');
      }

      return '$prefix${nextNumber.toString().padLeft(4, '0')}';
    });
  }

  // ============================================================
  // PEEK NEXT INVOICE NUMBER (NON-INCREMENTING PREVIEW)
  // ============================================================

  Future<String> peekNextInvoiceNumber() async {
    final prefix = await _resolveInvoicePrefix();
    final db = await database;
    if (prefix.contains('/')) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS invoice_fy_sequence (
          prefix TEXT PRIMARY KEY,
          next_number INTEGER NOT NULL
        )
      ''');
      final fyRows = await db.query(
        'invoice_fy_sequence',
        where: 'prefix = ?',
        whereArgs: [prefix],
        limit: 1,
      );
      int nextNumber = 1;
      bool repair = fyRows.isEmpty;
      if (fyRows.isNotEmpty) {
        final stored = (fyRows.first['next_number'] as num?)?.toInt() ?? 1;
        if (stored < 1 || stored > 999999) {
          repair = true;
        } else {
          nextNumber = stored;
        }
      }
      if (repair) {
        final invoices = await db.query('invoices', columns: ['invoice_number']);
        int highest = 0;
        final customRegex = RegExp(
          '^${RegExp.escape(prefix)}(\\d+)\$',
          caseSensitive: false,
        );
        for (final row in invoices) {
          final val = row['invoice_number']?.toString().trim() ?? '';
          final m = customRegex.firstMatch(val);
          if (m != null) {
            final n = int.tryParse(m.group(1) ?? '') ?? 0;
            if (n >= 1 && n <= 999999 && n > highest) highest = n;
          }
        }
        nextNumber = highest + 1;
      }
      return '$prefix${nextNumber.toString().padLeft(4, '0')}';
    }
    await db.execute('''
      CREATE TABLE IF NOT EXISTS invoice_sequence (
        id INTEGER PRIMARY KEY,
        next_number INTEGER NOT NULL
      )
    ''');

    final sequenceRows = await db.query(
      'invoice_sequence',
      where: 'id = 1',
      limit: 1,
    );

    int nextNumber = 1;
    bool repair = sequenceRows.isEmpty;

    if (sequenceRows.isNotEmpty) {
      final storedValue =
          (sequenceRows.first['next_number'] as num?)?.toInt() ?? 1;
      if (storedValue < 1 || storedValue > 999999) {
        repair = true;
      } else {
        nextNumber = storedValue;
      }
    }

    if (repair) {
      final invoices = await db.query('invoices', columns: ['invoice_number']);
      int highest = 0;
      final customRegex = RegExp(
        '^${RegExp.escape(prefix)}(\\d+)\$',
        caseSensitive: false,
      );
      for (final row in invoices) {
        final val = row['invoice_number']?.toString().trim() ?? '';
        final m = customRegex.firstMatch(val) ??
            RegExp(r'^PSTC-INV-(\d+)$', caseSensitive: false).firstMatch(val);
        if (m != null) {
          final n = int.tryParse(m.group(1) ?? '') ?? 0;
          if (n >= 1 && n <= 999999 && n > highest) highest = n;
        }
      }
      nextNumber = highest + 1;
    }

    return '$prefix${nextNumber.toString().padLeft(4, '0')}';
  }

  // ============================================================
  // CHECK IF INVOICE NUMBER ALREADY EXISTS
  // ============================================================

  Future<bool> isInvoiceNumberExists(String invoiceNumber,
      {int? excludeInvoiceId}) async {
    final db = await database;
    final clean = invoiceNumber.trim();
    if (clean.isEmpty) return false;

    final results = await db.query(
      'invoices',
      where: excludeInvoiceId != null
          ? 'LOWER(invoice_number) = LOWER(?) AND id <> ?'
          : 'LOWER(invoice_number) = LOWER(?)',
      whereArgs:
          excludeInvoiceId != null ? [clean, excludeInvoiceId] : [clean],
      limit: 1,
    );

    return results.isNotEmpty;
  }

  // ============================================================
  // SYNC SEQUENCE WITH CUSTOM INVOICE NUMBER
  // ============================================================

  Future<void> syncInvoiceSequence(String invoiceNumber) async {
    final clean = invoiceNumber.trim();
    if (clean.isEmpty) return;
    final db = await database;
    final activePrefix = await _resolveInvoicePrefix();
    await _advanceSequenceForNumberTxn(
      db,
      clean,
      activePrefix: activePrefix,
    );
    final m = RegExp(r'(\d+)$').firstMatch(clean);
    if (m != null && !clean.contains('/')) {
      final numVal = int.tryParse(m.group(1) ?? '');
      if (numVal != null && numVal >= 1 && numVal < 999999) {
        final rows =
            await db.query('invoice_sequence', where: 'id = 1', limit: 1);
        if (rows.isEmpty) {
          await db
              .insert('invoice_sequence', {'id': 1, 'next_number': numVal + 1});
        } else {
          final currentNext =
              (rows.first['next_number'] as num?)?.toInt() ?? 1;
          if (numVal >= currentNext) {
            await db.update('invoice_sequence', {'next_number': numVal + 1},
                where: 'id = 1');
          }
        }
      }
    }
  }

  // ============================================================
  // CREATE DATABASE BACKUP
  // ============================================================

  Future<Uint8List> createBackupBytes() {
    return _runWithLifecycleLock(() async {
      if (_databaseOpenFuture != null) {
        try {
          await _databaseOpenFuture;
        } catch (_) {}
      }
      final db = _database ?? await _openAndVerifyDatabase();
      final dbPath = db.path;

      await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
      await db.rawQuery('PRAGMA journal_mode=DELETE');
      await db.close();
      _database = null;

      try {
        final file = File(dbPath);

        if (!await file.exists()) {
          throw Exception('Database file not found.');
        }

        final bytes = await file.readAsBytes();
        final reopened = await _openAndVerifyDatabase();
        try {
          await reopened.rawQuery('PRAGMA journal_mode=WAL');
        } catch (_) {}
        return bytes;
      } catch (_) {
        _database = null;
        try {
          await _openAndVerifyDatabase();
        } catch (_) {
          _database = null;
        }
        rethrow;
      }
    });
  }

  // ============================================================
  // RESTORE DATABASE BACKUP
  // ============================================================

  Future<void> restoreBackupBytes(Uint8List bytes) {
    return _runWithLifecycleLock(() async {
      if (bytes.length < 100) {
        throw Exception('Backup file is too small.');
      }

      if (String.fromCharCodes(bytes.take(16)) != 'SQLite format 3\u0000') {
        throw Exception('Invalid SQLite backup file.');
      }

      final directory = await _resolveDatabaseDirectory();
      final dbPath = join(directory, 'ps_tax_accounts.db');
      final stagedPath = join(directory, 'restore_staged.db');
      final validationPath = join(directory, 'restore_validation.db');

      final currentFile = File(dbPath);
      final stagedFile = File(stagedPath);
      final validationFile = File(validationPath);

      if (await stagedFile.exists()) await stagedFile.delete();
      if (await validationFile.exists()) await validationFile.delete();

      await validationFile.writeAsBytes(bytes, flush: true);

      final validationDb = await openDatabase(validationPath, readOnly: true);

      try {
        final integrity = await validationDb.rawQuery('PRAGMA integrity_check');

        if (integrity.isEmpty ||
            integrity.first.values.first?.toString() != 'ok') {
          throw Exception('Backup integrity check failed.');
        }

        final rows = await validationDb.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table'",
        );

        final tables = rows
            .map((row) => row['name']?.toString())
            .whereType<String>()
            .toSet();

        const requiredTables = [
          'customers',
          'invoices',
          'invoice_items',
          'payments',
          'invoice_sequence',
        ];

        for (final table in requiredTables) {
          if (!tables.contains(table)) {
            throw Exception('Backup is missing table: $table');
          }
        }
      } finally {
        await validationDb.close();
        if (await validationFile.exists()) {
          await validationFile.delete();
        }
      }

      await stagedFile.writeAsBytes(bytes, flush: true);

      if (_databaseOpenFuture != null) {
        try {
          await _databaseOpenFuture;
        } catch (_) {}
      }

      if (_database != null) {
        final currentDb = _database!;
        await currentDb.rawQuery('PRAGMA wal_checkpoint(FULL)');
        await currentDb.rawQuery('PRAGMA journal_mode=DELETE');
        await currentDb.close();
        _database = null;
      }

      final hasCurrent = await currentFile.exists();
      final timestamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');

      final safetyFile = File('$dbPath.pre_restore_$timestamp');
      if (hasCurrent) {
        await currentFile.copy(safetyFile.path);
      }

      final walFile = File('$dbPath-wal');
      final shmFile = File('$dbPath-shm');

      try {
        if (await walFile.exists()) await walFile.delete();
        if (await shmFile.exists()) await shmFile.delete();

        if (hasCurrent) {
          await currentFile.delete();
        }
        await stagedFile.rename(dbPath);

        _database = null;
        final reopened = await _openAndVerifyDatabase();
        try {
          await reopened.rawQuery('PRAGMA journal_mode=WAL');
        } catch (_) {}

        // Retain at most the 3 most recent safety copies.
        try {
          final backups = Directory(directory)
              .listSync()
              .whereType<File>()
              .where((f) => f.path.contains('ps_tax_accounts.db.pre_restore_'))
              .toList()
            ..sort((a, b) => b.path.compareTo(a.path));
          for (final old in backups.skip(3)) {
            await old.delete();
          }
        } catch (_) {}
      } catch (_) {
        _database = null;

        try {
          if (await currentFile.exists()) await currentFile.delete();
          if (await safetyFile.exists()) {
            await safetyFile.copy(dbPath);
          }
          if (await walFile.exists()) await walFile.delete();
          if (await shmFile.exists()) await shmFile.delete();
          await _openAndVerifyDatabase();
        } catch (_) {
          _database = null;
        }

        rethrow;
      }
    });
  }

  // ============================================================
  // VYAPAR / MYBILLBOOK: VOUCHERS, QUOTATION CONVERSION,
  // EXPENSES, CASHBOOK, P&L & ITEM/SERVICE CATALOG MASTER
  // ============================================================

  Future<String> peekNextVoucherNumber(String docType) async {
    final norm = docType.trim().toUpperCase();
    if (norm == 'INVOICE' || norm.isEmpty) {
      return peekNextInvoiceNumber();
    }
    final prefix = norm == 'QUOTATION'
        ? 'PSTC-EST-'
        : norm == 'CREDIT_NOTE'
            ? 'PSTC-CN-'
            : 'PSTC-PI-';
    final db = await database;
    final rows = await db.query(
      'invoices',
      columns: ['invoice_number'],
      where: 'UPPER(doc_type) = ?',
      whereArgs: [norm],
    );
    int highest = 0;
    final regex = RegExp('^${RegExp.escape(prefix)}(\\d+)\$', caseSensitive: false);
    for (final row in rows) {
      final val = row['invoice_number']?.toString().trim() ?? '';
      final m = regex.firstMatch(val);
      if (m != null) {
        final n = int.tryParse(m.group(1) ?? '') ?? 0;
        if (n >= 1 && n <= 999999 && n > highest) highest = n;
      }
    }
    return '$prefix${(highest + 1).toString().padLeft(4, '0')}';
  }

  Future<int> convertQuotationToInvoice(int quotationId) async {
    final source = await getInvoiceById(quotationId);
    if (source == null) {
      throw Exception('Quotation / Proforma not found.');
    }
    final db = await database;
    final existingConverted = await db.query(
      'invoices',
      columns: ['id'],
      where: "converted_from_id = ? AND UPPER(COALESCE(doc_type, '')) = 'INVOICE'",
      whereArgs: [quotationId],
      limit: 1,
    );
    if (existingConverted.isNotEmpty) {
      throw StateError('This estimate has already been converted to an invoice.');
    }
    final sourceItems = await getInvoiceItems(quotationId);
    final newInvoiceNo = await getNextInvoiceNumber();
    final today = DateTime.now();
    final todayStr = today.toIso8601String().split('T').first;
    final parsedDue = FinancialYear.parseDate(source['due_date']);
    final dueStr = (parsedDue != null && !parsedDue.isBefore(DateTime(today.year, today.month, today.day)))
        ? parsedDue.toIso8601String().split('T').first
        : today.add(const Duration(days: 15)).toIso8601String().split('T').first;

    final newInvoiceMap = <String, dynamic>{
      'invoice_number': newInvoiceNo,
      'invoice_date': todayStr,
      'due_date': dueStr,
      'customer_id': source['customer_id'],
      'service': source['service'] ?? 'Professional Services',
      'quantity': source['quantity'] ?? 1.0,
      'rate': source['rate'] ?? 0.0,
      'gst_percent': source['gst_percent'] ?? 0.0,
      'gst_type': source['gst_type'] ?? 'LOCAL',
      'subtotal': source['subtotal'] ?? 0.0,
      'cgst': source['cgst'] ?? 0.0,
      'sgst': source['sgst'] ?? 0.0,
      'igst': source['igst'] ?? 0.0,
      'gst_amount': source['gst_amount'] ?? 0.0,
      'discount_amount': source['discount_amount'] ?? 0.0,
      'discount_percent': source['discount_percent'] ?? 0.0,
      'round_off': source['round_off'] ?? 0.0,
      'tax_inclusive': source['tax_inclusive'] ?? 0,
      'govt_fee_reimbursement': source['govt_fee_reimbursement'] ?? 0.0,
      'total': source['total'] ?? 0.0,
      'payment_status': 'PENDING',
      'paid_amount': 0.0,
      'prepared_by': source['prepared_by'] ?? 'Office Staff',
      'doc_type': 'INVOICE',
      'notes': source['notes'],
      'converted_from_id': quotationId,
    };

    return await insertInvoiceWithItems(
      invoice: newInvoiceMap,
      items: sourceItems,
      adjustStock: true,
    );
  }

  Future<List<Map<String, dynamic>>> getOverdueInvoices({int limit = 20}) async {
    final invoices = await getInvoices();
    final summaries = await getAllCustomerAccountSummaries();
    final today = DateTime.now();
    final todayDate = DateTime(today.year, today.month, today.day);
    final overdue = <Map<String, dynamic>>[];

    for (final inv in invoices) {
      final docType = (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
      if (docType.isNotEmpty && docType != 'INVOICE') continue;
      final status = (inv['payment_status'] ?? 'PENDING').toString().toUpperCase();
      if (status == 'PAID') continue;

      final cid = (inv['customer_id'] as num?)?.toInt() ?? 0;
      final custNetDue = summaries[cid]?['outstanding'];
      if (custNetDue != null && custNetDue <= 0.01) continue;

      final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
      final paid = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
      final invDue = total - paid;
      if (invDue <= 0.01) continue;

      final dueStr = (inv['due_date'] ?? '').toString().trim();
      DateTime? dueDt = FinancialYear.parseDate(dueStr);
      if (dueDt == null) {
        final invDt = FinancialYear.parseDate(inv['invoice_date']);
        if (invDt != null) {
          dueDt = invDt.add(const Duration(days: 15));
        }
      }
      if (dueDt != null) {
        final dDay = DateTime(dueDt.year, dueDt.month, dueDt.day);
        if (dDay.isBefore(todayDate)) {
          final copy = Map<String, dynamic>.from(inv);
          copy['days_overdue'] = todayDate.difference(dDay).inDays;
          copy['effective_due'] = custNetDue != null && custNetDue < invDue
              ? custNetDue
              : invDue;
          overdue.add(copy);
        }
      }
    }
    overdue.sort((a, b) => ((b['days_overdue'] as int?) ?? 0)
        .compareTo((a['days_overdue'] as int?) ?? 0));
    return overdue.take(limit).toList();
  }

  // ----------------- CATALOG ITEMS MASTER -----------------

  Future<List<Map<String, dynamic>>> getCatalogItems({bool activeOnly = true}) async {
    final db = await database;
    return await db.query(
      'catalog_items',
      where: activeOnly ? 'is_active = 1' : null,
      orderBy: 'item_type DESC, name ASC',
    );
  }

  Future<int> insertCatalogItem(Map<String, dynamic> item) async {
    final db = await database;
    final nowIso = DateTime.now().toIso8601String();
    final data = Map<String, dynamic>.from(item);
    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    return await db.insert('catalog_items', data);
  }

  Future<int> updateCatalogItem(int id, Map<String, dynamic> item) async {
    final db = await database;
    final data = Map<String, dynamic>.from(item)
      ..remove('updated_at')
      ..remove('sync_status')
      ..remove('version');
    return await db.update('catalog_items', data, where: 'id = ?', whereArgs: [id]);
  }

  Future<int> deleteCatalogItem(int id) async {
    final db = await database;
    return await db.delete('catalog_items', where: 'id = ?', whereArgs: [id]);
  }

  /// Updates or removes a SERVICE entry inside `SharedPreferences['consultancy_services']`
  /// so deleting or renaming in Item Catalog stays synchronized instead of resurrecting.
  Future<void> syncRenamedServiceToPrefs({
    required String oldName,
    String? newName,
    String sacCode = '998233',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = List<String>.from(
      prefs.getStringList('consultancy_services') ?? const <String>[],
    );
    final oldLow = oldName.trim().toLowerCase();
    final updated = <String>[];
    for (final entry in raw) {
      final cleaned = entry.trim();
      if (cleaned.isEmpty) continue;
      final sep = cleaned.lastIndexOf('|');
      final eName = (sep > 0 ? cleaned.substring(0, sep) : cleaned).trim();
      if (eName.toLowerCase() == oldLow) {
        if (newName != null && newName.trim().isNotEmpty) {
          updated.add('${newName.trim()}|${sacCode.trim().isEmpty ? '998233' : sacCode.trim()}');
        }
      } else {
        updated.add(cleaned);
      }
    }
    await prefs.setStringList('consultancy_services', updated);
  }

  Future<void> deleteOrRenameServiceCatalogItem({
    required String oldName,
    String? newName,
    String sacCode = '998233',
  }) async {
    final db = await database;
    final oldLow = oldName.trim().toLowerCase();
    if (oldLow.isEmpty) return;
    if (newName == null || newName.trim().isEmpty) {
      await db.delete(
        'catalog_items',
        where: "LOWER(TRIM(name)) = ? AND UPPER(COALESCE(item_type, 'SERVICE')) = 'SERVICE'",
        whereArgs: [oldLow],
      );
    } else {
      await db.update(
        'catalog_items',
        {
          'name': newName.trim(),
          'hsn_sac': sacCode.trim().isEmpty ? '998233' : sacCode.trim(),
        },
        where: "LOWER(TRIM(name)) = ? AND UPPER(COALESCE(item_type, 'SERVICE')) = 'SERVICE'",
        whereArgs: [oldLow],
      );
    }
  }

  Future<void> replaceServiceCatalogItemsWithDefaults(
    List<({String name, String sac})> defaults,
  ) async {
    final db = await database;
    await db.delete(
      'catalog_items',
      where: "UPPER(COALESCE(item_type, 'SERVICE')) = 'SERVICE'",
    );
  }

  Future<void> adjustCatalogItemStock(int id, double delta) async {
    final db = await database;
    await db.rawUpdate(
      '''
      UPDATE catalog_items
      SET stock_qty = MAX(0, COALESCE(stock_qty, 0) + ?)
      WHERE id = ?
      ''',
      [delta, id],
    );
  }

  Future<List<Map<String, dynamic>>> getLowStockCatalogItems() async {
    final db = await database;
    return await db.query(
      'catalog_items',
      where: 'is_active = 1 AND track_stock = 1 AND stock_qty <= low_stock_alert',
      orderBy: 'stock_qty ASC, name ASC',
    );
  }

  Future<void> adjustStockForInvoiceItems({
    required List<Map<String, dynamic>> items,
    required String docType,
  }) async {
    final db = await database;
    await _adjustStockInTxn(db, items: items, docType: docType);
  }

  /// Adjusts tracked catalog stock quantities inside [db] (or transaction).
  /// When [reverse] is true (e.g. reverting old items on edit or delete),
  /// the direction is inverted.
  Future<void> _adjustStockInTxn(
    DatabaseExecutor db, {
    required List<Map<String, dynamic>> items,
    required String docType,
    bool reverse = false,
  }) async {
    final normDoc = docType.trim().toUpperCase();
    if (normDoc != 'INVOICE' && normDoc != 'CREDIT_NOTE') return;
    double sign = normDoc == 'CREDIT_NOTE' ? 1.0 : -1.0;
    if (reverse) sign = -sign;

    for (final it in items) {
      final name = (it['service'] ?? it['name'] ?? '').toString().trim();
      if (name.isEmpty) continue;
      final qty = _safeDouble(it['quantity'], 0.0);
      if (qty <= 0) continue;

      await db.rawUpdate(
        '''
        UPDATE catalog_items
        SET stock_qty = MAX(0, COALESCE(stock_qty, 0) + ?)
        WHERE track_stock = 1 AND LOWER(TRIM(name)) = LOWER(?)
        ''',
        [sign * qty, name],
      );
    }
  }

  // ----------------- EXPENSES & CASHBOOK -----------------

  Future<int> insertExpense(Map<String, dynamic> expense) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(expense);
    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('expenses', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'expense',
        entityId: id,
        staffName: actor,
        summary: 'Added expense "${data['title'] ?? 'Expense'}" (Rs ${data['amount'] ?? 0})',
      );
    }
    return id;
  }

  Future<int> updateExpense(int id, Map<String, dynamic> expense) async {
    final db = await database;
    final data = Map<String, dynamic>.from(expense)
      ..remove('updated_at')
      ..remove('sync_status')
      ..remove('version');
    return await db.update('expenses', data, where: 'id = ?', whereArgs: [id]);
  }

  Future<int> deleteExpense(int id) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final count = await db.delete('expenses', where: 'id = ?', whereArgs: [id]);
    if (count > 0) {
      await logAuditAction(
        action: 'DELETE',
        entityType: 'expense',
        entityId: id,
        staffName: actor,
        summary: 'Deleted expense #$id',
      );
    }
    return count;
  }

  Future<List<Map<String, dynamic>>> getExpenses({
    String? fyLabel,
    String? category,
  }) async {
    final db = await database;
    final rows = await db.query(
      'expenses',
      orderBy: 'expense_date DESC, id DESC',
    );
    return rows.where((row) {
      if (fyLabel != null &&
          fyLabel != FinancialYear.allTime &&
          !FinancialYear.matches(row['expense_date'], fyLabel)) {
        return false;
      }
      if (category != null &&
          category.isNotEmpty &&
          category != 'All' &&
          (row['category']?.toString() ?? '') != category) {
        return false;
      }
      return true;
    }).toList();
  }

  Future<double> getTotalExpenses({String? fyLabel}) async {
    final list = await getExpenses(fyLabel: fyLabel);
    return list.fold<double>(
      0.0,
      (sum, row) => sum + ((row['amount'] as num?)?.toDouble() ?? 0.0),
    );
  }

  Future<Map<String, double>> getExpenseBreakdownByCategory({
    String? fyLabel,
  }) async {
    final list = await getExpenses(fyLabel: fyLabel);
    final breakdown = <String, double>{};
    for (final row in list) {
      final cat = (row['category'] ?? 'Miscellaneous').toString();
      final amt = (row['amount'] as num?)?.toDouble() ?? 0.0;
      breakdown[cat] = (breakdown[cat] ?? 0.0) + amt;
    }
    return breakdown;
  }

  Future<Map<String, dynamic>> getCashbookData({
    String? fyLabel,
    String modeFilter = 'All',
  }) async {
    final db = await database;
    final payments = await db.rawQuery('''
      SELECT p.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') as party_name
      FROM payments p
      LEFT JOIN customers c ON p.customer_id = c.id
      ORDER BY p.payment_date DESC, p.id DESC
    ''');
    final expenses = await getExpenses(fyLabel: fyLabel);

    final entries = <Map<String, dynamic>>[];
    double totalIn = 0.0;
    double totalOut = 0.0;

    for (final p in payments) {
      if (fyLabel != null &&
          fyLabel != FinancialYear.allTime &&
          !FinancialYear.matches(p['payment_date'], fyLabel)) {
        continue;
      }
      final mode = (p['payment_mode'] ?? 'Cash').toString();
      if (modeFilter != 'All' &&
          !mode.toLowerCase().contains(modeFilter.toLowerCase())) {
        continue;
      }
      final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
      totalIn += amt;
      entries.add({
        'type': 'IN',
        'id': p['id'],
        'title': p['party_name'] ?? 'Payment In',
        'subtitle': (p['notes']?.toString().trim().isNotEmpty == true)
            ? p['notes'].toString().trim()
            : 'Client Receipt',
        'mode': mode,
        'date': p['payment_date']?.toString() ?? '',
        'amount': amt,
        'raw': p,
      });
    }

    for (final e in expenses) {
      final mode = (e['payment_mode'] ?? 'Cash').toString();
      if (modeFilter != 'All' &&
          !mode.toLowerCase().contains(modeFilter.toLowerCase())) {
        continue;
      }
      final amt = (e['amount'] as num?)?.toDouble() ?? 0.0;
      totalOut += amt;
      entries.add({
        'type': 'OUT',
        'id': e['id'],
        'title': e['title']?.toString() ?? 'Expense',
        'subtitle':
            '${e['category'] ?? 'Expense'}${(e['vendor_name']?.toString().trim().isNotEmpty == true) ? ' • ${e['vendor_name']}' : ''}',
        'mode': mode,
        'date': e['expense_date']?.toString() ?? '',
        'amount': amt,
        'raw': e,
      });
    }

    final contras = await getContraTransfers(fyLabel: fyLabel);
    for (final ct in contras) {
      final fromAcc = (ct['from_account'] ?? 'Cash').toString();
      final toAcc = (ct['to_account'] ?? 'Bank').toString();
      final amt = (ct['amount'] as num?)?.toDouble() ?? 0.0;
      if (amt <= 0) continue;

      if (modeFilter != 'All') {
        final fLow = modeFilter.toLowerCase();
        final matchesFrom = fromAcc.toLowerCase().contains(fLow);
        final matchesTo = toAcc.toLowerCase().contains(fLow);
        if (!matchesFrom && !matchesTo) continue;
        if (matchesFrom) totalOut += amt;
        if (matchesTo) totalIn += amt;
      }

      entries.add({
        'type': 'CONTRA',
        'id': ct['id'],
        'title': 'Contra: $fromAcc → $toAcc',
        'subtitle': (ct['notes']?.toString().trim().isNotEmpty == true)
            ? ct['notes'].toString().trim()
            : ((ct['reference_no'] ?? '').toString().isNotEmpty
                ? 'Ref: ${ct['reference_no']}'
                : 'Cash / Bank Internal Transfer'),
        'mode': '$fromAcc -> $toAcc',
        'date': ct['transfer_date']?.toString() ?? '',
        'amount': amt,
        'raw': ct,
      });
    }

    entries.sort((a, b) {
      final dtA = FinancialYear.parseDate(a['date']) ?? DateTime(1970);
      final dtB = FinancialYear.parseDate(b['date']) ?? DateTime(1970);
      final cmp = dtB.compareTo(dtA);
      if (cmp != 0) return cmp;
      return ((b['id'] as num?)?.toInt() ?? 0)
          .compareTo((a['id'] as num?)?.toInt() ?? 0);
    });

    return {
      'entries': entries,
      'totalIn': totalIn,
      'totalOut': totalOut,
      'netCashflow': totalIn - totalOut,
    };
  }

  Future<List<Map<String, dynamic>>> getMonthlyRevenueVsExpense({
    int months = 6,
  }) async {
    final now = DateTime.now();
    final invoices = await getInvoices();
    final expenses = await getExpenses();
    final payments = await getAllPayments();
    const mNames = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];

    final buckets = <Map<String, dynamic>>[];
    for (int i = months - 1; i >= 0; i--) {
      final dt = DateTime(now.year, now.month - i, 1);
      final ym = '${dt.year}-${dt.month.toString().padLeft(2, '0')}';

      double sales = 0.0;
      for (final inv in invoices) {
        final dType = (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
        final invDt = FinancialYear.parseDate(inv['invoice_date']) ??
            FinancialYear.parseDate(inv['created_at']);
        if (invDt == null || invDt.year != dt.year || invDt.month != dt.month) {
          continue;
        }
        final val = (inv['total'] as num?)?.toDouble() ?? 0.0;
        if (dType == 'CREDIT_NOTE') {
          sales -= val;
        } else if (dType.isEmpty || dType == 'INVOICE') {
          sales += val;
        }
      }
      sales = sales.clamp(0.0, double.infinity);

      double collected = 0.0;
      for (final p in payments) {
        final pDt = FinancialYear.parseDate(p['payment_date']) ??
            FinancialYear.parseDate(p['created_at']);
        if (pDt != null && pDt.year == dt.year && pDt.month == dt.month) {
          collected += (p['amount'] as num?)?.toDouble() ?? 0.0;
        }
      }

      double exp = 0.0;
      for (final e in expenses) {
        final eDt = FinancialYear.parseDate(e['expense_date']) ??
            FinancialYear.parseDate(e['created_at']);
        if (eDt != null && eDt.year == dt.year && eDt.month == dt.month) {
          exp += (e['amount'] as num?)?.toDouble() ?? 0.0;
        }
      }

      buckets.add({
        'label': mNames[dt.month - 1],
        'ym': ym,
        'sales': sales,
        'collected': collected,
        'expense': exp,
      });
    }
    return buckets;
  }

  // ============================================================
  // DUPLICATE VOUCHER / CREDIT NOTE / RETAINERS / COMPLIANCE / GSTR-3B / SEARCH
  // ============================================================

  Future<int> duplicateInvoice(
    int sourceId, {
    String? targetDocType,
    String? overrideDate,
  }) async {
    final source = await getInvoiceById(sourceId);
    if (source == null) {
      throw Exception('Source voucher not found.');
    }
    final sourceItems = await getInvoiceItems(sourceId);
    final rawDt =
        (targetDocType ?? source['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
    final docType = rawDt.isEmpty ? 'INVOICE' : rawDt;
    final newNo = docType == 'INVOICE'
        ? await getNextInvoiceNumber()
        : await peekNextVoucherNumber(docType);
    final today = DateTime.now();
    final todayStr = overrideDate ?? today.toIso8601String().split('T').first;
    final dueStr =
        today.add(const Duration(days: 15)).toIso8601String().split('T').first;

    final map = <String, dynamic>{
      'invoice_number': newNo,
      'invoice_date': todayStr,
      'due_date': dueStr,
      'customer_id': source['customer_id'],
      'service': source['service'] ?? 'Professional Services',
      'quantity': source['quantity'] ?? 1.0,
      'rate': source['rate'] ?? 0.0,
      'gst_percent': source['gst_percent'] ?? 0.0,
      'gst_type': source['gst_type'] ?? 'LOCAL',
      'subtotal': source['subtotal'] ?? 0.0,
      'cgst': source['cgst'] ?? 0.0,
      'sgst': source['sgst'] ?? 0.0,
      'igst': source['igst'] ?? 0.0,
      'gst_amount': source['gst_amount'] ?? 0.0,
      'discount_amount': source['discount_amount'] ?? 0.0,
      'discount_percent': source['discount_percent'] ?? 0.0,
      'round_off': source['round_off'] ?? 0.0,
      'tax_inclusive': source['tax_inclusive'] ?? 0,
      'govt_fee_reimbursement': source['govt_fee_reimbursement'] ?? 0.0,
      'total': source['total'] ?? 0.0,
      'payment_status': 'PENDING',
      'paid_amount': 0.0,
      'prepared_by': source['prepared_by'] ?? 'Office Staff',
      'doc_type': docType,
      'notes': source['notes'],
      'converted_from_id': sourceId,
    };

    return await insertInvoiceWithItems(
      invoice: map,
      items: sourceItems,
      adjustStock: docType == 'INVOICE' || docType == 'CREDIT_NOTE',
      docTypeForStock: docType,
    );
  }

  // ----------------- COMPLIANCE FILINGS TRACKER -----------------

  Future<int> insertComplianceFiling(Map<String, dynamic> filing) async {
    final db = await database;
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(filing);
    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    return await db.insert('compliance_filings', data);
  }

  Future<int> updateComplianceFiling(int id, Map<String, dynamic> filing) async {
    final db = await database;
    final data = Map<String, dynamic>.from(filing)
      ..remove('updated_at')
      ..remove('sync_status')
      ..remove('version');
    return await db.update(
      'compliance_filings',
      data,
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> deleteComplianceFiling(int id) async {
    final db = await database;
    return await db.delete('compliance_filings', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> getComplianceFilings({
    String? statusFilter,
    String? typeFilter,
    int? customerId,
  }) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT cf.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS client_name,
             c.name AS contact_name,
             c.mobile AS client_mobile,
             c.gstin AS client_gstin
      FROM compliance_filings cf
      LEFT JOIN customers c ON c.id = cf.customer_id
      ORDER BY cf.due_date ASC, cf.id DESC
    ''');
    return rows.where((r) {
      if (customerId != null &&
          (r['customer_id'] as num?)?.toInt() != customerId) {
        return false;
      }
      if (statusFilter != null &&
          statusFilter.isNotEmpty &&
          statusFilter != 'ALL' &&
          (r['status'] ?? 'PENDING').toString().toUpperCase() !=
              statusFilter.toUpperCase()) {
        return false;
      }
      if (typeFilter != null &&
          typeFilter.isNotEmpty &&
          typeFilter != 'ALL' &&
          (r['filing_type'] ?? '').toString().toUpperCase() !=
              typeFilter.toUpperCase()) {
        return false;
      }
      return true;
    }).toList();
  }

  Future<int> seedMonthlyGstFilingsForPeriod({
    required String periodLabel,
    required String gstr1DueDate,
    required String gstr3bDueDate,
  }) async {
    final db = await database;
    final customers = await getCustomers();
    final existing = await getComplianceFilings();
    final normPeriod = periodLabel.trim().toLowerCase();
    final isQuarterEnd = normPeriod.contains('mar') ||
        normPeriod.contains('jun') ||
        normPeriod.contains('sep') ||
        normPeriod.contains('dec') ||
        RegExp(r'\bq[1-4]\b').hasMatch(normPeriod);
    final nowIso = _nowUtcIso();

    return await db.transaction<int>((txn) async {
      int added = 0;
      for (final c in customers) {
        final cid = (c['id'] as num?)?.toInt() ?? 0;
        if (cid <= 0) continue;
        final gstin = (c['gstin'] ?? '').toString().trim();
        if (gstin.isEmpty) continue;
        final scheme = (c['gst_scheme'] ?? 'REGULAR_MONTHLY')
            .toString()
            .trim()
            .toUpperCase();

        if (scheme == 'COMPOSITION_CMP08') {
          if (!isQuarterEnd) continue;
          final hasCmp08 = existing.any((e) =>
              (e['customer_id'] as num?)?.toInt() == cid &&
              (e['filing_type'] ?? '').toString().toUpperCase() == 'CMP-08' &&
              (e['period_label'] ?? '').toString().trim().toLowerCase() ==
                  normPeriod);
          if (!hasCmp08) {
            final cmpDue = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(gstr3bDueDate)
                ? '${gstr3bDueDate.substring(0, 8)}18'
                : gstr3bDueDate;
            await txn.insert('compliance_filings', {
              'customer_id': cid,
              'filing_type': 'CMP-08',
              'period_label': periodLabel.trim(),
              'due_date': cmpDue,
              'status': 'PENDING',
              'fee_amount': 1000.0,
              'created_at': nowIso,
              'updated_at': nowIso,
            });
            added++;
          }
          continue;
        }

        if (scheme == 'QRMP_QUARTERLY' && !isQuarterEnd) {
          continue;
        }

        final hasGstr1 = existing.any((e) =>
            (e['customer_id'] as num?)?.toInt() == cid &&
            (e['filing_type'] ?? '').toString().toUpperCase() == 'GSTR-1' &&
            (e['period_label'] ?? '').toString().trim().toLowerCase() ==
                normPeriod);
        if (!hasGstr1) {
          await txn.insert('compliance_filings', {
            'customer_id': cid,
            'filing_type': 'GSTR-1',
            'period_label': periodLabel.trim(),
            'due_date': gstr1DueDate,
            'status': 'PENDING',
            'fee_amount': 1000.0,
            'created_at': nowIso,
            'updated_at': nowIso,
          });
          added++;
        }

        final hasGstr3b = existing.any((e) =>
            (e['customer_id'] as num?)?.toInt() == cid &&
            (e['filing_type'] ?? '').toString().toUpperCase() == 'GSTR-3B' &&
            (e['period_label'] ?? '').toString().trim().toLowerCase() ==
                normPeriod);
        if (!hasGstr3b) {
          await txn.insert('compliance_filings', {
            'customer_id': cid,
            'filing_type': 'GSTR-3B',
            'period_label': periodLabel.trim(),
            'due_date': gstr3bDueDate,
            'status': 'PENDING',
            'fee_amount': 1000.0,
            'created_at': nowIso,
            'updated_at': nowIso,
          });
          added++;
        }
      }
      return added;
    });
  }

  // ----------------- RECURRING RETAINERS -----------------

  Future<int> insertRecurringRetainer(Map<String, dynamic> retainer) async {
    final db = await database;
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(retainer);
    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    return await db.insert('recurring_retainers', data);
  }

  Future<int> updateRecurringRetainer(
      int id, Map<String, dynamic> retainer) async {
    final db = await database;
    final data = Map<String, dynamic>.from(retainer)
      ..remove('updated_at')
      ..remove('sync_status')
      ..remove('version');
    return await db.update(
      'recurring_retainers',
      data,
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> deleteRecurringRetainer(int id) async {
    final db = await database;
    return await db.delete('recurring_retainers', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> getRecurringRetainers({
    bool activeOnly = false,
    int? customerId,
  }) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT rr.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS client_name,
             c.mobile AS client_mobile,
             c.gstin AS client_gstin
      FROM recurring_retainers rr
      LEFT JOIN customers c ON c.id = rr.customer_id
      ${activeOnly ? 'WHERE rr.is_active = 1' : ''}
      ORDER BY rr.next_due_date ASC, rr.id DESC
    ''');
    if (customerId != null) {
      return rows
          .where((r) => (r['customer_id'] as num?)?.toInt() == customerId)
          .toList();
    }
    return rows;
  }

  DateTime _advanceRetainerDate(DateTime base, String frequency) {
    final norm = frequency.trim().toUpperCase();
    int addMonths = 1;
    if (norm == 'QUARTERLY') {
      addMonths = 3;
    } else if (norm == 'YEARLY' || norm == 'ANNUAL') {
      addMonths = 12;
    }
    final targetMonthTotal = base.year * 12 + (base.month - 1) + addMonths;
    final targetYear = targetMonthTotal ~/ 12;
    final targetMonth = (targetMonthTotal % 12) + 1;
    final lastDayOfTarget = DateTime(targetYear, targetMonth + 1, 0).day;
    final safeDay = base.day > lastDayOfTarget ? lastDayOfTarget : base.day;
    return DateTime(targetYear, targetMonth, safeDay);
  }

  Future<int> generateInvoiceFromRetainer(int retainerId) async {
    final db = await database;
    final rows = await db.query(
      'recurring_retainers',
      where: 'id = ?',
      whereArgs: [retainerId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw Exception('Recurring retainer not found.');
    }
    final r = rows.first;
    final custId = (r['customer_id'] as num).toInt();
    final rate = _round2((r['rate'] as num?)?.toDouble() ?? 0.0);
    final gstPct = (r['gst_percent'] as num?)?.toDouble() ?? 18.0;
    var gstType = (r['gst_type'] ?? 'LOCAL').toString().trim().toUpperCase();
    // Auto-detect Interstate vs Local when customer GSTIN state differs from seller
    if (gstType != 'WITHOUT_GST' && gstType != 'NO_GST') {
      try {
        final cust = await getCustomerById(custId);
        final custGstin = (cust?['gstin'] ?? '').toString().trim().toUpperCase();
        if (custGstin.length >= 2 && RegExp(r'^\d{2}$').hasMatch(custGstin.substring(0, 2))) {
          final prefs = await SharedPreferences.getInstance();
          final bizGstin = (prefs.getString('business_gstin') ?? '').trim().toUpperCase();
          if (bizGstin.length >= 2 && RegExp(r'^\d{2}$').hasMatch(bizGstin.substring(0, 2))) {
            gstType = custGstin.substring(0, 2) == bizGstin.substring(0, 2)
                ? 'LOCAL'
                : 'INTERSTATE';
          }
        }
      } catch (_) {}
    }
    final isNoGst = gstType == 'WITHOUT_GST' || gstType == 'NO_GST' || gstPct <= 0;
    final isInter = gstType == 'INTERSTATE' ||
        gstType == 'INTER-STATE' ||
        gstType == 'INTER_STATE' ||
        gstType == 'IGST';
    final gstAmt = isNoGst ? 0.0 : _round2(rate * (gstPct / 100.0));
    final cgst = (!isNoGst && !isInter) ? _round2(gstAmt / 2.0) : 0.0;
    final sgst = (!isNoGst && !isInter) ? _round2(gstAmt - cgst) : 0.0;
    final igst = (!isNoGst && isInter) ? gstAmt : 0.0;
    final total = _round2(rate + gstAmt);

    final invNo = await getNextInvoiceNumber();
    final today = DateTime.now();
    final todayStr = today.toIso8601String().split('T').first;
    final dueStr =
        today.add(const Duration(days: 15)).toIso8601String().split('T').first;
    final serviceName = (r['service_name'] ?? 'Monthly Retainer').toString();
    final hsn = (r['hsn_sac'] ?? '998233').toString();

    final newInvId = await insertInvoiceWithItems(
      invoice: {
        'invoice_number': invNo,
        'invoice_date': todayStr,
        'due_date': dueStr,
        'customer_id': custId,
        'service': serviceName,
        'quantity': 1.0,
        'rate': rate,
        'gst_percent': isNoGst ? 0.0 : gstPct,
        'gst_type': gstType,
        'subtotal': rate,
        'cgst': cgst,
        'sgst': sgst,
        'igst': igst,
        'gst_amount': gstAmt,
        'discount_amount': 0.0,
        'discount_percent': 0.0,
        'round_off': 0.0,
        'total': total,
        'payment_status': 'PENDING',
        'paid_amount': 0.0,
        'doc_type': 'INVOICE',
        'notes': r['notes'],
      },
      items: [
        {
          'service': serviceName,
          'description': 'Recurring ${r['frequency']} Retainer',
          'sac_code': hsn,
          'quantity': 1.0,
          'rate': rate,
          'gst_percent': isNoGst ? 0.0 : gstPct,
          'gst_type': gstType,
          'subtotal': rate,
          'cgst': cgst,
          'sgst': sgst,
          'igst': igst,
          'gst_amount': gstAmt,
          'total': total,
        }
      ],
    );

    final baseNext = FinancialYear.parseDate(r['next_due_date']) ?? today;
    final nextDue = _advanceRetainerDate(baseNext, (r['frequency'] ?? 'MONTHLY').toString());
    await updateRecurringRetainer(retainerId, {
      'last_billed_date': todayStr,
      'next_due_date': nextDue.toIso8601String().split('T').first,
    });
    return newInvId;
  }

  // ----------------- GSTR-3B & ITC ESTIMATOR -----------------

  Future<Map<String, dynamic>> getGstr3bItcSummary({
    String? fyLabel,
    DateTime? month,
  }) async {
    final invoices = await getInvoices();
    final expenses = await getExpenses(fyLabel: fyLabel);

    bool matchesFilter(dynamic rawDate) {
      final dt = FinancialYear.parseDate(rawDate);
      if (month != null) {
        return dt != null && dt.year == month.year && dt.month == month.month;
      }
      if (fyLabel != null && fyLabel != FinancialYear.allTime) {
        return FinancialYear.matches(rawDate, fyLabel);
      }
      return true;
    }

    double outTaxable = 0, outCgst = 0, outSgst = 0, outIgst = 0;
    double cnTaxable = 0, cnCgst = 0, cnSgst = 0, cnIgst = 0;
    int invCount = 0;
    int cnCount = 0;

    for (final inv in invoices) {
      if (!matchesFilter(inv['invoice_date'])) continue;
      final dt = (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
      final rawSub = (((inv['subtotal'] as num?)?.toDouble() ?? 0.0) -
              ((inv['discount_amount'] as num?)?.toDouble() ?? 0.0))
          .clamp(0.0, double.infinity);
      final tot = (inv['total'] as num?)?.toDouble() ?? 0.0;
      final gstAmt = (inv['gst_amount'] as num?)?.toDouble() ?? 0.0;
      final sub = rawSub > 0 ? rawSub : (tot - gstAmt).clamp(0.0, double.infinity);
      var cg = (inv['cgst'] as num?)?.toDouble() ?? 0.0;
      var sg = (inv['sgst'] as num?)?.toDouble() ?? 0.0;
      var ig = (inv['igst'] as num?)?.toDouble() ?? 0.0;
      if (cg == 0 && sg == 0 && ig == 0 && gstAmt > 0) {
        final gt = (inv['gst_type'] ?? 'LOCAL').toString().trim().toUpperCase();
        if (gt == 'INTERSTATE' ||
            gt == 'INTER-STATE' ||
            gt == 'INTER_STATE' ||
            gt == 'IGST') {
          ig = gstAmt;
        } else if (gt != 'WITHOUT_GST' && gt != 'NO_GST' && gt != 'NO GST') {
          cg = _round2(gstAmt / 2.0);
          sg = _round2(gstAmt - cg);
        }
      }

      if (dt == 'CREDIT_NOTE') {
        cnCount++;
        cnTaxable += sub;
        cnCgst += cg;
        cnSgst += sg;
        cnIgst += ig;
      } else if (dt.isEmpty || dt == 'INVOICE') {
        invCount++;
        outTaxable += sub;
        outCgst += cg;
        outSgst += sg;
        outIgst += ig;
      }
    }

    double inputItcCgst = 0.0;
    double inputItcSgst = 0.0;
    double inputItcIgst = 0.0;
    int expWithGstCount = 0;
    for (final e in expenses) {
      if (!matchesFilter(e['expense_date'])) continue;
      final gst = (e['gst_amount'] as num?)?.toDouble() ?? 0.0;
      if (gst > 0) {
        expWithGstCount++;
        final expGt = (e['gst_type'] ?? 'LOCAL').toString().trim().toUpperCase();
        if (expGt == 'INTERSTATE' ||
            expGt == 'INTER-STATE' ||
            expGt == 'INTER_STATE' ||
            expGt == 'IGST') {
          inputItcIgst += gst;
        } else {
          final half = _round2(gst / 2.0);
          inputItcCgst += half;
          inputItcSgst += _round2(gst - half);
        }
      }
    }
    double purchaseItcCgst = 0.0;
    double purchaseItcSgst = 0.0;
    double purchaseItcIgst = 0.0;
    double rcmTaxable = 0.0;
    double rcmPayableTotal = 0.0;
    int purchaseBillsCount = 0;

    final purchaseBills = await getPurchaseBills(fyLabel: fyLabel);
    for (final pb in purchaseBills) {
      if (!matchesFilter(pb['bill_date'])) continue;
      purchaseBillsCount++;
      final dt = (pb['doc_type'] ?? 'PURCHASE').toString().trim().toUpperCase();
      final sign = dt == 'DEBIT_NOTE' ? -1.0 : 1.0;
      final isRcm = ((pb['is_rcm'] as num?)?.toInt() ?? 0) == 1;
      final itcEligible = ((pb['itc_eligible'] as num?)?.toInt() ?? 1) == 1;
      final pbTaxable = _round2((pb['taxable_amount'] as num?)?.toDouble() ?? 0.0);
      var pbCgst = _round2((pb['cgst'] as num?)?.toDouble() ?? 0.0);
      var pbSgst = _round2((pb['sgst'] as num?)?.toDouble() ?? 0.0);
      var pbIgst = _round2((pb['igst'] as num?)?.toDouble() ?? 0.0);
      final pbGst = _round2((pb['gst_amount'] as num?)?.toDouble() ?? 0.0);
      if (pbCgst == 0 && pbSgst == 0 && pbIgst == 0 && pbGst > 0) {
        final gt = (pb['gst_type'] ?? 'LOCAL').toString().toUpperCase();
        if (gt.contains('INTER')) {
          pbIgst = pbGst;
        } else {
          pbCgst = _round2(pbGst / 2.0);
          pbSgst = _round2(pbGst - pbCgst);
        }
      }
      final taxSum = _round2(pbCgst + pbSgst + pbIgst);
      if (isRcm && taxSum > 0) {
        rcmTaxable += sign * pbTaxable;
        rcmPayableTotal += sign * taxSum;
      }
      if (itcEligible && taxSum > 0) {
        purchaseItcCgst += sign * pbCgst;
        purchaseItcSgst += sign * pbSgst;
        purchaseItcIgst += sign * pbIgst;
      }
    }

    rcmTaxable = _round2(rcmTaxable.clamp(0.0, double.infinity));
    rcmPayableTotal = _round2(rcmPayableTotal.clamp(0.0, double.infinity));
    inputItcCgst = _round2((inputItcCgst + purchaseItcCgst).clamp(0.0, double.infinity));
    inputItcSgst = _round2((inputItcSgst + purchaseItcSgst).clamp(0.0, double.infinity));
    inputItcIgst = _round2((inputItcIgst + purchaseItcIgst).clamp(0.0, double.infinity));
    final purchaseItcTotal = _round2(
      (purchaseItcCgst + purchaseItcSgst + purchaseItcIgst).clamp(0.0, double.infinity),
    );
    final inputItcTotal = _round2(inputItcCgst + inputItcSgst + inputItcIgst);

    final netTaxable = _round2((outTaxable - cnTaxable).clamp(0.0, double.infinity));
    final netCgst = _round2((outCgst - cnCgst).clamp(0.0, double.infinity));
    final netSgst = _round2((outSgst - cnSgst).clamp(0.0, double.infinity));
    final netIgst = _round2((outIgst - cnIgst).clamp(0.0, double.infinity));
    final netOutputTotal = _round2(netCgst + netSgst + netIgst);

    // GST Rule 88A / Sec 49(5) head-wise utilization order:
    // 1. IGST credit -> IGST, then CGST, then SGST
    // 2. CGST credit -> CGST, then IGST (never SGST)
    // 3. SGST credit -> SGST, then IGST (never CGST)
    var remOutIgst = netIgst;
    var remOutCgst = netCgst;
    var remOutSgst = netSgst;

    var remItcIgst = _round2(inputItcIgst);
    var remItcCgst = _round2(inputItcCgst);
    var remItcSgst = _round2(inputItcSgst);

    final igstToIgst = remItcIgst < remOutIgst ? remItcIgst : remOutIgst;
    remOutIgst = _round2(remOutIgst - igstToIgst);
    remItcIgst = _round2(remItcIgst - igstToIgst);

    final igstToCgst = remItcIgst < remOutCgst ? remItcIgst : remOutCgst;
    remOutCgst = _round2(remOutCgst - igstToCgst);
    remItcIgst = _round2(remItcIgst - igstToCgst);

    final igstToSgst = remItcIgst < remOutSgst ? remItcIgst : remOutSgst;
    remOutSgst = _round2(remOutSgst - igstToSgst);
    remItcIgst = _round2(remItcIgst - igstToSgst);

    final cgstToCgst = remItcCgst < remOutCgst ? remItcCgst : remOutCgst;
    remOutCgst = _round2(remOutCgst - cgstToCgst);
    remItcCgst = _round2(remItcCgst - cgstToCgst);

    final cgstToIgst = remItcCgst < remOutIgst ? remItcCgst : remOutIgst;
    remOutIgst = _round2(remOutIgst - cgstToIgst);
    remItcCgst = _round2(remItcCgst - cgstToIgst);

    final sgstToSgst = remItcSgst < remOutSgst ? remItcSgst : remOutSgst;
    remOutSgst = _round2(remOutSgst - sgstToSgst);
    remItcSgst = _round2(remItcSgst - sgstToSgst);

    final sgstToIgst = remItcSgst < remOutIgst ? remItcSgst : remOutIgst;
    remOutIgst = _round2(remOutIgst - sgstToIgst);
    remItcSgst = _round2(remItcSgst - sgstToIgst);

    final netGstPayable = _round2(remOutCgst + remOutSgst + remOutIgst);
    final itcCarryForward = _round2(remItcCgst + remItcSgst + remItcIgst);

    return {
      'outwardTaxable': _round2(outTaxable),
      'outwardCgst': _round2(outCgst),
      'outwardSgst': _round2(outSgst),
      'outwardIgst': _round2(outIgst),
      'creditNoteTaxable': _round2(cnTaxable),
      'creditNoteCgst': _round2(cnCgst),
      'creditNoteSgst': _round2(cnSgst),
      'creditNoteIgst': _round2(cnIgst),
      'creditNoteTaxTotal': _round2(cnCgst + cnSgst + cnIgst),
      'netTaxable': netTaxable,
      'netOutputCgst': netCgst,
      'netOutputSgst': netSgst,
      'netOutputIgst': netIgst,
      'netOutputTotal': netOutputTotal,
      'inputItcTotal': inputItcTotal,
      'inputItcCgst': _round2(inputItcCgst),
      'inputItcSgst': _round2(inputItcSgst),
      'inputItcIgst': _round2(inputItcIgst),
      'cashPayableCgst': remOutCgst,
      'cashPayableSgst': remOutSgst,
      'cashPayableIgst': remOutIgst,
      'netGstPayable': netGstPayable,
      'itcCarryForward': itcCarryForward,
      'purchaseItcTotal': purchaseItcTotal,
      'rcmTaxable': rcmTaxable,
      'rcmPayableTotal': rcmPayableTotal,
      'totalCashWithRcm': _round2(netGstPayable + rcmPayableTotal),
      'purchaseBillsCount': purchaseBillsCount,
      'invoiceCount': invCount,
      'creditNoteCount': cnCount,
      'expenseWithGstCount': expWithGstCount,
    };
  }

  // ----------------- GLOBAL QUICK SEARCH (CTRL+K) -----------------

  Future<Map<String, List<Map<String, dynamic>>>> globalSearch(
      String query) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      return {
        'customers': [],
        'invoices': [],
        'catalog': [],
        'expenses': [],
        'filings': [],
        'jobs': [],
        'enquiries': [],
        'licenses': [],
        'notices': [],
        'physical_docs': [],
      };
    }

    final customers = await getCustomers();
    final invoices = await getInvoices();
    final catalog = await getCatalogItems();
    final expenses = await getExpenses();
    final filings = await getComplianceFilings();
    final jobs = await getServiceJobs();
    final enquiries = await getClientEnquiries();
    final licenses = await getClientLicenses();
    final notices = await getTaxNotices();
    final physicalDocs = await getPhysicalDocuments();

    return {
      'customers': customers
          .where((c) {
            return '${c['name'] ?? ''} ${c['business_name'] ?? ''} ${c['mobile'] ?? ''} ${c['gstin'] ?? ''} ${c['pan'] ?? ''} ${c['gst_scheme'] ?? ''}'
                .toLowerCase()
                .contains(q);
          })
          .take(8)
          .toList(),
      'invoices': invoices
          .where((i) {
            return '${i['invoice_number'] ?? ''} ${i['service'] ?? ''} ${i['customer_name'] ?? ''} ${i['business_name'] ?? ''} ${i['doc_type'] ?? ''}'
                .toLowerCase()
                .contains(q);
          })
          .take(8)
          .toList(),
      'catalog': catalog
          .where((c) {
            return '${c['name'] ?? ''} ${c['hsn_sac'] ?? ''} ${c['description'] ?? ''}'
                .toLowerCase()
                .contains(q);
          })
          .take(6)
          .toList(),
      'expenses': expenses
          .where((e) {
            return '${e['title'] ?? ''} ${e['category'] ?? ''} ${e['vendor_name'] ?? ''} ${e['invoice_no'] ?? ''}'
                .toLowerCase()
                .contains(q);
          })
          .take(6)
          .toList(),
      'filings': filings
          .where((f) {
            return '${f['filing_type'] ?? ''} ${f['period_label'] ?? ''} ${f['client_name'] ?? ''} ${f['status'] ?? ''} ${f['arn_ack_no'] ?? ''}'
                .toLowerCase()
                .contains(q);
          })
          .take(6)
          .toList(),
      'jobs': jobs
          .where((j) {
            return '${j['job_title'] ?? ''} ${j['job_type'] ?? ''} ${j['display_client'] ?? ''} ${j['client_name'] ?? ''} ${j['arn_reference'] ?? ''} ${j['status'] ?? ''}'
                .toLowerCase()
                .contains(q);
          })
          .take(6)
          .toList(),
      'enquiries': enquiries
          .where((e) {
            return '${e['prospect_name'] ?? ''} ${e['business_name'] ?? ''} ${e['mobile'] ?? ''} ${e['service_needed'] ?? ''} ${e['status'] ?? ''}'
                .toLowerCase()
                .contains(q);
          })
          .take(6)
          .toList(),
      'licenses': licenses
          .where((l) {
            return '${l['license_type'] ?? ''} ${l['license_number'] ?? ''} ${l['customer_name'] ?? ''} ${l['issuing_authority'] ?? ''}'
                .toLowerCase()
                .contains(q);
          })
          .take(6)
          .toList(),
      'notices': notices
          .where((n) {
            return '${n['authority'] ?? ''} ${n['section_code'] ?? ''} ${n['din_number'] ?? ''} ${n['customer_name'] ?? ''} ${n['status'] ?? ''}'
                .toLowerCase()
                .contains(q);
          })
          .take(6)
          .toList(),
      'physical_docs': physicalDocs
          .where((d) {
            return '${d['doc_item'] ?? ''} ${d['doc_category'] ?? ''} ${d['rack_location'] ?? ''} ${d['customer_name'] ?? ''} ${d['status'] ?? ''}'
                .toLowerCase()
                .contains(q);
          })
          .take(6)
          .toList(),
    };
  }

  // ============================================================
  // ADVANCE CREDIT AUTO-ADJUSTMENT ON INVOICE
  // ============================================================

  Future<double> applyAvailableAdvanceToInvoice(
    int invoiceId,
    int customerId,
  ) async {
    if (invoiceId <= 0 || customerId <= 0) return 0.0;
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();

    final applied = await db.transaction<double>((txn) async {
      final invRows = await txn.query(
        'invoices',
        where: 'id = ? AND customer_id = ? AND $_realInvoiceFilter',
        whereArgs: [invoiceId, customerId],
        limit: 1,
      );
      if (invRows.isEmpty) return 0.0;
      final inv = invRows.first;
      final total = _round2((inv['total'] as num?)?.toDouble() ?? 0.0);
      final currentPaid = _round2((inv['paid_amount'] as num?)?.toDouble() ?? 0.0);
      double due = _round2((total - currentPaid).clamp(0.0, double.infinity));
      if (due <= 0.01) return 0.0;

      final advances = await txn.query(
        'payments',
        where: 'customer_id = ? AND invoice_id IS NULL',
        whereArgs: [customerId],
        orderBy: 'payment_date ASC, id ASC',
      );
      if (advances.isEmpty) return 0.0;

      final invNo = inv['invoice_number']?.toString() ?? '#$invoiceId';
      final invSyncId = inv['sync_id']?.toString();
      double totalApplied = 0.0;

      for (final adv in advances) {
        if (due <= 0.01) break;
        final advId = (adv['id'] as num).toInt();
        final pCash = _round2((adv['amount'] as num?)?.toDouble() ?? 0.0);
        final pTds = _round2((adv['tds_amount'] as num?)?.toDouble() ?? 0.0);
        final pEff = _round2(pCash + pTds);
        if (pEff <= 0.01) continue;

        final oldNotes = (adv['notes'] ?? '').toString().trim();
        if (pEff <= due + 0.01) {
          final mergedNote = oldNotes.isEmpty
              ? 'Advance adjusted to $invNo'
              : '$oldNotes (Adjusted to $invNo)';
          await txn.update(
            'payments',
            {
              'invoice_id': invoiceId,
              if (invSyncId != null && invSyncId.isNotEmpty)
                'invoice_sync_id': invSyncId,
              'notes': mergedNote,
            },
            where: 'id = ?',
            whereArgs: [advId],
          );
          totalApplied = _round2(totalApplied + pEff);
          due = _round2((due - pEff).clamp(0.0, double.infinity));
        } else {
          final allocTds = pTds >= due ? due : pTds;
          final allocCash = _round2(due - allocTds);
          final remCash = _round2(pCash - allocCash);
          final remTds = _round2(pTds - allocTds);

          await txn.update(
            'payments',
            {
              'amount': remCash,
              'tds_amount': remTds,
            },
            where: 'id = ?',
            whereArgs: [advId],
          );

          await txn.insert('payments', {
            'customer_id': customerId,
            'invoice_id': invoiceId,
            if (invSyncId != null && invSyncId.isNotEmpty)
              'invoice_sync_id': invSyncId,
            'amount': allocCash,
            'tds_amount': allocTds,
            'payment_date': adv['payment_date']?.toString() ?? nowIso,
            'payment_mode': adv['payment_mode']?.toString() ?? 'ADVANCE',
            'notes': 'Advance credit adjusted to $invNo',
            'created_at': nowIso,
            'updated_at': nowIso,
            'sync_status': 'pending',
          });
          totalApplied = _round2(totalApplied + due);
          due = 0.0;
        }
      }

      if (totalApplied > 0.01) {
        await _recalculateInvoiceFromPayments(txn, invoiceId);
      }
      return totalApplied;
    });

    if (applied > 0.01) {
      await logAuditAction(
        action: 'ADJUST_ADVANCE',
        entityType: 'invoice',
        entityId: invoiceId,
        staffName: actor,
        summary: 'Adjusted Rs ${applied.toStringAsFixed(2)} advance to invoice #$invoiceId',
      );
    }
    return applied;
  }

  // ============================================================
  // MULTI-FIRM PROFILES
  // ============================================================

  Future<List<Map<String, dynamic>>> getFirmProfiles() async {
    final db = await database;
    return await db.query(
      'firm_profiles',
      orderBy: 'is_default DESC, id ASC',
    );
  }

  Future<Map<String, dynamic>?> getFirmProfileById(int id) async {
    final db = await database;
    final rows = await db.query(
      'firm_profiles',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<Map<String, dynamic>?> getDefaultFirmProfile() async {
    final db = await database;
    final rows = await db.query(
      'firm_profiles',
      orderBy: 'is_default DESC, id ASC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<int> saveFirmProfile(Map<String, dynamic> firm) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(firm)
      ..remove('updated_at')
      ..remove('sync_status')
      ..remove('version');
    final rawId = (data.remove('id') as num?)?.toInt();
    final makeDefault = (data['is_default'] == 1 || data['is_default'] == true);
    data['is_default'] = makeDefault ? 1 : 0;

    final int savedId;
    if (rawId != null && rawId > 0) {
      await db.update('firm_profiles', data, where: 'id = ?', whereArgs: [rawId]);
      savedId = rawId;
    } else {
      data['created_at'] ??= nowIso;
      data['sync_status'] = 'pending';
      savedId = await db.insert('firm_profiles', data);
    }

    if (makeDefault) {
      await setDefaultFirmProfile(savedId);
    }
    await logAuditAction(
      action: rawId != null ? 'UPDATE' : 'CREATE',
      entityType: 'firm',
      entityId: savedId,
      staffName: actor,
      summary: 'Saved firm profile "${data['firm_name'] ?? 'Firm'}"',
    );
    return savedId;
  }

  Future<void> setDefaultFirmProfile(int firmId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.update('firm_profiles', {'is_default': 0});
      await txn.update(
        'firm_profiles',
        {'is_default': 1},
        where: 'id = ?',
        whereArgs: [firmId],
      );
    });
    final firm = await getFirmProfileById(firmId);
    if (firm != null) {
      await syncActiveFirmToPrefs(firm);
    }
  }

  /// Clears synced local database records when explicitly switching to a
  /// different Cloud user UID on the same device so accounts never mix.
  Future<void> clearLocalBusinessDataForAccountSwitch() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('bank_transactions');
      await txn.delete('time_logs');
      await txn.delete('tds_returns');
      await txn.delete('audit_checklists');
      await txn.delete('contra_transfers');
      await txn.delete('service_jobs');
      await txn.delete('client_enquiries');
      await txn.delete('client_licenses');
      await txn.delete('govt_fee_entries');
      await txn.delete('physical_documents');
      await txn.delete('staff_payroll');
      await txn.delete('whatsapp_templates');
      await txn.delete('client_credentials');
      await txn.delete('tax_notices');
      await txn.delete('purchase_bills');
      await txn.delete('fixed_assets');
      await txn.delete('client_documents');
      await txn.delete('cheque_pdc_entries');
      await txn.delete('advance_tax_challans');
      await txn.delete('staff_tasks');
      await txn.delete('payments');
      await txn.delete('invoice_items');
      await txn.delete('invoices');
      await txn.delete('compliance_filings');
      await txn.delete('recurring_retainers');
      await txn.delete('expenses');
      await txn.delete('customers');
      await txn.delete('catalog_items');
      await txn.delete('firm_profiles');
      await txn.delete('staff_members');
      await txn.delete('audit_logs');
      await txn.delete('sync_queue');
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS invoice_fy_sequence (
          prefix TEXT PRIMARY KEY,
          next_number INTEGER NOT NULL
        )
      ''');
      await txn.delete('invoice_fy_sequence');
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS invoice_sequence (
          id INTEGER PRIMARY KEY,
          next_number INTEGER NOT NULL
        )
      ''');
      await txn.delete('invoice_sequence');
      await txn.insert('invoice_sequence', {'id': 1, 'next_number': 1});
    });

    final prefs = await SharedPreferences.getInstance();
    const keysToReset = <String>[
      'business_name',
      'owner_name',
      'business_mobile',
      'business_phone',
      'business_whatsapp',
      'business_email',
      'business_address',
      'business_gstin',
      'business_pan',
      'business_website',
      'invoice_prefix',
      'business_profile_dirty',
      'bank_name',
      'bank_account_holder',
      'bank_account_number',
      'account_number',
      'bank_account',
      'bank_ifsc',
      'ifsc_code',
      'bank_branch',
      'branch',
      'bank_upi',
      'upi_id',
      'bank_details_dirty',
      'app_settings_dirty',
      'branding_assets_dirty',
      'active_firm_id',
      'pdf_custom_logo_b64',
      'pdf_custom_signature_b64',
      'pdf_custom_seal_b64',
      'active_staff_name',
      'active_staff_role',
      'invoice_default_gst',
      'invoice_default_gst_type',
      'invoice_date_format',
      'invoice_fy_series_enabled',
      'invoice_terms_conditions',
      'invoice_include_terms_conditions',
      'invoice_pdf_theme',
      'invoice_pdf_accent_argb',
      'invoice_pdf_show_logo',
      'invoice_pdf_show_business_details',
      'invoice_pdf_show_gst_details',
      'invoice_pdf_show_bank_details',
      'invoice_pdf_show_signature',
      'invoice_pdf_show_seal',
      'invoice_pdf_show_footer',
      'invoice_pdf_footer_text',
      'default_payment_method',
      'payment_cash_enabled',
      'payment_upi_enabled',
      'payment_bank_enabled',
      'payment_cheque_enabled',
      'consultancy_services',
    ];
    for (final k in keysToReset) {
      await prefs.remove(k);
    }

    // Re-seed default catalog and placeholder firm as clean synced templates
    await _ensureExtendedBusinessColumns(db);
    await _ensureCloudSyncSchema(db);
  }

  Future<void> deleteFirmProfile(int firmId) async {
    final db = await database;
    final all = await getFirmProfiles();
    if (all.length <= 1) return;
    await db.delete('firm_profiles', where: 'id = ?', whereArgs: [firmId]);
    final remaining = await getFirmProfiles();
    if (remaining.isNotEmpty &&
        !remaining.any((r) => (r['is_default'] as num?)?.toInt() == 1)) {
      await setDefaultFirmProfile((remaining.first['id'] as num).toInt());
    }
  }

  Future<void> syncActiveFirmToPrefs(Map<String, dynamic> firm) async {
    final prefs = await SharedPreferences.getInstance();
    final firmName = (firm['firm_name'] ?? '').toString();
    final mobile = (firm['mobile'] ?? '').toString();
    final bankAcc = (firm['bank_account'] ?? '').toString();
    final ifsc = (firm['bank_ifsc'] ?? '').toString();
    final upi = (firm['upi_id'] ?? '').toString();

    await prefs.setString('business_name', firmName);
    await prefs.setString('business_gstin', (firm['gstin'] ?? '').toString());
    await prefs.setString('business_pan', (firm['pan'] ?? '').toString());
    await prefs.setString('business_mobile', mobile);
    await prefs.setString('business_phone', mobile);
    await prefs.setString('business_email', (firm['email'] ?? '').toString());
    await prefs.setString('business_address', (firm['address'] ?? '').toString());
    await prefs.setString('bank_name', (firm['bank_name'] ?? '').toString());
    await prefs.setString('bank_account_holder', firmName);
    await prefs.setString('bank_account_number', bankAcc);
    await prefs.setString('account_number', bankAcc);
    await prefs.setString('bank_account', bankAcc);
    await prefs.setString('bank_ifsc', ifsc);
    await prefs.setString('ifsc_code', ifsc);
    await prefs.setString('upi_id', upi);
    await prefs.setString('bank_upi', upi);
    final pfx = (firm['invoice_prefix'] ?? '').toString().trim();
    if (pfx.isNotEmpty) {
      await prefs.setString('invoice_prefix', pfx);
    }
    final idNum = (firm['id'] as num?)?.toInt();
    if (idNum != null && idNum > 0) {
      await prefs.setInt('active_firm_id', idNum);
    }
  }

  // ============================================================
  // STAFF OPERATORS & AUDIT LOG
  // ============================================================

  Future<String> getActiveStaffName() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = (prefs.getString('active_staff_name') ?? '').trim();
      return name.isNotEmpty ? name : 'Admin / Proprietor';
    } catch (_) {
      return 'Admin / Proprietor';
    }
  }

  Future<void> setActiveStaffName(String name, {String? role}) async {
    final prefs = await SharedPreferences.getInstance();
    final clean = name.trim().isNotEmpty ? name.trim() : 'Admin / Proprietor';
    await prefs.setString('active_staff_name', clean);
    if (role != null && role.trim().isNotEmpty) {
      await prefs.setString('active_staff_role', role.trim().toUpperCase());
    }
    await logAuditAction(
      action: 'SWITCH_OPERATOR',
      entityType: 'staff',
      staffName: clean,
      summary: 'Switched active operator to $clean${role != null ? ' ($role)' : ''}',
    );
  }

  Future<List<Map<String, dynamic>>> getStaffMembers() async {
    final db = await database;
    return await db.query('staff_members', orderBy: 'id ASC');
  }

  Future<int> saveStaffMember(Map<String, dynamic> staff) async {
    final db = await database;
    final data = Map<String, dynamic>.from(staff);
    final rawId = (data.remove('id') as num?)?.toInt();
    if (rawId != null && rawId > 0) {
      await db.update('staff_members', data, where: 'id = ?', whereArgs: [rawId]);
      return rawId;
    }
    data['created_at'] ??= _nowUtcIso();
    return await db.insert('staff_members', data);
  }

  Future<int> deleteStaffMember(int id) async {
    final db = await database;
    final all = await getStaffMembers();
    if (all.length <= 1) return 0;
    return await db.delete('staff_members', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> logAuditAction({
    required String action,
    required String entityType,
    int? entityId,
    required String summary,
    String? staffName,
  }) async {
    try {
      final db = await database;
      final actor = staffName?.trim().isNotEmpty == true
          ? staffName!.trim()
          : await getActiveStaffName();
      await db.insert('audit_logs', {
        'staff_name': actor,
        'action': action.trim().toUpperCase(),
        'entity_type': entityType.trim().toLowerCase(),
        'entity_id': entityId,
        'summary': summary.trim(),
        'created_at': _nowUtcIso(),
      });
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> getAuditLogs({
    String? entityType,
    int limit = 250,
  }) async {
    final db = await database;
    final hasFilter =
        entityType != null && entityType.isNotEmpty && entityType != 'all';
    return await db.query(
      'audit_logs',
      where: hasFilter ? 'entity_type = ?' : null,
      whereArgs: hasFilter ? [entityType] : null,
      orderBy: 'id DESC',
      limit: limit.clamp(1, 1000),
    );
  }

  // ============================================================
  // PAYMENT RECEIPT LOOKUP & TDS 26AS SUMMARY
  // ============================================================

  Future<Map<String, dynamic>?> getPaymentById(int paymentId) async {
    final db = await database;
    final rows = await db.rawQuery(
      '''
      SELECT p.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS customer_name,
             c.name AS person_name,
             c.business_name,
             c.mobile AS customer_mobile,
             c.email AS customer_email,
             c.address AS customer_address,
             c.gstin AS customer_gstin,
             c.pan AS customer_pan,
             i.invoice_number,
             i.invoice_date,
             i.total AS invoice_total,
             i.firm_id
      FROM payments p
      LEFT JOIN customers c ON c.id = p.customer_id
      LEFT JOIN invoices i ON i.id = p.invoice_id
      WHERE p.id = ?
      LIMIT 1
      ''',
      [paymentId],
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<Map<String, dynamic>> getTdsSummaryReport({String? fyLabel}) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT p.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS customer_name,
             c.pan AS customer_pan,
             c.gstin AS customer_gstin,
             c.mobile AS customer_mobile,
             i.invoice_number,
             i.invoice_date,
             i.total AS invoice_total
      FROM payments p
      LEFT JOIN customers c ON c.id = p.customer_id
      LEFT JOIN invoices i ON i.id = p.invoice_id
      WHERE COALESCE(p.tds_amount, 0) > 0.005
      ORDER BY p.payment_date DESC, p.id DESC
    ''');

    final filtered = rows.where((r) {
      if (fyLabel == null || fyLabel == FinancialYear.allTime) return true;
      return FinancialYear.matches(
        r['payment_date']?.toString() ?? r['created_at']?.toString(),
        fyLabel,
      );
    }).toList();

    double totalCash = 0.0;
    double totalTds = 0.0;
    final byCustomer = <int, Map<String, dynamic>>{};

    for (final r in filtered) {
      final cash = (r['amount'] as num?)?.toDouble() ?? 0.0;
      final tds = (r['tds_amount'] as num?)?.toDouble() ?? 0.0;
      final cid = (r['customer_id'] as num?)?.toInt() ?? 0;
      totalCash += cash;
      totalTds += tds;

      final entry = byCustomer.putIfAbsent(cid, () => {
        'customer_id': cid,
        'customer_name': r['customer_name']?.toString() ?? 'Client',
        'pan': r['customer_pan']?.toString() ?? '',
        'gstin': r['customer_gstin']?.toString() ?? '',
        'cash': 0.0,
        'tds': 0.0,
        'settled': 0.0,
        'count': 0,
      });
      entry['cash'] = _round2((entry['cash'] as double) + cash);
      entry['tds'] = _round2((entry['tds'] as double) + tds);
      entry['settled'] = _round2((entry['settled'] as double) + cash + tds);
      entry['count'] = (entry['count'] as int) + 1;
    }

    final custList = byCustomer.values.toList()
      ..sort((a, b) => (b['tds'] as double).compareTo(a['tds'] as double));

    return {
      'total_cash': _round2(totalCash),
      'total_tds': _round2(totalTds),
      'total_settled': _round2(totalCash + totalTds),
      'client_count': custList.length,
      'rows': filtered,
      'by_customer': custList,
    };
  }

  // ============================================================
  // GSTR-1 TABLE 12 HSN/SAC SUMMARY
  // ============================================================

  Future<List<Map<String, dynamic>>> getHsnSacSummaryReport({
    String? fyLabel,
    DateTime? month,
  }) async {
    final db = await database;
    final invoices = await db.query('invoices');
    final matchingInvMap = <int, Map<String, dynamic>>{};
    for (final inv in invoices) {
      final docType =
          (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
      if (docType != 'INVOICE' &&
          docType.isNotEmpty &&
          docType != 'CREDIT_NOTE') {
        continue;
      }
      final rawDate =
          inv['invoice_date']?.toString() ?? inv['created_at']?.toString();
      final dt = FinancialYear.parseDate(rawDate);
      if (month != null) {
        if (dt == null || dt.year != month.year || dt.month != month.month) {
          continue;
        }
      } else if (fyLabel != null && fyLabel != FinancialYear.allTime) {
        if (!FinancialYear.matches(rawDate, fyLabel)) continue;
      }
      final id = (inv['id'] as num?)?.toInt();
      if (id != null) matchingInvMap[id] = inv;
    }
    if (matchingInvMap.isEmpty) return [];

    final allItems = await db.query('invoice_items');
    final itemsByInv = <int, List<Map<String, dynamic>>>{};
    for (final it in allItems) {
      final iid = (it['invoice_id'] as num?)?.toInt();
      if (iid != null && matchingInvMap.containsKey(iid)) {
        itemsByInv.putIfAbsent(iid, () => []).add(it);
      }
    }

    final grouped = <String, Map<String, dynamic>>{};
    for (final entry in matchingInvMap.entries) {
      final inv = entry.value;
      final docType =
          (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
      final sign = docType == 'CREDIT_NOTE' ? -1.0 : 1.0;
      final lineItems = itemsByInv[entry.key] ?? const [];

      if (lineItems.isEmpty) {
        final ratePct = (inv['gst_percent'] as num?)?.toDouble() ?? 0.0;
        const hsn = '998233';
        final key = '$hsn|${ratePct.toStringAsFixed(2)}';
        final bucket = grouped.putIfAbsent(key, () => {
          'hsn_sac': hsn,
          'description': (inv['service'] ?? 'Professional Consultancy Services').toString(),
          'uqc': 'OTH-OTHERS',
          'gst_rate': ratePct,
          'total_qty': 0.0,
          'taxable_value': 0.0,
          'cgst': 0.0,
          'sgst': 0.0,
          'igst': 0.0,
          'total_value': 0.0,
        });
        final qty = (inv['quantity'] as num?)?.toDouble() ?? 1.0;
        final sub = (inv['subtotal'] as num?)?.toDouble() ?? 0.0;
        final c = (inv['cgst'] as num?)?.toDouble() ?? 0.0;
        final s = (inv['sgst'] as num?)?.toDouble() ?? 0.0;
        final ig = (inv['igst'] as num?)?.toDouble() ?? 0.0;
        final tot = (inv['total'] as num?)?.toDouble() ?? 0.0;
        bucket['total_qty'] = _round2((bucket['total_qty'] as double) + sign * qty);
        bucket['taxable_value'] = _round2((bucket['taxable_value'] as double) + sign * sub);
        bucket['cgst'] = _round2((bucket['cgst'] as double) + sign * c);
        bucket['sgst'] = _round2((bucket['sgst'] as double) + sign * s);
        bucket['igst'] = _round2((bucket['igst'] as double) + sign * ig);
        bucket['total_value'] = _round2((bucket['total_value'] as double) + sign * tot);
        continue;
      }

      for (final item in lineItems) {
        final rawHsn = (item['sac_code'] ?? '').toString().trim();
        final hsn = rawHsn.isEmpty ? '998233' : rawHsn;
        final ratePct = (item['gst_percent'] as num?)?.toDouble() ?? 0.0;
        final key = '$hsn|${ratePct.toStringAsFixed(2)}';
        final bucket = grouped.putIfAbsent(key, () => {
          'hsn_sac': hsn,
          'description': (item['service'] ?? item['description'] ?? 'Service').toString(),
          'uqc': 'OTH-OTHERS',
          'gst_rate': ratePct,
          'total_qty': 0.0,
          'taxable_value': 0.0,
          'cgst': 0.0,
          'sgst': 0.0,
          'igst': 0.0,
          'total_value': 0.0,
        });
        final qty = (item['quantity'] as num?)?.toDouble() ?? 1.0;
        final sub = (item['subtotal'] as num?)?.toDouble() ?? 0.0;
        final c = (item['cgst'] as num?)?.toDouble() ?? 0.0;
        final s = (item['sgst'] as num?)?.toDouble() ?? 0.0;
        final ig = (item['igst'] as num?)?.toDouble() ?? 0.0;
        final tot = (item['total'] as num?)?.toDouble() ??
            (item['amount'] as num?)?.toDouble() ??
            (sub + c + s + ig);
        bucket['total_qty'] = _round2((bucket['total_qty'] as double) + sign * qty);
        bucket['taxable_value'] = _round2((bucket['taxable_value'] as double) + sign * sub);
        bucket['cgst'] = _round2((bucket['cgst'] as double) + sign * c);
        bucket['sgst'] = _round2((bucket['sgst'] as double) + sign * s);
        bucket['igst'] = _round2((bucket['igst'] as double) + sign * ig);
        bucket['total_value'] = _round2((bucket['total_value'] as double) + sign * tot);
      }
    }

    final result = grouped.values.toList()
      ..sort((a, b) => (a['hsn_sac'] as String).compareTo(b['hsn_sac'] as String));
    return result;
  }

  // ============================================================
  // BIDIRECTIONAL SERVICE SETTINGS <-> CATALOG UNIFICATION
  // ============================================================

  Future<int> syncConsultancyServicesWithCatalog() async {
    final prefs = await SharedPreferences.getInstance();
    final db = await database;

    List<String> rawList;
    try {
      rawList = List<String>.from(
        prefs.getStringList('consultancy_services') ?? const <String>[],
      );
    } catch (_) {
      rawList = <String>[];
    }

    final prefEntries = <({String name, String sac})>[];
    final prefByName = <String, String>{};
    for (final entry in rawList) {
      final cleaned = entry.trim();
      if (cleaned.isEmpty) continue;
      final sep = cleaned.lastIndexOf('|');
      final String name;
      final String sac;
      if (sep > 0) {
        name = cleaned.substring(0, sep).trim();
        final s = cleaned.substring(sep + 1).trim();
        sac = s.isEmpty ? '998233' : s;
      } else {
        name = cleaned;
        sac = '998233';
      }
      if (name.isEmpty) continue;
      final key = name.toLowerCase();
      if (!prefByName.containsKey(key)) {
        prefByName[key] = sac;
        prefEntries.add((name: name, sac: sac));
      }
    }

    final catalogRows = await db.query('catalog_items');
    final catByName = <String, Map<String, dynamic>>{};
    for (final c in catalogRows) {
      final n = (c['name'] ?? '').toString().trim();
      if (n.isNotEmpty) {
        catByName[n.toLowerCase()] = c;
      }
    }

    int syncedCount = 0;
    final nowIso = _nowUtcIso();

    // 1. Push consultancy_services entries missing from catalog_items
    for (final p in prefEntries) {
      if (!catByName.containsKey(p.name.toLowerCase())) {
        await db.insert('catalog_items', {
          'name': p.name,
          'item_type': 'SERVICE',
          'hsn_sac': p.sac,
          'unit': 'Service',
          'rate': 0.0,
          'gst_percent': 18.0,
          'description': p.name,
          'is_active': 1,
          'sync_status': 'pending',
          'created_at': nowIso,
          'updated_at': nowIso,
        });
        syncedCount++;
      }
    }

    // 2. Pull active SERVICE catalog_items missing from consultancy_services
    for (final c in catalogRows) {
      final type = (c['item_type'] ?? 'SERVICE').toString().toUpperCase();
      if (type != 'SERVICE') continue;
      if ((c['is_active'] as num?)?.toInt() == 0) continue;
      final name = (c['name'] ?? '').toString().trim();
      if (name.isEmpty) continue;
      final sacRaw = (c['hsn_sac'] ?? '998233').toString().trim();
      final sac = sacRaw.isEmpty ? '998233' : sacRaw;
      if (!prefByName.containsKey(name.toLowerCase())) {
        prefByName[name.toLowerCase()] = sac;
        prefEntries.add((name: name, sac: sac));
        syncedCount++;
      }
    }

    if (syncedCount > 0 || (rawList.isEmpty && prefEntries.isNotEmpty)) {
      final serialized = prefEntries.map((e) => '${e.name}|${e.sac}').toList();
      await prefs.setStringList('consultancy_services', serialized);
    }
    return syncedCount;
  }

  // ============================================================
  // ROLE-BASED STAFF PERMISSIONS
  // ============================================================

  Future<Map<String, bool>> getActiveOperatorPermissions() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final activeName =
          (prefs.getString('active_staff_name') ?? '').trim();
      final activeRole =
          (prefs.getString('active_staff_role') ?? '').trim().toUpperCase();
      if (activeName.isEmpty || activeRole == 'OWNER') {
        return const {
          'canDelete': true,
          'canViewProfit': true,
          'canEditSettings': true,
        };
      }
      final db = await database;
      final rows = await db.query(
        'staff_members',
        where: 'LOWER(TRIM(name)) = LOWER(?)',
        whereArgs: [activeName],
        limit: 1,
      );
      if (rows.isEmpty) {
        return const {
          'canDelete': true,
          'canViewProfit': true,
          'canEditSettings': true,
        };
      }
      final row = rows.first;
      final role = (row['role'] ?? 'STAFF').toString().trim().toUpperCase();
      if (role == 'OWNER') {
        return const {
          'canDelete': true,
          'canViewProfit': true,
          'canEditSettings': true,
        };
      }
      return {
        'canDelete': ((row['can_delete'] as num?)?.toInt() ?? 1) == 1,
        'canViewProfit': ((row['can_view_profit'] as num?)?.toInt() ?? 1) == 1,
        'canEditSettings':
            ((row['can_edit_settings'] as num?)?.toInt() ?? 1) == 1,
      };
    } catch (_) {
      return const {
        'canDelete': true,
        'canViewProfit': true,
        'canEditSettings': true,
      };
    }
  }

  Future<bool> canActiveStaffDelete() async =>
      (await getActiveOperatorPermissions())['canDelete'] ?? true;

  Future<bool> canActiveStaffViewProfit() async =>
      (await getActiveOperatorPermissions())['canViewProfit'] ?? true;

  Future<bool> canActiveStaffEditSettings() async =>
      (await getActiveOperatorPermissions())['canEditSettings'] ?? true;

  // ============================================================
  // CLIENT DOCUMENT & FILING VAULT
  // ============================================================

  Future<List<Map<String, dynamic>>> getClientDocuments({
    int? customerId,
    String? fyLabel,
    String? docCategory,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (customerId != null && customerId > 0) {
      whereParts.add('cd.customer_id = ?');
      args.add(customerId);
    }
    if (fyLabel != null &&
        fyLabel.isNotEmpty &&
        fyLabel != FinancialYear.allTime) {
      whereParts.add('cd.fy_label = ?');
      args.add(fyLabel);
    }
    if (docCategory != null &&
        docCategory.isNotEmpty &&
        docCategory != 'ALL') {
      whereParts.add('UPPER(cd.doc_category) = UPPER(?)');
      args.add(docCategory);
    }
    final whereSql =
        whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    return await db.rawQuery('''
      SELECT cd.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS customer_name,
             c.mobile AS customer_mobile,
             c.gstin AS customer_gstin,
             c.pan AS customer_pan
      FROM client_documents cd
      LEFT JOIN customers c ON c.id = cd.customer_id
      $whereSql
      ORDER BY cd.updated_at DESC, cd.id DESC
    ''', args);
  }

  Future<int> saveClientDocument(Map<String, dynamic> doc) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(doc);
    final rawId = (data.remove('id') as num?)?.toInt();
    data['uploaded_by'] ??= actor;

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update(
        'client_documents',
        data,
        where: 'id = ?',
        whereArgs: [rawId],
      );
      await logAuditAction(
        action: 'UPDATE',
        entityType: 'client_document',
        entityId: rawId,
        staffName: actor,
        summary: 'Updated vault document "${data['title'] ?? rawId}"',
      );
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('client_documents', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'client_document',
        entityId: id,
        staffName: actor,
        summary:
            'Added ${data['doc_category'] ?? 'Document'}: "${data['title'] ?? 'File'}"',
      );
    }
    return id;
  }

  Future<int> deleteClientDocument(int id) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final count =
        await db.delete('client_documents', where: 'id = ?', whereArgs: [id]);
    if (count > 0) {
      await logAuditAction(
        action: 'DELETE',
        entityType: 'client_document',
        entityId: id,
        staffName: actor,
        summary: 'Deleted client vault document #$id',
      );
    }
    return count;
  }

  // ============================================================
  // CHEQUE & PDC TRACKER
  // ============================================================

  Future<List<Map<String, dynamic>>> getChequePdcEntries({
    int? customerId,
    String? statusFilter,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (customerId != null && customerId > 0) {
      whereParts.add('cp.customer_id = ?');
      args.add(customerId);
    }
    if (statusFilter != null &&
        statusFilter.isNotEmpty &&
        statusFilter != 'ALL') {
      whereParts.add('UPPER(cp.status) = UPPER(?)');
      args.add(statusFilter);
    }
    final whereSql =
        whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    return await db.rawQuery('''
      SELECT cp.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS customer_name,
             c.mobile AS customer_mobile,
             i.invoice_number
      FROM cheque_pdc_entries cp
      LEFT JOIN customers c ON c.id = cp.customer_id
      LEFT JOIN invoices i ON i.id = cp.invoice_id
      $whereSql
      ORDER BY
        CASE UPPER(cp.status)
          WHEN 'PENDING' THEN 0
          WHEN 'DEPOSITED' THEN 1
          WHEN 'BOUNCED' THEN 2
          ELSE 3
        END ASC,
        cp.deposit_date ASC,
        cp.id DESC
    ''', args);
  }

  static void _stripJoinedAliases(Map<String, dynamic> data) {
    const joinedKeys = <String>[
      'customer_name',
      'customer_mobile',
      'customer_pan',
      'customer_gstin',
      'business_name',
      'invoice_number',
      'outstanding',
      'bill_count',
    ];
    for (final k in joinedKeys) {
      data.remove(k);
    }
  }

  Future<int> saveChequePdcEntry(Map<String, dynamic> entry) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(entry);
    _stripJoinedAliases(data);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update(
        'cheque_pdc_entries',
        data,
        where: 'id = ?',
        whereArgs: [rawId],
      );
      await logAuditAction(
        action: 'UPDATE',
        entityType: 'cheque',
        entityId: rawId,
        staffName: actor,
        summary:
            'Updated Cheque #${data['cheque_number'] ?? rawId} (${data['status'] ?? ''})',
      );
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('cheque_pdc_entries', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'cheque',
        entityId: id,
        staffName: actor,
        summary:
            'Added Cheque #${data['cheque_number'] ?? ''} for Rs ${data['amount'] ?? 0}',
      );
    }
    return id;
  }

  Future<int> markChequeClearedAndRecordPayment({
    required int chequeId,
    DateTime? clearDate,
  }) async {
    final db = await database;
    final rows = await db.query(
      'cheque_pdc_entries',
      where: 'id = ?',
      whereArgs: [chequeId],
      limit: 1,
    );
    if (rows.isEmpty) return 0;
    final cheque = rows.first;
    final existingPid = (cheque['payment_id'] as num?)?.toInt() ?? 0;
    if (existingPid > 0 &&
        (cheque['status'] ?? '').toString().toUpperCase() == 'CLEARED') {
      return existingPid;
    }

    final amount = (cheque['amount'] as num?)?.toDouble() ?? 0.0;
    final customerId = (cheque['customer_id'] as num?)?.toInt() ?? 0;
    final invoiceId = (cheque['invoice_id'] as num?)?.toInt();
    final chequeNo = (cheque['cheque_number'] ?? '').toString();
    final bankName = (cheque['bank_name'] ?? '').toString();
    final payDate = clearDate ?? DateTime.now();
    final note =
        'Cheque #$chequeNo${bankName.isNotEmpty ? ' ($bankName)' : ''} cleared';

    int paymentId = 0;
    if (invoiceId != null && invoiceId > 0) {
      paymentId = await recordInvoicePayment(
        invoiceId: invoiceId,
        amount: amount,
        paymentMode: 'Cheque',
        notes: note,
        paymentDate: payDate,
      );
    } else if (customerId > 0 && amount > 0) {
      final nowIso = _nowUtcIso();
      paymentId = await db.insert('payments', {
        'customer_id': customerId,
        'invoice_id': null,
        'amount': _round2(amount),
        'tds_amount': 0.0,
        'payment_date': payDate.toIso8601String(),
        'payment_mode': 'Cheque',
        'notes': note,
        'created_at': nowIso,
        'updated_at': nowIso,
        'sync_status': 'pending',
      });
      final actor = await getActiveStaffName();
      await logAuditAction(
        action: 'PAYMENT',
        entityType: 'payment',
        entityId: paymentId,
        staffName: actor,
        summary: 'Recorded cleared Cheque #$chequeNo (Rs ${_round2(amount)})',
      );
    }

    await db.update(
      'cheque_pdc_entries',
      {
        'status': 'CLEARED',
        'payment_id': paymentId > 0 ? paymentId : null,
      },
      where: 'id = ?',
      whereArgs: [chequeId],
    );
    return paymentId;
  }

  Future<int> deleteChequePdcEntry(int id) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final count =
        await db.delete('cheque_pdc_entries', where: 'id = ?', whereArgs: [id]);
    if (count > 0) {
      await logAuditAction(
        action: 'DELETE',
        entityType: 'cheque',
        entityId: id,
        staffName: actor,
        summary: 'Deleted Cheque / PDC entry #$id',
      );
    }
    return count;
  }

  // ============================================================
  // ADVANCE TAX CHALLANS & INSTALLMENT ESTIMATOR
  // ============================================================

  Future<List<Map<String, dynamic>>> getAdvanceTaxChallans({
    int? customerId,
    String? fyLabel,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (customerId != null && customerId > 0) {
      whereParts.add('atx.customer_id = ?');
      args.add(customerId);
    }
    if (fyLabel != null &&
        fyLabel.isNotEmpty &&
        fyLabel != FinancialYear.allTime) {
      whereParts.add('atx.fy_label = ?');
      args.add(fyLabel);
    }
    final whereSql =
        whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    return await db.rawQuery('''
      SELECT atx.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS customer_name,
             c.pan AS customer_pan,
             c.mobile AS customer_mobile
      FROM advance_tax_challans atx
      LEFT JOIN customers c ON c.id = atx.customer_id
      $whereSql
      ORDER BY atx.fy_label DESC, atx.quarter ASC, atx.id DESC
    ''', args);
  }

  Future<int> saveAdvanceTaxChallan(Map<String, dynamic> challan) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(challan);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update(
        'advance_tax_challans',
        data,
        where: 'id = ?',
        whereArgs: [rawId],
      );
      await logAuditAction(
        action: 'UPDATE',
        entityType: 'advance_tax',
        entityId: rawId,
        staffName: actor,
        summary:
            'Updated Advance Tax ${data['quarter'] ?? ''} (${data['status'] ?? ''})',
      );
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('advance_tax_challans', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'advance_tax',
        entityId: id,
        staffName: actor,
        summary:
            'Added Advance Tax ${data['quarter'] ?? ''} Rs ${data['challan_amount'] ?? 0}',
      );
    }
    return id;
  }

  Future<int> deleteAdvanceTaxChallan(int id) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final count = await db.delete(
      'advance_tax_challans',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (count > 0) {
      await logAuditAction(
        action: 'DELETE',
        entityType: 'advance_tax',
        entityId: id,
        staffName: actor,
        summary: 'Deleted Advance Tax challan #$id',
      );
    }
    return count;
  }

  /// Calculates standard Indian Advance Tax quarterly cumulative targets:
  /// Jun 15 (15%), Sep 15 (45%), Dec 15 (75%), Mar 15 (100%).
  static List<Map<String, dynamic>> buildAdvanceTaxSchedule(
    double annualTaxLiability, {
    double tdsCredit = 0.0,
    double alreadyPaidCumulative = 0.0,
  }) {
    final safeTotal = (annualTaxLiability - (tdsCredit < 0 ? 0.0 : tdsCredit))
        .clamp(0.0, double.infinity);
    const specs = [
      (key: 'Q1_JUN15', label: '15 June (Q1)', cumPct: 0.15, incPct: 0.15),
      (key: 'Q2_SEP15', label: '15 September (Q2)', cumPct: 0.45, incPct: 0.30),
      (key: 'Q3_DEC15', label: '15 December (Q3)', cumPct: 0.75, incPct: 0.30),
      (key: 'Q4_MAR15', label: '15 March (Q4)', cumPct: 1.00, incPct: 0.25),
    ];
    return specs.map((s) {
      final cumTarget = _round2(safeTotal * s.cumPct);
      final netRemaining =
          _round2((cumTarget - alreadyPaidCumulative).clamp(0.0, double.infinity));
      return {
        'quarter': s.key,
        'due_label': s.label,
        'cumulative_percent': (s.cumPct * 100).round(),
        'installment_amount': _round2(safeTotal * s.incPct),
        'cumulative_target': cumTarget,
        'balance_payable': netRemaining,
      };
    }).toList();
  }

  // ============================================================
  // STAFF TASK WORKFLOW BOARD
  // ============================================================

  Future<List<Map<String, dynamic>>> getStaffTasks({
    String? statusFilter,
    String? assignedTo,
    int? customerId,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (statusFilter != null &&
        statusFilter.isNotEmpty &&
        statusFilter != 'ALL') {
      whereParts.add('UPPER(st.status) = UPPER(?)');
      args.add(statusFilter);
    }
    if (assignedTo != null &&
        assignedTo.isNotEmpty &&
        assignedTo != 'ALL') {
      whereParts.add('LOWER(TRIM(st.assigned_to)) = LOWER(?)');
      args.add(assignedTo.trim());
    }
    if (customerId != null && customerId > 0) {
      whereParts.add('st.customer_id = ?');
      args.add(customerId);
    }
    final whereSql =
        whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    return await db.rawQuery('''
      SELECT st.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Office / General') AS customer_name,
             c.mobile AS customer_mobile
      FROM staff_tasks st
      LEFT JOIN customers c ON c.id = st.customer_id
      $whereSql
      ORDER BY
        CASE UPPER(st.status)
          WHEN 'PENDING' THEN 0
          WHEN 'WORKING' THEN 1
          WHEN 'REVIEW' THEN 2
          ELSE 3
        END ASC,
        st.due_date ASC,
        st.id DESC
    ''', args);
  }

  Future<int> saveStaffTask(Map<String, dynamic> task) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(task);
    _stripJoinedAliases(data);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update(
        'staff_tasks',
        data,
        where: 'id = ?',
        whereArgs: [rawId],
      );
      await logAuditAction(
        action: 'UPDATE',
        entityType: 'staff_task',
        entityId: rawId,
        staffName: actor,
        summary:
            'Task "${data['title'] ?? rawId}" -> ${data['status'] ?? 'UPDATED'} (${data['assigned_to'] ?? ''})',
      );
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('staff_tasks', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'staff_task',
        entityId: id,
        staffName: actor,
        summary:
            'Assigned "${data['title'] ?? 'Task'}" to ${data['assigned_to'] ?? 'Staff'}',
      );
    }
    return id;
  }

  Future<int> deleteStaffTask(int id) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final count =
        await db.delete('staff_tasks', where: 'id = ?', whereArgs: [id]);
    if (count > 0) {
      await logAuditAction(
        action: 'DELETE',
        entityType: 'staff_task',
        entityId: id,
        staffName: actor,
        summary: 'Deleted staff task #$id',
      );
    }
    return count;
  }

  // ============================================================
  // BANK STATEMENT IMPORT & RECONCILIATION
  // ============================================================

  Future<List<Map<String, dynamic>>> getBankTransactions({
    String? matchStatus,
  }) async {
    final db = await database;
    final hasFilter =
        matchStatus != null && matchStatus.isNotEmpty && matchStatus != 'ALL';
    return await db.query(
      'bank_transactions',
      where: hasFilter ? 'UPPER(match_status) = UPPER(?)' : null,
      whereArgs: hasFilter ? [matchStatus] : null,
      orderBy: 'id ASC',
    );
  }

  Future<int> insertBankTransactionsBatch(
    List<Map<String, dynamic>> txns,
  ) async {
    if (txns.isEmpty) return 0;
    final db = await database;
    final nowIso = _nowUtcIso();
    int count = 0;
    await db.transaction((txn) async {
      for (final row in txns) {
        final item = Map<String, dynamic>.from(row);
        item['created_at'] ??= nowIso;
        await txn.insert('bank_transactions', item);
        count++;
      }
    });
    return count;
  }

  Future<int> updateBankTransactionMatch({
    required int id,
    required String matchStatus,
    String? matchedEntityType,
    int? matchedEntityId,
    String? matchedLabel,
  }) async {
    final db = await database;
    return await db.update(
      'bank_transactions',
      {
        'match_status': matchStatus,
        'matched_entity_type': matchedEntityType,
        'matched_entity_id': matchedEntityId,
        'matched_label': matchedLabel,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> clearBankTransactions() async {
    final db = await database;
    return await db.delete('bank_transactions');
  }

  // ============================================================
  // CLIENT GOVT PORTAL CREDENTIALS LOCKER (OBFUSCATED STORAGE)
  // ============================================================

  static const String _secretPrefix = 'enc1:';
  static const List<int> _secretKeyBytes = [
    80, 83, 84, 67, 50, 48, 50, 54, 86, 65, 85, 76, 84,
  ];

  static String protectSecret(String plain) {
    if (plain.isEmpty) return '';
    if (plain.startsWith(_secretPrefix)) return plain;
    final src = utf8.encode(plain);
    final out = Uint8List(src.length);
    for (int i = 0; i < src.length; i++) {
      out[i] = src[i] ^ _secretKeyBytes[i % _secretKeyBytes.length];
    }
    return '$_secretPrefix${base64Encode(out)}';
  }

  static String revealSecret(String stored) {
    if (stored.isEmpty) return '';
    if (!stored.startsWith(_secretPrefix)) return stored;
    try {
      final raw = base64Decode(stored.substring(_secretPrefix.length));
      final out = Uint8List(raw.length);
      for (int i = 0; i < raw.length; i++) {
        out[i] = raw[i] ^ _secretKeyBytes[i % _secretKeyBytes.length];
      }
      return utf8.decode(out);
    } catch (_) {
      return stored;
    }
  }

  Future<List<Map<String, dynamic>>> getClientCredentials({
    int? customerId,
    String? portalName,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (customerId != null && customerId > 0) {
      whereParts.add('cc.customer_id = ?');
      args.add(customerId);
    }
    if (portalName != null && portalName.isNotEmpty && portalName != 'ALL') {
      whereParts.add('UPPER(cc.portal_name) = UPPER(?)');
      args.add(portalName);
    }
    final whereSql =
        whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    return await db.rawQuery('''
      SELECT cc.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS customer_name,
             c.pan AS customer_pan,
             c.gstin AS customer_gstin
      FROM client_credentials cc
      LEFT JOIN customers c ON c.id = cc.customer_id
      $whereSql
      ORDER BY customer_name ASC, cc.portal_name ASC
    ''', args);
  }

  Future<int> saveClientCredential(Map<String, dynamic> cred) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(cred);
    final rawId = (data.remove('id') as num?)?.toInt();
    if (data.containsKey('password_secret')) {
      data['password_secret'] =
          protectSecret((data['password_secret'] ?? '').toString());
    }

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('client_credentials', data, where: 'id = ?', whereArgs: [rawId]);
      await logAuditAction(
        action: 'UPDATE',
        entityType: 'credential',
        entityId: rawId,
        staffName: actor,
        summary: 'Updated ${data['portal_name'] ?? 'Portal'} credentials',
      );
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('client_credentials', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'credential',
        entityId: id,
        staffName: actor,
        summary: 'Saved ${data['portal_name'] ?? 'Portal'} login (${data['login_id'] ?? ''})',
      );
    }
    return id;
  }

  Future<int> deleteClientCredential(int id) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final count =
        await db.delete('client_credentials', where: 'id = ?', whereArgs: [id]);
    if (count > 0) {
      await logAuditAction(
        action: 'DELETE',
        entityType: 'credential',
        entityId: id,
        staffName: actor,
        summary: 'Deleted portal credential #$id',
      );
    }
    return count;
  }

  // ============================================================
  // TAX NOTICE & SCRUTINY TRACKER
  // ============================================================

  Future<List<Map<String, dynamic>>> getTaxNotices({
    int? customerId,
    String? statusFilter,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (customerId != null && customerId > 0) {
      whereParts.add('tn.customer_id = ?');
      args.add(customerId);
    }
    if (statusFilter != null &&
        statusFilter.isNotEmpty &&
        statusFilter != 'ALL') {
      whereParts.add('UPPER(tn.status) = UPPER(?)');
      args.add(statusFilter);
    }
    final whereSql =
        whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    return await db.rawQuery('''
      SELECT tn.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS customer_name,
             c.mobile AS customer_mobile,
             c.pan AS customer_pan,
             c.gstin AS customer_gstin
      FROM tax_notices tn
      LEFT JOIN customers c ON c.id = tn.customer_id
      $whereSql
      ORDER BY
        CASE UPPER(tn.status)
          WHEN 'RECEIVED' THEN 0
          WHEN 'DRAFTING' THEN 1
          WHEN 'REPLIED' THEN 2
          ELSE 3
        END ASC,
        tn.due_date ASC,
        tn.id DESC
    ''', args);
  }

  Future<int> saveTaxNotice(Map<String, dynamic> notice) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(notice);
    _stripJoinedAliases(data);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('tax_notices', data, where: 'id = ?', whereArgs: [rawId]);
      await logAuditAction(
        action: 'UPDATE',
        entityType: 'tax_notice',
        entityId: rawId,
        staffName: actor,
        summary: 'Updated ${data['authority'] ?? 'Tax'} Notice (${data['status'] ?? ''})',
      );
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('tax_notices', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'tax_notice',
        entityId: id,
        staffName: actor,
        summary: 'Logged ${data['authority'] ?? 'Tax'} notice ${data['section_code'] ?? ''}',
      );
    }
    return id;
  }

  Future<int> deleteTaxNotice(int id) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final count =
        await db.delete('tax_notices', where: 'id = ?', whereArgs: [id]);
    if (count > 0) {
      await logAuditAction(
        action: 'DELETE',
        entityType: 'tax_notice',
        entityId: id,
        staffName: actor,
        summary: 'Deleted tax notice #$id',
      );
    }
    return count;
  }

  // ============================================================
  // PURCHASE BILLS, DEBIT NOTES & RCM
  // ============================================================

  Future<List<Map<String, dynamic>>> getPurchaseBills({
    String? fyLabel,
    String? statusFilter,
  }) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT pb.*,
             COALESCE(NULLIF(pb.vendor_name, ''), NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Vendor') AS display_vendor
      FROM purchase_bills pb
      LEFT JOIN customers c ON c.id = pb.customer_id
      ORDER BY pb.bill_date DESC, pb.id DESC
    ''');
    return rows.where((r) {
      if (fyLabel != null &&
          fyLabel.isNotEmpty &&
          fyLabel != FinancialYear.allTime &&
          !FinancialYear.matches(r['bill_date'], fyLabel)) {
        return false;
      }
      if (statusFilter != null &&
          statusFilter.isNotEmpty &&
          statusFilter != 'ALL' &&
          (r['payment_status'] ?? 'PENDING').toString().toUpperCase() !=
              statusFilter.toUpperCase()) {
        return false;
      }
      return true;
    }).toList();
  }

  Future<int> savePurchaseBill(Map<String, dynamic> bill) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(bill);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('purchase_bills', data, where: 'id = ?', whereArgs: [rawId]);
      await logAuditAction(
        action: 'UPDATE',
        entityType: 'purchase_bill',
        entityId: rawId,
        staffName: actor,
        summary: 'Updated ${data['doc_type'] ?? 'Purchase'} #${data['bill_number'] ?? rawId}',
      );
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('purchase_bills', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'purchase_bill',
        entityId: id,
        staffName: actor,
        summary:
            'Added ${data['doc_type'] ?? 'Purchase'} #${data['bill_number'] ?? ''} Rs ${data['total'] ?? 0}',
      );
    }
    return id;
  }

  Future<int> deletePurchaseBill(int id) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final count =
        await db.delete('purchase_bills', where: 'id = ?', whereArgs: [id]);
    if (count > 0) {
      await logAuditAction(
        action: 'DELETE',
        entityType: 'purchase_bill',
        entityId: id,
        staffName: actor,
        summary: 'Deleted purchase bill #$id',
      );
    }
    return count;
  }

  // ============================================================
  // FIXED ASSETS & INCOME TAX DEPRECIATION SCHEDULE
  // ============================================================

  static Map<String, double> computeAssetDepreciation(
    Map<String, dynamic> asset,
  ) {
    final opening = ((asset['opening_wdv'] as num?)?.toDouble() ?? 0.0)
        .clamp(0.0, double.infinity);
    final addMore = ((asset['additions_more_180'] as num?)?.toDouble() ?? 0.0)
        .clamp(0.0, double.infinity);
    final addLess = ((asset['additions_less_180'] as num?)?.toDouble() ?? 0.0)
        .clamp(0.0, double.infinity);
    final deletions = ((asset['deletions'] as num?)?.toDouble() ?? 0.0)
        .clamp(0.0, double.infinity);
    final ratePct = ((asset['rate_percent'] as num?)?.toDouble() ?? 0.0)
        .clamp(0.0, 100.0);

    final grossBeforeDel = opening + addMore + addLess;
    final netBlock = _round2((grossBeforeDel - deletions).clamp(0.0, double.infinity));

    // Income Tax Act Sec 32 block WDV reduction order:
    // Deletions reduce full-rate pool first; overflow reduces half-rate additions.
    double fullPool = opening + addMore;
    double halfPool = addLess;
    double remDel = deletions;
    if (remDel <= fullPool) {
      fullPool -= remDel;
      remDel = 0;
    } else {
      remDel -= fullPool;
      fullPool = 0;
      halfPool = (halfPool - remDel).clamp(0.0, double.infinity);
    }

    final depFull = _round2(fullPool * (ratePct / 100.0));
    final depHalf = _round2(halfPool * (ratePct / 100.0) * 0.5);
    final totalDep = _round2((depFull + depHalf).clamp(0.0, netBlock));
    final closingWdv = _round2((netBlock - totalDep).clamp(0.0, double.infinity));

    return {
      'openingWdv': _round2(opening),
      'totalAdditions': _round2(addMore + addLess),
      'deletions': _round2(deletions),
      'netBlock': netBlock,
      'depreciation': totalDep,
      'closingWdv': closingWdv,
    };
  }

  Future<List<Map<String, dynamic>>> getFixedAssets({
    int? customerId,
    String? fyLabel,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (customerId != null && customerId > 0) {
      whereParts.add('fa.customer_id = ?');
      args.add(customerId);
    }
    if (fyLabel != null &&
        fyLabel.isNotEmpty &&
        fyLabel != FinancialYear.allTime) {
      whereParts.add('fa.fy_label = ?');
      args.add(fyLabel);
    }
    final whereSql =
        whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    return await db.rawQuery('''
      SELECT fa.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Office / Own Asset') AS customer_name
      FROM fixed_assets fa
      LEFT JOIN customers c ON c.id = fa.customer_id
      $whereSql
      ORDER BY fa.asset_block ASC, fa.asset_name ASC, fa.id DESC
    ''', args);
  }

  Future<int> saveFixedAsset(Map<String, dynamic> asset) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(asset);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('fixed_assets', data, where: 'id = ?', whereArgs: [rawId]);
      await logAuditAction(
        action: 'UPDATE',
        entityType: 'fixed_asset',
        entityId: rawId,
        staffName: actor,
        summary: 'Updated fixed asset "${data['asset_name'] ?? rawId}"',
      );
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('fixed_assets', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'fixed_asset',
        entityId: id,
        staffName: actor,
        summary: 'Added fixed asset "${data['asset_name'] ?? ''}"',
      );
    }
    return id;
  }

  Future<int> deleteFixedAsset(int id) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final count =
        await db.delete('fixed_assets', where: 'id = ?', whereArgs: [id]);
    if (count > 0) {
      await logAuditAction(
        action: 'DELETE',
        entityType: 'fixed_asset',
        entityId: id,
        staffName: actor,
        summary: 'Deleted fixed asset #$id',
      );
    }
    return count;
  }

  // ============================================================
  // CONTRA TRANSFERS (CASH <-> BANK)
  // ============================================================

  Future<List<Map<String, dynamic>>> getContraTransfers({
    String? fyLabel,
  }) async {
    final db = await database;
    final rows = await db.query(
      'contra_transfers',
      orderBy: 'transfer_date DESC, id DESC',
    );
    return rows.where((r) {
      if (fyLabel != null &&
          fyLabel.isNotEmpty &&
          fyLabel != FinancialYear.allTime &&
          !FinancialYear.matches(r['transfer_date'], fyLabel)) {
        return false;
      }
      return true;
    }).toList();
  }

  Future<int> saveContraTransfer(Map<String, dynamic> ct) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(ct);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('contra_transfers', data, where: 'id = ?', whereArgs: [rawId]);
      await logAuditAction(
        action: 'UPDATE',
        entityType: 'contra',
        entityId: rawId,
        staffName: actor,
        summary: 'Updated Contra ${data['from_account']} -> ${data['to_account']}',
      );
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('contra_transfers', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'contra',
        entityId: id,
        staffName: actor,
        summary:
            'Contra Transfer ${data['from_account']} -> ${data['to_account']} Rs ${data['amount']}',
      );
    }
    return id;
  }

  Future<int> deleteContraTransfer(int id) async {
    final db = await database;
    return await db.delete('contra_transfers', where: 'id = ?', whereArgs: [id]);
  }

  // ============================================================
  // STAFF TIME-TRACKER & 1-TAP BILLABLE INVOICING
  // ============================================================

  Future<List<Map<String, dynamic>>> getTimeLogs({
    int? customerId,
    bool? isBilled,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (customerId != null && customerId > 0) {
      whereParts.add('tl.customer_id = ?');
      args.add(customerId);
    }
    if (isBilled != null) {
      whereParts.add('COALESCE(tl.is_billed, 0) = ?');
      args.add(isBilled ? 1 : 0);
    }
    final whereSql =
        whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    return await db.rawQuery('''
      SELECT tl.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS customer_name,
             c.mobile AS customer_mobile,
             i.invoice_number
      FROM time_logs tl
      LEFT JOIN customers c ON c.id = tl.customer_id
      LEFT JOIN invoices i ON i.id = tl.invoice_id
      $whereSql
      ORDER BY tl.work_date DESC, tl.id DESC
    ''', args);
  }

  Future<int> saveTimeLog(Map<String, dynamic> log) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(log);
    final rawId = (data.remove('id') as num?)?.toInt();
    data['staff_name'] ??= actor;

    final mins = (data['duration_minutes'] as num?)?.toInt() ?? 0;
    final rate = (data['hourly_rate'] as num?)?.toDouble() ?? 0.0;
    final explicitBill = (data['billable_amount'] as num?)?.toDouble();
    if (explicitBill == null || explicitBill <= 0) {
      data['billable_amount'] = _round2((mins / 60.0) * rate);
    }

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('time_logs', data, where: 'id = ?', whereArgs: [rawId]);
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('time_logs', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'time_log',
        entityId: id,
        staffName: actor,
        summary:
            'Logged ${mins}m "${data['task_title'] ?? ''}" (Rs ${data['billable_amount'] ?? 0})',
      );
    }
    return id;
  }

  Future<int> deleteTimeLog(int id) async {
    final db = await database;
    return await db.delete('time_logs', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> convertUnbilledTimeLogsToInvoice({
    required int customerId,
    required List<int> timeLogIds,
    double gstPercent = 18.0,
  }) async {
    if (timeLogIds.isEmpty) {
      throw ArgumentError('Select at least one unbilled time log.');
    }
    final db = await database;
    final placeholders = List.filled(timeLogIds.length, '?').join(', ');
    final logs = await db.query(
      'time_logs',
      where:
          'customer_id = ? AND COALESCE(is_billed, 0) = 0 AND id IN ($placeholders)',
      whereArgs: [customerId, ...timeLogIds],
    );
    if (logs.isEmpty) {
      throw StateError('No unbilled time logs found for the selected client.');
    }

    String gstType = 'LOCAL';
    try {
      final cust = await getCustomerById(customerId);
      final custGstin = (cust?['gstin'] ?? '').toString().trim().toUpperCase();
      if (custGstin.length >= 2 && RegExp(r'^\d{2}$').hasMatch(custGstin.substring(0, 2))) {
        final prefs = await SharedPreferences.getInstance();
        final bizGstin = (prefs.getString('business_gstin') ?? '').trim().toUpperCase();
        if (bizGstin.length >= 2 && RegExp(r'^\d{2}$').hasMatch(bizGstin.substring(0, 2))) {
          gstType = custGstin.substring(0, 2) == bizGstin.substring(0, 2)
              ? 'LOCAL'
              : 'INTERSTATE';
        }
      }
    } catch (_) {}
    if (gstPercent <= 0) gstType = 'WITHOUT_GST';

    final isNoGst = gstPercent <= 0;
    final isInter = gstType == 'INTERSTATE';
    double subtotal = 0, cgst = 0, sgst = 0, igst = 0;
    final items = <Map<String, dynamic>>[];

    for (final tl in logs) {
      final mins = (tl['duration_minutes'] as num?)?.toInt() ?? 0;
      final hrs = mins / 60.0;
      final amt = _round2((tl['billable_amount'] as num?)?.toDouble() ?? 0.0);
      final gstAmt = isNoGst ? 0.0 : _round2(amt * (gstPercent / 100.0));
      final c = (!isNoGst && !isInter) ? _round2(gstAmt / 2.0) : 0.0;
      final s = (!isNoGst && !isInter) ? _round2(gstAmt - c) : 0.0;
      final ig = (!isNoGst && isInter) ? gstAmt : 0.0;
      subtotal = _round2(subtotal + amt);
      cgst = _round2(cgst + c);
      sgst = _round2(sgst + s);
      igst = _round2(igst + ig);

      items.add({
        'service': '${tl['task_title']} (${hrs.toStringAsFixed(2)} hrs)',
        'description':
            'Time Log (${tl['work_date']}) • ${tl['staff_name'] ?? ''}',
        'sac_code': '998233',
        'quantity': 1.0,
        'rate': amt,
        'gst_percent': isNoGst ? 0.0 : gstPercent,
        'gst_type': gstType,
        'subtotal': amt,
        'cgst': c,
        'sgst': s,
        'igst': ig,
        'gst_amount': gstAmt,
        'total': _round2(amt + gstAmt),
      });
    }

    final totalGst = _round2(cgst + sgst + igst);
    final grandTotal = _round2(subtotal + totalGst);
    final invNo = await getNextInvoiceNumber();
    final today = DateTime.now();

    final invId = await insertInvoiceWithItems(
      invoice: {
        'invoice_number': invNo,
        'invoice_date': today.toIso8601String().split('T').first,
        'due_date':
            today.add(const Duration(days: 15)).toIso8601String().split('T').first,
        'customer_id': customerId,
        'service': items.length == 1
            ? items.first['service']
            : 'Professional Consultancy (${items.length} Time Entries)',
        'quantity': 1.0,
        'rate': subtotal,
        'gst_percent': isNoGst ? 0.0 : gstPercent,
        'gst_type': gstType,
        'subtotal': subtotal,
        'cgst': cgst,
        'sgst': sgst,
        'igst': igst,
        'gst_amount': totalGst,
        'total': grandTotal,
        'payment_status': 'PENDING',
        'paid_amount': 0.0,
        'doc_type': 'INVOICE',
      },
      items: items,
    );

    if (invId > 0) {
      await db.update(
        'time_logs',
        {'is_billed': 1, 'invoice_id': invId},
        where: 'id IN ($placeholders)',
        whereArgs: timeLogIds,
      );
    }
    return invId;
  }

  // ============================================================
  // QUARTERLY TDS RETURN WORKBENCH (24Q / 26Q / 27Q)
  // ============================================================

  Future<List<Map<String, dynamic>>> getTdsReturns({
    int? customerId,
    String? fyLabel,
    String? formType,
    String? quarter,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (customerId != null && customerId > 0) {
      whereParts.add('tr.customer_id = ?');
      args.add(customerId);
    }
    if (fyLabel != null &&
        fyLabel.isNotEmpty &&
        fyLabel != FinancialYear.allTime) {
      whereParts.add('tr.fy_label = ?');
      args.add(fyLabel);
    }
    if (formType != null && formType.isNotEmpty && formType != 'ALL') {
      whereParts.add('UPPER(tr.form_type) = UPPER(?)');
      args.add(formType);
    }
    if (quarter != null && quarter.isNotEmpty && quarter != 'ALL') {
      whereParts.add('UPPER(tr.quarter) = UPPER(?)');
      args.add(quarter);
    }
    final whereSql =
        whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    return await db.rawQuery('''
      SELECT tr.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS customer_name,
             c.pan AS customer_pan
      FROM tds_returns tr
      LEFT JOIN customers c ON c.id = tr.customer_id
      $whereSql
      ORDER BY tr.fy_label DESC, tr.quarter ASC, tr.id DESC
    ''', args);
  }

  Future<int> saveTdsReturn(Map<String, dynamic> entry) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(entry);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('tds_returns', data, where: 'id = ?', whereArgs: [rawId]);
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('tds_returns', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'tds_return',
        entityId: id,
        staffName: actor,
        summary:
            'Added ${data['form_type'] ?? '26Q'} ${data['quarter'] ?? 'Q1'} TDS entry Rs ${data['tds_deducted'] ?? 0}',
      );
    }
    return id;
  }

  Future<int> deleteTdsReturn(int id) async {
    final db = await database;
    return await db.delete('tds_returns', where: 'id = ?', whereArgs: [id]);
  }

  // ============================================================
  // AUDIT / ITR / GST ONBOARDING DOCUMENT CHECKLISTS
  // ============================================================

  Future<List<Map<String, dynamic>>> getAuditChecklists({
    int? customerId,
    String? fyLabel,
    String? engagementType,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (customerId != null && customerId > 0) {
      whereParts.add('ac.customer_id = ?');
      args.add(customerId);
    }
    if (fyLabel != null &&
        fyLabel.isNotEmpty &&
        fyLabel != FinancialYear.allTime) {
      whereParts.add('ac.fy_label = ?');
      args.add(fyLabel);
    }
    if (engagementType != null &&
        engagementType.isNotEmpty &&
        engagementType != 'ALL') {
      whereParts.add('UPPER(ac.engagement_type) = UPPER(?)');
      args.add(engagementType);
    }
    final whereSql =
        whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    return await db.rawQuery('''
      SELECT ac.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS customer_name,
             c.mobile AS customer_mobile
      FROM audit_checklists ac
      LEFT JOIN customers c ON c.id = ac.customer_id
      $whereSql
      ORDER BY ac.id ASC
    ''', args);
  }

  Future<int> saveAuditChecklistItem(Map<String, dynamic> item) async {
    final db = await database;
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(item);
    _stripJoinedAliases(data);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('audit_checklists', data, where: 'id = ?', whereArgs: [rawId]);
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    return await db.insert('audit_checklists', data);
  }

  Future<int> deleteAuditChecklistItem(int id) async {
    final db = await database;
    return await db.delete('audit_checklists', where: 'id = ?', whereArgs: [id]);
  }

  // ============================================================
  // GSTR-9 ANNUAL SUMMARY (APRIL TO MARCH 12-MONTH MATRIX)
  // ============================================================

  Future<List<Map<String, dynamic>>> getGstr9AnnualSummary(
    String fyLabel,
  ) async {
    final targetFy =
        (fyLabel == FinancialYear.allTime) ? FinancialYear.current : fyLabel;
    final range = FinancialYear.getRange(targetFy);
    final int startYear = range?.start.year ?? DateTime.now().year;

    final invoices = await getInvoices();
    final expenses = await getExpenses(fyLabel: targetFy);
    final purchases = await getPurchaseBills(fyLabel: targetFy);

    const mShort = [
      'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep',
      'Oct', 'Nov', 'Dec', 'Jan', 'Feb', 'Mar',
    ];
    final months = List<Map<String, dynamic>>.generate(12, (idx) {
      final calMonth = ((3 + idx) % 12) + 1;
      final calYear = calMonth >= 4 ? startYear : startYear + 1;
      return {
        'label': '${mShort[idx]} $calYear',
        'year': calYear,
        'month': calMonth,
        'outTaxable': 0.0,
        'outTax': 0.0,
        'creditNotes': 0.0,
        'itcClaimed': 0.0,
        'rcmLiability': 0.0,
      };
    });

    int indexForDate(dynamic rawDate) {
      final dt = FinancialYear.parseDate(rawDate);
      if (dt == null) return -1;
      for (int i = 0; i < 12; i++) {
        if (months[i]['year'] == dt.year && months[i]['month'] == dt.month) {
          return i;
        }
      }
      return -1;
    }

    for (final inv in invoices) {
      final idx = indexForDate(inv['invoice_date']);
      if (idx < 0) continue;
      final dt = (inv['doc_type'] ?? 'INVOICE').toString().trim().toUpperCase();
      final sub = (((inv['subtotal'] as num?)?.toDouble() ?? 0.0) -
              ((inv['discount_amount'] as num?)?.toDouble() ?? 0.0))
          .clamp(0.0, double.infinity);
      final tax = (inv['gst_amount'] as num?)?.toDouble() ?? 0.0;
      final tot = (inv['total'] as num?)?.toDouble() ?? 0.0;
      if (dt == 'CREDIT_NOTE') {
        months[idx]['creditNotes'] =
            (months[idx]['creditNotes'] as double) + tot;
        months[idx]['outTaxable'] =
            (months[idx]['outTaxable'] as double) - sub;
        months[idx]['outTax'] = (months[idx]['outTax'] as double) - tax;
      } else if (dt.isEmpty || dt == 'INVOICE') {
        months[idx]['outTaxable'] =
            (months[idx]['outTaxable'] as double) + sub;
        months[idx]['outTax'] = (months[idx]['outTax'] as double) + tax;
      }
    }

    for (final e in expenses) {
      final idx = indexForDate(e['expense_date']);
      if (idx < 0) continue;
      final gst = (e['gst_amount'] as num?)?.toDouble() ?? 0.0;
      if (gst > 0) {
        months[idx]['itcClaimed'] =
            (months[idx]['itcClaimed'] as double) + gst;
      }
    }

    for (final pb in purchases) {
      final idx = indexForDate(pb['bill_date']);
      if (idx < 0) continue;
      final dt = (pb['doc_type'] ?? 'PURCHASE').toString().toUpperCase();
      final sign = dt == 'DEBIT_NOTE' ? -1.0 : 1.0;
      final gst = (pb['gst_amount'] as num?)?.toDouble() ?? 0.0;
      final isRcm = ((pb['is_rcm'] as num?)?.toInt() ?? 0) == 1;
      final itcOk = ((pb['itc_eligible'] as num?)?.toInt() ?? 1) == 1;
      if (itcOk && gst > 0) {
        months[idx]['itcClaimed'] =
            (months[idx]['itcClaimed'] as double) + sign * gst;
      }
      if (isRcm && gst > 0) {
        months[idx]['rcmLiability'] =
            (months[idx]['rcmLiability'] as double) + sign * gst;
      }
    }

    // Clamp & round once per month after summing invoices and credit/debit notes
    for (final m in months) {
      m['creditNotes'] =
          _round2(((m['creditNotes'] as double)).clamp(0.0, double.infinity));
      m['outTaxable'] =
          _round2(((m['outTaxable'] as double)).clamp(0.0, double.infinity));
      m['outTax'] =
          _round2(((m['outTax'] as double)).clamp(0.0, double.infinity));
      m['itcClaimed'] =
          _round2(((m['itcClaimed'] as double)).clamp(0.0, double.infinity));
      m['rcmLiability'] =
          _round2(((m['rcmLiability'] as double)).clamp(0.0, double.infinity));
    }

    return months;
  }

  // ============================================================
  // DAILY OFFICE PRACTICE DIGEST SNAPSHOT
  // ============================================================

  Future<Map<String, dynamic>> getPracticeDigestSnapshot() async {
    final todayStr = DateTime.now().toIso8601String().split('T').first;
    final todaySales = await getTodaySales();
    final todayCollected = await getTodayCollected();
    final allExpenses = await getExpenses();
    double todayExpenses = 0.0;
    for (final e in allExpenses) {
      final dt = FinancialYear.parseDate(e['expense_date']);
      if (dt != null && dt.toIso8601String().split('T').first == todayStr) {
        todayExpenses += (e['amount'] as num?)?.toDouble() ?? 0.0;
      }
    }
    final overdue = await getOverdueInvoices(limit: 200);
    final tasks = await getStaffTasks();
    final openTasks = tasks.where((t) => t['status'] != 'FILED').length;
    final notices = await getTaxNotices();
    final openNotices = notices
        .where((n) => n['status'] != 'CLOSED' && n['status'] != 'REPLIED')
        .length;
    final expiringDsc = await getExpiringDscCustomers(daysThreshold: 30);
    final unbilledTime = await getTimeLogs(isBilled: false);
    final unbilledMins = unbilledTime.fold<int>(
      0,
      (s, t) => s + ((t['duration_minutes'] as num?)?.toInt() ?? 0),
    );
    final pendingMsme = (await getPurchaseBills(statusFilter: 'PENDING'))
        .where((pb) {
          if (((pb['is_msme'] as num?)?.toInt() ?? 0) != 1) return false;
          final bdt = FinancialYear.parseDate(pb['bill_date']);
          if (bdt == null) return false;
          return DateTime.now().difference(bdt).inDays >= 35;
        })
        .length;
    final expLicenses = await getExpiringClientLicenses(daysThreshold: 60);
    final openJobs = (await getServiceJobs())
        .where((j) =>
            j['status'] != 'APPROVED' && j['status'] != 'CANCELLED')
        .length;
    final openLeads = (await getClientEnquiries())
        .where((e) => e['status'] != 'WON' && e['status'] != 'LOST')
        .length;
    final docsInOffice =
        (await getPhysicalDocuments(statusFilter: 'IN_OFFICE')).length;

    return {
      'date': todayStr,
      'todaySales': _round2(todaySales),
      'todayCollected': _round2(todayCollected),
      'todayExpenses': _round2(todayExpenses),
      'overdueCount': overdue.length,
      'openTasksCount': openTasks,
      'openNoticesCount': openNotices,
      'expiringDscCount': expiringDsc.length,
      'unbilledMinutes': unbilledMins,
      'msme43bAlertCount': pendingMsme,
      'expiringLicensesCount': expLicenses.length,
      'openServiceJobsCount': openJobs,
      'pendingEnquiriesCount': openLeads,
      'docsInOfficeCount': docsInOffice,
    };
  }

  // ============================================================
  // WALK-IN SERVICE & REGISTRATION JOB TRACKER
  // ============================================================

  Future<List<Map<String, dynamic>>> getServiceJobs({
    int? customerId,
    String? statusFilter,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (customerId != null && customerId > 0) {
      whereParts.add('sj.customer_id = ?');
      args.add(customerId);
    }
    if (statusFilter != null &&
        statusFilter.isNotEmpty &&
        statusFilter != 'ALL') {
      whereParts.add('UPPER(sj.status) = UPPER(?)');
      args.add(statusFilter);
    }
    final whereSql =
        whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    return await db.rawQuery('''
      SELECT sj.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), sj.client_name, 'Client') AS display_client,
             COALESCE(NULLIF(c.mobile, ''), sj.client_mobile, '') AS display_mobile
      FROM service_jobs sj
      LEFT JOIN customers c ON c.id = sj.customer_id
      $whereSql
      ORDER BY CASE sj.status
        WHEN 'CLARIFICATION' THEN 0
        WHEN 'DOCS_PENDING' THEN 1
        WHEN 'APPLIED' THEN 2
        WHEN 'ARN_GENERATED' THEN 3
        ELSE 4
      END ASC, sj.id DESC
    ''', args);
  }

  Future<int> saveServiceJob(Map<String, dynamic> job) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(job);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('service_jobs', data, where: 'id = ?', whereArgs: [rawId]);
      await logAuditAction(
        action: 'UPDATE',
        entityType: 'service_job',
        entityId: rawId,
        staffName: actor,
        summary: 'Updated job "${data['job_title'] ?? ''}" -> ${data['status'] ?? ''}',
      );
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    data['assigned_staff'] ??= actor;
    final id = await db.insert('service_jobs', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'service_job',
        entityId: id,
        staffName: actor,
        summary: 'Created Service Job "${data['job_title'] ?? ''}"',
      );
    }
    return id;
  }

  Future<int> deleteServiceJob(int id) async {
    final db = await database;
    return await db.delete('service_jobs', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> convertServiceJobToInvoice({
    required int jobId,
    double gstPercent = 18.0,
  }) async {
    final db = await database;
    final jobs = await db.query(
      'service_jobs',
      where: 'id = ?',
      whereArgs: [jobId],
      limit: 1,
    );
    if (jobs.isEmpty) {
      throw StateError('Service job #$jobId not found.');
    }
    final job = jobs.first;
    int custId = (job['customer_id'] as num?)?.toInt() ?? 0;
    if (custId <= 0) {
      final cname = (job['client_name'] ?? '').toString().trim();
      final cmob = (job['client_mobile'] ?? '').toString().trim();
      custId = await insertCustomer({
        'name': cname.isEmpty ? 'Walk-in Client' : cname,
        'mobile': cmob.isEmpty ? '9999999999' : cmob,
      });
    }

    final fee = _round2((job['fee_quoted'] as num?)?.toDouble() ?? 0.0);
    final govtFee = _round2((job['govt_fee'] as num?)?.toDouble() ?? 0.0);
    String gstType = gstPercent <= 0 ? 'WITHOUT_GST' : 'LOCAL';
    try {
      final cust = await getCustomerById(custId);
      final custGstin = (cust?['gstin'] ?? '').toString().trim().toUpperCase();
      if (custGstin.length >= 2 && RegExp(r'^\d{2}$').hasMatch(custGstin.substring(0, 2))) {
        final prefs = await SharedPreferences.getInstance();
        final bizGstin = (prefs.getString('business_gstin') ?? '').trim().toUpperCase();
        if (bizGstin.length >= 2 && RegExp(r'^\d{2}$').hasMatch(bizGstin.substring(0, 2))) {
          gstType = custGstin.substring(0, 2) == bizGstin.substring(0, 2)
              ? 'LOCAL'
              : 'INTERSTATE';
        }
      }
    } catch (_) {}

    final isNoGst = gstPercent <= 0 || fee <= 0;
    final isInter = gstType == 'INTERSTATE';
    final gstAmt = isNoGst ? 0.0 : _round2(fee * (gstPercent / 100.0));
    final cgst = (!isNoGst && !isInter) ? _round2(gstAmt / 2.0) : 0.0;
    final sgst = (!isNoGst && !isInter) ? _round2(gstAmt - cgst) : 0.0;
    final igst = (!isNoGst && isInter) ? gstAmt : 0.0;
    final grandTotal = _round2(fee + gstAmt + govtFee);
    final invNo = await getNextInvoiceNumber();
    final today = DateTime.now();
    final todayStr = today.toIso8601String().split('T').first;
    final dueStr = today.add(const Duration(days: 7)).toIso8601String().split('T').first;
    final title = (job['job_title'] ?? 'Tax Registration / Filing').toString();

    final invId = await insertInvoiceWithItems(
      invoice: {
        'invoice_number': invNo,
        'invoice_date': todayStr,
        'due_date': dueStr,
        'customer_id': custId,
        'service': title,
        'quantity': 1.0,
        'rate': fee,
        'gst_percent': isNoGst ? 0.0 : gstPercent,
        'gst_type': gstType,
        'subtotal': fee,
        'cgst': cgst,
        'sgst': sgst,
        'igst': igst,
        'gst_amount': gstAmt,
        'govt_fee_reimbursement': govtFee,
        'total': grandTotal,
        'payment_status': 'PENDING',
        'paid_amount': 0.0,
        'doc_type': 'INVOICE',
        'notes': (job['arn_reference'] ?? '').toString().isNotEmpty
            ? 'ARN/Ack: ${job['arn_reference']}'
            : null,
      },
      items: [
        {
          'service': title,
          'description': 'Consultancy Service (${job['job_type'] ?? ''})',
          'sac_code': '998233',
          'quantity': 1.0,
          'rate': fee,
          'gst_percent': isNoGst ? 0.0 : gstPercent,
          'gst_type': gstType,
          'subtotal': fee,
          'cgst': cgst,
          'sgst': sgst,
          'igst': igst,
          'gst_amount': gstAmt,
          'total': _round2(fee + gstAmt),
        },
      ],
    );

    if (invId > 0) {
      await db.update(
        'service_jobs',
        {
          'customer_id': custId,
          'invoice_id': invId,
          'status': 'APPROVED',
          'completed_date': todayStr,
        },
        where: 'id = ?',
        whereArgs: [jobId],
      );
    }
    return invId;
  }

  // ============================================================
  // CLIENT ENQUIRIES & LEAD FOLLOW-UP CRM
  // ============================================================

  Future<List<Map<String, dynamic>>> getClientEnquiries({
    String? statusFilter,
  }) async {
    final db = await database;
    final hasFilter =
        statusFilter != null && statusFilter.isNotEmpty && statusFilter != 'ALL';
    return await db.query(
      'client_enquiries',
      where: hasFilter ? 'UPPER(status) = UPPER(?)' : null,
      whereArgs: hasFilter ? [statusFilter] : null,
      orderBy: "CASE WHEN status IN ('NEW','QUOTED','FOLLOW_UP') THEN 0 ELSE 1 END ASC, id DESC",
    );
  }

  Future<int> saveClientEnquiry(Map<String, dynamic> enq) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(enq);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('client_enquiries', data, where: 'id = ?', whereArgs: [rawId]);
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('client_enquiries', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'enquiry',
        entityId: id,
        staffName: actor,
        summary: 'New Lead: "${data['prospect_name'] ?? ''}" (${data['service_needed'] ?? ''})',
      );
    }
    return id;
  }

  Future<int> deleteClientEnquiry(int id) async {
    final db = await database;
    return await db.delete('client_enquiries', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> convertEnquiryToCustomer(int enquiryId) async {
    final db = await database;
    final rows = await db.query(
      'client_enquiries',
      where: 'id = ?',
      whereArgs: [enquiryId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('Enquiry #$enquiryId not found.');
    }
    final enq = rows.first;
    final existingCustId = (enq['converted_customer_id'] as num?)?.toInt();
    if (existingCustId != null && existingCustId > 0) {
      return existingCustId;
    }
    final custId = await insertCustomer({
      'name': (enq['prospect_name'] ?? 'New Client').toString().trim(),
      'business_name': (enq['business_name'] ?? '').toString().trim(),
      'mobile': (enq['mobile'] ?? '').toString().trim(),
      'email': (enq['email'] ?? '').toString().trim(),
      'gst_scheme': 'REGULAR_MONTHLY',
    });
    if (custId > 0) {
      await db.update(
        'client_enquiries',
        {'status': 'WON', 'converted_customer_id': custId},
        where: 'id = ?',
        whereArgs: [enquiryId],
      );
    }
    return custId;
  }

  // ============================================================
  // CLIENT LICENSES & RENEWALS TRACKER
  // ============================================================

  Future<List<Map<String, dynamic>>> getClientLicenses({
    int? customerId,
    String? statusFilter,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (customerId != null && customerId > 0) {
      whereParts.add('cl.customer_id = ?');
      args.add(customerId);
    }
    if (statusFilter != null &&
        statusFilter.isNotEmpty &&
        statusFilter != 'ALL') {
      whereParts.add('UPPER(cl.status) = UPPER(?)');
      args.add(statusFilter);
    }
    final whereSql =
        whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    return await db.rawQuery('''
      SELECT cl.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS customer_name,
             c.mobile AS customer_mobile
      FROM client_licenses cl
      LEFT JOIN customers c ON c.id = cl.customer_id
      $whereSql
      ORDER BY cl.expiry_date ASC, cl.id DESC
    ''', args);
  }

  Future<int> saveClientLicense(Map<String, dynamic> lic) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(lic);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('client_licenses', data, where: 'id = ?', whereArgs: [rawId]);
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('client_licenses', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'license',
        entityId: id,
        staffName: actor,
        summary: 'Saved ${data['license_type'] ?? 'License'} (Exp: ${data['expiry_date'] ?? ''})',
      );
    }
    return id;
  }

  Future<int> deleteClientLicense(int id) async {
    final db = await database;
    return await db.delete('client_licenses', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> getExpiringClientLicenses({
    int daysThreshold = 60,
  }) async {
    final all = await getClientLicenses();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final list = <Map<String, dynamic>>[];
    for (final l in all) {
      if ((l['status'] ?? '').toString().toUpperCase() == 'RENEWED') continue;
      final dt = FinancialYear.parseDate(l['expiry_date']);
      if (dt == null) continue;
      final diff = dt.difference(today).inDays;
      if (diff <= daysThreshold) {
        final m = Map<String, dynamic>.from(l);
        m['days_remaining'] = diff;
        list.add(m);
      }
    }
    list.sort((a, b) =>
        ((a['days_remaining'] as num?) ?? 0)
            .compareTo((b['days_remaining'] as num?) ?? 0));
    return list;
  }

  // ============================================================
  // PURE AGENT GOVT FEE & CHALLAN PASSBOOK (CGST RULE 33)
  // ============================================================

  Future<List<Map<String, dynamic>>> getGovtFeeEntries({
    int? customerId,
  }) async {
    final db = await database;
    final hasCust = customerId != null && customerId > 0;
    return await db.rawQuery('''
      SELECT gf.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS customer_name,
             c.mobile AS customer_mobile
      FROM govt_fee_entries gf
      LEFT JOIN customers c ON c.id = gf.customer_id
      ${hasCust ? 'WHERE gf.customer_id = ?' : ''}
      ORDER BY gf.fee_date DESC, gf.id DESC
    ''', hasCust ? [customerId] : const []);
  }

  Future<int> saveGovtFeeEntry(Map<String, dynamic> entry) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(entry);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('govt_fee_entries', data, where: 'id = ?', whereArgs: [rawId]);
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('govt_fee_entries', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'govt_fee',
        entityId: id,
        staffName: actor,
        summary: 'Govt Fee (${data['fee_type'] ?? ''}): Paid Rs ${data['paid_by_office'] ?? 0} / Rec Rs ${data['recovered_from_client'] ?? 0}',
      );
    }
    return id;
  }

  Future<int> deleteGovtFeeEntry(int id) async {
    final db = await database;
    return await db.delete('govt_fee_entries', where: 'id = ?', whereArgs: [id]);
  }

  Future<Map<String, dynamic>> getGovtFeeBalanceSummary({
    int? customerId,
  }) async {
    final rows = await getGovtFeeEntries(customerId: customerId);
    double paid = 0.0;
    double recovered = 0.0;
    final byCust = <int, double>{};
    for (final r in rows) {
      final p = (r['paid_by_office'] as num?)?.toDouble() ?? 0.0;
      final rec = (r['recovered_from_client'] as num?)?.toDouble() ?? 0.0;
      paid += p;
      recovered += rec;
      final cid = (r['customer_id'] as num?)?.toInt() ?? 0;
      if (cid > 0) {
        byCust[cid] = _round2((byCust[cid] ?? 0.0) + (p - rec));
      }
    }
    return {
      'totalPaid': _round2(paid),
      'totalRecovered': _round2(recovered),
      'netRecoverable': _round2(paid - recovered),
      'byCustomer': byCust,
    };
  }

  // ============================================================
  // PHYSICAL FILE INWARD / OUTWARD & DSC TOKEN REGISTER
  // ============================================================

  Future<List<Map<String, dynamic>>> getPhysicalDocuments({
    int? customerId,
    String? statusFilter,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (customerId != null && customerId > 0) {
      whereParts.add('pd.customer_id = ?');
      args.add(customerId);
    }
    if (statusFilter != null &&
        statusFilter.isNotEmpty &&
        statusFilter != 'ALL') {
      whereParts.add('UPPER(pd.status) = UPPER(?)');
      args.add(statusFilter);
    }
    final whereSql =
        whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    return await db.rawQuery('''
      SELECT pd.*,
             COALESCE(NULLIF(c.business_name, ''), NULLIF(c.name, ''), 'Client') AS customer_name,
             c.mobile AS customer_mobile
      FROM physical_documents pd
      LEFT JOIN customers c ON c.id = pd.customer_id
      $whereSql
      ORDER BY CASE WHEN pd.status = 'IN_OFFICE' THEN 0 ELSE 1 END ASC, pd.id DESC
    ''', args);
  }

  Future<int> savePhysicalDocument(Map<String, dynamic> doc) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(doc);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('physical_documents', data, where: 'id = ?', whereArgs: [rawId]);
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    data['received_by_staff'] ??= actor;
    return await db.insert('physical_documents', data);
  }

  Future<int> deletePhysicalDocument(int id) async {
    final db = await database;
    return await db.delete('physical_documents', where: 'id = ?', whereArgs: [id]);
  }

  // ============================================================
  // STAFF FILING & COLLECTION SCORECARD
  // ============================================================

  Future<List<Map<String, dynamic>>> getStaffPerformanceScorecard({
    String? fyLabel,
    String? monthLabel,
  }) async {
    final staffRows = await getStaffMembers();
    final invoices = await getInvoices();
    final tasks = await getStaffTasks();
    final jobs = await getServiceJobs();
    final timeLogs = await getTimeLogs();
    final monthPrefix = monthLabel != null && monthLabel.trim().length >= 7
        ? monthLabel.trim().substring(0, 7)
        : null;

    final map = <String, Map<String, dynamic>>{};
    Map<String, dynamic> bucketFor(String rawName) {
      final key = rawName.trim().isEmpty ? 'Admin / Proprietor' : rawName.trim();
      return map.putIfAbsent(key, () => {
            'staffName': key,
            'role': 'STAFF',
            'invoicesCount': 0,
            'billedAmount': 0.0,
            'tasksOpen': 0,
            'tasksFiled': 0,
            'jobsActive': 0,
            'jobsCompleted': 0,
            'loggedMinutes': 0,
          });
    }

    for (final s in staffRows) {
      final b = bucketFor((s['name'] ?? '').toString());
      b['role'] = (s['role'] ?? 'STAFF').toString();
    }

    for (final inv in invoices) {
      if (monthPrefix != null) {
        final dt = FinancialYear.parseDate(inv['invoice_date']);
        final ym = dt != null
            ? '${dt.year}-${dt.month.toString().padLeft(2, '0')}'
            : (inv['invoice_date'] ?? '').toString();
        if (!ym.startsWith(monthPrefix)) continue;
      } else if (fyLabel != null &&
          fyLabel != FinancialYear.allTime &&
          !FinancialYear.matches(inv['invoice_date'], fyLabel)) {
        continue;
      }
      final dt = (inv['doc_type'] ?? 'INVOICE').toString().toUpperCase();
      if (dt == 'QUOTATION') continue;
      final b = bucketFor((inv['prepared_by'] ?? '').toString());
      if (dt == 'CREDIT_NOTE') {
        b['billedAmount'] =
            _round2((b['billedAmount'] as double) - ((inv['total'] as num?)?.toDouble() ?? 0.0));
      } else {
        b['invoicesCount'] = (b['invoicesCount'] as int) + 1;
        b['billedAmount'] =
            _round2((b['billedAmount'] as double) + ((inv['total'] as num?)?.toDouble() ?? 0.0));
      }
    }

    for (final t in tasks) {
      if (monthPrefix != null) {
        final rawD = (t['due_date'] ?? t['created_at'] ?? '').toString();
        final dt = FinancialYear.parseDate(rawD);
        final ym = dt != null
            ? '${dt.year}-${dt.month.toString().padLeft(2, '0')}'
            : rawD;
        if (!ym.startsWith(monthPrefix)) continue;
      }
      final b = bucketFor((t['assigned_to'] ?? '').toString());
      if (t['status'] == 'FILED') {
        b['tasksFiled'] = (b['tasksFiled'] as int) + 1;
      } else {
        b['tasksOpen'] = (b['tasksOpen'] as int) + 1;
      }
    }

    for (final j in jobs) {
      if (monthPrefix != null) {
        final rawD =
            (j['applied_date'] ?? j['target_date'] ?? j['created_at'] ?? '')
                .toString();
        final dt = FinancialYear.parseDate(rawD);
        final ym = dt != null
            ? '${dt.year}-${dt.month.toString().padLeft(2, '0')}'
            : rawD;
        if (!ym.startsWith(monthPrefix)) continue;
      }
      final b = bucketFor((j['assigned_staff'] ?? '').toString());
      if (j['status'] == 'APPROVED') {
        b['jobsCompleted'] = (b['jobsCompleted'] as int) + 1;
      } else if (j['status'] != 'CANCELLED') {
        b['jobsActive'] = (b['jobsActive'] as int) + 1;
      }
    }

    for (final tl in timeLogs) {
      if (monthPrefix != null) {
        final dt = FinancialYear.parseDate(tl['work_date']);
        final ym = dt != null
            ? '${dt.year}-${dt.month.toString().padLeft(2, '0')}'
            : (tl['work_date'] ?? '').toString();
        if (!ym.startsWith(monthPrefix)) continue;
      } else if (fyLabel != null &&
          fyLabel != FinancialYear.allTime &&
          !FinancialYear.matches(tl['work_date'], fyLabel)) {
        continue;
      }
      final b = bucketFor((tl['staff_name'] ?? '').toString());
      b['loggedMinutes'] =
          (b['loggedMinutes'] as int) + ((tl['duration_minutes'] as num?)?.toInt() ?? 0);
    }

    final list = map.values.toList();
    list.sort((a, b) =>
        ((b['billedAmount'] as num?) ?? 0.0)
            .compareTo((a['billedAmount'] as num?) ?? 0.0));
    return list;
  }

  // ============================================================
  // GSTR-2B MATCHABLE BOOKS (EXPENSES + PURCHASE BILLS)
  // ============================================================

  Future<List<Map<String, dynamic>>> getGstr2bMatchableBooks({
    String? fyLabel,
    DateTime? month,
  }) async {
    bool matchesFilter(dynamic rawDate) {
      final dt = FinancialYear.parseDate(rawDate);
      if (month != null) {
        return dt != null && dt.year == month.year && dt.month == month.month;
      }
      if (fyLabel != null && fyLabel != FinancialYear.allTime) {
        return FinancialYear.matches(rawDate, fyLabel);
      }
      return true;
    }

    final expenses = await getExpenses(fyLabel: fyLabel);
    final purchaseBills = await getPurchaseBills(fyLabel: fyLabel);
    final combined = <Map<String, dynamic>>[];

    for (final e in expenses) {
      if (!matchesFilter(e['expense_date'])) continue;
      final gst = (e['gst_amount'] as num?)?.toDouble() ?? 0.0;
      if (gst <= 0) continue;
      combined.add({
        'source_type': 'EXPENSE',
        'id': (e['id'] as num?)?.toInt() ?? 0,
        'vendor_gstin': (e['vendor_gstin'] ?? '').toString().trim().toUpperCase(),
        'vendor_name': (e['vendor_name'] ?? e['title'] ?? 'Expense').toString().trim(),
        'invoice_no': (e['invoice_no'] ?? e['receipt_ref'] ?? '').toString().trim(),
        'bill_date': (e['expense_date'] ?? '').toString(),
        'gst_amount': _round2(gst),
      });
    }

    for (final pb in purchaseBills) {
      if (!matchesFilter(pb['bill_date'])) continue;
      final dt = (pb['doc_type'] ?? 'PURCHASE').toString().trim().toUpperCase();
      if (dt == 'DEBIT_NOTE') continue;
      final gst = (pb['gst_amount'] as num?)?.toDouble() ?? 0.0;
      if (gst <= 0) continue;
      combined.add({
        'source_type': 'PURCHASE_BILL',
        'id': (pb['id'] as num?)?.toInt() ?? 0,
        'vendor_gstin': (pb['vendor_gstin'] ?? '').toString().trim().toUpperCase(),
        'vendor_name': (pb['vendor_name'] ?? 'Vendor').toString().trim(),
        'invoice_no': (pb['bill_number'] ?? '').toString().trim(),
        'bill_date': (pb['bill_date'] ?? '').toString(),
        'gst_amount': _round2(gst),
      });
    }

    return combined;
  }

  // ============================================================
  // CLIENT COMPLIANCE DOSSIER & GST THRESHOLD SNAPSHOT
  // ============================================================

  Future<Map<String, dynamic>> getClientComplianceDossier(
    int customerId, {
    String? fyLabel,
  }) async {
    final cust = await getCustomerById(customerId) ?? <String, dynamic>{};
    final effectiveFy = (fyLabel == null || fyLabel.isEmpty)
        ? FinancialYear.current
        : fyLabel;

    final invs = await getCustomerInvoices(customerId);
    double fyTaxableTurnover = 0.0;
    double fyBilled = 0.0;
    for (final inv in invs) {
      if (effectiveFy != FinancialYear.allTime &&
          !FinancialYear.matches(inv['invoice_date'], effectiveFy)) {
        continue;
      }
      final dt = (inv['doc_type'] ?? 'INVOICE').toString().toUpperCase();
      if (dt == 'QUOTATION') continue;
      final sub = ((inv['subtotal'] as num?)?.toDouble() ?? 0.0) -
          ((inv['discount_amount'] as num?)?.toDouble() ?? 0.0);
      final tot = (inv['total'] as num?)?.toDouble() ?? 0.0;
      if (dt == 'CREDIT_NOTE') {
        fyTaxableTurnover -= sub;
        fyBilled -= tot;
      } else {
        fyTaxableTurnover += sub;
        fyBilled += tot;
      }
    }
    fyTaxableTurnover = _round2(fyTaxableTurnover.clamp(0.0, double.infinity));
    fyBilled = _round2(fyBilled.clamp(0.0, double.infinity));

    final totalInvoiced = await getCustomerTotalInvoiced(customerId);
    final totalPaid = await getCustomerTotalPaid(customerId);
    final outstanding = await getCustomerOutstanding(customerId);

    final filings = await getComplianceFilings(customerId: customerId);
    final notices = await getTaxNotices(customerId: customerId);
    final openNotices = notices
        .where((n) => n['status'] != 'CLOSED' && n['status'] != 'REPLIED')
        .toList();
    final licenses = await getClientLicenses(customerId: customerId);
    final feeSummary = await getGovtFeeBalanceSummary(customerId: customerId);
    final govtFeeRec = (feeSummary['netRecoverable'] as num?)?.toDouble() ?? 0.0;
    final physDocs = await getPhysicalDocuments(
      customerId: customerId,
      statusFilter: 'IN_OFFICE',
    );

    final scheme = (cust['gst_scheme'] ?? 'REGULAR_MONTHLY').toString();
    final threshold = TaxCalculatorService.evaluateGstThreshold(
      annualTurnover: fyTaxableTurnover,
      currentScheme: scheme,
    );

    return {
      'customer': cust,
      'fyLabel': effectiveFy,
      'fyTaxableTurnover': fyTaxableTurnover,
      'fyBilled': fyBilled,
      'totalInvoiced': _round2(totalInvoiced),
      'totalPaid': _round2(totalPaid),
      'outstanding': _round2(outstanding),
      'govtFeeRecoverable': _round2(govtFeeRec),
      'docsInOfficeCount': physDocs.length,
      'filings': filings,
      'pendingFilingsCount':
          filings.where((f) => f['status'] == 'PENDING').length,
      'filedFilingsCount':
          filings.where((f) => f['status'] == 'FILED').length,
      'notices': openNotices,
      'licenses': licenses,
      'threshold': threshold,
    };
  }

  // ============================================================
  // PRACTICE HR PAYROLL & SALARY EXPENSE INTEGRATION
  // ============================================================

  Future<List<Map<String, dynamic>>> getStaffPayrollEntries({
    String? salaryMonth,
  }) async {
    final db = await database;
    final hasMonth = salaryMonth != null &&
        salaryMonth.trim().isNotEmpty &&
        salaryMonth != 'ALL';
    return await db.query(
      'staff_payroll',
      where: hasMonth ? 'salary_month = ?' : null,
      whereArgs: hasMonth ? [salaryMonth.trim()] : null,
      orderBy: 'salary_month DESC, id DESC',
    );
  }

  static double computePayrollNetPayable(Map<String, dynamic> entry) {
    final workDays = (entry['working_days'] as num?)?.toDouble() ?? 26.0;
    final presDays = (entry['present_days'] as num?)?.toDouble() ?? 26.0;
    final basic = (entry['basic_salary'] as num?)?.toDouble() ?? 0.0;
    final comm = (entry['filing_commission'] as num?)?.toDouble() ?? 0.0;
    final bonus = (entry['bonus'] as num?)?.toDouble() ?? 0.0;
    final ded = (entry['deductions'] as num?)?.toDouble() ?? 0.0;
    final earnedBasic = workDays > 0 ? basic * (presDays / workDays) : basic;
    return _round2((earnedBasic + comm + bonus - ded).clamp(0.0, double.infinity));
  }

  Future<int> saveStaffPayrollEntry(Map<String, dynamic> entry) async {
    final db = await database;
    final actor = await getActiveStaffName();
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(entry);
    final rawId = (data.remove('id') as num?)?.toInt();

    if (data['net_payable'] == null || ((data['net_payable'] as num?)?.toDouble() ?? 0.0) <= 0.0) {
      data['net_payable'] = computePayrollNetPayable(data);
    }

    if (rawId != null && rawId > 0) {
      final prevRows = await db.query(
        'staff_payroll',
        columns: ['expense_id', 'payment_status', 'staff_name', 'salary_month'],
        where: 'id = ?',
        whereArgs: [rawId],
        limit: 1,
      );
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('staff_payroll', data, where: 'id = ?', whereArgs: [rawId]);
      if (prevRows.isNotEmpty) {
        final prev = prevRows.first;
        final expId = (prev['expense_id'] as num?)?.toInt();
        final isPaid = (data['payment_status'] ?? prev['payment_status']) == 'PAID';
        if (isPaid && expId != null && expId > 0) {
          final effStaff =
              (data['staff_name'] ?? prev['staff_name'] ?? 'Staff').toString();
          final effMonth =
              (data['salary_month'] ?? prev['salary_month'] ?? '').toString();
          final effAmt =
              _round2((data['net_payable'] as num?)?.toDouble() ?? 0.0);
          await db.update(
            'expenses',
            {
              'title': 'Salary: $effStaff ($effMonth)',
              'vendor_name': effStaff,
              'amount': effAmt,
              'notes': 'Auto-posted from Staff Payroll ($effMonth)',
              'updated_at': nowIso,
            },
            where: 'id = ?',
            whereArgs: [expId],
          );
        }
      }
      await logAuditAction(
        action: 'UPDATE',
        entityType: 'staff_payroll',
        entityId: rawId,
        staffName: actor,
        summary: 'Updated payroll for ${data['staff_name'] ?? ''} (${data['salary_month'] ?? ''})',
      );
      return rawId;
    }

    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    final id = await db.insert('staff_payroll', data);
    if (id > 0) {
      await logAuditAction(
        action: 'CREATE',
        entityType: 'staff_payroll',
        entityId: id,
        staffName: actor,
        summary: 'Created payroll for ${data['staff_name'] ?? ''} (${data['salary_month'] ?? ''})',
      );
    }
    return id;
  }

  Future<int> deleteStaffPayrollEntry(int id) async {
    final db = await database;
    return await db.delete('staff_payroll', where: 'id = ?', whereArgs: [id]);
  }

  /// Marks payroll as PAID and posts an Office Expense ('Staff Salary') automatically (idempotent).
  Future<int> markStaffPayrollPaidAsExpense({
    required int payrollId,
    String paymentMode = 'Bank',
    String? paidDate,
  }) async {
    final db = await database;
    final rows = await db.query(
      'staff_payroll',
      where: 'id = ?',
      whereArgs: [payrollId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('Payroll entry #$payrollId not found.');
    }
    final p = rows.first;
    final existingExpId = (p['expense_id'] as num?)?.toInt();
    if (p['payment_status'] == 'PAID' && existingExpId != null && existingExpId > 0) {
      return existingExpId;
    }

    final effectiveDate = (paidDate != null && paidDate.trim().isNotEmpty)
        ? paidDate.trim()
        : DateTime.now().toIso8601String().split('T').first;
    final staffName = (p['staff_name'] ?? 'Staff').toString();
    final month = (p['salary_month'] ?? '').toString();
    final netAmt = _round2((p['net_payable'] as num?)?.toDouble() ?? 0.0);

    final expId = await insertExpense({
      'title': 'Salary: $staffName ($month)',
      'category': 'Staff Salary',
      'vendor_name': staffName,
      'amount': netAmt,
      'gst_amount': 0.0,
      'gst_type': 'LOCAL',
      'payment_mode': paymentMode,
      'expense_date': effectiveDate,
      'receipt_ref': 'PAYROLL-$payrollId',
      'notes': 'Auto-posted from Staff Payroll ($month)',
    });

    await db.update(
      'staff_payroll',
      {
        'payment_status': 'PAID',
        'paid_date': effectiveDate,
        'payment_mode': paymentMode,
        'expense_id': expId,
      },
      where: 'id = ?',
      whereArgs: [payrollId],
    );
    return expId;
  }

  // ============================================================
  // BILINGUAL WHATSAPP TEMPLATES & COHORT QUEUE
  // ============================================================

  Future<List<Map<String, dynamic>>> getWhatsappTemplates({
    String? category,
    String? lang,
  }) async {
    final db = await database;
    final where = <String>[];
    final args = <Object?>[];
    if (category != null && category.isNotEmpty && category != 'ALL') {
      where.add('UPPER(category) = UPPER(?)');
      args.add(category);
    }
    if (lang != null && lang.isNotEmpty && lang != 'ALL') {
      where.add('UPPER(lang) = UPPER(?)');
      args.add(lang);
    }
    return await db.query(
      'whatsapp_templates',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'is_default DESC, id DESC',
    );
  }

  Future<int> saveWhatsappTemplate(Map<String, dynamic> tpl) async {
    final db = await database;
    final nowIso = _nowUtcIso();
    final data = Map<String, dynamic>.from(tpl);
    final rawId = (data.remove('id') as num?)?.toInt();
    if (rawId != null && rawId > 0) {
      data.remove('updated_at');
      data.remove('sync_status');
      data.remove('version');
      await db.update('whatsapp_templates', data, where: 'id = ?', whereArgs: [rawId]);
      return rawId;
    }
    data['created_at'] ??= nowIso;
    data['updated_at'] = nowIso;
    return await db.insert('whatsapp_templates', data);
  }

  Future<int> deleteWhatsappTemplate(int id) async {
    final db = await database;
    return await db.delete('whatsapp_templates', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> getBroadcastClientsForCohort(
    String cohort,
  ) async {
    final customers = await getCustomers();
    final cUpper = cohort.trim().toUpperCase();
    if (cUpper == 'ALL' || cUpper == 'GENERAL') {
      return customers
          .where((c) => (c['mobile'] ?? '').toString().trim().isNotEmpty)
          .toList();
    }
    if (cUpper == 'REGULAR_MONTHLY' ||
        cUpper == 'QRMP_QUARTERLY' ||
        cUpper == 'COMPOSITION_CMP08') {
      return customers.where((c) {
        final mob = (c['mobile'] ?? '').toString().trim();
        final scheme = (c['gst_scheme'] ?? 'REGULAR_MONTHLY').toString().trim().toUpperCase();
        return mob.isNotEmpty && scheme == cUpper;
      }).toList();
    }
    if (cUpper == 'PENDING_ITR') {
      final filings = await getComplianceFilings();
      final pendingItrCustIds = filings
          .where((f) =>
              (f['filing_type'] ?? '').toString().toUpperCase().contains('ITR') &&
              (f['status'] ?? '').toString().toUpperCase() != 'FILED')
          .map((f) => (f['customer_id'] as num?)?.toInt() ?? 0)
          .toSet();
      return customers.where((c) {
        final mob = (c['mobile'] ?? '').toString().trim();
        final cid = (c['id'] as num?)?.toInt() ?? 0;
        return mob.isNotEmpty && pendingItrCustIds.contains(cid);
      }).toList();
    }
    if (cUpper == 'EXPIRING_LICENSES') {
      final expLic = await getExpiringClientLicenses(daysThreshold: 60);
      final expDsc = await getExpiringDscCustomers(daysThreshold: 30);
      final targetIds = <int>{
        ...expLic.map((l) => (l['customer_id'] as num?)?.toInt() ?? 0),
        ...expDsc.map((d) => (d['id'] as num?)?.toInt() ?? 0),
      };
      return customers.where((c) {
        final mob = (c['mobile'] ?? '').toString().trim();
        final cid = (c['id'] as num?)?.toInt() ?? 0;
        return mob.isNotEmpty && targetIds.contains(cid);
      }).toList();
    }
    return customers
        .where((c) => (c['mobile'] ?? '').toString().trim().isNotEmpty)
        .toList();
  }

  // ============================================================
  // FINAL ACCOUNTS LEDGER AGGREGATOR (TB / P&L / BALANCE SHEET)
  // ============================================================

  Future<Map<String, dynamic>> getFinalAccountsData({
    String? fyLabel,
    int? customerId,
  }) async {
    final effectiveFy = (fyLabel == null || fyLabel.isEmpty)
        ? FinancialYear.current
        : fyLabel;

    final allInvoices = (customerId != null && customerId > 0)
        ? await getCustomerInvoices(customerId)
        : await getInvoices();
    final allPayments = await getAllPayments();
    final allExpenses =
        customerId != null && customerId > 0 ? const <Map<String, dynamic>>[] : await getExpenses(fyLabel: effectiveFy);
    final allPurchasesRaw = await getPurchaseBills(fyLabel: effectiveFy);
    final allPurchases = (customerId != null && customerId > 0)
        ? allPurchasesRaw
            .where((pb) => (pb['customer_id'] as num?)?.toInt() == customerId)
            .toList()
        : allPurchasesRaw;
    final allAssets = await getFixedAssets(
      customerId: customerId,
      fyLabel: effectiveFy == FinancialYear.allTime ? null : effectiveFy,
    );
    final contra =
        customerId != null && customerId > 0 ? const <Map<String, dynamic>>[] : await getContraTransfers(fyLabel: effectiveFy);
    final feeSummary = await getGovtFeeBalanceSummary(customerId: customerId);

    bool inFy(dynamic rawDate) {
      if (effectiveFy == FinancialYear.allTime) return true;
      return FinancialYear.matches(rawDate, effectiveFy);
    }

    double salesTaxable = 0.0;
    double outGst = 0.0;
    double sundriesReceivable = 0.0;
    for (final inv in allInvoices) {
      if (!inFy(inv['invoice_date'])) continue;
      final dt = (inv['doc_type'] ?? 'INVOICE').toString().toUpperCase();
      if (dt == 'QUOTATION' || dt == 'PROFORMA') continue;
      final sub = ((inv['subtotal'] as num?)?.toDouble() ?? 0.0) -
          ((inv['discount_amount'] as num?)?.toDouble() ?? 0.0);
      final gst = (inv['gst_amount'] as num?)?.toDouble() ?? 0.0;
      final tot = (inv['total'] as num?)?.toDouble() ?? 0.0;
      final paid = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
      if (dt == 'CREDIT_NOTE') {
        salesTaxable -= sub;
        outGst -= gst;
        sundriesReceivable -= tot;
      } else {
        salesTaxable += sub;
        outGst += gst;
        if ((inv['payment_status'] ?? '').toString().toUpperCase() != 'PAID') {
          sundriesReceivable += (tot - paid).clamp(0.0, double.infinity);
        }
      }
    }
    sundriesReceivable = sundriesReceivable.clamp(0.0, double.infinity);

    double purchaseTaxable = 0.0;
    double inputGst = 0.0;
    double sundriesPayable = 0.0;
    for (final pb in allPurchases) {
      if (!inFy(pb['bill_date'])) continue;
      final dt = (pb['doc_type'] ?? 'PURCHASE').toString().toUpperCase();
      final sign = dt == 'DEBIT_NOTE' ? -1.0 : 1.0;
      final sub = (pb['taxable_amount'] as num?)?.toDouble() ?? 0.0;
      final gst = (pb['gst_amount'] as num?)?.toDouble() ?? 0.0;
      final tot = (pb['total'] as num?)?.toDouble() ?? 0.0;
      final status = (pb['payment_status'] ?? '').toString().toUpperCase();
      final paid = (pb['paid_amount'] as num?)?.toDouble() ?? 0.0;
      purchaseTaxable += sign * sub;
      if (((pb['itc_eligible'] as num?)?.toInt() ?? 1) == 1) {
        inputGst += sign * gst;
      } else {
        // Ineligible GST is absorbed into purchase cost on P&L
        purchaseTaxable += sign * gst;
      }
      if (dt != 'DEBIT_NOTE' && status != 'PAID') {
        sundriesPayable += (tot - paid).clamp(0.0, double.infinity);
      }
    }

    final expByCat = <String, double>{};
    double expCashPaid = 0.0;
    double expBankPaid = 0.0;
    for (final pb in allPurchases) {
      if (!inFy(pb['bill_date'])) continue;
      final dt = (pb['doc_type'] ?? 'PURCHASE').toString().toUpperCase();
      final sign = dt == 'DEBIT_NOTE' ? -1.0 : 1.0;
      final tot = (pb['total'] as num?)?.toDouble() ?? 0.0;
      final status = (pb['payment_status'] ?? '').toString().toUpperCase();
      final paid = (pb['paid_amount'] as num?)?.toDouble() ?? 0.0;
      final effectivePaid = (status == 'PAID' && paid <= 0.0) ? tot : paid;
      if (effectivePaid > 0.0) {
        expBankPaid += sign * effectivePaid;
      }
    }
    for (final ex in allExpenses) {
      if (!inFy(ex['expense_date'])) continue;
      final cat = (ex['category'] ?? 'Office Expense').toString().trim();
      final amt = (ex['amount'] as num?)?.toDouble() ?? 0.0;
      final gst = (ex['gst_amount'] as num?)?.toDouble() ?? 0.0;
      final netCost = (amt - gst).clamp(0.0, double.infinity);
      expByCat[cat] = _round2((expByCat[cat] ?? 0.0) + netCost);
      inputGst += gst;
      final mode = (ex['payment_mode'] ?? 'Cash').toString().toLowerCase();
      if (mode == 'cash') {
        expCashPaid += amt;
      } else {
        expBankPaid += amt;
      }
    }

    double cashColl = 0.0;
    double bankColl = 0.0;
    double tdsRec = 0.0;
    for (final p in allPayments) {
      if (customerId != null &&
          customerId > 0 &&
          (p['customer_id'] as num?)?.toInt() != customerId) {
        continue;
      }
      if (!inFy(p['payment_date'])) continue;
      final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
      final tds = (p['tds_amount'] as num?)?.toDouble() ?? 0.0;
      tdsRec += tds;
      final mode = (p['payment_mode'] ?? 'Cash').toString().toLowerCase();
      if (mode == 'cash') {
        cashColl += amt;
      } else {
        bankColl += amt;
      }
    }

    for (final ct in contra) {
      final amt = (ct['amount'] as num?)?.toDouble() ?? 0.0;
      final fromAcc = (ct['from_account'] ?? '').toString().toLowerCase();
      final toAcc = (ct['to_account'] ?? '').toString().toLowerCase();
      if (fromAcc == 'cash' && toAcc != 'cash') {
        expCashPaid += amt;
        bankColl += amt;
      } else if (fromAcc != 'cash' && toAcc == 'cash') {
        expBankPaid += amt;
        cashColl += amt;
      }
    }

    double closingWdv = 0.0;
    double depTotal = 0.0;
    for (final a in allAssets) {
      final calc = computeAssetDepreciation(a);
      closingWdv += calc['closingWdv'] ?? 0.0;
      depTotal += calc['depreciation'] ?? 0.0;
    }

    return {
      'fyLabel': effectiveFy,
      'totalSalesTaxable': _round2(salesTaxable.clamp(0.0, double.infinity)),
      'outputGstCollected': _round2(outGst.clamp(0.0, double.infinity)),
      'totalPurchasesTaxable': _round2(purchaseTaxable.clamp(0.0, double.infinity)),
      'inputGstClaimed': _round2(inputGst.clamp(0.0, double.infinity)),
      'expensesByCategory': expByCat,
      'totalCashCollected': _round2(cashColl),
      'totalBankCollected': _round2(bankColl),
      'totalExpensesCashPaid': _round2(expCashPaid),
      'totalExpensesBankPaid': _round2(expBankPaid),
      'sundriesReceivable': _round2(sundriesReceivable),
      'sundriesPayable': _round2(sundriesPayable),
      'fixedAssetsClosingWdv': _round2(closingWdv),
      'depreciationTotal': _round2(depTotal),
      'tdsReceivableAsset': _round2(tdsRec),
      'govtFeeNetRecoverable':
          _round2((feeSummary['netRecoverable'] as num?)?.toDouble() ?? 0.0),
    };
  }
}
