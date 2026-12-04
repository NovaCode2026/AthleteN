import { createHmac, timingSafeEqual } from "node:crypto";

function env(name) {
  try { return Netlify.env.get(name); }
  catch { return process.env[name]; }
}

const MAX_WEBHOOK_BYTES = 1024 * 1024;

function safeEqualText(left, right) {
  const a = Buffer.from(String(left || ""), "utf8");
  const b = Buffer.from(String(right || ""), "utf8");
  return a.length === b.length && timingSafeEqual(a, b);
}

function verifyWebhookSignature(rawBody, suppliedHeader) {
  const appSecret = env("INSTAGRAM_APP_SECRET");
  if (!appSecret || !suppliedHeader) return false;
  const supplied = String(suppliedHeader).trim();
  if (!/^sha256=[0-9a-f]{64}$/i.test(supplied)) return false;
  const expected = "sha256=" + createHmac("sha256", appSecret).update(rawBody, "utf8").digest("hex");
  return safeEqualText(expected.toLowerCase(), supplied.toLowerCase());
}

export default async function handler(request) {
  const url = new URL(request.url);

  if (request.method === "GET") {
    const mode = url.searchParams.get("hub.mode");
    const token = url.searchParams.get("hub.verify_token");
    const challenge = url.searchParams.get("hub.challenge");
    const verifyToken = env("INSTAGRAM_WEBHOOK_VERIFY_TOKEN");

    if (mode === "subscribe" && verifyToken && safeEqualText(token, verifyToken)) {
      return new Response(challenge || "", { status: 200 });
    }
    return new Response("Forbidden", { status: 403 });
  }

  if (request.method === "POST") {
    const declaredLength = Number(request.headers.get("content-length") || 0);
    if (declaredLength > MAX_WEBHOOK_BYTES) return new Response("Payload too large", { status: 413 });

    let rawBody;
    try {
      rawBody = await request.text();
    } catch {
      return new Response("Invalid request body", { status: 400 });
    }
    if (Buffer.byteLength(rawBody, "utf8") > MAX_WEBHOOK_BYTES) {
      return new Response("Payload too large", { status: 413 });
    }

    if (!env("INSTAGRAM_APP_SECRET")) {
      return new Response("Webhook signature verification is not configured", { status: 503 });
    }
    if (!verifyWebhookSignature(rawBody, request.headers.get("x-hub-signature-256"))) {
      return new Response("Invalid webhook signature", { status: 401 });
    }

    let body;
    try {
      body = JSON.parse(rawBody);
    } catch {
      return new Response("Invalid JSON", { status: 400 });
    }
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return new Response("Invalid webhook payload", { status: 400 });
    }

    // Do not log user-generated webhook payloads or token-bearing fields.
    console.info("Instagram webhook signature verified", {
      object: typeof body.object === "string" ? body.object.slice(0, 40) : "unknown",
      entryCount: Array.isArray(body.entry) ? body.entry.length : 0
    });
    return new Response("EVENT_RECEIVED", { status: 200 });
  }

  return new Response("Method Not Allowed", {
    status: 405,
    headers: { Allow: "GET, POST" },
  });
}
