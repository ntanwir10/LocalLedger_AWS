import { parseArgs } from "node:util";
import { DynamoDBClient } from "@aws-sdk/client-dynamodb";
import { DynamoDBDocumentClient, QueryCommand, ScanCommand, UpdateCommand } from "@aws-sdk/lib-dynamodb";

import { deriveBookingKey, validOwner } from "../api/ledger.mjs";

const keyFields = {
  "#owner": "ownerId",
  "#transaction": "transactionId",
  "#booking": "bookingKey",
};

async function indexContains(ddb, table, index, ownerId, transactionId, bookingKey) {
  let lastKey;
  do {
    const result = await ddb.send(new QueryCommand({
      TableName: table,
      IndexName: index,
      KeyConditionExpression: "#owner = :owner AND #booking = :booking",
      ExpressionAttributeNames: keyFields,
      ExpressionAttributeValues: { ":owner": ownerId, ":booking": bookingKey },
      ProjectionExpression: "#transaction",
      Limit: 100,
      ExclusiveStartKey: lastKey,
    }));
    if (result.Items?.some((item) => item.transactionId === transactionId)) return true;
    lastKey = result.LastEvaluatedKey;
  } while (lastKey && Object.keys(lastKey).length);
  return false;
}

export async function backfillBookingKeys({ ddb, table, apply = false, index }) {
  const counts = { scanned: 0, missing: 0, updated: 0, invalid: 0, conflicts: 0, changed: 0, missingFromIndex: 0 };
  let lastKey;
  do {
    const page = await ddb.send(new ScanCommand({
      TableName: table,
      ConsistentRead: true,
      ExpressionAttributeNames: { ...keyFields, "#date": "bookingDate" },
      ProjectionExpression: "#owner, #transaction, #date, #booking",
      Limit: 100,
      ExclusiveStartKey: lastKey,
    }));
    for (const item of page.Items ?? []) {
      counts.scanned++;
      const { ownerId, transactionId, bookingDate } = item;
      const bookingKey = deriveBookingKey(bookingDate, transactionId);
      if (!validOwner(ownerId) || !bookingKey) {
        counts.invalid++;
        continue;
      }
      if (Object.hasOwn(item, "bookingKey")) {
        if (item.bookingKey !== bookingKey) counts.conflicts++;
        else if (index && !await indexContains(ddb, table, index, ownerId, transactionId, bookingKey)) {
          counts.missingFromIndex++;
        }
        continue;
      }

      counts.missing++;
      if (!apply) continue;
      try {
        await ddb.send(new UpdateCommand({
          TableName: table,
          Key: { ownerId, transactionId },
          UpdateExpression: "SET #booking = :booking",
          ConditionExpression: "attribute_not_exists(#booking) AND #date = :date",
          ExpressionAttributeNames: { "#booking": "bookingKey", "#date": "bookingDate" },
          ExpressionAttributeValues: { ":booking": bookingKey, ":date": bookingDate },
        }));
        counts.updated++;
      } catch (error) {
        if (error.name !== "ConditionalCheckFailedException") throw error;
        counts.changed++;
      }
    }
    lastKey = page.LastEvaluatedKey;
  } while (lastKey && Object.keys(lastKey).length);
  return counts;
}

async function main() {
  const { values } = parseArgs({ options: {
    table: { type: "string" },
    apply: { type: "boolean" },
    verify: { type: "boolean" },
    index: { type: "string" },
  } });
  if (!/^[A-Za-z0-9_.-]{3,255}$/.test(values.table ?? "") ||
    (values.verify && (values.apply || !/^[A-Za-z0-9_.-]{3,255}$/.test(values.index ?? ""))) ||
    (!values.verify && values.index !== undefined)) throw new Error("Invalid arguments");

  const ddb = DynamoDBDocumentClient.from(new DynamoDBClient({}));
  const counts = await backfillBookingKeys({ ddb, table: values.table, apply: values.apply, index: values.index });
  console.log(JSON.stringify(counts));
  if (counts.invalid || counts.conflicts || counts.changed ||
    (values.verify && (counts.missing || counts.missingFromIndex))) process.exitCode = 1;
}

if (import.meta.main) {
  try {
    await main();
  } catch (error) {
    console.error(`${error.name}: ${error.message}`);
    console.error("Booking key command failed. Usage: --table TABLE [--apply | --verify --index INDEX]");
    process.exitCode = 1;
  }
}
