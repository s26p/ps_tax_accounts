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
