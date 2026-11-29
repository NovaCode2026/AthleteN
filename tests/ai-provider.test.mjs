import test from "node:test";
import assert from "node:assert/strict";
import { buildGeminiRequest, extractGeminiText, readGeminiConfig, readGeminiUsage, requestGemini } from "../netlify/ai-provider.mjs";

test("reads Gemini configuration with the Flash-Lite default", () => {
  const config = readGeminiConfig({ GEMINI_API_KEY: "test-key" });
  assert.deepEqual(config, { model: "gemini-2.5-flash-lite", apiKey: "test-key", timeoutMs: 20000 });
});

test("rejects missing key and invalid timeout", () => {
  assert.equal(readGeminiConfig({}), null);
  assert.equal(readGeminiConfig({ GEMINI_API_KEY: "x", ATHLETEN_AI_TIMEOUT_MS: "500" }), null);
});

test("builds the Gemini generateContent payload", () => {
  assert.deepEqual(buildGeminiRequest("system", "prompt", 600), {
    systemInstruction: { parts: [{ text: "system" }] },
    contents: [{ role: "user", parts: [{ text: "prompt" }] }],
    generationConfig: { maxOutputTokens: 600, temperature: 0.7 }
  });
});

test("extracts joined candidate text and returns null for empty responses", () => {
  assert.equal(extractGeminiText({ candidates: [{ content: { parts: [{ text: "Hello " }, { text: "athlete" }] } }] }), "Hello athlete");
  assert.equal(extractGeminiText({ candidates: [] }), null);
});

test("maps Gemini usage metadata", () => {
  assert.deepEqual(readGeminiUsage({ usageMetadata: { promptTokenCount: 12, candidatesTokenCount: 8, totalTokenCount: 20 } }), {
    inputTokens: 12, outputTokens: 8, totalTokens: 20
  });
  assert.deepEqual(readGeminiUsage({}), { inputTokens: null, outputTokens: null, totalTokens: null });
});

test("requestGemini sends key in header and returns parsed payload", async () => {
  let captured;
  const mockFetch = async (url, options) => {
    captured = { url, options };
    return { ok: true, status: 200, json: async () => ({ candidates: [{ content: { parts: [{ text: "response" }] } }] }) };
  };
  const result = await requestGemini({
    systemPrompt: "system", userPrompt: "prompt", maxOutputTokens: 600,
    config: { model: "gemini-2.5-flash-lite", apiKey: "secret", timeoutMs: 20000 },
    fetchImpl: mockFetch
  });
  assert.match(captured.url, /gemini-2\.5-flash-lite:generateContent$/);
  assert.equal(captured.options.headers["x-goog-api-key"], "secret");
  assert.equal(captured.options.headers.Authorization, undefined);
  assert.equal(result.payload.candidates[0].content.parts[0].text, "response");
});
