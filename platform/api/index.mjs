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

export async function handler(event) {
  if (event?.routeKey === "GET /api/health") {
    return response(200, { status: "ok" });
  }

  if (event?.routeKey === "GET /api/session") {
    const jwt = event.requestContext?.authorizer?.jwt;
    if (typeof jwt?.claims?.sub !== "string" || !jwt.claims.sub) {
      return response(401, { message: "Unauthorized" });
    }

    const requiredScope = process.env.SESSION_SCOPE;
    if (!requiredScope || !Array.isArray(jwt.scopes) || !jwt.scopes.includes(requiredScope)) {
      return response(403, { message: "Forbidden" });
    }

    return response(200, { authenticated: true });
  }

  return response(404, { message: "Not found" });
}
