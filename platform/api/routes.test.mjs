import assert from "node:assert/strict";
import test from "node:test";

import { createHandler } from "./index.mjs";

const env = {
  LEDGER_OWNER_CLAIM: "ledger_uid",
  LEDGER_READ_SCOPE: "ledger/read",
  REPORT_WRITE_SCOPE: "ledger/report",
  LEDGER_DATE_INDEX_READY: "true",
};
const range = { from: "2026-01-01", to: "2026-01-31" };
const transaction = {
  transactionId: "legacy-key", bookingDate: "2026-01-03", amountMinor: "-501", currency: "USD",
};

function event(routeKey, fields, owner = "owner-1", scopes = [env.LEDGER_READ_SCOPE]) {
  return {
    routeKey,
    ...fields,
    requestContext: { authorizer: { jwt: { claims: { sub: "external-sub", ledger_uid: owner }, scopes } } },
  };
}

test("transaction detail reads legacy IDs in the token's owner partition while date routes are gated", async () => {
  const handler = createHandler({
    env: { ...env, LEDGER_DATE_INDEX_READY: "false" },
    store: {
      async getTransaction(owner, id) {
        assert.equal(owner, "owner-1");
        assert.equal(id, "legacy-key");
        return { ...transaction, ownerId: owner, privateField: "hidden" };
      },
    },
  });
  const route = "GET /api/transactions/{transactionId}";
  const pathParameters = { transactionId: "legacy-key", ownerId: "another-owner" };
  const result = await handler(event(route, { pathParameters }));
  assert.equal(result.statusCode, 200);
  assert.deepEqual(JSON.parse(result.body), transaction);
  assert.equal((await handler({ routeKey: route, pathParameters })).statusCode, 401);
  assert.equal((await handler(event(route, { pathParameters }, " "))).statusCode, 403);
  assert.equal((await handler(event(route, { pathParameters }, "owner-1", ["ledger/read.other"]))).statusCode, 403);
  assert.equal((await handler(event("GET /api/transactions"))).statusCode, 503);
  assert.equal((await handler(event("POST /api/reports", {}, "owner-1", [env.REPORT_WRITE_SCOPE]))).statusCode, 503);
});

test("transaction pagination binds a cursor to owner, date range, and limit", async () => {
  const lastKey = { ownerId: "owner-1", transactionId: "legacy-key", bookingKey: "2026-01-03#legacy-key" };
  const calls = [];
  const handler = createHandler({
    env,
    store: {
      async listTransactions(...args) {
        calls.push(args);
        return { items: [transaction], lastKey: args[3] ? undefined : lastKey };
      },
    },
  });
  const query = (params, owner) => event("GET /api/transactions", { queryStringParameters: params }, owner);
  const first = JSON.parse((await handler(query({ ...range, limit: "1" }))).body);
  assert.deepEqual(first.transactions, [transaction]);
  const next = { ...range, limit: "1", cursor: first.nextCursor };
  assert.equal(JSON.parse((await handler(query(next))).body).nextCursor, null);
  assert.equal((await handler(query(next, "owner-2"))).statusCode, 400);
  assert.equal((await handler(query({ ...next, to: "2026-01-30" }))).statusCode, 400);
  assert.equal((await handler(query({ ...next, limit: "2" }))).statusCode, 400);
  assert.deepEqual(calls, [["owner-1", range, 1, undefined], ["owner-1", range, 1, lastKey]]);
});

test("report submissions are scoped and status only signs successful owner-owned downloads", async () => {
  const jobs = new Map();
  const jobKey = ({ ownerId, jobId }) => JSON.stringify([ownerId, jobId]);
  const handler = createHandler({
    env,
    store: {
      async createReport(key, dates) {
        const existing = jobs.get(jobKey(key));
        if (existing) return existing.from === dates.from && existing.to === dates.to;
        jobs.set(jobKey(key), { ...dates, status: "QUEUED", createdAt: "2026-01-01T00:00:00.000Z" });
        return true;
      },
      async getReport(key) {
        return jobs.get(jobKey(key));
      },
      async countActiveReports() {
        return 0;
      },
      async downloadUrl(key) {
        assert.equal(key.ownerId, "owner-1");
        return "https://example.test/signed";
      },
    },
  });
  const create = (body, headers = { "Idempotency-Key": "report-1" }, owner, scopes = [env.REPORT_WRITE_SCOPE]) =>
    event("POST /api/reports", { headers, body: JSON.stringify(body) }, owner, scopes);
  assert.equal((await handler(create(range, {}))).statusCode, 400);
  assert.equal((await handler(create(range, undefined, "owner-1", [env.LEDGER_READ_SCOPE]))).statusCode, 403);
  const first = await handler(create({ ...range, ownerId: "owner-2" }));
  const { jobId } = JSON.parse(first.body);
  assert.equal(first.statusCode, 202);
  assert.equal(JSON.parse((await handler(create(range))).body).jobId, jobId);
  assert.equal((await handler(create({ ...range, to: "2026-01-02" }))).statusCode, 409);
  assert.notEqual(JSON.parse((await handler(create(range, undefined, "owner-2"))).body).jobId, jobId);
  const status = (owner) => event("GET /api/reports/{jobId}", { pathParameters: { jobId } }, owner);
  assert.equal((await handler(status("owner-2"))).statusCode, 404);
  assert.equal(JSON.parse((await handler(status())).body).downloadUrl, undefined);
  jobs.get(jobKey({ ownerId: "owner-1", jobId })).status = "SUCCEEDED";
  const succeeded = await handler(status());
  assert.equal(succeeded.headers["cache-control"], "no-store");
  assert.equal(JSON.parse(succeeded.body).downloadUrl, "https://example.test/signed");
  assert.equal(JSON.parse(succeeded.body).downloadExpiresIn, 300);
});

test("report creation caps new active jobs but still honours idempotent retries", async () => {
  const jobs = new Map();
  let active = 0;
  const handler = createHandler({
    env,
    store: {
      async getReport({ jobId }) { return jobs.get(jobId); },
      async countActiveReports() { return active; },
      async createReport({ jobId }, dates) { jobs.set(jobId, dates); return true; },
    },
  });
  const create = (key, body = range) => handler(event("POST /api/reports", {
    headers: { "Idempotency-Key": key }, body: JSON.stringify(body),
  }, "owner-1", [env.REPORT_WRITE_SCOPE]));
  const first = await create("a");
  assert.equal(first.statusCode, 202);
  active = 5;
  const retry = await create("a");
  assert.equal(retry.statusCode, 202);
  assert.equal(retry.body, first.body);
  assert.equal((await create("a", { ...range, to: "2026-01-02" })).statusCode, 409);
  const capped = await create("b");
  assert.equal(capped.statusCode, 429);
  assert.deepEqual(JSON.parse(capped.body), { message: "Too many reports in progress" });
  active = 4;
  assert.equal((await create("b")).statusCode, 202);
});

test("expired reports are hidden before DynamoDB TTL deletes them", async () => {
  const jobId = "a".repeat(64);
  const report = { ...range, status: "SUCCEEDED", createdAt: "2026-01-01T00:00:00.000Z" };
  let stored = { ...report, expiresAt: Math.floor(Date.now() / 1000) - 1 };
  const handler = createHandler({
    env,
    store: { async getReport() { return stored; }, async downloadUrl() { return "https://example.test/signed"; } },
  });
  const get = () => handler(event("GET /api/reports/{jobId}", { pathParameters: { jobId } }));
  assert.equal((await get()).statusCode, 404);
  stored = { ...report, expiresAt: Math.floor(Date.now() / 1000) + 60 };
  assert.equal((await get()).statusCode, 200);
});

test("unexpected errors log one safe line and return a generic 500", async (t) => {
  const logs = [];
  t.mock.method(console, "error", (line) => logs.push(line));
  const handler = createHandler({
    env,
    store: { async getTransaction() { throw Object.assign(new Error("boom"), { name: "SomeError" }); } },
  });
  const route = "GET /api/transactions/{transactionId}";
  const result = await handler(event(route, { pathParameters: { transactionId: "secret-id" }, body: "secret-body" }));
  assert.equal(result.statusCode, 500);
  assert.deepEqual(JSON.parse(result.body), { message: "Internal server error" });
  assert.deepEqual(logs.map((line) => JSON.parse(line)), [{ event: "api_error", route, error: "SomeError", message: "boom" }]);
  assert.equal((await handler(event(route, { pathParameters: { transactionId: "" } }))).statusCode, 400);
  assert.equal(logs.length, 1);
});
