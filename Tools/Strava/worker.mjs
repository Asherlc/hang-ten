const STRAVA_TOKEN_URL = "https://www.strava.com/oauth/token";

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
    },
  });
}

function isObject(value) {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function sanitizeErrorStatus(status) {
  if (status === 400 || status === 401 || status === 429) {
    return status;
  }
  return 502;
}

function errorBody(status) {
  if (status === 400) return { error: "invalid_grant" };
  if (status === 401) return { error: "unauthorized" };
  if (status === 429) return { error: "rate_limited" };
  return { error: "upstream_error" };
}

function sanitizeTokenResponse(data) {
  if (!isObject(data)) {
    return null;
  }
  const accessToken = data.access_token;
  const refreshToken = data.refresh_token;
  const expiresAt = data.expires_at;
  if (typeof accessToken !== "string" || accessToken.length === 0) {
    return null;
  }
  if (typeof refreshToken !== "string" || refreshToken.length === 0) {
    return null;
  }
  if (typeof expiresAt !== "number" || !Number.isFinite(expiresAt) || expiresAt <= 0) {
    return null;
  }
  return {
    access_token: accessToken,
    refresh_token: refreshToken,
    expires_at: expiresAt,
  };
}

export async function handleStravaTokenRequest(request, env, fetchImpl = fetch) {
  if (request.method !== "POST") {
    return json({ error: "method_not_allowed" }, 405);
  }

  const contentType = request.headers.get("content-type") ?? "";
  if (!contentType.toLowerCase().includes("application/json")) {
    return json({ error: "unsupported_media_type" }, 415);
  }

  let payload;
  try {
    payload = await request.json();
  } catch {
    return json({ error: "invalid_json" }, 400);
  }
  if (!isObject(payload)) {
    return json({ error: "invalid_json" }, 400);
  }

  const grantType = payload.grant_type;
  if (grantType !== "authorization_code" && grantType !== "refresh_token") {
    return json({ error: "invalid_grant_type" }, 400);
  }

  const clientId = env?.STRAVA_CLIENT_ID;
  const clientSecret = env?.STRAVA_CLIENT_SECRET;
  if (typeof clientId !== "string" || !clientId || typeof clientSecret !== "string" || !clientSecret) {
    return json({ error: "server_misconfigured" }, 500);
  }

  const body = new URLSearchParams();
  body.set("client_id", clientId);
  body.set("client_secret", clientSecret);
  body.set("grant_type", grantType);

  if (grantType === "authorization_code") {
    if (typeof payload.code !== "string" || !payload.code) {
      return json({ error: "invalid_code" }, 400);
    }
    body.set("code", payload.code);
  } else {
    if (typeof payload.refresh_token !== "string" || !payload.refresh_token) {
      return json({ error: "invalid_refresh_token" }, 400);
    }
    body.set("refresh_token", payload.refresh_token);
  }

  let upstream;
  try {
    upstream = await fetchImpl(STRAVA_TOKEN_URL, {
      method: "POST",
      headers: {
        accept: "application/json",
        "content-type": "application/x-www-form-urlencoded",
      },
      body: body.toString(),
      redirect: "error",
    });
  } catch {
    return json({ error: "upstream_unavailable" }, 502);
  }

  let data;
  try {
    const text = await upstream.text();
    data = text ? JSON.parse(text) : {};
  } catch {
    return json(errorBody(502), 502);
  }

  if (upstream.status >= 200 && upstream.status < 300) {
    const sanitized = sanitizeTokenResponse(data);
    if (!sanitized) {
      return json(errorBody(502), 502);
    }
    return json(sanitized, 200);
  }

  const status = sanitizeErrorStatus(upstream.status);
  return json(errorBody(status), status);
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname !== "/token") {
      return json({ error: "not_found" }, 404);
    }
    return handleStravaTokenRequest(request, env);
  },
};
