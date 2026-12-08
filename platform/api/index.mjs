import {
  ClientError, JOB_ID, dateRange, decodeCursor, digest, encodeCursor, pageSize, transactionView,
  validOwner, validTransactionId,
} from "./ledger.mjs";
import { createStore } from "./storage.mjs";

function response(statusCode, body) {
  return {
    statusCode,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
    },
    body: JSON.stringify(body),
  };
}

const LIST = "GET /api/transactions";
const DETAIL = "GET /api/transactions/{transactionId}";
const CREATE_REPORT = "POST /api/reports";
const REPORT_STATUS = "GET /api/reports/{jobId}";
const MAX_ACTIVE_REPORTS = 5;

function reportRange(event) {
  try {
    if (typeof event.body !== "string" || event.body.length > 16_384) throw new Error();
    const body = event.isBase64Encoded ? Buffer.from(event.body, "base64").toString("utf8") : event.body;
    const { from, to } = JSON.parse(body);
    return dateRange(from, to);
  } catch (error) {
    if (error instanceof ClientError) throw error;
    throw new ClientError(400, "Provide a JSON request body with from and to");
  }
}

function idempotencyKey(headers) {
  const matches = Object.entries(headers ?? {}).filter(([name]) => name.toLowerCase() === "idempotency-key");
  const value = matches[0]?.[1];
  if (matches.length !== 1 || typeof value !== "string" || value.length < 1 || value.length > 128 ||
    /[^\x21-\x2b\x2d-\x7e]/.test(value)) {
    throw new ClientError(400, "Provide an Idempotency-Key of 1 to 128 visible ASCII characters without commas");
  }
  return value;
}

export function createHandler({ env = process.env, store = createStore({ env }) } = {}) {
  return async function handler(event) {
    const route = event?.routeKey;
    if (route === "GET /api/health") return response(200, { status: "ok" });
    if (!["GET /api/session", LIST, DETAIL, CREATE_REPORT, REPORT_STATUS].includes(route)) {
      return response(404, { message: "Not found" });
    }

    const jwt = event.requestContext?.authorizer?.jwt;
    if (typeof jwt?.claims?.sub !== "string" || !jwt.claims.sub) {
      return response(401, { message: "Unauthorized" });
    }

    const requiredScope = route === "GET /api/session"
      ? env.SESSION_SCOPE : route === CREATE_REPORT ? env.REPORT_WRITE_SCOPE : env.LEDGER_READ_SCOPE;
    if (!requiredScope || !Array.isArray(jwt.scopes) || !jwt.scopes.includes(requiredScope)) {
      return response(403, { message: "Forbidden" });
    }

    if (route === "GET /api/session") return response(200, { authenticated: true });

    const ownerId = env.LEDGER_OWNER_CLAIM && jwt.claims[env.LEDGER_OWNER_CLAIM];
    if (!validOwner(ownerId)) return response(403, { message: "Forbidden" });
    if ((route === LIST || route === CREATE_REPORT) && env.LEDGER_DATE_INDEX_READY !== "true") {
      return response(503, { message: "Transaction date index unavailable" });
    }

    try {
      if (route === DETAIL) {
        const transactionId = event.pathParameters?.transactionId;
        if (!validTransactionId(transactionId)) throw new ClientError(400, "Invalid transaction ID");
        const transaction = await store.getTransaction(ownerId, transactionId);
        return transaction ? response(200, transactionView(transaction)) : response(404, { message: "Not found" });
      }
      if (route === LIST) {
        const { from, to, limit: requestedLimit, cursor } = event.queryStringParameters ?? {};
        const range = dateRange(from, to);
        const limit = pageSize(requestedLimit);
        const startKey = decodeCursor(cursor, ownerId, range, limit);
        const { items, lastKey } = await store.listTransactions(ownerId, range, limit, startKey);
        return response(200, {
          transactions: items.map(transactionView),
          nextCursor: encodeCursor(lastKey, ownerId, range, limit),
        });
      }
      if (route === CREATE_REPORT) {
        const range = reportRange(event);
        const jobId = digest(JSON.stringify([ownerId, idempotencyKey(event.headers)]));
        const key = { ownerId, jobId };
        const existing = await store.getReport(key);
        if (existing) {
          return existing.from === range.from && existing.to === range.to
            ? response(202, { jobId }) : response(409, { message: "Idempotency-Key already used" });
        }
        if (await store.countActiveReports(ownerId) >= MAX_ACTIVE_REPORTS) {
          return response(429, { message: "Too many reports in progress" });
        }
        const created = await store.createReport(key, range);
        return created ? response(202, { jobId }) : response(409, { message: "Idempotency-Key already used" });
      }

      const jobId = event.pathParameters?.jobId;
      if (typeof jobId !== "string" || jobId.length !== 64 || !JOB_ID.test(jobId)) {
        throw new ClientError(400, "Invalid report ID");
      }
      const key = { ownerId, jobId };
      const report = await store.getReport(key);
      // DynamoDB TTL deletion lags, so hide expired reports here.
      if (!report || (typeof report.expiresAt === "number" && report.expiresAt <= Math.floor(Date.now() / 1000))) {
        return response(404, { message: "Not found" });
      }
      const { from, to, status, createdAt, failureReason } = report;
      const view = { jobId, from, to, status, createdAt };
      if (status === "FAILED") view.failureReason = failureReason;
      if (status === "SUCCEEDED") {
        view.downloadUrl = await store.downloadUrl(key);
        view.downloadExpiresIn = 300;
      }
      return response(200, view);
    } catch (error) {
      if (error instanceof ClientError) return response(error.statusCode, { message: error.message });
      console.error(JSON.stringify({ event: "api_error", route, error: error.name, message: error.message }));
      return response(500, { message: "Internal server error" });
    }
  };
}

export const handler = createHandler();
