import test from "node:test";
import assert from "node:assert/strict";
import worker from "./worker.js";

const env = { STRAVA_CLIENT_ID: "12345", STRAVA_CLIENT_SECRET: "test-only" };
const tokens = { access_token: "a", refresh_token: "r", expires_at: 1900000000 };

function request(body, path = "/token") {
  return new Request("https://tokens.example.com" + path, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body),
  });
}

for (const [field, grant_type] of [["code", "authorization_code"], ["refresh_token", "refresh_token"]]) {
  test(`exchanges ${field} and returns only the tokens and expiry`, async t => {
    const upstream = t.mock.method(globalThis, "fetch", async () =>
      Response.json({ ...tokens, athlete: { id: 42 }, scope: "activity:write" })
    );
    const response = await worker.fetch(request({ [field]: "input" }), env);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get("cache-control"), "no-store");
    assert.deepEqual(await response.json(), tokens);
    assert.equal(upstream.mock.callCount(), 1);
    const [url, options] = upstream.mock.calls[0].arguments;
    assert.equal(url, "https://www.strava.com/oauth/token");
    assert.equal(options.method, "POST");
    assert.equal(options.redirect, "error");
    assert.deepEqual(Object.fromEntries(options.body), {
      client_id: env.STRAVA_CLIENT_ID,
      client_secret: env.STRAVA_CLIENT_SECRET,
      grant_type,
      [field]: "input",
    });
  });
}

test("revokes with Basic authentication and a form token", async t => {
  const upstream = t.mock.method(globalThis, "fetch", async () => new Response(null));
  const response = await worker.fetch(request({ refresh_token: "r" }, "/revoke"), env);
  assert.equal(response.status, 200);
  assert.equal(await response.text(), "");
  const [url, options] = upstream.mock.calls[0].arguments;
  assert.equal(url, "https://www.strava.com/oauth/revoke");
  assert.equal(options.method, "POST");
  assert.equal(options.headers.Authorization, "Basic " + btoa("12345:test-only"));
  assert.equal(options.body.get("token"), "r");
});

test("rejects unknown routes, missing configuration and malformed grants locally", async t => {
  const upstream = t.mock.method(globalThis, "fetch", async () => new Response(null));
  assert.equal((await worker.fetch(new Request("https://tokens.example.com/token"), env)).status, 404);
  assert.equal((await worker.fetch(request({}, "/other"), env)).status, 404);
  assert.equal((await worker.fetch(request({ code: "c" }), {})).status, 500);
  assert.equal((await worker.fetch(request({ code: "c" }, "/revoke"), env)).status, 400);
  for (const body of [undefined, {}, { code: "c", refresh_token: "r" }, { code: "" }, { code: 123 },
                      { code: "c", extra: "value" }, ["code"]]) {
    assert.equal((await worker.fetch(request(body), env)).status, 400);
  }
  assert.equal(upstream.mock.callCount(), 0);
});

test("sanitizes upstream errors", async t => {
  const upstream = t.mock.method(globalThis, "fetch");
  for (const status of [400, 401, 403, 429, 500]) {
    upstream.mock.mockImplementation(async () => new Response("private detail", { status }));
    const response = await worker.fetch(request({ code: "c" }), env);
    assert.equal(response.status, ({ 403: 401, 500: 502 })[status] ?? status);
    assert.equal(response.headers.get("cache-control"), "no-store");
    assert.doesNotMatch(await response.text(), /private detail/);
  }
});

test("rejects incomplete token responses", async t => {
  t.mock.method(globalThis, "fetch", async () => Response.json({ access_token: "a" }));
  const response = await worker.fetch(request({ code: "c" }), env);
  assert.equal(response.status, 502);
  assert.deepEqual(await response.json(), { error: "upstream_invalid_response" });
});

test("keeps transport errors private", async t => {
  t.mock.method(globalThis, "fetch", async () => { throw new Error("private detail"); });
  const response = await worker.fetch(request({ code: "c" }), env);
  assert.equal(response.status, 502);
  assert.deepEqual(await response.json(), { error: "upstream_unavailable" });
});
