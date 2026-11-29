const DEFAULT_GEMINI_MODEL = "gemini-2.5-flash-lite";
const DEFAULT_TIMEOUT_MS = 20_000;

export function readGeminiConfig(env = process.env) {
  const model = String(env.AI_MODEL || DEFAULT_GEMINI_MODEL).trim();
  const apiKey = String(env.GEMINI_API_KEY || "").trim();
  const timeoutMs = Number(env.ATHLETEN_AI_TIMEOUT_MS || DEFAULT_TIMEOUT_MS);
  if (!model || !apiKey || !Number.isSafeInteger(timeoutMs) || timeoutMs < 1000 || timeoutMs > 60000) return null;
  return { model, apiKey, timeoutMs };
}

export function buildGeminiRequest(systemPrompt, userPrompt, maxOutputTokens) {
  return {
    systemInstruction: { parts: [{ text: String(systemPrompt) }] },
    contents: [{ role: "user", parts: [{ text: String(userPrompt) }] }],
    generationConfig: {
      maxOutputTokens: maxOutputTokens,
      temperature: 0.7
    }
  };
}

export function extractGeminiText(payload) {
  const parts = payload?.candidates?.[0]?.content?.parts;
  if (!Array.isArray(parts)) return null;
  const answer = parts.map((part) => typeof part?.text === "string" ? part.text : "").join("").trim();
  return answer || null;
}

export function readGeminiUsage(payload) {
  const usage = payload?.usageMetadata || {};
  const input = Number(usage.promptTokenCount);
  const output = Number(usage.candidatesTokenCount);
  const total = Number(usage.totalTokenCount);
  return {
    inputTokens: Number.isFinite(input) && input >= 0 ? input : null,
    outputTokens: Number.isFinite(output) && output >= 0 ? output : null,
    totalTokens: Number.isFinite(total) && total >= 0 ? total : (Number.isFinite(input) && Number.isFinite(output) ? input + output : null)
  };
}

export async function requestGemini({ systemPrompt, userPrompt, maxOutputTokens, config, fetchImpl = fetch }) {
  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), config.timeoutMs);
  try {
    const url = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(config.model)}:generateContent`;
    const response = await fetchImpl(url, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-goog-api-key": config.apiKey
      },
      signal: controller.signal,
      body: JSON.stringify(buildGeminiRequest(systemPrompt, userPrompt, maxOutputTokens))
    });
    const payload = await response.json().catch(() => ({}));
    return { response, payload };
  } finally {
    clearTimeout(timeoutId);
  }
}
