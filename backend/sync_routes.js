const express = require('express');

function createSyncRouter({ pool, requireFirebaseAuth }) {
  if (!pool || typeof requireFirebaseAuth !== 'function') {
    throw new Error('Cloud sync router configuration is incomplete.');
  }

  const router = express.Router();
  router.use(requireFirebaseAuth);

  const TABLES = new Set([
    'customers',
    'invoices',
    'invoice_items',
    'payments',
  ]);

  const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

  class SyncRequestError extends Error {
    constructor(status, message) {
      super(message);
      this.status = status;
    }
  }

  function requireWriter(req, res, next) {
    if (!['owner', 'admin'].includes(req.user.organizationRole)) {
      return res.status(403).json({
        success: false,
        error: 'Read-only access. Admin permission is required.',
      });
    }
    return next();
  }

  function positiveInteger(value, field) {
    const number = Number(value);
    if (!Number.isSafeInteger(number) || number < 1) {
      throw new SyncRequestError(400, `Invalid ${field}.`);
    }
    return number;
  }

  function readText(value, field, maxLength, required = false, emptyAsNull = true) {
    if (value === undefined || value === null) {
      if (required) throw new SyncRequestError(400, `${field} is required.`);
      return null;
    }
    if (typeof value !== 'string') {
      throw new SyncRequestError(400, `${field} must be text.`);
    }
    const cleaned = value.trim();
    if (required && !cleaned) {
      throw new SyncRequestError(400, `${field} cannot be empty.`);
    }
    if (cleaned.length > maxLength) {
      throw new SyncRequestError(400, `${field} exceeds the allowed length.`);
    }
    return emptyAsNull && cleaned === '' ? null : cleaned;
  }

  function readNumber(value, field, fallback = 0) {
    if (value === undefined || value === null || value === '') return fallback;
    const number = Number(value);
    if (!Number.isFinite(number)) {
      throw new SyncRequestError(400, `${field} must be a valid number.`);
    }
    return number;
  }

  function readDate(value, field, fallback = new Date()) {
    if (value === undefined || value === null || value === '') return fallback;
    const parsed = new Date(value);
    if (Number.isNaN(parsed.getTime())) {
      throw new SyncRequestError(400, `Invalid ${field}.`);
    }
    return parsed;
  }

  function readGstType(value) {
    let gstType = String(value || 'LOCAL').trim().toUpperCase();
    if (gstType === 'INTER-STATE' || gstType === 'INTER_STATE' || gstType === 'IGST') {
      gstType = 'INTERSTATE';
    } else if (gstType === 'WITHOUT GST' || gstType === 'NO_GST' || gstType === 'NO GST') {
      gstType = 'WITHOUT_GST';
    }
    if (!['LOCAL', 'INTERSTATE', 'WITHOUT_GST'].includes(gstType)) {
      throw new SyncRequestError(400, 'Invalid GST type.');
    }
    return gstType;
  }

  async function findIdBySyncId(
    client,
    table,
    organizationId,
    syncId,
    activeOnly = false,
  ) {
    if (!TABLES.has(table)) throw new Error('Internal table selection error.');
    const activeClause = activeOnly ? ' AND deleted_at IS NULL' : '';
    const result = await client.query(
      `SELECT id FROM ${table} WHERE organization_id = $1 AND sync_id = $2${activeClause} LIMIT 1`,
      [organizationId, syncId],
    );
    return result.rowCount ? result.rows[0].id : null;
  }

  async function findCustomerId(client, organizationId, customerSyncId) {
    if (typeof customerSyncId !== 'string' || !UUID_RE.test(customerSyncId)) {
      throw new SyncRequestError(409, 'Invoice or payment is missing a valid customer sync_id.');
    }
    const id = await findIdBySyncId(
      client,
      'customers',
      organizationId,
      customerSyncId,
      true,
    );
    if (id === null) {
      throw new SyncRequestError(409, 'Customer must sync before its invoice or payment. Retry sync.');
    }
    return id;
  }

  async function findInvoice(client, organizationId, invoiceSyncId) {
    if (typeof invoiceSyncId !== 'string' || !UUID_RE.test(invoiceSyncId)) {
      throw new SyncRequestError(409, 'Invoice item is missing a valid invoice sync_id.');
    }
    const result = await client.query(
      `SELECT id, customer_id FROM invoices
       WHERE organization_id = $1 AND sync_id = $2 AND deleted_at IS NULL LIMIT 1`,
      [organizationId, invoiceSyncId],
    );
    if (!result.rowCount) {
      throw new SyncRequestError(409, 'Invoice must sync before its items or linked payments. Retry sync.');
    }
    return result.rows[0];
  }

  async function upsertRecord(client, organizationId, entityType, syncId, data) {
    if (!data || typeof data !== 'object' || Array.isArray(data)) {
      throw new SyncRequestError(400, 'Upsert record data is invalid.');
    }

    const createdAt = readDate(data.created_at, 'created_at');
    const updatedAt = readDate(data.updated_at, 'updated_at');
    const sourceVersion = positiveInteger(data.version ?? 1, 'version');
    let fields;
    let values;

    if (entityType === 'customers') {
      fields = [
        'name', 'business_name', 'mobile', 'email', 'address', 'gstin', 'pan',
        'dsc_expiry_date', 'dob', 'gst_scheme',
      ];
      values = [
        readText(data.name, 'name', 200, true, false),
        readText(data.business_name, 'business_name', 250),
        readText(data.mobile, 'mobile', 40, true, false),
        readText(data.email, 'email', 254),
        readText(data.address, 'address', 2000),
        readText(data.gstin, 'gstin', 15)?.toUpperCase() ?? null,
        readText(data.pan, 'pan', 10)?.toUpperCase() ?? null,
        readText(data.dsc_expiry_date, 'dsc_expiry_date', 40),
        readText(data.dob, 'dob', 40),
        readText(data.gst_scheme, 'gst_scheme', 40),
      ];
    } else if (entityType === 'invoices') {
      const customerId = await findCustomerId(
        client, organizationId, data.customer_sync_id,
      );
      let convertedFromId = null;
      if (
        typeof data.converted_from_sync_id === 'string' &&
        UUID_RE.test(data.converted_from_sync_id)
      ) {
        convertedFromId = await findIdBySyncId(
          client,
          'invoices',
          organizationId,
          data.converted_from_sync_id,
          true,
        );
      }
      fields = [
        'invoice_number', 'invoice_date', 'customer_id', 'service',
        'quantity', 'rate', 'gst_percent', 'gst_type', 'subtotal',
        'cgst', 'sgst', 'igst', 'gst_amount', 'govt_fee_reimbursement', 'total',
        'payment_status', 'paid_amount', 'payment_date', 'payment_mode',
        'doc_type', 'discount_amount', 'discount_percent', 'round_off',
        'tax_inclusive', 'due_date', 'notes', 'converted_from_id', 'prepared_by',
      ];
      const rawDocType = readText(data.doc_type, 'doc_type', 30);
      const rawInclusive = data.tax_inclusive === true || Number(data.tax_inclusive) === 1;
      values = [
        readText(data.invoice_number, 'invoice_number', 80, true, false),
        readText(data.invoice_date, 'invoice_date', 40, true, false),
        customerId,
        readText(data.service, 'service', 500, true, false),
        readNumber(data.quantity, 'quantity', 1),
        readNumber(data.rate, 'rate'),
        readNumber(data.gst_percent, 'gst_percent'),
        readGstType(data.gst_type),
        readNumber(data.subtotal, 'subtotal'),
        readNumber(data.cgst, 'cgst'),
        readNumber(data.sgst, 'sgst'),
        readNumber(data.igst, 'igst'),
        readNumber(data.gst_amount, 'gst_amount'),
        readNumber(data.govt_fee_reimbursement, 'govt_fee_reimbursement'),
        readNumber(data.total, 'total'),
        readText(data.payment_status, 'payment_status', 30, false) || 'PENDING',
        readNumber(data.paid_amount, 'paid_amount'),
        readText(data.payment_date, 'payment_date', 40),
        readText(data.payment_mode, 'payment_mode', 80),
        rawDocType ? rawDocType.toUpperCase() : 'INVOICE',
        readNumber(data.discount_amount, 'discount_amount'),
        readNumber(data.discount_percent, 'discount_percent'),
        readNumber(data.round_off, 'round_off'),
        rawInclusive,
        readText(data.due_date, 'due_date', 40),
        readText(data.notes, 'notes', 2000),
        convertedFromId,
        readText(data.prepared_by, 'prepared_by', 200),
      ];
    } else if (entityType === 'invoice_items') {
      const invoice = await findInvoice(
        client, organizationId, data.invoice_sync_id,
      );
      fields = [
        'invoice_id', 'description', 'service', 'sac_code', 'quantity',
        'rate', 'gst_percent', 'gst_type', 'subtotal', 'cgst', 'sgst',
        'igst', 'gst_amount', 'total', 'amount',
      ];
      values = [
        invoice.id,
        readText(data.description, 'description', 1000) || '',
        readText(data.service, 'service', 1000) || '',
        readText(data.sac_code, 'sac_code', 30) || '',
        readNumber(data.quantity, 'quantity', 1),
        readNumber(data.rate, 'rate'),
        readNumber(data.gst_percent, 'gst_percent'),
        readGstType(data.gst_type),
        readNumber(data.subtotal, 'subtotal'),
        readNumber(data.cgst, 'cgst'),
        readNumber(data.sgst, 'sgst'),
        readNumber(data.igst, 'igst'),
        readNumber(data.gst_amount, 'gst_amount'),
        readNumber(data.total, 'total'),
        readNumber(data.amount, 'amount', readNumber(data.total, 'total')),
      ];
    } else if (entityType === 'payments') {
      const customerId = await findCustomerId(
        client, organizationId, data.customer_sync_id,
      );
      let invoiceId = null;
      if (data.invoice_sync_id !== undefined && data.invoice_sync_id !== null && data.invoice_sync_id !== '') {
        const invoice = await findInvoice(
          client, organizationId, data.invoice_sync_id,
        );
        if (String(invoice.customer_id) !== String(customerId)) {
          throw new SyncRequestError(409, 'Payment customer and invoice do not match.');
        }
        invoiceId = invoice.id;
      }
      fields = [
        'customer_id', 'invoice_id', 'amount', 'tds_amount',
        'payment_date', 'payment_mode', 'notes',
      ];
      values = [
        customerId,
        invoiceId,
        readNumber(data.amount, 'amount'),
        readNumber(data.tds_amount, 'tds_amount'),
        readText(data.payment_date, 'payment_date', 40, true, false),
        readText(data.payment_mode, 'payment_mode', 80, true, false),
        readText(data.notes, 'notes', 2000),
      ];
    } else {
      throw new SyncRequestError(400, 'Unsupported sync entity.');
    }

    const columns = [
      'organization_id', 'sync_id', ...fields, 'created_at', 'updated_at', 'version',
    ];
    const parameters = [organizationId, syncId, ...values, createdAt, updatedAt, sourceVersion];
    const placeholders = parameters.map((_, index) => `$${index + 1}`).join(', ');
    const assignments = fields.map((field) => `${field} = EXCLUDED.${field}`);
    assignments.push(
      'updated_at = EXCLUDED.updated_at',
      'version = EXCLUDED.version',
      'deleted_at = NULL',
      'deleted_by = NULL',
    );

    const sql = `
      INSERT INTO ${entityType} (${columns.join(', ')})
      VALUES (${placeholders})
      ON CONFLICT (organization_id, sync_id)
      DO UPDATE SET ${assignments.join(', ')}
      WHERE (
        EXCLUDED.version > ${entityType}.version
        OR (EXCLUDED.version = ${entityType}.version AND EXCLUDED.updated_at > ${entityType}.updated_at)
      )
        AND (${entityType}.deleted_at IS NULL OR EXCLUDED.version > ${entityType}.version)
      RETURNING id
    `;

    const result = await client.query(sql, parameters);
    if (result.rowCount) {
      const cloudId = result.rows[0].id;
      if (entityType === 'invoices' && Array.isArray(data.items)) {
        await client.query(
          `UPDATE invoice_items
           SET deleted_at = NOW(), updated_at = NOW()
           WHERE organization_id = $1 AND invoice_id = $2 AND deleted_at IS NULL`,
          [organizationId, cloudId],
        );
        for (const item of data.items) {
          if (!item || typeof item !== 'object' || Array.isArray(item)) continue;
          const desc = readText(item.description, 'item.description', 1000) || '';
          const svc = readText(item.service, 'item.service', 1000) || '';
          const sac = readText(item.sac_code, 'item.sac_code', 30) || '';
          const qty = readNumber(item.quantity, 'item.quantity', 1);
          const rate = readNumber(item.rate, 'item.rate');
          const gstPct = readNumber(item.gst_percent, 'item.gst_percent');
          const gstTyp = readGstType(item.gst_type ?? data.gst_type);
          const sub = readNumber(item.subtotal, 'item.subtotal');
          const c = readNumber(item.cgst, 'item.cgst');
          const s = readNumber(item.sgst, 'item.sgst');
          const ig = readNumber(item.igst, 'item.igst');
          const ga = readNumber(item.gst_amount, 'item.gst_amount');
          const tot = readNumber(item.total, 'item.total');
          const amt = readNumber(item.amount, 'item.amount', tot);
          await client.query(
            `INSERT INTO invoice_items (
               organization_id, invoice_id, description, service, sac_code,
               quantity, rate, gst_percent, gst_type, subtotal, cgst, sgst,
               igst, gst_amount, total, amount, created_at, updated_at, version
             ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19)`,
            [
              organizationId, cloudId, desc, svc, sac, qty, rate, gstPct,
              gstTyp, sub, c, s, ig, ga, tot, amt, createdAt, updatedAt,
              sourceVersion,
            ],
          );
        }
      }
      return cloudId;
    }

    // A retry or older edit can legitimately produce no UPDATE ONLY if the row
    // is still active. Do NOT silently acknowledge if the cloud row is archived.
    const rowCheck = await client.query(
      `SELECT id, deleted_at FROM ${entityType}
       WHERE organization_id = $1 AND sync_id = $2
       LIMIT 1`,
      [organizationId, syncId],
    );
    if (!rowCheck.rowCount) {
      throw new SyncRequestError(409, 'Cloud record was not found after upsert.');
    }
    if (rowCheck.rows[0].deleted_at !== null) {
      throw new SyncRequestError(
        409,
        'Cloud record is archived at a newer or equal version. Refresh and resolve before retrying.',
      );
    }
    return rowCheck.rows[0].id;
  }

  async function applyDelete(client, organizationId, entityType, syncId, sourceVersion, userId) {
    // Lock the organization-scoped cloud row so a concurrent update cannot
    // pass the version check between reading and archiving it.
    const existing = await client.query(
      `SELECT id, version, deleted_at
       FROM ${entityType}
       WHERE organization_id = $1 AND sync_id = $2
       LIMIT 1
       FOR UPDATE`,
      [organizationId, syncId],
    );

    // A record deleted locally before its first upload has no cloud row.
    // There is nothing to archive, so this tombstone can be acknowledged.
    if (!existing.rowCount) return null;

    const row = existing.rows[0];
    const cloudVersion = Number(row.version);
    if (!Number.isSafeInteger(cloudVersion) || cloudVersion < 1) {
      throw new SyncRequestError(500, 'Cloud record version is invalid.');
    }

    const alreadyDeleted = row.deleted_at !== null;

    if (sourceVersion < cloudVersion) {
      throw new SyncRequestError(
        409,
        'A newer cloud version exists. Refresh and resolve the record before retrying this delete.',
      );
    }

    // Repeated delivery of the same delete is idempotent.
    if (alreadyDeleted && sourceVersion === cloudVersion) {
      return row.id;
    }

    if (!alreadyDeleted && sourceVersion <= cloudVersion) {
      throw new SyncRequestError(
        409,
        'Delete version is not newer than the active cloud record. Refresh and retry.',
      );
    }

    const archived = await client.query(
      `UPDATE ${entityType}
       SET deleted_at = COALESCE(deleted_at, NOW()),
           deleted_by = $3,
           updated_at = NOW(),
           version = $4
       WHERE organization_id = $1
         AND sync_id = $2
         AND version = $5
       RETURNING id`,
      [organizationId, syncId, userId, sourceVersion, cloudVersion],
    );

    if (!archived.rowCount) {
      throw new SyncRequestError(
        409,
        'Cloud record changed during delete. Refresh and retry.',
      );
    }

    const archivedId = archived.rows[0].id;
    const cascadeTables = [];
    if (entityType === 'invoices') {
      cascadeTables.push(
        {
          table: 'invoice_items',
          whereSql: 'organization_id = $1 AND invoice_id = $2 AND deleted_at IS NULL',
        },
        {
          table: 'payments',
          whereSql: 'organization_id = $1 AND invoice_id = $2 AND deleted_at IS NULL',
        },
      );
    } else if (entityType === 'customers') {
      cascadeTables.push(
        {
          table: 'invoice_items',
          whereSql: `organization_id = $1 AND deleted_at IS NULL AND invoice_id IN (
            SELECT id FROM invoices WHERE organization_id = $1 AND customer_id = $2
          )`,
        },
        {
          table: 'invoices',
          whereSql: 'organization_id = $1 AND customer_id = $2 AND deleted_at IS NULL',
        },
        {
          table: 'payments',
          whereSql: 'organization_id = $1 AND customer_id = $2 AND deleted_at IS NULL',
        },
      );
    }

    for (const { table, whereSql } of cascadeTables) {
      await client.query(
        `UPDATE ${table}
         SET deleted_at = COALESCE(deleted_at, NOW()),
             deleted_by = $3,
             updated_at = NOW(),
             version = version + 1
         WHERE ${whereSql}`,
        [organizationId, archivedId, userId],
      );
    }

    return archivedId;
  }

  router.get('/status', (req, res) => {
    return res.json({ success: true, service: 'PS Tax Consultancy Cloud Sync API' });
  });

  router.post('/push', requireWriter, async (req, res) => {
    const records = req.body?.records;
    if (!Array.isArray(records) || records.length < 1 || records.length > 100) {
      return res.status(400).json({
        success: false,
        error: 'records must contain between 1 and 100 queue items.',
      });
    }

    let client;
    try {
      client = await pool.connect();
      await client.query('BEGIN');

      const results = [];
      let acceptedCount = 0;
      let firstFailureStatus = null;
      let firstFailureMsg = null;

      for (let i = 0; i < records.length; i++) {
        const record = records[i];
        if (!record || typeof record !== 'object' || Array.isArray(record)) {
          throw new SyncRequestError(400, 'Invalid queue item.');
        }

        const queueId = positiveInteger(record.queue_id, 'queue_id');
        const localId = positiveInteger(record.local_id, 'local_id');
        const recordVersion = positiveInteger(record.record_version, 'record_version');
        const entityType = record.entity_type;
        const operation = record.operation;
        const syncId = record.sync_id;

        if (!TABLES.has(entityType)) {
          throw new SyncRequestError(400, 'Unsupported sync entity.');
        }
        if (!['upsert', 'delete'].includes(operation)) {
          throw new SyncRequestError(400, 'Unsupported sync operation.');
        }
        if (typeof syncId !== 'string' || !UUID_RE.test(syncId)) {
          throw new SyncRequestError(400, 'Invalid sync_id.');
        }

        const spName = `sp_sync_item_${i}`;
        await client.query(`SAVEPOINT ${spName}`);
        try {
          let cloudId;
          if (operation === 'delete') {
            cloudId = await applyDelete(
              client, req.user.organizationId, entityType, syncId, recordVersion, req.user.uid,
            );
          } else {
            cloudId = await upsertRecord(
              client, req.user.organizationId, entityType, syncId, record.data,
            );
          }

          const numericCloudId = cloudId === null ? null : Number(cloudId);
          if (numericCloudId !== null && !Number.isSafeInteger(numericCloudId)) {
            throw new SyncRequestError(500, 'Cloud record ID exceeds the supported integer range.');
          }

          await client.query(`RELEASE SAVEPOINT ${spName}`);
          acceptedCount++;
          results.push({
            ok: true,
            queue_id: queueId,
            entity_type: entityType,
            local_id: localId,
            sync_id: syncId,
            operation,
            record_version: recordVersion,
            cloud_id: numericCloudId,
          });
        } catch (itemErr) {
          await client.query(`ROLLBACK TO SAVEPOINT ${spName}`).catch(() => {});
          await client.query(`RELEASE SAVEPOINT ${spName}`).catch(() => {});
          let errStatus = 500;
          let errMessage = 'Unable to sync record.';
          if (itemErr instanceof SyncRequestError) {
            errStatus = itemErr.status;
            errMessage = itemErr.message;
          } else if (itemErr?.code === '23505') {
            errStatus = 409;
            errMessage = 'A conflicting record already exists. Check invoice numbering and sync dependencies.';
          } else if (itemErr?.code === '23503') {
            errStatus = 409;
            errMessage = 'A related customer or invoice must sync first. Retry the queue in order.';
          } else if (itemErr?.code === '22003' || itemErr?.code === '22P02') {
            errStatus = 400;
            errMessage = 'Invalid numeric or format value in record.';
          }
          firstFailureStatus ??= errStatus;
          firstFailureMsg ??= errMessage;
          results.push({
            ok: false,
            queue_id: queueId,
            entity_type: entityType,
            local_id: localId,
            sync_id: syncId,
            operation,
            record_version: recordVersion,
            cloud_id: null,
            error_status: errStatus,
            error: errMessage,
          });
        }
      }

      if (acceptedCount === 0 && firstFailureMsg !== null) {
        await client.query('ROLLBACK').catch(() => {});
        return res.status(firstFailureStatus || 400).json({
          success: false,
          error: firstFailureMsg,
        });
      }

      await client.query('COMMIT');
      return res.json({ success: true, accepted: acceptedCount, results });
    } catch (error) {
      if (client) await client.query('ROLLBACK').catch(() => {});
      if (error instanceof SyncRequestError) {
        return res.status(error.status).json({ success: false, error: error.message });
      }

      console.error('Cloud sync push failed:', error.code || 'unknown');
      if (error.code === '23505') {
        return res.status(409).json({
          success: false,
          error: 'A conflicting record already exists. Check invoice numbering and sync dependencies.',
        });
      }
      if (error.code === '23503') {
        return res.status(409).json({
          success: false,
          error: 'A related customer or invoice must sync first. Retry the queue in order.',
        });
      }
      if (error.code === '22003' || error.code === '22P02') {
        return res.status(400).json({
          success: false,
          error: 'Invalid numeric or format value in sync payload.',
        });
      }
      return res.status(500).json({ success: false, error: 'Unable to sync records.' });
    } finally {
      if (client) client.release();
    }
  });

  return router;
}

module.exports = { createSyncRouter };
