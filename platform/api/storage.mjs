import { DynamoDBClient } from "@aws-sdk/client-dynamodb";
import { GetObjectCommand, HeadObjectCommand, PutObjectCommand, S3Client } from "@aws-sdk/client-s3";
import { DynamoDBDocumentClient, GetCommand, PutCommand, QueryCommand, UpdateCommand } from "@aws-sdk/lib-dynamodb";
import { getSignedUrl } from "@aws-sdk/s3-request-presigner";

import { reportObjectKey } from "./ledger.mjs";

const transactionProjection = {
  "#transaction": "transactionId",
  "#date": "bookingDate",
  "#amount": "amountMinor",
  "#currency": "currency",
  "#description": "description",
};

export function createStore({
  env = process.env,
  ddb = DynamoDBDocumentClient.from(new DynamoDBClient({})),
  s3 = new S3Client({}),
  sign = getSignedUrl,
} = {}) {
  async function getReport(key) {
    const result = await ddb.send(new GetCommand({
      TableName: env.REPORTS_TABLE_NAME,
      Key: key,
      ConsistentRead: true,
    }));
    return result.Item;
  }

  return {
    async getTransaction(ownerId, transactionId) {
      const result = await ddb.send(new GetCommand({
        TableName: env.TRANSACTIONS_TABLE_NAME,
        Key: { ownerId, transactionId },
        ConsistentRead: true,
        ExpressionAttributeNames: transactionProjection,
        ProjectionExpression: Object.keys(transactionProjection).join(", "),
      }));
      return result.Item;
    },

    async listTransactions(ownerId, range, limit, startKey) {
      const result = await ddb.send(new QueryCommand({
        TableName: env.TRANSACTIONS_TABLE_NAME,
        IndexName: env.TRANSACTIONS_DATE_INDEX,
        KeyConditionExpression: "#owner = :owner AND #booking BETWEEN :from AND :to",
        ExpressionAttributeNames: { ...transactionProjection, "#owner": "ownerId", "#booking": "bookingKey" },
        ProjectionExpression: Object.keys(transactionProjection).join(", "),
        // '$' immediately follows '#' in UTF-8, so every valid ID on the end date is included.
        ExpressionAttributeValues: { ":owner": ownerId, ":from": `${range.from}#`, ":to": `${range.to}$` },
        Limit: limit,
        ExclusiveStartKey: startKey,
        ScanIndexForward: false,
      }));
      return { items: result.Items ?? [], lastKey: result.LastEvaluatedKey };
    },

    getReport,

    async countActiveReports(ownerId) {
      // shortcut: concurrent creates can briefly exceed the cap, use a per-owner counter item with a conditional update if strict enforcement is needed.
      let count = 0;
      let lastKey;
      do {
        const result = await ddb.send(new QueryCommand({
          TableName: env.REPORTS_TABLE_NAME,
          KeyConditionExpression: "#owner = :owner",
          FilterExpression: "#status IN (:queued, :running)",
          ExpressionAttributeNames: { "#owner": "ownerId", "#status": "status" },
          ExpressionAttributeValues: { ":owner": ownerId, ":queued": "QUEUED", ":running": "RUNNING" },
          Select: "COUNT",
          ExclusiveStartKey: lastKey,
        }));
        count += result.Count ?? 0;
        lastKey = result.LastEvaluatedKey;
      } while (lastKey);
      return count;
    },

    async createReport(key, range) {
      if (!/^[1-9]\d*$/.test(env.REPORT_RETENTION_DAYS ?? "")) throw new Error("REPORT_RETENTION_DAYS must be a positive integer");
      const expiresAt = Math.floor(Date.now() / 1000) + Number(env.REPORT_RETENTION_DAYS) * 86400;
      try {
        await ddb.send(new PutCommand({
          TableName: env.REPORTS_TABLE_NAME,
          Item: { ...key, ...range, status: "QUEUED", createdAt: new Date().toISOString(), expiresAt },
          ConditionExpression: "attribute_not_exists(ownerId)",
        }));
        return true;
      } catch (error) {
        if (error.name !== "ConditionalCheckFailedException") throw error;
        const existing = await getReport(key);
        return existing?.from === range.from && existing?.to === range.to;
      }
    },

    async claimReport(key, token, now, leaseUntil) {
      try {
        const result = await ddb.send(new UpdateCommand({
          TableName: env.REPORTS_TABLE_NAME,
          Key: key,
          UpdateExpression: "SET #status = :running, leaseToken = :token, leaseUntil = :until ADD attempts :one",
          ConditionExpression: "#status = :queued OR (#status = :running AND leaseUntil <= :now)",
          ExpressionAttributeNames: { "#status": "status" },
          ExpressionAttributeValues: {
            ":queued": "QUEUED", ":running": "RUNNING", ":token": token, ":now": now, ":until": leaseUntil, ":one": 1,
          },
          ReturnValues: "ALL_NEW",
        }));
        return result.Attributes;
      } catch (error) {
        if (error.name !== "ConditionalCheckFailedException") throw error;
        return undefined;
      }
    },

    async reportObjectExists(key) {
      try {
        await s3.send(new HeadObjectCommand({
          Bucket: env.REPORTS_BUCKET_NAME,
          Key: reportObjectKey(key.ownerId, key.jobId),
        }));
        return true;
      } catch (error) {
        // S3 can return 403 for missing objects when the role has no bucket listing permission.
        const status = error.$metadata?.httpStatusCode;
        if (status === 403 || status === 404) return false;
        throw error;
      }
    },

    async finishReport(key, token, status, failureReason = null) {
      await ddb.send(new UpdateCommand({
        TableName: env.REPORTS_TABLE_NAME,
        Key: key,
        UpdateExpression: "SET #status = :status, failureReason = :reason REMOVE leaseToken, leaseUntil",
        ConditionExpression: "#status = :running AND leaseToken = :token",
        ExpressionAttributeNames: { "#status": "status" },
        ExpressionAttributeValues: { ":status": status, ":reason": failureReason, ":running": "RUNNING", ":token": token },
      }));
    },

    async uploadReport(key, body) {
      try {
        await s3.send(new PutObjectCommand({
          Bucket: env.REPORTS_BUCKET_NAME,
          Key: reportObjectKey(key.ownerId, key.jobId),
          Body: body,
          ContentType: "application/x-ndjson",
          ContentDisposition: `attachment; filename="report-${key.jobId.slice(0, 12)}.ndjson"`,
          CacheControl: "private, no-store",
          IfNoneMatch: "*",
        }));
      } catch (error) {
        if (error.name !== "PreconditionFailed" && error.$metadata?.httpStatusCode !== 412) throw error;
      }
    },

    downloadUrl(key) {
      return sign(s3, new GetObjectCommand({
        Bucket: env.REPORTS_BUCKET_NAME,
        Key: reportObjectKey(key.ownerId, key.jobId),
      }), { expiresIn: 300 });
    },
  };
}
