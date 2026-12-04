import assert from "node:assert/strict";
import test from "node:test";

import { createStore } from "./storage.mjs";

const key = { ownerId: "owner", jobId: "a".repeat(64) };
const range = { from: "2026-01-01", to: "2026-01-31" };
const env = {
  TRANSACTIONS_TABLE_NAME: "transactions",
  TRANSACTIONS_DATE_INDEX: "date-index",
  REPORTS_TABLE_NAME: "jobs",
  REPORTS_BUCKET_NAME: "reports",
};

test("the DynamoDB store uses owner keys, bounded dates, and lease-checked transitions", async () => {
  const calls = [];
  const ddb = {
    async send(command) {
      calls.push(command.input);
      return {};
    },
  };
  const store = createStore({ env, ddb });
  await store.getTransaction(key.ownerId, "original-id");
  await store.listTransactions(key.ownerId, range, 5);
  await store.createReport(key, range);
  await store.claimReport(key, "lease", 2, 120_002);
  await store.finishReport(key, "lease", "SUCCEEDED");
  assert.deepEqual(calls[0].Key, { ownerId: key.ownerId, transactionId: "original-id" });
  assert.equal(calls[0].ConsistentRead, true);
  assert.equal(calls[1].IndexName, "date-index");
  assert.deepEqual(calls[1].ExpressionAttributeValues, {
    ":owner": key.ownerId, ":from": "2026-01-01#", ":to": "2026-01-31$",
  });
  assert.equal(calls[1].Limit, 5);
  assert.equal(calls[2].ConditionExpression, "attribute_not_exists(ownerId)");
  assert.equal(calls[3].ConditionExpression, "#status = :queued OR (#status = :running AND leaseUntil <= :now)");
  assert.equal(calls[4].ConditionExpression, "#status = :running AND leaseToken = :token");
  assert.equal(calls[4].ExpressionAttributeValues[":token"], "lease");
});

test("a duplicate creation reads the existing request and a duplicate upload preserves the original", async () => {
  const ddb = {
    async send(command) {
      if (command.constructor.name === "PutCommand") {
        throw Object.assign(new Error(), { name: "ConditionalCheckFailedException" });
      }
      assert.equal(command.input.ConsistentRead, true);
      assert.deepEqual(command.input.Key, key);
      return { Item: range };
    },
  };
  const s3 = {
    async send(command) {
      assert.equal(command.input.Bucket, env.REPORTS_BUCKET_NAME);
      if (command.constructor.name === "HeadObjectCommand") {
        throw Object.assign(new Error(), { $metadata: { httpStatusCode: 403 } });
      }
      assert.equal(command.input.IfNoneMatch, "*");
      throw Object.assign(new Error(), { $metadata: { httpStatusCode: 412 } });
    },
  };
  const store = createStore({
    env, ddb, s3,
    async sign(client, command, options) {
      assert.equal(client, s3);
      assert.equal(command.constructor.name, "GetObjectCommand");
      assert.match(command.input.Key, new RegExp(`^reports/[0-9a-f]{64}/${key.jobId}\\.ndjson$`));
      assert.equal(options.expiresIn, 300);
      return "signed";
    },
  });
  assert.equal(await store.createReport(key, range), true);
  assert.equal(await store.createReport(key, { ...range, to: "2026-01-02" }), false);
  assert.equal(await store.reportObjectExists(key), false);
  await store.uploadReport(key, "");
  assert.equal(await store.downloadUrl(key), "signed");
});
