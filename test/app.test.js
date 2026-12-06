const { test, before, after } = require('node:test');
const assert = require('node:assert');
const app = require('../src/app');

let server;
let base;

before(async () => {
  await new Promise((resolve) => {
    server = app.listen(0, () => {
      base = `http://127.0.0.1:${server.address().port}`;
      resolve();
    });
  });
});

after(() => {
  server.close();
});

test('GET / returns project title', async () => {
  const res = await fetch(`${base}/`);
  assert.strictEqual(res.status, 200);
  assert.strictEqual(await res.text(), 'DevOps Final Project');
});

test('GET /health returns status ok', async () => {
  const res = await fetch(`${base}/health`);
  assert.strictEqual(res.status, 200);
  assert.deepStrictEqual(await res.json(), { status: 'ok' });
});

test('GET /metrics exposes Prometheus metrics', async () => {
  const res = await fetch(`${base}/metrics`);
  assert.strictEqual(res.status, 200);
  const body = await res.text();
  assert.match(body, /process_cpu_user_seconds_total/);
  assert.match(body, /http_requests_total/);
});

// Проверка подключения к PostgreSQL (сервисный контейнер в CI).
// Локально пропускается, если DATABASE_URL не задан.
test(
  'PostgreSQL service is reachable',
  { skip: !process.env.DATABASE_URL && 'DATABASE_URL is not set' },
  async () => {
    const { Client } = require('pg');
    const db = new Client({ connectionString: process.env.DATABASE_URL });
    await db.connect();
    const result = await db.query('SELECT 1 AS ok');
    await db.end();
    assert.strictEqual(result.rows[0].ok, 1);
  }
);
