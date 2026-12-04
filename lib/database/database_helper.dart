import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../utils/financial_year.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._internal();

  static Database? _database;
  static int _placeholderSeq = 0;
  static Future<void> _remoteSyncChain = Future<void>.value();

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

  static String? _safeIsoString(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value.toIso8601String();
    if (value is String) return value;
    try {
      final dynamic converted = (value as dynamic).toDate();
      if (converted is DateTime) return converted.toIso8601String();
    } catch (_) {}
    return value.toString();
  }

  @visibleForTesting
  static String? testDatabaseDirectory;

  @visibleForTesting
  static Future<void> resetForTesting() async {
    await _database?.close();
    _database = null;
  }

  DatabaseHelper._internal();

  // ============================================================
  // DATABASE GETTER
  // ============================================================

  Future<Database> get database async {
    if (_database != null) {
      return _database!;
    }

    _database = await _initDatabase();

    try {
      // Repair old / existing invoice_items table.
      await _repairInvoiceItemsTable(_database!);

      // Make sure permanent invoice sequence table exists.
      await _ensureInvoiceSequenceTable(_database!);

      // Install idempotent local cloud-sync metadata and queue.
      await _ensureCloudSyncSchema(_database!);

      // Ensure extended business fields (dsc_expiry_date in customers, prepared_by in invoices).
      await _ensureExtendedBusinessColumns(_database!);

      return _database!;
    } catch (_) {
      final failedDatabase = _database;
      _database = null;
      await failedDatabase?.close();
      rethrow;
    }
  }

  // ============================================================
  // CLOUD SYNC FOUNDATION (VERSION 13)
  // ============================================================

  Future<void> _ensureCloudSyncSchema(Database db) async {
    const tableNames = <String>[
      'customers',
      'invoices',
      'invoice_items',
      'payments',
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

    const uuidSql =
        "lower(hex(randomblob(4))) || '-' || "
        "lower(hex(randomblob(2))) || '-4' || "
        "substr(lower(hex(randomblob(2))), 2) || '-' || "
        "substr('89ab', abs(random()) % 4 + 1, 1) || "
        "substr(lower(hex(randomblob(2))), 2) || '-' || "
        "lower(hex(randomblob(6)))";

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

        // Give every existing local row a stable ID and queue it for the
        // first explicit cloud upload. Existing business fields are untouched.
        await txn.execute('''
          UPDATE $table
          SET sync_id = COALESCE(NULLIF(sync_id, ''), $uuidSql),
              created_at = COALESCE(created_at, strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
              updated_at = COALESCE(updated_at, created_at, strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
              sync_status = COALESCE(NULLIF(sync_status, ''), 'pending'),
              version = CASE WHEN version IS NULL OR version < 1 THEN 1 ELSE version END
          WHERE sync_id IS NULL OR sync_id = ''
             OR created_at IS NULL OR updated_at IS NULL
             OR sync_status IS NULL OR sync_status = ''
             OR version IS NULL OR version < 1
        ''');

        await txn.execute('''
          CREATE UNIQUE INDEX IF NOT EXISTS idx_${table}_sync_id
          ON $table(sync_id)
        ''');

        await txn.execute('''
          CREATE INDEX IF NOT EXISTS idx_${table}_sync_status
          ON $table(sync_status, updated_at)
        ''');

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

      await txn.execute('''
        CREATE INDEX IF NOT EXISTS idx_sync_queue_created
        ON sync_queue(id)
      ''');
    });
  }

  // Ensure extended business fields exist (dsc_expiry_date, dob in customers; prepared_by in invoices).
  Future<void> _ensureExtendedBusinessColumns(Database db) async {
    try {
      final customerInfo = await db.rawQuery('PRAGMA table_info(customers)');
      final customerCols = customerInfo
          .map((row) => row['name']?.toString())
          .whereType<String>()
          .toSet();
      if (!customerCols.contains('dsc_expiry_date')) {
        await db.execute('ALTER TABLE customers ADD COLUMN dsc_expiry_date TEXT');
      }
      if (!customerCols.contains('dob')) {
        await db.execute('ALTER TABLE customers ADD COLUMN dob TEXT');
      }

      final invoiceInfo = await db.rawQuery('PRAGMA table_info(invoices)');
      final invoiceCols = invoiceInfo
          .map((row) => row['name']?.toString())
          .whereType<String>()
          .toSet();
      if (!invoiceCols.contains('prepared_by')) {
        await db.execute('ALTER TABLE invoices ADD COLUMN prepared_by TEXT');
      }
    } catch (_) {
      // Safe fallback if PRAGMA or columns already altered
    }
  }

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

    const allowedTables = <String>{
      'customers',
      'invoices',
      'invoice_items',
      'payments',
    };

    if (!allowedTables.contains(entityType) ||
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
                 i.payment_status, i.paid_amount, i.payment_date, i.payment_mode,
                 i.prepared_by, i.created_at, i.updated_at, i.version
          FROM invoices i
          LEFT JOIN customers c ON c.id = i.customer_id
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

      default:
        throw StateError('Unsupported local sync entity.');
    }

    if (rows.isEmpty) {
      return null;
    }

    final dataMap = Map<String, dynamic>.from(rows.first);
    if (entityType == 'invoices') {
      final items = await getInvoiceItems(localId);
      dataMap['items'] = items;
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
    const tables = ['customers', 'invoices', 'payments'];

    for (final table in tables) {
      try {
        await db.execute('''
          UPDATE $table
          SET sync_id = COALESCE(NULLIF(sync_id, ''), lower(hex(randomblob(16)))),
              created_at = COALESCE(created_at, strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
              updated_at = COALESCE(updated_at, created_at, strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
              sync_status = 'pending',
              version = CASE WHEN version IS NULL OR version < 1 THEN 1 ELSE version END
          ${forceAll ? '' : "WHERE sync_id IS NULL OR sync_id = '' OR sync_status <> 'synced'"}
        ''');

        // Reset previous failed attempts in sync_queue so retry works
        await db.execute('''
          UPDATE sync_queue
          SET attempts = 0, last_error = NULL
          WHERE entity_type = '$table';
        ''');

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
      'failed': 0,
    };

    final pendingRows = await db.rawQuery('''
      SELECT entity_type, COUNT(*) AS cnt
      FROM sync_queue
      WHERE attempts < 5 AND entity_type IN ('customers', 'invoices', 'payments')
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
            "SELECT COUNT(*) FROM sync_queue WHERE attempts >= 5 AND entity_type IN ('customers', 'invoices', 'payments')",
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
               ELSE sq.entity_type || ' #' || sq.local_id
             END AS display_label,
             CASE sq.entity_type
               WHEN 'customers' THEN COALESCE(c.mobile, '')
               WHEN 'invoices' THEN COALESCE(NULLIF(ic.business_name, ''), NULLIF(ic.name, ''), '')
               WHEN 'payments' THEN COALESCE(NULLIF(pc.business_name, ''), NULLIF(pc.name, ''), '')
               ELSE ''
             END AS secondary_label
      FROM sync_queue sq
      LEFT JOIN customers c ON sq.entity_type = 'customers' AND c.id = sq.local_id
      LEFT JOIN invoices i ON sq.entity_type = 'invoices' AND i.id = sq.local_id
      LEFT JOIN customers ic ON sq.entity_type = 'invoices' AND ic.id = i.customer_id
      LEFT JOIN payments p ON sq.entity_type = 'payments' AND p.id = sq.local_id
      LEFT JOIN customers pc ON sq.entity_type = 'payments' AND pc.id = p.customer_id
      WHERE sq.entity_type IN ('customers', 'invoices', 'payments')
      ORDER BY sq.attempts DESC, sq.id ASC
      LIMIT ?
      ''',
      [safeLimit],
    );
    return rows;
  }

  // Return a bounded, oldest-first batch for the CloudSyncService.
  Future<List<Map<String, dynamic>>> getPendingSyncQueue({
    int limit = 100,
  }) async {
    final db = await database;
    final safeLimit = limit < 1 ? 1 : (limit > 500 ? 500 : limit);
    return db.query(
      'sync_queue',
      where: 'attempts < 5',
      orderBy: 'id ASC',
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

      final operation = currentQueue.first['operation']?.toString() ?? 'upsert';
      if (operation != 'delete') {
        const allowedTables = <String>{
          'customers',
          'invoices',
          'invoice_items',
          'payments',
        };
        if (!allowedTables.contains(entityType)) {
          throw ArgumentError('Unsupported sync entity: $entityType');
        }
        await txn.update(
          entityType,
          {'cloud_id': cloudId, 'sync_status': 'synced'},
          where: 'id = ? AND sync_id = ? AND version = ?',
          whereArgs: [localId, syncId, recordVersion],
        );
      } else {
        const allowedTables = <String>{
          'customers',
          'invoices',
          'invoice_items',
          'payments',
        };
        if (!allowedTables.contains(entityType)) {
          throw ArgumentError('Unsupported sync entity: $entityType');
        }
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

  Future<void> applyRemoteCustomer(Map<String, dynamic> remote) {
    return _runRemoteSyncSerialized(() async {
      final db = await database;
      final syncId = remote['sync_id']?.toString() ?? '';
      if (syncId.isEmpty) return;

      final deletedAt = _safeIsoString(remote['deleted_at']);
      if (deletedAt != null && deletedAt.isNotEmpty) {
        final existingCust = await db.query(
          'customers',
          columns: ['id'],
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        if (existingCust.isNotEmpty) {
          final custId = _safeInt(existingCust.first['id']);
          await db.transaction((txn) async {
            await _deleteCustomerCascade(txn, custId);
          });
        }
        return;
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = DateTime.now().toIso8601String();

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
          final localVersion = _safeInt(existing.first['version']);
          final localStatus = existing.first['sync_status']?.toString() ?? '';
          if (localStatus == 'pending' && localVersion > remoteVersion) {
            return;
          }
          await txn.update(
            'customers',
            customerData,
            where: 'sync_id = ?',
            whereArgs: [syncId],
          );
        } else {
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
        final existingInv = await db.query(
          'invoices',
          columns: ['id'],
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );
        if (existingInv.isNotEmpty) {
          final invId = _safeInt(existingInv.first['id']);
          await db.transaction((txn) async {
            await _deleteInvoiceCascade(txn, invId);
          });
        }
        return;
      }

      final customerSyncId = remote['customer_sync_id']?.toString() ?? '';
      int? localCustomerId;
      if (customerSyncId.isNotEmpty) {
        localCustomerId = await getCustomerIdBySyncId(customerSyncId);
      }

      if (localCustomerId == null) {
        final custName = remote['customer_name']?.toString() ??
            remote['name']?.toString() ??
            '';
        final custMobile = remote['customer_mobile']?.toString() ??
            remote['mobile']?.toString() ??
            '';
        if (custMobile.isNotEmpty) {
          final existingByMobile = await db.query(
            'customers',
            where: 'mobile = ?',
            whereArgs: [custMobile],
            limit: 1,
          );
          if (existingByMobile.isNotEmpty) {
            localCustomerId = _safeInt(existingByMobile.first['id']);
          }
        }
        if (localCustomerId == null && custName.isNotEmpty) {
          final existingByName = await db.query(
            'customers',
            where: 'name = ?',
            whereArgs: [custName],
            limit: 1,
          );
          if (existingByName.isNotEmpty) {
            localCustomerId = _safeInt(existingByName.first['id']);
          }
        }
        final nowIso = DateTime.now().toIso8601String();
        localCustomerId ??= await db.insert('customers', {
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
          'version': 1,
          'sync_status': 'synced',
          'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
          'updated_at': _safeIsoString(remote['updated_at']) ?? nowIso,
        });
      }

      final remoteVersion = _safeInt(remote['version'], 1);
      final nowIso = DateTime.now().toIso8601String();

      final invoiceData = <String, dynamic>{
        'invoice_number': remote['invoice_number']?.toString() ?? '',
        'invoice_date': _safeIsoString(remote['invoice_date']) ?? '',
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
        'total': _safeDouble(remote['total']),
        'payment_status': remote['payment_status']?.toString() ?? 'PENDING',
        'paid_amount': _safeDouble(remote['paid_amount']),
        'payment_date': _safeIsoString(remote['payment_date']),
        'payment_mode': remote['payment_mode']?.toString(),
        'prepared_by': remote['prepared_by']?.toString(),
        'sync_id': syncId,
        'version': remoteVersion,
        'sync_status': 'synced',
        'created_at': _safeIsoString(remote['created_at']) ?? nowIso,
        'updated_at': _safeIsoString(remote['updated_at']) ?? nowIso,
        'deleted_at': null,
      };

      final itemsRaw = remote['items'] as List?;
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

        int invoiceId;
        if (existing.isNotEmpty) {
          final localVersion = _safeInt(existing.first['version']);
          final localStatus = existing.first['sync_status']?.toString() ?? '';
          if (localStatus == 'pending' && localVersion > remoteVersion) {
            return;
          }
          invoiceId = _safeInt(existing.first['id']);
          await txn.update(
            'invoices',
            invoiceData,
            where: 'id = ?',
            whereArgs: [invoiceId],
          );
          await txn.delete(
            'invoice_items',
            where: 'invoice_id = ?',
            whereArgs: [invoiceId],
          );
        } else {
          invoiceId = await txn.insert('invoices', invoiceData);
        }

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
            columns: ['invoice_id'],
            where: 'sync_id = ?',
            whereArgs: [syncId],
            limit: 1,
          );
          final linkedInvoiceId = existingPay.isNotEmpty
              ? (existingPay.first['invoice_id'] as num?)?.toInt()
              : null;
          await txn.delete('payments', where: 'sync_id = ?', whereArgs: [syncId]);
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

      final customerSyncId = remote['customer_sync_id']?.toString() ?? '';
      int? localCustomerId;
      if (customerSyncId.isNotEmpty) {
        localCustomerId = await getCustomerIdBySyncId(customerSyncId);
      }

      int? localInvoiceId;
      final invoiceSyncId = remote['invoice_sync_id']?.toString();
      if (invoiceSyncId != null && invoiceSyncId.isNotEmpty) {
        localInvoiceId = await getInvoiceIdBySyncId(invoiceSyncId);
      }

      if (localCustomerId == null && localInvoiceId != null) {
        final inv = await db.query(
          'invoices',
          columns: ['customer_id'],
          where: 'id = ?',
          whereArgs: [localInvoiceId],
          limit: 1,
        );
        if (inv.isNotEmpty) {
          localCustomerId = (inv.first['customer_id'] as num?)?.toInt();
        }
      }

      final nowIso = DateTime.now().toIso8601String();
      localCustomerId ??= await db.insert('customers', {
        'sync_id': customerSyncId.isNotEmpty
            ? customerSyncId
            : 'cust_${DateTime.now().microsecondsSinceEpoch}_${++_placeholderSeq}',
        'name': remote['customer_name']?.toString().isNotEmpty == true
            ? remote['customer_name'].toString()
            : 'Customer',
        'mobile': remote['customer_mobile']?.toString() ?? '',
        'version': 1,
        'sync_status': 'synced',
        'created_at': nowIso,
        'updated_at': nowIso,
      });

      final remoteVersion = _safeInt(remote['version'], 1);

      final paymentData = <String, dynamic>{
        'customer_id': localCustomerId,
        'invoice_id': localInvoiceId,
        'amount': _safeDouble(remote['amount']),
        'payment_date': _safeIsoString(remote['payment_date']) ?? '',
        'payment_mode': remote['payment_mode']?.toString() ?? 'CASH',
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
          'payments',
          where: 'sync_id = ?',
          whereArgs: [syncId],
          limit: 1,
        );

        if (existing.isNotEmpty) {
          final localVersion = _safeInt(existing.first['version']);
          final localStatus = existing.first['sync_status']?.toString() ?? '';
          if (localStatus == 'pending' && localVersion > remoteVersion) {
            return;
          }
          await txn.update(
            'payments',
            paymentData,
            where: 'sync_id = ?',
            whereArgs: [syncId],
          );
        } else {
          await txn.insert('payments', paymentData);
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
    final monthStr = now.month.toString().padLeft(2, '0');
    final dayStr = now.day.toString().padLeft(2, '0');
    final pattern = '%-$monthStr-$dayStr%';
    try {
      return await db.query(
        'customers',
        where: "dob IS NOT NULL AND dob != '' AND (dob LIKE ? OR dob LIKE ?)",
        whereArgs: [pattern, '$monthStr-$dayStr%'],
        orderBy: 'name ASC',
      );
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
        final parts = dobStr.split('-');
        if (parts.length >= 3) {
          final m = int.tryParse(parts[1]);
          final d = int.tryParse(parts[2].substring(0, 2));
          if (m != null && d != null) {
            DateTime birthdayThisYear = DateTime(now.year, m, d);
            if (birthdayThisYear.isBefore(todayDate)) {
              birthdayThisYear = DateTime(now.year + 1, m, d);
            }
            final diff = birthdayThisYear.difference(todayDate).inDays;
            if (diff >= 0 && diff <= days) {
              final map = Map<String, dynamic>.from(cust);
              map['days_until_birthday'] = diff;
              upcoming.add(map);
            }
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

    return await db.update(
      'customers',
      customer,
      where: 'id = ?',
      whereArgs: [customerId],
    );
  }

  Future<int> _deleteCustomerCascade(DatabaseExecutor db, int customerId) async {
    await db.delete(
      'payments',
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    final invoices = await db.query(
      'invoices',
      columns: ['id'],
      where: 'customer_id = ?',
      whereArgs: [customerId],
    );

    for (final invoice in invoices) {
      final invoiceId = (invoice['id'] as num?)?.toInt() ??
          int.tryParse(invoice['id']?.toString() ?? '') ??
          0;

      await db.delete(
        'invoice_items',
        where: 'invoice_id = ?',
        whereArgs: [invoiceId],
      );
    }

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

  Future<int> _deleteInvoiceCascade(DatabaseExecutor db, int invoiceId) async {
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
  }) async {
    double? invoiceTotal = invoiceTotalOverride;
    if (invoiceTotal == null) {
      final invList = await db.query(
        'invoices',
        columns: ['total'],
        where: 'id = ?',
        whereArgs: [invoiceId],
        limit: 1,
      );
      if (invList.isEmpty) return;
      invoiceTotal = (invList.first['total'] as num?)?.toDouble() ?? 0.0;
    }

    final payResult = await db.rawQuery(
      'SELECT COALESCE(SUM(amount), 0.0) as total_paid FROM payments WHERE invoice_id = ?',
      [invoiceId],
    );
    final actualPaid =
        (payResult.first['total_paid'] as num?)?.toDouble() ?? 0.0;
    String newStatus = 'PENDING';
    if (actualPaid >= invoiceTotal - 0.001 && invoiceTotal > 0) {
      newStatus = 'PAID';
    } else if (actualPaid > 0) {
      newStatus = 'PARTIAL';
    }

    final updateData = <String, dynamic>{
      'paid_amount': actualPaid > invoiceTotal ? invoiceTotal : actualPaid,
      'payment_status': newStatus,
    };
    if (!enqueueSync) {
      updateData['sync_status'] = 'synced';
      updateData['updated_at'] = DateTime.now().toIso8601String();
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
    final custCount = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM customers'),
        ) ??
        0;
    final invCount = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM invoices'),
        ) ??
        0;
    final payCount = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM payments'),
        ) ??
        0;
    final queueCount = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM sync_queue WHERE attempts < 5'),
        ) ??
        0;
    return {
      'customers': custCount,
      'invoices': invCount,
      'payments': payCount,
      'pending_queue': queueCount,
    };
  }

  Future<int> getCustomerCount() async {
    final db = await database;

    final result = await db.rawQuery('SELECT COUNT(*) as count FROM customers');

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
  }) async {
    final db = await database;

    return await db.transaction<int>((txn) async {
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

      return invoiceId;
    });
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

    return await db.update(
      'invoices',
      invoice,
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

    return await db.transaction<int>((txn) async {
      await txn.update(
        'invoices',
        invoice,
        where: 'id = ?',
        whereArgs: [invoiceId],
      );

      await txn.delete(
        'invoice_items',
        where: 'invoice_id = ?',
        whereArgs: [invoiceId],
      );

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

      final invoiceTotal = (invoice['total'] as num?)?.toDouble() ?? 0.0;
      await _recalculateInvoiceFromPayments(
        txn,
        invoiceId,
        invoiceTotalOverride: invoiceTotal,
      );

      return invoiceId;
    });
  }

  // ============================================================
  // DELETE INVOICE
  // ============================================================

  Future<int> deleteInvoice(int invoiceId) async {
    final db = await database;

    return await db.transaction<int>((txn) async {
      return await _deleteInvoiceCascade(txn, invoiceId);
    });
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

    final result = await db.rawQuery('SELECT COUNT(*) as count FROM invoices');

    return Sqflite.firstIntValue(result) ?? 0;
  }

  // ============================================================
  // TOTAL BILLING
  // ============================================================

  Future<double> getTotalInvoiceAmount() async {
    final db = await database;

    final result = await db.rawQuery(
      'SELECT SUM(total) as total FROM invoices',
    );

    if (result.isEmpty || result.first['total'] == null) {
      return 0.0;
    }

    return (result.first['total'] as num).toDouble();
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
    final db = await database;
    final result = await db.rawQuery(
      '''
      SELECT SUM(
        CASE 
          WHEN UPPER(COALESCE(payment_status, '')) = 'PAID' THEN 0 
          ELSE MAX(0, total - COALESCE(paid_amount, 0)) 
        END
      ) as total
      FROM invoices
      ''',
    );

    if (result.isEmpty || result.first['total'] == null) {
      return 0.0;
    }

    return (result.first['total'] as num).toDouble();
  }

  // ============================================================
  // PROFESSIONAL METRICS (TODAY & THIS MONTH)
  // ============================================================

  Future<double> getTodaySales() async {
    final db = await database;
    final now = DateTime.now();
    final todayStr = "${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}";
    final result = await db.rawQuery(
      "SELECT SUM(total) as total FROM invoices WHERE invoice_date LIKE ? OR ((invoice_date IS NULL OR TRIM(invoice_date) = '') AND created_at LIKE ?)",
      ['$todayStr%', '$todayStr%'],
    );
    if (result.isEmpty || result.first['total'] == null) return 0.0;
    return (result.first['total'] as num).toDouble();
  }

  Future<double> getThisMonthSales() async {
    final db = await database;
    final now = DateTime.now();
    final monthStr = "${now.year}-${now.month.toString().padLeft(2, '0')}";
    final result = await db.rawQuery(
      "SELECT SUM(total) as total FROM invoices WHERE invoice_date LIKE ? OR ((invoice_date IS NULL OR TRIM(invoice_date) = '') AND created_at LIKE ?)",
      ['$monthStr%', '$monthStr%'],
    );
    if (result.isEmpty || result.first['total'] == null) return 0.0;
    return (result.first['total'] as num).toDouble();
  }

  Future<double> getTodayCollected() async {
    final db = await database;
    final now = DateTime.now();
    final todayStr = "${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}";
    final result = await db.rawQuery(
      "SELECT SUM(amount) as total FROM payments WHERE payment_date LIKE ? OR ((payment_date IS NULL OR TRIM(payment_date) = '') AND created_at LIKE ?)",
      ['$todayStr%', '$todayStr%'],
    );
    if (result.isEmpty || result.first['total'] == null) return 0.0;
    return (result.first['total'] as num).toDouble();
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
      ORDER BY i.id DESC
      LIMIT ?
      ''',
      [limit],
    );
  }

  // ============================================================
  // OLD INVOICE PAYMENT UPDATE
  // ============================================================

  Future<int> updateInvoicePayment({
    required int invoiceId,
    required double paidAmount,
    required String paymentDate,
    required String paymentMode,
  }) async {
    final db = await database;

    final invoiceResult = await db.query(
      'invoices',
      where: 'id = ?',
      whereArgs: [invoiceId],
      limit: 1,
    );

    if (invoiceResult.isEmpty) {
      return 0;
    }

    final invoice = invoiceResult.first;

    final total = (invoice['total'] as num?)?.toDouble() ?? 0.0;

    final oldPaidAmount = (invoice['paid_amount'] as num?)?.toDouble() ?? 0.0;

    final newPaidAmount = oldPaidAmount + paidAmount;

    String paymentStatus;

    if (newPaidAmount >= total) {
      paymentStatus = 'PAID';
    } else if (newPaidAmount > 0) {
      paymentStatus = 'PARTIAL';
    } else {
      paymentStatus = 'PENDING';
    }

    return await db.update(
      'invoices',
      {
        'payment_status': paymentStatus,
        'paid_amount': newPaidAmount,
        'payment_date': paymentDate,
        'payment_mode': paymentMode,
      },
      where: 'id = ?',
      whereArgs: [invoiceId],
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

  Future<double> getCustomerTotalInvoiced(int customerId) async {
    final db = await database;

    final result = await db.rawQuery(
      '''
      SELECT SUM(total) as total
      FROM invoices
      WHERE customer_id = ?
      ''',
      [customerId],
    );

    if (result.isEmpty || result.first['total'] == null) {
      return 0.0;
    }

    return (result.first['total'] as num).toDouble();
  }

  Future<double> getCustomerOutstanding(int customerId) async {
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
      WHERE customer_id = ?
      ''',
      [customerId],
    );

    if (result.isEmpty || result.first['due'] == null) {
      return 0.0;
    }

    return (result.first['due'] as num).toDouble();
  }

  /// Returns a map of customerId -> {'invoiced': double, 'paid': double, 'outstanding': double}
  /// in two grouped SQL queries instead of N+1 per-customer queries.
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
      WHERE customer_id IS NOT NULL
      GROUP BY customer_id
    ''');

    final paymentRows = await db.rawQuery('''
      SELECT customer_id,
             COALESCE(SUM(amount), 0) AS total_paid
      FROM payments
      WHERE customer_id IS NOT NULL
      GROUP BY customer_id
    ''');

    final summaries = <int, Map<String, double>>{};

    for (final row in invoiceRows) {
      final customerId = (row['customer_id'] as num?)?.toInt() ?? 0;
      if (customerId <= 0) continue;
      summaries[customerId] = {
        'invoiced': (row['total_invoiced'] as num?)?.toDouble() ?? 0.0,
        'paid': 0.0,
        'outstanding': (row['outstanding'] as num?)?.toDouble() ?? 0.0,
      };
    }

    for (final row in paymentRows) {
      final customerId = (row['customer_id'] as num?)?.toInt() ?? 0;
      if (customerId <= 0) continue;
      final existing = summaries.putIfAbsent(
        customerId,
        () => {'invoiced': 0.0, 'paid': 0.0, 'outstanding': 0.0},
      );
      existing['paid'] = (row['total_paid'] as num?)?.toDouble() ?? 0.0;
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
      ]);
      return {
        'billing': results[0],
        'paid': results[1],
        'outstanding': results[2],
      };
    }

    final db = await database;
    final invRows = await db.query(
      'invoices',
      columns: ['invoice_date', 'total', 'paid_amount', 'payment_status'],
    );
    final payRows = await db.query(
      'payments',
      columns: ['payment_date', 'amount'],
    );

    double billing = 0.0;
    double outstanding = 0.0;
    for (final row in invRows) {
      if (FinancialYear.matches(row['invoice_date'], fyLabel)) {
        final total = (row['total'] as num?)?.toDouble() ?? 0.0;
        final paidAmt = (row['paid_amount'] as num?)?.toDouble() ?? 0.0;
        final status = row['payment_status']?.toString().toUpperCase() ?? '';
        billing += total;
        if (status != 'PAID') {
          final due = total - paidAmt;
          if (due > 0) outstanding += due;
        }
      }
    }

    double paid = 0.0;
    for (final row in payRows) {
      if (FinancialYear.matches(row['payment_date'], fyLabel)) {
        paid += (row['amount'] as num?)?.toDouble() ?? 0.0;
      }
    }

    return {
      'billing': billing,
      'paid': paid,
      'outstanding': outstanding,
    };
  }

  Future<List<Map<String, dynamic>>> getAllPayments() async {
    final db = await database;

    return await db.query('payments', orderBy: 'payment_date DESC, id DESC');
  }

  Future<int> deletePayment(int paymentId) async {
    final db = await database;

    return await db.transaction<int>((txn) async {
      // 1. Fetch the payment record before deletion
      final payments = await txn.query(
        'payments',
        where: 'id = ?',
        whereArgs: [paymentId],
        limit: 1,
      );

      if (payments.isEmpty) return 0;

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

      return count;
    });
  }

  // ============================================================
  // QUICK PAYMENT RECORDING (WITH AUTO-SETTLEMENT)
  // ============================================================

  Future<int> recordQuickPayment({
    required int customerId,
    required double amount,
    required String paymentMode,
    String? notes,
    DateTime? paymentDate,
    int? specificInvoiceId,
  }) async {
    final db = await database;
    final nowIso = DateTime.now().toIso8601String();
    final dateStr = (paymentDate ?? DateTime.now()).toIso8601String();

    return await db.transaction<int>((txn) async {
      // 1. If a specific invoice was chosen:
      if (specificInvoiceId != null && specificInvoiceId > 0) {
        final invList = await txn.query(
          'invoices',
          where: 'id = ? AND customer_id = ?',
          whereArgs: [specificInvoiceId, customerId],
          limit: 1,
        );

        if (invList.isNotEmpty) {
          final inv = invList.first;
          final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
          final currentPaid = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
          final newPaid = currentPaid + amount;
          final status = (newPaid >= total - 0.001)
              ? 'PAID'
              : (newPaid > 0 ? 'PARTIAL' : 'PENDING');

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

          return await txn.insert('payments', {
            'customer_id': customerId,
            'invoice_id': specificInvoiceId,
            'amount': amount,
            'payment_date': dateStr,
            'payment_mode': paymentMode,
            'notes': notes ?? '',
            'created_at': nowIso,
            'updated_at': nowIso,
            'sync_status': 'pending',
          });
        }
      }

      // 2. Auto-settle oldest pending invoices for this customer
      double remainingToApply = amount;
      int? firstSettledInvoiceId;

      final invoices = await txn.query(
        'invoices',
        where: "customer_id = ? AND (payment_status IS NULL OR UPPER(payment_status) <> 'PAID')",
        whereArgs: [customerId],
        orderBy: 'invoice_date ASC, id ASC',
      );

      for (final inv in invoices) {
        if (remainingToApply <= 0.001) break;
        final invId = (inv['id'] as num).toInt();
        firstSettledInvoiceId ??= invId;
        final total = (inv['total'] as num?)?.toDouble() ?? 0.0;
        final currentPaid = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
        final due = total - currentPaid;

        if (due <= 0.001) continue;

        if (remainingToApply >= due) {
          await txn.update(
            'invoices',
            {
              'paid_amount': total,
              'payment_status': 'PAID',
              'payment_date': dateStr,
              'payment_mode': paymentMode,
            },
            where: 'id = ?',
            whereArgs: [invId],
          );
          remainingToApply -= due;
        } else {
          final newPaid = currentPaid + remainingToApply;
          await txn.update(
            'invoices',
            {
              'paid_amount': newPaid,
              'payment_status': 'PARTIAL',
              'payment_date': dateStr,
              'payment_mode': paymentMode,
            },
            where: 'id = ?',
            whereArgs: [invId],
          );
          remainingToApply = 0;
        }
      }

      // 3. Insert Payment
      final paymentId = await txn.insert('payments', {
        'customer_id': customerId,
        'invoice_id': firstSettledInvoiceId,
        'amount': amount,
        'payment_date': dateStr,
        'payment_mode': paymentMode,
        'notes': notes ?? '',
        'created_at': nowIso,
        'updated_at': nowIso,
        'sync_status': 'pending',
      });

      return paymentId;
    });
  }

  // ============================================================
  // DIRECT INVOICE PAYMENT RECORDING
  // ============================================================

  Future<int> recordInvoicePayment({
    required int invoiceId,
    required double amount,
    required String paymentMode,
    String? notes,
    DateTime? paymentDate,
  }) async {
    final db = await database;
    final nowIso = DateTime.now().toIso8601String();
    final dateStr = (paymentDate ?? DateTime.now()).toIso8601String();

    return await db.transaction<int>((txn) async {
      final invoiceResult = await txn.query(
        'invoices',
        where: 'id = ?',
        whereArgs: [invoiceId],
        limit: 1,
      );

      if (invoiceResult.isEmpty) return 0;
      final invoice = invoiceResult.first;
      final customerId = (invoice['customer_id'] as num).toInt();
      final total = (invoice['total'] as num?)?.toDouble() ?? 0.0;
      final currentPaid = (invoice['paid_amount'] as num?)?.toDouble() ?? 0.0;
      final newPaid = currentPaid + amount;

      String status;
      if (newPaid >= total - 0.001) {
        status = 'PAID';
      } else if (newPaid > 0) {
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

      final paymentId = await txn.insert('payments', {
        'customer_id': customerId,
        'invoice_id': invoiceId,
        'amount': amount,
        'payment_date': dateStr,
        'payment_mode': paymentMode,
        'notes': notes ?? '',
        'created_at': nowIso,
        'updated_at': nowIso,
        'sync_status': 'pending',
      });

      return paymentId;
    });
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

      final date = DateTime.tryParse(dscStr);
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
    final outstanding = await getCustomerOutstanding(customerId);

    final transactions = <Map<String, dynamic>>[];

    for (final inv in invoices) {
      final date = DateTime.tryParse(inv['invoice_date']?.toString() ?? '') ??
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
      final date = DateTime.tryParse(pay['payment_date']?.toString() ?? '') ??
          DateTime(2000);
      final mode = pay['payment_mode']?.toString() ?? 'Payment';
      final notes = pay['notes']?.toString() ?? '';
      transactions.add({
        'type': 'PAYMENT',
        'date': date,
        'date_str': pay['payment_date']?.toString() ?? '',
        'ref_no': mode.toUpperCase(),
        'particulars':
            'Payment Received (${mode.toUpperCase()})${notes.isNotEmpty ? ' - $notes' : ''}',
        'debit': 0.0,
        'credit': (pay['amount'] as num?)?.toDouble() ?? 0.0,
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
      'outstanding': outstanding,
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

  Future<String> getNextInvoiceNumber() async {
    final db = await database;

    return await db.transaction<String>((txn) async {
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

        for (final row in invoices) {
          final value = row['invoice_number']?.toString().trim() ?? '';

          final match = RegExp(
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

      return 'PSTC-INV-${nextNumber.toString().padLeft(4, '0')}';
    });
  }

  // ============================================================
  // PEEK NEXT INVOICE NUMBER (NON-INCREMENTING PREVIEW)
  // ============================================================

  Future<String> peekNextInvoiceNumber() async {
    final db = await database;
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
      for (final row in invoices) {
        final val = row['invoice_number']?.toString().trim() ?? '';
        final m =
            RegExp(r'^PSTC-INV-(\d+)$', caseSensitive: false).firstMatch(val);
        if (m != null) {
          final n = int.tryParse(m.group(1) ?? '') ?? 0;
          if (n >= 1 && n <= 999999 && n > highest) highest = n;
        }
      }
      nextNumber = highest + 1;
    }

    return 'PSTC-INV-${nextNumber.toString().padLeft(4, '0')}';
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

  Future<Uint8List> createBackupBytes() async {
    final db = await database;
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
      await database;
      return bytes;
    } catch (_) {
      _database = null;
      try {
        await database;
      } catch (_) {
        _database = null;
      }
      rethrow;
    }
  }

  // ============================================================
  // RESTORE DATABASE BACKUP
  // ============================================================

  Future<void> restoreBackupBytes(Uint8List bytes) async {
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
      await database;
    } catch (_) {
      _database = null;

      try {
        if (await currentFile.exists()) await currentFile.delete();
        if (await safetyFile.exists()) {
          await safetyFile.copy(dbPath);
        }
        if (await walFile.exists()) await walFile.delete();
        if (await shmFile.exists()) await shmFile.delete();
        await database;
      } catch (_) {
        _database = null;
      }

      rethrow;
    }
  }
}
