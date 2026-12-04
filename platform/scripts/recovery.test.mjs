import assert from "node:assert/strict";
import test from "node:test";
import { GetCommand, QueryCommand, ScanCommand, UpdateCommand } from "@aws-sdk/lib-dynamodb";
import { SendMessageCommand } from "@aws-sdk/client-sqs";

import { deriveBookingKey, validTransactionId } from "../api/ledger.mjs";
import { backfillBookingKeys } from "./backfill-booking-keys.mjs";
import { reconcileReports } from "./reconcile-reports.mjs";

const table = "test-table";
const index = "test-index";
const queueUrl = "https://sqs.us-east-1.amazonaws.com/123456789012/reports";
const bookingDate = "2024-02-29";
const transaction = { ownerId: "owner", transactionId: "id#suffix", bookingDate };
const bookingKey = "2024-02-29#id#suffix";

test("booking keys enforce calendar dates and the DynamoDB sort key byte limit", () => {
  assert.equal(deriveBookingKey(bookingDate, transaction.transactionId), bookingKey);
  assert.equal(deriveBookingKey("2023-02-29", "id"), undefined);
  assert.equal(Buffer.byteLength(deriveBookingKey(bookingDate, "é".repeat(506) + "a")), 1024);
  assert.equal(deriveBookingKey(bookingDate, "é".repeat(507)), undefined);
  assert.equal(validTransactionId("x".repeat(1024)), true);
});

test("backfill dry-run paginates and reports missing, invalid, and conflicting rows", async () => {
  const lastKey = { ownerId: "owner", transactionId: "middle" };
  const ddb = { send: async (command) => {
    assert.ok(command instanceof ScanCommand);
    assert.equal(command.input.Limit, 100);
    assert.equal(command.input.ConsistentRead, true);
    if (!command.input.ExclusiveStartKey) {
      return { Items: [transaction], LastEvaluatedKey: lastKey };
    }
    assert.deepEqual(command.input.ExclusiveStartKey, lastKey);
    return { Items: [
      { ...transaction, transactionId: "bad-date", bookingDate: "2024-02-30" },
      { ...transaction, transactionId: "conflict", bookingKey: "conflicting" },
    ] };
  } };
  assert.deepEqual(await backfillBookingKeys({ ddb, table }), {
    scanned: 3, missing: 1, updated: 0, invalid: 1, conflicts: 1, changed: 0, missingFromIndex: 0,
  });
});

test("backfill applies only missing keys and detects concurrent changes", async () => {
  const changed = { ...transaction, transactionId: "changed" };
  const ddb = { send: async (command) => {
    if (command instanceof ScanCommand) return { Items: [transaction, changed, { ...transaction, bookingKey: "wrong" }] };
    assert.ok(command instanceof UpdateCommand);
    assert.equal(command.input.UpdateExpression, "SET #booking = :booking");
    assert.equal(command.input.ConditionExpression, "attribute_not_exists(#booking) AND #date = :date");
    assert.equal(command.input.ExpressionAttributeValues[":date"], bookingDate);
    if (command.input.Key.transactionId === changed.transactionId) {
      throw Object.assign(new Error(), { name: "ConditionalCheckFailedException" });
    }
    assert.deepEqual(command.input.Key, { ownerId: transaction.ownerId, transactionId: transaction.transactionId });
    assert.equal(command.input.ExpressionAttributeValues[":booking"], bookingKey);
  } };
  assert.deepEqual(await backfillBookingKeys({ ddb, table, apply: true }), {
    scanned: 3, missing: 2, updated: 1, invalid: 0, conflicts: 1, changed: 1, missingFromIndex: 0,
  });
});

test("booking verification queries the exact owner and booking key and checks the base ID", async () => {
  const second = { ...transaction, transactionId: "other", bookingKey: "2024-02-29#other" };
  const ddb = { send: async (command) => {
    if (command instanceof ScanCommand) return { Items: [{ ...transaction, bookingKey }, second] };
    assert.ok(command instanceof QueryCommand);
    assert.equal(command.input.IndexName, index);
    assert.equal(command.input.KeyConditionExpression, "#owner = :owner AND #booking = :booking");
    assert.equal(command.input.ExpressionAttributeValues[":owner"], transaction.ownerId);
    return { Items: [{ transactionId: transaction.transactionId }] };
  } };
  assert.equal((await backfillBookingKeys({ ddb, table, index })).missingFromIndex, 1);
});

test("report recovery paginates filtered scans and rechecks aged jobs before sending", async () => {
  const now = Date.parse("2026-12-04T04:00:00.000Z");
  const timestamp = "2026-12-04T03:45:00.000Z";
  const queued = { ownerId: "owner", jobId: "a".repeat(64), status: "QUEUED", createdAt: timestamp };
  const running = { ownerId: "owner", jobId: "b".repeat(64), status: "RUNNING", leaseUntil: Date.parse(timestamp) };
  const lastKey = { ownerId: "owner", jobId: "d".repeat(64) };
  const sent = [];
  const sqs = { send: async (command) => {
    assert.ok(command instanceof SendMessageCommand);
    assert.equal(command.input.QueueUrl, queueUrl);
    sent.push(JSON.parse(command.input.MessageBody));
  } };
  let apply = false;
  const ddb = { send: async (command) => {
    if (command instanceof ScanCommand) {
      assert.equal(command.input.Limit, 100);
      assert.equal(command.input.ExpressionAttributeValues[":cutoff"], timestamp);
      assert.equal(command.input.ExpressionAttributeValues[":cutoffTime"], running.leaseUntil);
      if (!command.input.ExclusiveStartKey) return { Items: [], ScannedCount: 100, LastEvaluatedKey: lastKey };
      assert.deepEqual(command.input.ExclusiveStartKey, lastKey);
      return { Items: [queued, running], ScannedCount: 4 };
    }
    assert.ok(apply && command instanceof GetCommand && command.input.ConsistentRead);
    return { Item: command.input.Key.jobId === queued.jobId ? { ...queued, status: "COMPLETE" } : running };
  } };
  assert.deepEqual(await reconcileReports({ ddb, sqs, table, queueUrl, now }), {
    scanned: 104, eligible: 2, sent: 0, invalid: 0, changed: 0,
  });
  apply = true;
  assert.deepEqual(await reconcileReports({ ddb, sqs, table, queueUrl, now, apply }), {
    scanned: 104, eligible: 2, sent: 1, invalid: 0, changed: 1,
  });
  assert.deepEqual(sent, [{ keys: { ownerId: { S: "owner" }, jobId: { S: running.jobId } } }]);
});
