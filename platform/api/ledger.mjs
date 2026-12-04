import { createHash } from "node:crypto";

const DAY_MS = 86_400_000;
const DATE = /^\d{4}-\d{2}-\d{2}$/;
export const JOB_ID = /^[0-9a-f]{64}$/;

export class ClientError extends Error {
  constructor(statusCode, message) {
    super(message);
    this.statusCode = statusCode;
  }
}

export function digest(value) {
  return createHash("sha256").update(value).digest("hex");
}

export function validOwner(value) {
  return typeof value === "string" && value.length > 0 && value === value.trim() &&
    Buffer.byteLength(value) <= 256 && !/[\u0000-\u001f\u007f]/.test(value);
}

export function validTransactionId(value) {
  return typeof value === "string" && value.length > 0 && Buffer.byteLength(value) <= 1024 &&
    !/[\u0000-\u001f\u007f]/.test(value);
}

function utcDay(value) {
  if (typeof value !== "string" || !DATE.test(value)) return NaN;
  const time = Date.parse(`${value}T00:00:00.000Z`);
  if (!Number.isFinite(time) || new Date(time).toISOString().slice(0, 10) !== value) return NaN;
  return time;
}

export function deriveBookingKey(bookingDate, transactionId) {
  if (!Number.isFinite(utcDay(bookingDate)) || !validTransactionId(transactionId)) return undefined;
  const key = `${bookingDate}#${transactionId}`;
  return Buffer.byteLength(key) <= 1024 ? key : undefined;
}

export function dateRange(from, to) {
  const days = (utcDay(to) - utcDay(from)) / DAY_MS + 1;
  if (!Number.isFinite(days) || days < 1 || days > 90) {
    throw new ClientError(400, "Provide from and to as YYYY-MM-DD for a range of 1 to 90 days");
  }
  return { from, to };
}

export function pageSize(value) {
  if (value === undefined) return 50;
  if (typeof value !== "string" || !/^[1-9]\d?$|^100$/.test(value)) {
    throw new ClientError(400, "Limit must be an integer from 1 to 100");
  }
  return Number(value);
}

export function decodeCursor(cursor, ownerId, range, limit) {
  if (cursor === undefined) return undefined;
  try {
    if (typeof cursor !== "string" || cursor.length > 4096 || !/^[A-Za-z0-9_-]+$/.test(cursor)) throw new Error();
    const state = JSON.parse(Buffer.from(cursor, "base64url").toString("utf8"));
    const bookingKey = deriveBookingKey(state.date, state.transactionId);
    if (state.owner !== digest(ownerId) || state.from !== range.from || state.to !== range.to ||
      state.limit !== limit || !bookingKey || state.date < range.from || state.date > range.to) {
      throw new Error();
    }
    return { ownerId, transactionId: state.transactionId, bookingKey };
  } catch {
    throw new ClientError(400, "Invalid cursor for this transaction query");
  }
}

export function encodeCursor(key, ownerId, range, limit) {
  if (!key) return null;
  return Buffer.from(JSON.stringify({
    owner: digest(ownerId), ...range, limit, date: key.bookingKey.slice(0, 10), transactionId: key.transactionId,
  })).toString("base64url");
}

export function transactionView(item) {
  const { transactionId, bookingDate, amountMinor, currency, description } = item;
  if (!validTransactionId(transactionId) || !Number.isFinite(utcDay(bookingDate)) ||
    typeof amountMinor !== "string" || !/^-?(0|[1-9]\d*)$/.test(amountMinor) ||
    typeof currency !== "string" || !/^[A-Z]{3}$/.test(currency) ||
    (description !== undefined && typeof description !== "string")) {
    throw new Error("Invalid stored transaction");
  }
  return { transactionId, bookingDate, amountMinor, currency, description };
}

export function reportObjectKey(ownerId, jobId) {
  return `reports/${digest(ownerId)}/${jobId}.ndjson`;
}
