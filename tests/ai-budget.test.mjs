import test from "node:test";
import assert from "node:assert/strict";
import {
  calculateAiCostPaise,
  estimateInputTokens,
  readAiBudgetConfig
} from "../netlify/ai-budget.mjs";

const geminiPricing = {
  ATHLETEN_AI_PRICING_MODEL: "gemini-2.5-flash-lite",
  ATHLETEN_AI_INPUT_PRICE_PER_1M_TOKENS_PAISE: "1100",
  ATHLETEN_AI_OUTPUT_PRICE_PER_1M_TOKENS_PAISE: "4400"
};

test("uses versioned conservative defaults for the pinned Gemini Flash-Lite model", () => {
  const config = readAiBudgetConfig({});
  assert.ok(config);
  assert.equal(config.model, "gemini-2.5-flash-lite");
  assert.equal(config.inputPricePerMillionPaise, 1100);
  assert.equal(config.outputPricePerMillionPaise, 4400);
  assert.equal(config.monthlyBudgetPaise, 15000);
  assert.equal(config.maxOutputTokens, 600);
});

test("fails closed when an alternate model has no exact matching prices", () => {
  assert.equal(readAiBudgetConfig({ AI_MODEL: "gemini-2.5-pro" }), null);
  assert.equal(readAiBudgetConfig({
    AI_MODEL: "gemini-2.5-flash-lite",
    ...geminiPricing,
    ATHLETEN_AI_PRICING_MODEL: "gemini-2.5-pro"
  }), null);
});

test("requires both rates and an exact model ID for pricing overrides", () => {
  assert.equal(readAiBudgetConfig({
    AI_MODEL: "gemini-2.5-flash-lite",
    ATHLETEN_AI_PRICING_MODEL: "gemini-2.5-flash-lite",
    ATHLETEN_AI_INPUT_PRICE_PER_1M_TOKENS_PAISE: "1200"
  }), null);
  assert.equal(readAiBudgetConfig({
    AI_MODEL: "gemini-2.5-flash-lite",
    ATHLETEN_AI_INPUT_PRICE_PER_1M_TOKENS_PAISE: "1200",
    ATHLETEN_AI_OUTPUT_PRICE_PER_1M_TOKENS_PAISE: "6000"
  }), null);
});

test("defaults to Gemini Flash-Lite and ₹150 monthly budget with explicit reviewed override", () => {
  const config = readAiBudgetConfig(geminiPricing);
  assert.ok(config);
  assert.equal(config.model, "gemini-2.5-flash-lite");
  assert.equal(config.inputPricePerMillionPaise, 1100);
  assert.equal(config.outputPricePerMillionPaise, 4400);
  assert.equal(config.monthlyBudgetPaise, 15000);
  assert.equal(config.maxOutputTokens, 600);
});

test("rejects unsafe budget and output token values", () => {
  assert.equal(readAiBudgetConfig({
    ...geminiPricing,
    ATHLETEN_AI_MONTHLY_BUDGET_PAISE: "0"
  }), null);
  assert.equal(readAiBudgetConfig({
    ...geminiPricing,
    ATHLETEN_AI_MAX_OUTPUT_TOKENS: "1501"
  }), null);
});

test("estimates UTF-8 input conservatively", () => {
  assert.equal(estimateInputTokens("abc"), 6);
  assert.equal(estimateInputTokens("🥋"), Buffer.byteLength("🥋", "utf8") * 2);
});

test("rounds token costs upward to paise", () => {
  assert.equal(calculateAiCostPaise(100, 100, 1100, 4400), 1);
  assert.equal(calculateAiCostPaise(0, 0, 1100, 4400), 0);
  assert.throws(() => calculateAiCostPaise(1, 1, 0, 5500), /Verified positive/);
});
