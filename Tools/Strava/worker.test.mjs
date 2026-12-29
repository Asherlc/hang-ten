import test from "node:test";
import assert from "node:assert/strict";

import worker, { handleStravaTokenRequest } from "./worker.mjs";

function makeRequest(body, options = {}) {
  return new Request("https://tokens.example.invalid/token", {
    method: options.method ?? "POST",
    headers: options.headers ?? { "content-type": "application/json" },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

test("rejects non-POST methods", async () => {
  const request = new Request("https://tokens.example.invalid/token", { method: "GET" });
  const response = await handleStravaTokenRequest(request, {
    STRAVA_CLIENT_ID: "id",
    STRAVA_CLIENT_SECRET: "secret",
  });
  assert.equal(response.status, 405);
  assert.deepEqual(await response.json(), { error: "method_not_allowed" });
});

test("rejects unsupported media type", async () => {
  const response = await handleStravaTokenRequest(
    makeRequest("grant_type=authorization_code", { headers: { "content-type": "application/x-www-form-urlencoded" } }),
    { STRAVA_CLIENT_ID: "id", STRAVA_CLIENT_SECRET: "secret" },
  );
  assert.equal(response.status, 415);
});

test("rejects invalid JSON payload", async () => {
  const response = await handleStravaTokenRequest(makeRequest("{", { headers: { "content-type": "application/json" } }), {
    STRAVA_CLIENT_ID: "id",
    STRAVA_CLIENT_SECRET: "secret",
  });
  assert.equal(response.status, 400);
  assert.deepEqual(await response.json(), { error: "invalid_json" });
});

test("rejects missing server config", async () => {
  const response = await handleStravaTokenRequest(makeRequest({ grant_type: "authorization_code", code: "abc" }), {});
  assert.equal(response.status, 500);
  assert.deepEqual(await response.json(), { error: "server_misconfigured" });
});

test("exchanges authorization code as form POST and returns allowlisted fields only", async () => {
  const calls = [];
  const fetchMock = async (url, init) => {
    calls.push({ url, init });
    return new Response(
      JSON.stringify({
        access_token: "a",
        refresh_token: "r",
        expires_at: 1700000000,
        athlete: { id: 999 },
        token_type: "Bearer",
      }),
      { status: 200, headers: { "content-type": "application/json" } },
    );
  };

  const response = await handleStravaTokenRequest(
    makeRequest({ grant_type: "authorization_code", code: "auth-code" }),
    { STRAVA_CLIENT_ID: "client-id", STRAVA_CLIENT_SECRET: "client-secret" },
    fetchMock,
  );

  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { access_token: "a", refresh_token: "r", expires_at: 1700000000 });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, "https://www.strava.com/oauth/token");
  assert.equal(calls[0].init.method, "POST");
  assert.equal(calls[0].init.redirect, "error");
  assert.equal(calls[0].init.headers["content-type"], "application/x-www-form-urlencoded");
  const sent = new URLSearchParams(calls[0].init.body);
  assert.deepEqual(Object.fromEntries(sent.entries()), {
    client_id: "client-id",
    client_secret: "client-secret",
    grant_type: "authorization_code",
    code: "auth-code",
  });
});

test("refreshes token as form POST and preserves refresh_token grant", async () => {
  let sentBody;
  const fetchMock = async (_url, init) => {
    sentBody = new URLSearchParams(init.body);
    return new Response(JSON.stringify({ access_token: "new", refresh_token: "r2", expires_at: 1700003600 }), { status: 200 });
  };

  const response = await handleStravaTokenRequest(
    makeRequest({ grant_type: "refresh_token", refresh_token: "old-refresh" }),
    { STRAVA_CLIENT_ID: "client-id", STRAVA_CLIENT_SECRET: "client-secret" },
    fetchMock,
  );

  assert.equal(response.status, 200);
  assert.equal(sentBody.get("grant_type"), "refresh_token");
  assert.equal(sentBody.get("refresh_token"), "old-refresh");
  assert.equal(sentBody.get("client_secret"), "client-secret");
});

test("sanitizes Strava 400/401/429 errors without leaking upstream body or secrets", async () => {
  const env = { STRAVA_CLIENT_ID: "client-id", STRAVA_CLIENT_SECRET: "client-secret" };
  const cases = [
    { status: 400, expected: { error: "invalid_grant" } },
    { status: 401, expected: { error: "unauthorized" } },
    { status: 429, expected: { error: "rate_limited" } },
  ];

  for (const testCase of cases) {
    const fetchMock = async () =>
      new Response(
        JSON.stringify({
          message: "Bad Request",
          errors: [{ field: "code", code: "invalid" }],
          client_secret: "client-secret",
        }),
        { status: testCase.status },
      );
    const response = await handleStravaTokenRequest(
      makeRequest({ grant_type: "authorization_code", code: "bad" }),
      env,
      fetchMock,
    );
    assert.equal(response.status, testCase.status);
    const body = await response.json();
    assert.deepEqual(body, testCase.expected);
    assert.equal(Object.hasOwn(body, "client_secret"), false);
    assert.equal(Object.hasOwn(body, "message"), false);
  }
});

test("returns generic 502 for unexpected upstream status and invalid/redirect responses", async () => {
  const env = { STRAVA_CLIENT_ID: "client-id", STRAVA_CLIENT_SECRET: "client-secret" };

  const unexpectedStatus = await handleStravaTokenRequest(
    makeRequest({ grant_type: "authorization_code", code: "bad" }),
    env,
    async () => new Response(JSON.stringify({ error: "server_error", detail: "secret" }), { status: 500 }),
  );
  assert.equal(unexpectedStatus.status, 502);
  assert.deepEqual(await unexpectedStatus.json(), { error: "upstream_error" });

  const invalidJSON = await handleStravaTokenRequest(
    makeRequest({ grant_type: "authorization_code", code: "bad" }),
    env,
    async () => new Response("not-json", { status: 200 }),
  );
  assert.equal(invalidJSON.status, 502);
  assert.deepEqual(await invalidJSON.json(), { error: "upstream_error" });

  const missingFields = await handleStravaTokenRequest(
    makeRequest({ grant_type: "authorization_code", code: "bad" }),
    env,
    async () => new Response(JSON.stringify({ access_token: "a" }), { status: 200 }),
  );
  assert.equal(missingFields.status, 502);
  assert.deepEqual(await missingFields.json(), { error: "upstream_error" });

  const redirect = await handleStravaTokenRequest(
    makeRequest({ grant_type: "authorization_code", code: "bad" }),
    env,
    async () => {
      throw new TypeError("fetch failed: redirect");
    },
  );
  assert.equal(redirect.status, 502);
  assert.deepEqual(await redirect.json(), { error: "upstream_unavailable" });
});

test("rejects unknown paths at worker entrypoint", async () => {
  const response = await worker.fetch(new Request("https://tokens.example.invalid/other", { method: "POST" }), {});
  assert.equal(response.status, 404);
});

test("rejects missing grant fields", async () => {
  const env = { STRAVA_CLIENT_ID: "id", STRAVA_CLIENT_SECRET: "secret" };
  const missingCode = await handleStravaTokenRequest(makeRequest({ grant_type: "authorization_code" }), env);
  assert.equal(missingCode.status, 400);
  const missingRefresh = await handleStravaTokenRequest(makeRequest({ grant_type: "refresh_token" }), env);
  assert.equal(missingRefresh.status, 400);
});
