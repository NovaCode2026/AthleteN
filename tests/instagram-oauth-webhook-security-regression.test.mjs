import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("both Instagram OAuth callbacks atomically consume an unexpired one-time state", () => {
  for (const path of [
    "../netlify/functions/instagram-callback.mjs",
    "../netlify/functions/instagram-discovery-callback.mjs"
  ]) {
    const source = read(path);
    assert.match(source, /\.delete\(\)[\s\S]*?\.eq\("state", state\)/);
    assert.match(source, /\.gt\("expires_at", new Date\(\)\.toISOString\(\)\)/);
    assert.match(source, /\.select\("state,user_id,expires_at"\)/);
    assert.match(source, /if \(stateError \|\| !oauthState\)/);
    assert.doesNotMatch(source, /\.select\([^\n]+\)\.eq\("state", state\)\.maybeSingle\(\)[\s\S]{0,250}\.delete\(\)\.eq\("state", state\)/);
  }
});

test("Instagram webhook validates Meta HMAC signature before acknowledging POST data", () => {
  const source = read("../netlify/functions/instagram-webhook.mjs");
  assert.match(source, /createHmac, timingSafeEqual/);
  assert.match(source, /INSTAGRAM_APP_SECRET/);
  assert.match(source, /x-hub-signature-256/);
  assert.match(source, /createHmac\("sha256", appSecret\)/);
  assert.match(source, /timingSafeEqual/);
  assert.match(source, /MAX_WEBHOOK_BYTES/);
  assert.ok(source.indexOf("verifyWebhookSignature(rawBody") < source.indexOf("JSON.parse(rawBody)"));
  assert.ok(source.indexOf("verifyWebhookSignature(rawBody") < source.indexOf('new Response("EVENT_RECEIVED"'));
  assert.doesNotMatch(source, /console\.log\([^\n]*JSON\.stringify\(body\)/);
  assert.match(source, /Invalid webhook signature/);
});
