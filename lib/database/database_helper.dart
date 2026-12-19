import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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
      'customers',
      'invoices',
      'invoice_items',
      'payments',
      'expenses',
      'catalog_items',
      'compliance_filings',
      'recurring_retainers',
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
    if (!invoiceCols.contains('firm_id')) {
      await safeAlter('ALTER TABLE invoices ADD COLUMN firm_id INTEGER');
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
        created_at TEXT,
        updated_at TEXT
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
        created_at TEXT
      )
    ''');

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
    'customers',
    'invoices',
    'invoice_items',
    'payments',
    'expenses',
    'catalog_items',
    'compliance_filings',
    'recurring_retainers',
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
      case 'customers':
        rows = await db.rawQuery(
          '''
          SELECT name, business_name, mobile, email, address, gstin, pan,
                 dsc_expiry_date, dob, created_at, updated_at, version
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
                 i.service, i.quantity, i.rate, i.gst_percent, i.gst_type,
                 i.subtotal, i.cgst, i.sgst, i.igst, i.gst_amount, i.total,
                 i.doc_type, i.discount_amount, i.discount_percent, i.round_off,
                 i.tax_inclusive, i.due_date, i.notes, i.converted_from_id,
                 conv.sync_id AS converted_from_sync_id,
                 i.payment_status, i.paid_amount, i.payment_date, i.payment_mode,
                 i.prepared_by, i.created_at, i.updated_at, i.version
          FROM invoices i
          LEFT JOIN customers c ON c.id = i.customer_id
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
                 p.amount, p.payment_date, p.payment_mode, p.notes,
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
          SELECT title, category, vendor_name, amount, gst_amount, gst_type,
                 payment_mode, expense_date, receipt_ref, notes,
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
      'customers',
      'invoices',
      'payments',
      'expenses',
      'catalog_items',
      'compliance_filings',
      'recurring_retainers',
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
      'customers': 0,
      'invoices': 0,
      'payments': 0,
      'expenses': 0,
      'catalog_items': 0,
      'compliance_filings': 0,
      'recurring_retainers': 0,
      'failed': 0,
    };

    final pendingRows = await db.rawQuery('''
      SELECT entity_type, COUNT(*) AS cnt
      FROM sync_queue
      WHERE attempts < 5 AND entity_type IN ('customers', 'invoices', 'payments', 'expenses', 'catalog_items', 'compliance_filings', 'recurring_retainers')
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
            "SELECT COUNT(*) FROM sync_queue WHERE attempts >= 5 AND entity_type IN ('customers', 'invoices', 'payments', 'expenses', 'catalog_items', 'compliance_filings', 'recurring_retainers')",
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
               ELSE sq.entity_type || ' #' || sq.local_id
             END AS display_label,
             CASE sq.entity_type
               WHEN 'customers' THEN COALESCE(c.mobile, '')
               WHEN 'invoices' THEN COALESCE(NULLIF(ic.business_name, ''), NULLIF(ic.name, ''), '')
               WHEN 'payments' THEN COALESCE(NULLIF(pc.business_name, ''), NULLIF(pc.name, ''), '')
               WHEN 'expenses' THEN COALESCE(ex.category, '')
               WHEN 'catalog_items' THEN COALESCE(ci.hsn_sac, '')
               WHEN 'compliance_filings' THEN COALESCE(NULLIF(cfc.business_name, ''), NULLIF(cfc.name, ''), '')
               WHEN 'recurring_retainers' THEN COALESCE(NULLIF(rrc.business_name, ''), NULLIF(rrc.name, ''), '')
               ELSE ''
             END AS secondary_label
      FROM sync_queue sq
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
      WHERE sq.entity_type IN ('customers', 'invoices', 'payments', 'expenses', 'catalog_items', 'compliance_filings', 'recurring_retainers')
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
        WHEN 'customers' THEN 1
        WHEN 'invoices' THEN 2
        WHEN 'catalog_items' THEN 3
        WHEN 'expenses' THEN 4
        WHEN 'compliance_filings' THEN 5
        WHEN 'recurring_retainers' THEN 6
        WHEN 'payments' THEN 7
        ELSE 8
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
    });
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

    final custName = remote['customer_name']?.toString() ??
        remote['name']?.toString() ??
        '';
    final custMobile = remote['customer_mobile']?.toString() ??
        remote['mobile']?.toString() ??
        '';

    if (customerSyncId.isEmpty) {
      if (custMobile.isNotEmpty) {
        final existingByMobile = await txn.query(
          'customers',
          columns: ['id'],
          where: 'mobile = ?',
          whereArgs: [custMobile],
          limit: 1,
        );
        if (existingByMobile.isNotEmpty) {
          return _safeInt(existingByMobile.first['id']);
        }
      }
      if (custName.isNotEmpty) {
        final existingByName = await txn.query(
          'customers',
          columns: ['id'],
          where: 'name = ?',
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
    final defaultMatch = RegExp(
      r'^PSTC-INV-(\d+)$',
      caseSensitive: false,
    ).firstMatch(clean);
    final m = prefixMatch ?? defaultMatch;
    if (m == null) return;

      final numVal = int.tryParse(m.group(1) ?? '');
    if (numVal == null || numVal < 1 || numVal >= 999999) return;

    if (prefix.contains('/')) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS invoice_fy_sequence (
          prefix TEXT PRIMARY KEY,
          next_number INTEGER NOT NULL
        )
      ''');
      final rows = await db.query(
        'invoice_fy_sequence',
        where: 'prefix = ?',
        whereArgs: [prefix],
        limit: 1,
      );
      if (rows.isEmpty) {
        await db.insert('invoice_fy_sequence', {
          'prefix': prefix,
          'next_number': numVal + 1,
        });
      } else {
        final currentNext = (rows.first['next_number'] as num?)?.toInt() ?? 1;
        if (numVal >= currentNext) {
          await db.update(
            'invoice_fy_sequence',
            {'next_number': numVal + 1},
            where: 'prefix = ?',
            whereArgs: [prefix],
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
          final invRows = await txn.query(
            'invoices',
            columns: ['sync_id'],
            where: 'customer_id = ?',
            whereArgs: [custId],
          );
          final payRows = await txn.query(
            'payments',
            columns: ['sync_id'],
            where: 'customer_id = ?',
            whereArgs: [custId],
          );
          final filingRows = await txn.query(
            'compliance_filings',
            columns: ['sync_id'],
            where: 'customer_id = ?',
            whereArgs: [custId],
          );
          final retainerRows = await txn.query(
            'recurring_retainers',
            columns: ['sync_id'],
            where: 'customer_id = ?',
            whereArgs: [custId],
          );

          await _deleteCustomerCascade(txn, custId, restoreStock: false);

          await _clearTargetedSyncQueue(
            txn,
            'payments',
            payRows.map((r) => r['sync_id']?.toString() ?? ''),
          );
          await _clearTargetedSyncQueue(
            txn,
            'invoices',
            invRows.map((r) => r['sync_id']?.toString() ?? ''),
          );
          await _clearTargetedSyncQueue(
            txn,
            'compliance_filings',
            filingRows.map((r) => r['sync_id']?.toString() ?? ''),
          );
          await _clearTargetedSyncQueue(
            txn,
            'recurring_retainers',
            retainerRows.map((r) => r['sync_id']?.toString() ?? ''),
          );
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
          await _deleteInvoiceCascade(txn, invId, restoreStock: false);
          await _clearTargetedSyncQueue(
            txn,
            'payments',
            payRows.map((r) => r['sync_id']?.toString() ?? ''),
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

        final invoiceData = <String, dynamic>{
          'invoice_number': remote['invoice_number']?.toString() ?? '',
          'invoice_date': _safeIsoString(remote['invoice_date']) ?? '',
          'due_date': _safeIsoString(remote['due_date']),
          'customer_id': localCustomerId,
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
          'total': _safeDouble(remote['total']),
          'doc_type': docType,
          'notes': remote['notes']?.toString(),
          'converted_from_id': convertedFromId,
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
        'amount': _safeDouble(remote['amount']),
        'gst_amount': _safeDouble(remote['gst_amount']),
        'gst_type': remote['gst_type']?.toString() ?? 'LOCAL',
        'payment_mode': remote['payment_mode']?.toString() ?? 'Cash',
        'expense_date': _safeIsoString(remote['expense_date']) ?? '',
        'receipt_ref': remote['receipt_ref']?.toString(),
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
      version: 13,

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

  Future<List<Map<String, dynamic>>> getCustomers() async {
    final db = await database;

    return await db.query('customers', orderBy: 'id DESC');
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
        where: "dob IS NOT NULL AND TRIM(dob) != ''",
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
        where: "dob IS NOT NULL AND dob != ''",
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

    final custCount = await countTable('customers');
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
    return {
      'customers': custCount,
      'invoices': invCount,
      'payments': payCount,
      'expenses': expCount,
      'catalog_items': catCount,
      'compliance_filings': compCount,
      'recurring_retainers': retCount,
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
      columns: ['customer_id', 'invoice_id', 'payment_date', 'amount'],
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
        paid += amt;
        final invId = (row['invoice_id'] as num?)?.toInt() ?? 0;
        final custId = (row['customer_id'] as num?)?.toInt() ?? 0;
        if (invId <= 0 && custId > 0) {
          perCustUnalloc[custId] = (perCustUnalloc[custId] ?? 0.0) + amt;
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
    final m = RegExp(r'(\d+)$').firstMatch(clean);
    if (m != null) {
      final numVal = int.tryParse(m.group(1) ?? '');
      if (numVal != null && numVal >= 1 && numVal < 999999) {
        final db = await database;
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
    final nowIso = _nowUtcIso();

    return await db.transaction<int>((txn) async {
      int added = 0;
      for (final c in customers) {
        final cid = (c['id'] as num?)?.toInt() ?? 0;
        if (cid <= 0) continue;
        final gstin = (c['gstin'] ?? '').toString().trim();
        if (gstin.isEmpty) continue;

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
      };
    }

    final customers = await getCustomers();
    final invoices = await getInvoices();
    final catalog = await getCatalogItems();
    final expenses = await getExpenses();
    final filings = await getComplianceFilings();

    return {
      'customers': customers
          .where((c) {
            return '${c['name'] ?? ''} ${c['business_name'] ?? ''} ${c['mobile'] ?? ''} ${c['gstin'] ?? ''} ${c['pan'] ?? ''}'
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
            return '${e['title'] ?? ''} ${e['category'] ?? ''} ${e['vendor_name'] ?? ''}'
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
    final data = Map<String, dynamic>.from(firm);
    final rawId = (data.remove('id') as num?)?.toInt();
    final makeDefault = (data['is_default'] == 1 || data['is_default'] == true);
    data['is_default'] = makeDefault ? 1 : 0;
    data['updated_at'] = nowIso;

    final int savedId;
    if (rawId != null && rawId > 0) {
      await db.update('firm_profiles', data, where: 'id = ?', whereArgs: [rawId]);
      savedId = rawId;
    } else {
      data['created_at'] ??= nowIso;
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
        {'is_default': 1, 'updated_at': _nowUtcIso()},
        where: 'id = ?',
        whereArgs: [firmId],
      );
    });
    final firm = await getFirmProfileById(firmId);
    if (firm != null) {
      await syncActiveFirmToPrefs(firm);
    }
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
}
