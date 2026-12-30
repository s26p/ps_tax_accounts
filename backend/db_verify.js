// PSTC_IPV6_NETWORK_FIX
const dns = require('node:dns');
const net = require('node:net');

dns.setDefaultResultOrder('ipv6first');
net.setDefaultAutoSelectFamily(false);

const fs = require('fs');
const path = require('path');
require('dotenv').config({ path: path.join(__dirname, '.env') });

const { Pool } = require('pg');

const ORG_ID = process.env.ORGANIZATION_ID || 'ps-tax-consultancy-210bf';

const EXPECTED_TABLES = [
  'organizations',
  'organization_members',
  'customers',
  'invoices',
  'invoice_items',
  'payments',
  'invoice_sequence',
];

async function main() {
  let pool;
  let client;
  let transactionOpen = false;

  try {
    for (const key of ['PGHOST', 'PGPORT', 'PGDATABASE', 'PGUSER', 'PGPASSWORD_B64']) {
      if (!process.env[key]) {
        throw new Error(`Database configuration is incomplete (${key}).`);
      }
    }

    const pgPort = Number(process.env.PGPORT);
    if (!Number.isInteger(pgPort) || pgPort < 1 || pgPort > 65535) {
      throw new Error('Invalid PostgreSQL port.');
    }

    const password = Buffer.from(
      process.env.PGPASSWORD_B64 || '',
      'base64',
    ).toString('utf8');

    const caPath = path.resolve(
      __dirname,
      process.env.PG_CA_FILE || 'ca.pem',
    );

    if (!password || !fs.existsSync(caPath)) {
      throw new Error('Database configuration is incomplete.');
    }

    pool = new Pool({
      host: process.env.PGHOST,
      port: pgPort,
      database: process.env.PGDATABASE,
      user: process.env.PGUSER,
      password,
      ssl: {
        ca: fs.readFileSync(caPath, 'utf8'),
        rejectUnauthorized: true,
        ...(net.isIP(process.env.PGHOST) === 0
          ? { servername: process.env.PGHOST }
          : {}),
      },
      max: 1,
      connectionTimeoutMillis: 15000,
    });

    client = await pool.connect();

    const tables = await client.query(
      `SELECT table_name
       FROM information_schema.tables
       WHERE table_schema = 'public'
         AND table_name = ANY($1::text[])
       ORDER BY table_name`,
      [EXPECTED_TABLES],
    );

    if (tables.rowCount !== EXPECTED_TABLES.length) {
      throw new Error('Expected tables verification failed.');
    }

    console.log('Database Tables: 7 / 7 VERIFIED');

    const requiredColumns = [
      ['customers', 'sync_id'],
      ['customers', 'gst_scheme'],
      ['customers', 'dsc_expiry_date'],
      ['customers', 'dob'],
      ['invoices', 'sync_id'],
      ['invoices', 'govt_fee_reimbursement'],
      ['invoice_items', 'sac_code'],
      ['payments', 'tds_amount'],
    ];
    for (const [tbl, col] of requiredColumns) {
      const colCheck = await client.query(
        `SELECT 1 FROM information_schema.columns
         WHERE table_schema = 'public' AND table_name = $1 AND column_name = $2`,
        [tbl, col],
      );
      if (!colCheck.rowCount) {
        throw new Error(`Missing required schema column ${tbl}.${col}`);
      }
    }
    console.log('Required Sync & Tax Columns: 8 / 8 VERIFIED');

    const organization = await client.query(
      'SELECT id FROM organizations WHERE id = $1',
      [ORG_ID],
    );

    if (organization.rowCount !== 1) {
      throw new Error('Organization record is missing.');
    }

    console.log('Organization Record: VERIFIED');

    const sequenceBefore = await client.query(
      'SELECT next_number FROM invoice_sequence WHERE organization_id = $1',
      [ORG_ID],
    );

    if (sequenceBefore.rowCount !== 1) {
      throw new Error('Invoice sequence record is missing.');
    }

    console.log('Invoice Sequence Record: VERIFIED');

    const functionCheck = await client.query(
      `SELECT to_regprocedure(
         'public.allocate_pstc_invoice_number(text)'
       ) IS NOT NULL AS installed`,
    );

    if (!functionCheck.rows[0].installed) {
      throw new Error('Invoice number function is missing.');
    }

    console.log('Invoice Number Function: VERIFIED');

    // Test the function inside a transaction and roll it back.
    await client.query('BEGIN');
    transactionOpen = true;

    const testNumber = await client.query(
      'SELECT public.allocate_pstc_invoice_number($1) AS invoice_number',
      [ORG_ID],
    );

    const invoiceNumber = testNumber.rows[0].invoice_number;

    if (!/^PSTC-INV-\d{4,}$/.test(invoiceNumber)) {
      throw new Error('Invoice number format verification failed.');
    }

    await client.query('ROLLBACK');
    transactionOpen = false;

    const sequenceAfter = await client.query(
      'SELECT next_number FROM invoice_sequence WHERE organization_id = $1',
      [ORG_ID],
    );

    if (
      sequenceBefore.rows[0].next_number !==
      sequenceAfter.rows[0].next_number
    ) {
      throw new Error('Test rollback did not preserve the sequence.');
    }

    console.log('Invoice Number Generation: PASSED');
    console.log('Test transaction: ROLLED BACK');
    console.log('Permanent invoice number: NOT consumed');

    const memberCount = await client.query(
      'SELECT COUNT(*)::int AS total FROM organization_members WHERE organization_id = $1',
      [ORG_ID],
    );

    console.log(
      'Organization Members:',
      memberCount.rows[0].total,
      '(membership setup pending)',
    );

    console.log('\nDATABASE VERIFICATION: PASSED');
  } catch (error) {
    if (transactionOpen && client) {
      await client.query('ROLLBACK').catch(() => {});
    }

    console.error('\nDATABASE VERIFICATION: FAILED');
    console.error('Error code:', error.code || 'UNKNOWN');
    console.error('Error type:', error.name || 'Error');

    process.exitCode = 1;
  } finally {
    if (client) client.release();
    if (pool) await pool.end().catch(() => {});
  }
}

main();