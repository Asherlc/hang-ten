// Only exchange and revoke tokens. Workouts go directly from iOS to Strava.
const noStore = { "cache-control": "no-store" };
const failure = (status, error) => Response.json({ error }, { status, headers: noStore });

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (request.method !== "POST" || !["/token", "/revoke"].includes(pathname)) {
      return failure(404, "not_found");
    }
    const client_id = env.STRAVA_CLIENT_ID?.trim();
    const client_secret = env.STRAVA_CLIENT_SECRET?.trim();
    if (!client_id || !client_secret) return failure(500, "broker_unconfigured");

    const revoke = pathname === "/revoke";
    const payload = await request.json().catch(() => null);
    if (!payload || typeof payload !== "object" || Object.keys(payload).length !== 1) {
      return failure(400, "invalid_request");
    }
    const [key] = Object.keys(payload);
    const value = payload[key];
    if ((key !== "refresh_token" && (revoke || key !== "code")) ||
        typeof value !== "string" || !value.trim()) {
      return failure(400, "invalid_request");
    }

    const grant_type = key === "code" ? "authorization_code" : "refresh_token";
    const options = revoke ? {
      headers: { Authorization: `Basic ${btoa(`${client_id}:${client_secret}`)}` },
      body: new URLSearchParams({ token: value }),
    } : {
      headers: { "content-type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ client_id, client_secret, grant_type, [key]: value }),
    };

    let result;
    try {
      result = await fetch(`https://www.strava.com/oauth${pathname}`, {
        method: "POST", redirect: "error", ...options,
      });
    } catch {
      return failure(502, "upstream_unavailable");
    }
    if (result.status === 400) return failure(400, "invalid_grant");
    if ([401, 403].includes(result.status)) return failure(401, "unauthorized");
    if (result.status === 429) return failure(429, "rate_limited");
    if (!result.ok) return failure(502, "token_exchange_failed");
    if (revoke) return new Response(null, { status: 200, headers: noStore });

    const { access_token, refresh_token, expires_at } = (await result.json().catch(() => null)) ?? {};
    if (typeof access_token !== "string" || !access_token ||
        typeof refresh_token !== "string" || !refresh_token ||
        !Number.isSafeInteger(expires_at) || expires_at <= 0) {
      return failure(502, "upstream_invalid_response");
    }
    return Response.json({ access_token, refresh_token, expires_at }, { headers: noStore });
  },
};
