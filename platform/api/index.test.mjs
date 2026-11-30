import assert from "node:assert/strict";
import test from "node:test";

import { handler } from "./index.mjs";

test("health is available before signing in and uncached", async () => {
  const result = await handler({ routeKey: "GET /api/health" });
  assert.equal(result.statusCode, 200);
  assert.equal(result.headers["cache-control"], "no-store");
  assert.deepEqual(JSON.parse(result.body), { status: "ok" });
});

test("session requires the API Gateway claims and exact scope", async () => {
  const routeKey = "GET /api/session";
  const scope = "ledger/session.read";
  process.env.SESSION_SCOPE = scope;

  const buildEvent = (jwt) => ({
    routeKey,
    requestContext: { authorizer: { jwt } },
  });

  assert.equal((await handler({ routeKey })).statusCode, 401);
  assert.equal((await handler(buildEvent({ scopes: [scope] }))).statusCode, 401);
  assert.equal((await handler(buildEvent({ claims: { sub: "example" }, scopes: scope }))).statusCode, 403);
  assert.equal(
    (await handler(buildEvent({ claims: { sub: "example" }, scopes: [`${scope}.other`] }))).statusCode,
    403,
  );

  const result = await handler(buildEvent({
    claims: { sub: "example", email: "example@example.test" },
    scopes: [scope],
  }));
  assert.equal(result.statusCode, 200);
  assert.deepEqual(JSON.parse(result.body), { authenticated: true });
});

test("unknown routes do not expose the handler", async () => {
  const result = await handler({ routeKey: "POST /api/health" });
  assert.equal(result.statusCode, 404);
});
