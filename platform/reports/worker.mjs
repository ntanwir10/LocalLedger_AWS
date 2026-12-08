import { randomUUID } from "node:crypto";

import { ClientError, JOB_ID, dateRange, transactionView, validOwner } from "../api/ledger.mjs";
import { createStore } from "../api/storage.mjs";

const LEASE_MS = 120_000;
const MAX_ROWS = 10_000;
const MAX_BYTES = 10 * 1024 * 1024;
const PAGE_SIZE = 100;

function messageKey(body) {
  const { keys } = JSON.parse(body);
  const ownerId = keys?.ownerId?.S;
  const jobId = keys?.jobId?.S;
  if (!validOwner(ownerId) || typeof jobId !== "string" || jobId.length !== 64 || !JOB_ID.test(jobId)) {
    throw new Error("Invalid report message");
  }
  return { ownerId, jobId };
}

export function createWorker({ store = createStore(), clock = Date.now, claimToken = randomUUID, env = process.env } = {}) {
  const maxReceives = Number(env.REPORT_MAX_RECEIVES) >= 1 ? Number(env.REPORT_MAX_RECEIVES) : 5;

  async function work(key, token, job) {
    if (job.attempts > 1 && await store.reportObjectExists(key)) {
      await store.finishReport(key, token, "SUCCEEDED");
      return;
    }
    // More claims than receives means earlier runs timed out or crashed before the catch below could record FAILED.
    if (job.attempts > maxReceives) {
      await store.finishReport(key, token, "FAILED", "PROCESSING_FAILED");
      console.error(JSON.stringify({ event: "report_failed_final", jobId: key.jobId, attempts: job.attempts }));
      return;
    }

    let range;
    try {
      range = dateRange(job.from, job.to);
    } catch (error) {
      if (!(error instanceof ClientError)) throw error;
      await store.finishReport(key, token, "FAILED", "INVALID_RANGE");
      return;
    }

    const lines = [];
    let bytes = 0;
    let startKey;
    do {
      const { items, lastKey } = await store.listTransactions(key.ownerId, range, PAGE_SIZE, startKey);
      for (const item of items) {
        const line = JSON.stringify(transactionView(item));
        bytes += Buffer.byteLength(line) + 1;
        if (lines.length === MAX_ROWS || bytes > MAX_BYTES) {
          await store.finishReport(key, token, "FAILED", "SIZE_LIMIT_EXCEEDED");
          return;
        }
        lines.push(line);
      }
      startKey = lastKey;
    } while (startKey);

    await store.uploadReport(key, lines.length ? `${lines.join("\n")}\n` : "");
    await store.finishReport(key, token, "SUCCEEDED");
  }

  async function processRecord(record) {
    const key = messageKey(record.body);
    const now = clock();
    const token = claimToken();
    const job = await store.claimReport(key, token, now, now + LEASE_MS);
    if (!job) {
      const existing = await store.getReport(key);
      if (existing && existing.status !== "SUCCEEDED" && existing.status !== "FAILED") {
        throw new Error("Report is still pending");
      }
      return;
    }

    try {
      await work(key, token, job);
    } catch (error) {
      if (!(Number(record.attributes?.ApproximateReceiveCount) >= maxReceives)) throw error;
      await store.finishReport(key, token, "FAILED", "PROCESSING_FAILED");
      console.error(JSON.stringify({ event: "report_failed_final", jobId: key.jobId, messageId: record.messageId, error: error.name, message: error.message }));
    }
  }

  return async function handler(event) {
    const batchItemFailures = [];
    for (const record of event.Records) {
      try {
        await processRecord(record);
      } catch (error) {
        let jobId;
        try { jobId = messageKey(record.body).jobId; } catch {}
        // an unparseable body is omitted from the message because JSON errors can quote it
        console.error(JSON.stringify({ event: "report_record_failed", messageId: record.messageId, jobId, error: error.name, message: jobId && error.message }));
        batchItemFailures.push({ itemIdentifier: record.messageId });
      }
    }
    return { batchItemFailures };
  };
}

export const handler = createWorker();
