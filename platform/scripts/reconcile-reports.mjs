import { parseArgs } from "node:util";
import { DynamoDBClient } from "@aws-sdk/client-dynamodb";
import { DynamoDBDocumentClient, GetCommand, ScanCommand } from "@aws-sdk/lib-dynamodb";
import { SendMessageCommand, SQSClient } from "@aws-sdk/client-sqs";

import { JOB_ID, validOwner } from "../api/ledger.mjs";

function isAged(item, cutoff, cutoffTime) {
  if (item?.status === "RUNNING") {
    return Number.isSafeInteger(item.leaseUntil) && item.leaseUntil <= cutoffTime;
  }
  if (item?.status !== "QUEUED") return false;
  const timestamp = item.createdAt;
  if (typeof timestamp !== "string" || timestamp.length !== 24) return false;
  const time = Date.parse(timestamp);
  return Number.isFinite(time) && new Date(time).toISOString() === timestamp && timestamp <= cutoff;
}

export async function reconcileReports({ ddb, sqs, table, queueUrl, apply = false, olderThanMinutes = 15, now = Date.now() }) {
  const cutoffTime = now - olderThanMinutes * 60_000;
  const cutoff = new Date(cutoffTime).toISOString();
  const counts = { scanned: 0, eligible: 0, sent: 0, invalid: 0, changed: 0 };
  let lastKey;
  do {
    const page = await ddb.send(new ScanCommand({
      TableName: table,
      ConsistentRead: true,
      FilterExpression: "(#status = :queued AND createdAt <= :cutoff) OR (#status = :running AND leaseUntil <= :cutoffTime)",
      ExpressionAttributeNames: { "#status": "status" },
      ExpressionAttributeValues: {
        ":queued": "QUEUED", ":running": "RUNNING", ":cutoff": cutoff, ":cutoffTime": cutoffTime,
      },
      ProjectionExpression: "ownerId, jobId, #status, createdAt, leaseUntil",
      Limit: 100,
      ExclusiveStartKey: lastKey,
    }));
    counts.scanned += page.ScannedCount ?? 0;
    for (const item of page.Items ?? []) {
      const { ownerId, jobId } = item;
      if (!validOwner(ownerId) || typeof jobId !== "string" || !JOB_ID.test(jobId) || !isAged(item, cutoff, cutoffTime)) {
        counts.invalid++;
        continue;
      }
      counts.eligible++;
      if (!apply) continue;

      const { Item: current } = await ddb.send(new GetCommand({
        TableName: table,
        Key: { ownerId, jobId },
        ConsistentRead: true,
      }));
      if (!isAged(current, cutoff, cutoffTime)) {
        counts.changed++;
        continue;
      }
      await sqs.send(new SendMessageCommand({
        QueueUrl: queueUrl,
        MessageBody: JSON.stringify({ keys: { ownerId: { S: ownerId }, jobId: { S: jobId } } }),
      }));
      counts.sent++;
    }
    lastKey = page.LastEvaluatedKey;
  } while (lastKey && Object.keys(lastKey).length);
  return counts;
}

async function main() {
  const { values } = parseArgs({ options: {
    table: { type: "string" },
    "queue-url": { type: "string" },
    "older-than-minutes": { type: "string", default: "15" },
    apply: { type: "boolean" },
  } });
  if (!/^[A-Za-z0-9_.-]{3,255}$/.test(values.table ?? "") ||
    !/^[1-9]\d{0,5}$/.test(values["older-than-minutes"])) throw new Error("Invalid arguments");

  const queueUrl = new URL(values["queue-url"]);
  if (queueUrl.origin !== `https://${queueUrl.hostname}` || queueUrl.username || queueUrl.password ||
    queueUrl.search || queueUrl.hash || !/^sqs\.[a-z0-9-]+\.amazonaws\.com$/.test(queueUrl.hostname)) {
    throw new Error("Invalid queue URL");
  }
  const ddb = DynamoDBDocumentClient.from(new DynamoDBClient({}));
  const counts = await reconcileReports({
    ddb,
    sqs: new SQSClient({ useQueueUrlAsEndpoint: false }),
    table: values.table,
    queueUrl: queueUrl.href,
    apply: values.apply,
    olderThanMinutes: Number(values["older-than-minutes"]),
  });
  console.log(JSON.stringify(counts));
  if (counts.invalid) process.exitCode = 1;
}

if (import.meta.main) {
  try {
    await main();
  } catch (error) {
    console.error(`${error.name}: ${error.message}`);
    console.error("Report reconciliation failed. Usage: --table TABLE --queue-url URL [--older-than-minutes 15] [--apply]");
    process.exitCode = 1;
  }
}
