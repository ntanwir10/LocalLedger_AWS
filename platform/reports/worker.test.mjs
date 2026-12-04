import assert from "node:assert/strict";
import test from "node:test";

import { createWorker } from "./worker.mjs";

const key = { ownerId: "owner", jobId: "a".repeat(64) };
const record = {
  messageId: "message",
  body: JSON.stringify({ keys: { ownerId: { S: key.ownerId }, jobId: { S: key.jobId } } }),
};
const range = { from: "2026-01-01", to: "2026-01-31" };
const transaction = {
  transactionId: "first", bookingDate: "2026-01-01", amountMinor: "100", currency: "USD", description: "line\nbreak",
};
const run = (worker, records = [record]) => worker({ Records: records });
const success = { batchItemFailures: [] };
const retry = { batchItemFailures: [{ itemIdentifier: record.messageId }] };

test("report worker retries lost status updates and recovers the original object after lease expiry", async () => {
  let now = 1;
  let job = { ...range, status: "QUEUED", attempts: 0 };
  let object;
  const worker = createWorker({
    clock: () => now,
    claimToken: () => `token-${now}`,
    store: {
      async claimReport(received, token, start, leaseUntil) {
        assert.deepEqual(received, key);
        assert.ok(leaseUntil - start > 60_000);
        if (job.status === "QUEUED" || (job.status === "RUNNING" && job.leaseUntil <= start)) {
          job = { ...job, status: "RUNNING", token, leaseUntil, attempts: job.attempts + 1 };
          return job;
        }
      },
      async getReport() {
        return job;
      },
      async reportObjectExists() {
        return typeof object === "string";
      },
      async listTransactions(owner, dates, limit, startKey) {
        assert.equal(owner, key.ownerId);
        assert.deepEqual(dates, range);
        assert.equal(limit, 100);
        assert.equal(job.attempts, 1);
        return startKey ? { items: [] } : { items: [transaction], lastKey: { next: true } };
      },
      async uploadReport(received, body) {
        assert.deepEqual(received, key);
        assert.equal(object, undefined);
        object = body;
      },
      async finishReport(received, token, status) {
        assert.deepEqual(received, key);
        assert.equal(token, job.token);
        if (job.attempts === 1) throw new Error("Transient status update error");
        job = { ...job, status };
      },
    },
  });
  assert.deepEqual(await run(worker), retry);
  assert.equal(object, `${JSON.stringify(transaction)}\n`);
  assert.deepEqual(await run(worker), retry);
  now = job.leaseUntil;
  assert.deepEqual(await run(worker), success);
  assert.equal(job.status, "SUCCEEDED");
  assert.deepEqual(await run(worker), success);
});

test("report worker finishes oversized reports and retries only failed messages", async () => {
  const finish = [];
  const worker = createWorker({
    store: {
      async claimReport() {
        return { ...range, attempts: 1 };
      },
      async listTransactions() {
        return { items: Array(100).fill({ ...transaction, description: "🌐".repeat(27_000) }) };
      },
      async finishReport(received, token, status, reason) {
        assert.deepEqual(received, key);
        assert.ok(token);
        finish.push([status, reason]);
      },
    },
  });
  assert.deepEqual(await run(worker, [record, { body: "invalid", messageId: "invalid-record" }]), {
    batchItemFailures: [{ itemIdentifier: "invalid-record" }],
  });
  assert.deepEqual(finish, [["FAILED", "SIZE_LIMIT_EXCEEDED"]]);
});
