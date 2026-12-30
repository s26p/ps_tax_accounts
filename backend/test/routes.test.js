const test = require('node:test');
const assert = require('node:assert/strict');
const express = require('express');

const { createCustomersRouter } = require('../customers_routes');
const { createSyncRouter } = require('../sync_routes');

function createTestServer(mountRouter) {
  const app = express();
  app.use(express.json());
  app.use(mountRouter);
  return new Promise((resolve) => {
    const server = app.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      resolve({
        baseUrl: `http://127.0.0.1:${addr.port}`,
        close: () => new Promise((r) => server.close(r)),
      });
    });
  });
}

function fakeAuth(role = 'owner') {
  return (req, _res, next) => {
    req.user = {
      uid: 'test-uid-1',
      organizationId: 'ps-tax-consultancy-210bf',
      organizationRole: role,
    };
    next();
  };
}

test('customers router rejects invalid IDs and read-only employee writes', async () => {
  const mockPool = {
    query: async () => ({ rows: [], rowCount: 0 }),
    connect: async () => ({
      query: async () => ({ rows: [], rowCount: 0 }),
      release: () => {},
    }),
  };

  const empServer = await createTestServer(
    createCustomersRouter({ pool: mockPool, requireFirebaseAuth: fakeAuth('employee') }),
  );
  try {
    const badIdRes = await fetch(`${empServer.baseUrl}/abc`);
    assert.equal(badIdRes.status, 400);

    const overflowIdRes = await fetch(`${empServer.baseUrl}/9223372036854775808`);
    assert.equal(overflowIdRes.status, 400);

    const forbiddenPost = await fetch(`${empServer.baseUrl}/`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ name: 'Test Client', mobile: '9876543210' }),
    });
    assert.equal(forbiddenPost.status, 403);
  } finally {
    await empServer.close();
  }
});

test('customers router returns 500 on unexpected non-validation errors without leaking message', async () => {
  const brokenPool = {
    query: async () => {
      throw new TypeError('internal secret detail');
    },
  };
  const ownerServer = await createTestServer(
    createCustomersRouter({ pool: brokenPool, requireFirebaseAuth: fakeAuth('owner') }),
  );
  try {
    const res = await fetch(`${ownerServer.baseUrl}/`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ name: 'Test Co', mobile: '9876543210' }),
    });
    assert.equal(res.status, 500);
    const json = await res.json();
    assert.equal(json.error, 'Unable to create customer.');
  } finally {
    await ownerServer.close();
  }
});

test('customers router maps unique violations to 409 conflict', async () => {
  const mockPool = {
    query: async () => {
      const err = new Error('duplicate');
      err.code = '23505';
      throw err;
    },
  };
  const ownerServer = await createTestServer(
    createCustomersRouter({ pool: mockPool, requireFirebaseAuth: fakeAuth('owner') }),
  );
  try {
    const res = await fetch(`${ownerServer.baseUrl}/`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ name: 'Duplicate Co', mobile: '9876543210' }),
    });
    assert.equal(res.status, 409);
    const json = await res.json();
    assert.equal(json.success, false);
  } finally {
    await ownerServer.close();
  }
});

test('sync router normalizes legacy GST type aliases and enforces tombstone version guard', async () => {
  const capturedQueries = [];
  const fakeClient = {
    query: async (sql, params) => {
      capturedQueries.push({ sql, params });
      if (sql === 'BEGIN' || sql === 'COMMIT' || sql === 'ROLLBACK') {
        return { rows: [], rowCount: 0 };
      }
      if (sql.includes('FROM customers WHERE organization_id')) {
        return { rows: [{ id: 101 }], rowCount: 1 };
      }
      if (sql.includes('INSERT INTO invoices')) {
        return { rows: [{ id: 505 }], rowCount: 1 };
      }
      return { rows: [{ id: 1 }], rowCount: 1 };
    },
    release: () => {},
  };
  const mockPool = {
    connect: async () => fakeClient,
  };

  const syncServer = await createTestServer(
    createSyncRouter({ pool: mockPool, requireFirebaseAuth: fakeAuth('admin') }),
  );
  try {
    const syncId = '550e8400-e29b-41d4-a716-446655440000';
    const custSyncId = '660e8400-e29b-41d4-a716-446655440000';
    const res = await fetch(`${syncServer.baseUrl}/push`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        records: [
          {
            queue_id: 1,
            local_id: 12,
            record_version: 2,
            entity_type: 'invoices',
            operation: 'upsert',
            sync_id: syncId,
            data: {
              customer_sync_id: custSyncId,
              invoice_number: 'PSTC-INV-0001',
              invoice_date: '2026-04-10',
              service: 'GST Filing',
              gst_type: 'INTER-STATE',
              subtotal: 1000,
              gst_amount: 180,
              total: 1180,
              version: 2,
            },
          },
        ],
      }),
    });

    assert.equal(res.status, 200);
    const json = await res.json();
    assert.equal(json.accepted, 1);

    const insertInv = capturedQueries.find((q) => q.sql.includes('INSERT INTO invoices'));
    assert.ok(insertInv, 'Expected invoices upsert query');
    assert.ok(
      insertInv.params.includes('INTERSTATE'),
      `Expected normalized INTERSTATE in params, got ${JSON.stringify(insertInv.params)}`,
    );
    assert.ok(
      insertInv.sql.includes('deleted_at IS NULL OR EXCLUDED.version > invoices.version'),
      'Expected tombstone resurrection protection in ON CONFLICT clause',
    );

    const itemsRes = await fetch(`${syncServer.baseUrl}/push`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        records: [
          {
            queue_id: 2,
            local_id: 13,
            record_version: 1,
            entity_type: 'invoices',
            operation: 'upsert',
            sync_id: '770e8400-e29b-41d4-a716-446655440000',
            data: {
              customer_sync_id: custSyncId,
              invoice_number: 'PSTC-EST-0001',
              invoice_date: '2026-04-11',
              service: 'Retainer',
              doc_type: 'QUOTATION',
              tax_inclusive: 1,
              discount_amount: 50,
              subtotal: 1000,
              gst_amount: 171,
              total: 1121,
              version: 1,
              items: [
                {
                  service: 'Retainer',
                  sac_code: '998233',
                  quantity: 1,
                  rate: 1000,
                  gst_percent: 18,
                  subtotal: 950,
                  gst_amount: 171,
                  total: 1121,
                },
              ],
            },
          },
        ],
      }),
    });
    assert.equal(itemsRes.status, 200);
    assert.ok(
      capturedQueries.some((q) => q.sql.includes('UPDATE invoice_items')),
      'Expected prior child items soft-delete before re-inserting',
    );
    assert.ok(
      capturedQueries.some((q) => q.sql.includes('INSERT INTO invoice_items')),
      'Expected child invoice_items insert on invoice upsert',
    );
  } finally {
    await syncServer.close();
  }
});

test('sync router rejects invalid queue sizes and unsupported entities', async () => {
  const mockPool = {
    connect: async () => ({
      query: async () => ({ rows: [], rowCount: 0 }),
      release: () => {},
    }),
  };
  const syncServer = await createTestServer(
    createSyncRouter({ pool: mockPool, requireFirebaseAuth: fakeAuth('owner') }),
  );
  try {
    const emptyRes = await fetch(`${syncServer.baseUrl}/push`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ records: [] }),
    });
    assert.equal(emptyRes.status, 400);

    const badTableRes = await fetch(`${syncServer.baseUrl}/push`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        records: [
          {
            queue_id: 1,
            local_id: 1,
            record_version: 1,
            entity_type: 'unknown_table',
            operation: 'upsert',
            sync_id: '550e8400-e29b-41d4-a716-446655440000',
            data: {},
          },
        ],
      }),
    });
    assert.equal(badTableRes.status, 400);
  } finally {
    await syncServer.close();
  }
});

test('customers router escapes ILIKE wildcards and supports dsc_expiry_date and dob', async () => {
  const captured = [];
  const mockPool = {
    query: async (sql, params) => {
      captured.push({ sql, params });
      if (sql.includes('FROM customers') && sql.includes('ILIKE')) {
        return {
          rows: [
            {
              id: 10,
              sync_id: '110e8400-e29b-41d4-a716-446655440000',
              name: 'A_B Tax % Client',
              mobile: '9876543210',
              dsc_expiry_date: '2027-03-31',
              dob: '1990-05-12',
              version: 1,
            },
          ],
          rowCount: 1,
        };
      }
      if (sql.includes('INSERT INTO customers')) {
        return {
          rows: [
            {
              id: 11,
              sync_id: '220e8400-e29b-41d4-a716-446655440000',
              name: 'Karthik',
              business_name: null,
              mobile: '9123456789',
              email: null,
              address: null,
              gstin: null,
              pan: null,
              dsc_expiry_date: '2027-12-31',
              dob: '1988-01-15',
              version: 1,
              created_at: new Date().toISOString(),
            },
          ],
          rowCount: 1,
        };
      }
      return { rows: [], rowCount: 0 };
    },
  };

  const server = await createTestServer(
    createCustomersRouter({ pool: mockPool, requireFirebaseAuth: fakeAuth('admin') }),
  );
  try {
    const searchRes = await fetch(`${server.baseUrl}/?search=${encodeURIComponent('A_B%')}`);
    assert.equal(searchRes.status, 200);
    const searchQuery = captured.find((q) => q.sql.includes('ILIKE'));
    assert.ok(searchQuery, 'Expected ILIKE query');
    assert.ok(searchQuery.sql.includes("ESCAPE '\\'"), 'Expected SQL ESCAPE clause');
    assert.ok(searchQuery.sql.includes('dsc_expiry_date'), 'Expected dsc_expiry_date in SELECT');
    assert.equal(searchQuery.params[1], '%A\\_B\\%%');

    const createRes = await fetch(`${server.baseUrl}/`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        name: 'Karthik',
        mobile: '9123456789',
        dsc_expiry_date: '2027-12-31',
        dob: '1988-01-15',
      }),
    });
    assert.equal(createRes.status, 201);
    const createJson = await createRes.json();
    assert.equal(createJson.customer.dsc_expiry_date, '2027-12-31');
    assert.equal(createJson.customer.dob, '1988-01-15');
  } finally {
    await server.close();
  }
});

test('sync router preserves tds_amount, resolves converted_from_id, and cascades soft-delete', async () => {
  const queries = [];
  const fakeClient = {
    query: async (sql, params) => {
      queries.push({ sql, params });
      if (sql === 'BEGIN' || sql === 'COMMIT' || sql === 'ROLLBACK') {
        return { rows: [], rowCount: 0 };
      }
      if (sql.includes('FROM customers WHERE organization_id')) {
        return { rows: [{ id: 101 }], rowCount: 1 };
      }
      if (sql.includes('FROM invoices')) {
        return { rows: [{ id: 500, customer_id: 101 }], rowCount: 1 };
      }
      if (sql.includes('INSERT INTO payments')) {
        return { rows: [{ id: 700 }], rowCount: 1 };
      }
      if (sql.includes('INSERT INTO invoices')) {
        return { rows: [{ id: 501 }], rowCount: 1 };
      }
      if (sql.includes('SELECT id, version, deleted_at')) {
        return { rows: [{ id: 101, version: 1, deleted_at: null }], rowCount: 1 };
      }
      if (sql.includes('UPDATE customers') && sql.includes('RETURNING id')) {
        return { rows: [{ id: 101 }], rowCount: 1 };
      }
      return { rows: [{ id: 1 }], rowCount: 1 };
    },
    release: () => {},
  };

  const syncServer = await createTestServer(
    createSyncRouter({
      pool: { connect: async () => fakeClient },
      requireFirebaseAuth: fakeAuth('admin'),
    }),
  );

  try {
    const custSyncId = '660e8400-e29b-41d4-a716-446655440000';
    const invSyncId = '770e8400-e29b-41d4-a716-446655440000';
    const quoteSyncId = '880e8400-e29b-41d4-a716-446655440000';
    const paySyncId = '990e8400-e29b-41d4-a716-446655440000';

    const pushRes = await fetch(`${syncServer.baseUrl}/push`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        records: [
          {
            queue_id: 1,
            local_id: 21,
            record_version: 1,
            entity_type: 'invoices',
            operation: 'upsert',
            sync_id: invSyncId,
            data: {
              customer_sync_id: custSyncId,
              converted_from_sync_id: quoteSyncId,
              invoice_number: 'PSTC-INV-0002',
              invoice_date: '2026-04-12',
              service: 'ITR Filing',
              gst_type: 'LOCAL',
              subtotal: 1000,
              gst_amount: 180,
              total: 1180,
              version: 1,
            },
          },
          {
            queue_id: 2,
            local_id: 31,
            record_version: 1,
            entity_type: 'payments',
            operation: 'upsert',
            sync_id: paySyncId,
            data: {
              customer_sync_id: custSyncId,
              invoice_sync_id: invSyncId,
              amount: 1080,
              tds_amount: 100,
              payment_date: '2026-04-12',
              payment_mode: 'UPI',
              version: 1,
            },
          },
          {
            queue_id: 3,
            local_id: 10,
            record_version: 2,
            entity_type: 'customers',
            operation: 'delete',
            sync_id: custSyncId,
          },
        ],
      }),
    });

    assert.equal(pushRes.status, 200);
    const parentLookup = queries.find((q) => q.sql.includes('FROM customers WHERE organization_id'));
    assert.ok(parentLookup.sql.includes('deleted_at IS NULL'), 'Expected active parent lookup');

    const insertInv = queries.find((q) => q.sql.includes('INSERT INTO invoices'));
    assert.ok(insertInv.sql.includes('converted_from_id'));
    assert.ok(insertInv.params.includes(500));

    const insertPay = queries.find((q) => q.sql.includes('INSERT INTO payments'));
    assert.ok(insertPay.sql.includes('tds_amount'));
    assert.ok(insertPay.params.includes(100));

    assert.ok(
      queries.some((q) => q.sql.includes('UPDATE invoice_items') && q.sql.includes('deleted_at')),
      'Expected cascade soft-delete on invoice_items',
    );
    assert.ok(
      queries.some((q) => q.sql.includes('UPDATE invoices') && q.sql.includes('customer_id = $2')),
      'Expected cascade soft-delete on invoices',
    );
    assert.ok(
      queries.some((q) => q.sql.includes('UPDATE payments') && q.sql.includes('customer_id = $2')),
      'Expected cascade soft-delete on payments',
    );
  } finally {
    await syncServer.close();
  }
});

test('sync router rejects upsert against archived cloud row with 409 & isolates partial batch failures', async () => {
  const queries = [];
  const fakeClient = {
    query: async (sql, params) => {
      queries.push({ sql, params });
      if (
        sql === 'BEGIN' ||
        sql === 'COMMIT' ||
        sql === 'ROLLBACK' ||
        sql.startsWith('SAVEPOINT') ||
        sql.startsWith('RELEASE SAVEPOINT') ||
        sql.startsWith('ROLLBACK TO SAVEPOINT')
      ) {
        return { rows: [], rowCount: 0 };
      }
      if (sql.includes('INSERT INTO customers')) {
        if (params && params[1] === '11111111-1111-4111-8111-111111111111') {
          return { rows: [], rowCount: 0 };
        }
        return { rows: [{ id: 202 }], rowCount: 1 };
      }
      if (sql.includes('SELECT id, deleted_at FROM customers')) {
        return { rows: [{ id: 101, deleted_at: '2026-12-20T00:00:00Z' }], rowCount: 1 };
      }
      return { rows: [], rowCount: 0 };
    },
    release: () => {},
  };

  const syncServer = await createTestServer(
    createSyncRouter({
      pool: { connect: async () => fakeClient },
      requireFirebaseAuth: fakeAuth('admin'),
    }),
  );

  try {
    const res = await fetch(`${syncServer.baseUrl}/push`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        records: [
          {
            queue_id: 10,
            local_id: 1,
            record_version: 1,
            entity_type: 'customers',
            operation: 'upsert',
            sync_id: '11111111-1111-4111-8111-111111111111',
            data: { name: 'Archived Client', mobile: '9999900001', version: 1 },
          },
          {
            queue_id: 11,
            local_id: 2,
            record_version: 1,
            entity_type: 'customers',
            operation: 'upsert',
            sync_id: '22222222-2222-4222-8222-222222222222',
            data: { name: 'Healthy Client', mobile: '9999900002', version: 1 },
          },
        ],
      }),
    });

    assert.equal(res.status, 200);
    const json = await res.json();
    assert.equal(json.accepted, 1);
    assert.equal(json.results[0].ok, false);
    assert.equal(json.results[0].error_status, 409);
    assert.equal(json.results[1].ok, true);
    assert.equal(json.results[1].cloud_id, 202);
  } finally {
    await syncServer.close();
  }
});
