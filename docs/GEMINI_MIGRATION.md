# AthleteN Gemini Provider Migration

## Candidate configuration

The shared Netlify AI Coach function uses Google Gemini:

- Model: `gemini-2.5-flash-lite`
- Secret: `GEMINI_API_KEY` (server-only)
- Model override: `AI_MODEL`
- Timeout: `ATHLETEN_AI_TIMEOUT_MS` (default 20 seconds)
- Output cap: `ATHLETEN_AI_MAX_OUTPUT_TOKENS` (default 600)
- Platform budget: `ATHLETEN_AI_MONTHLY_BUDGET_PAISE` (default ₹150/month)

Budget fallback rates include a planning buffer: ₹11 per 1M input tokens and ₹44 per 1M output tokens. These are internal reserve rates, not a guarantee of provider billing. Actual provider invoices remain authoritative.

## Data flow

Web and Android continue to call the same protected Netlify endpoint:

`/.netlify/functions/ai-coach`

That endpoint performs authentication, role/subscription/verification checks, per-plan usage reservation, platform budget reservation, Gemini request, token-cost settlement, and usage logging. Match and monthly reports use the same endpoint; their report data and saved history remain in the existing Supabase tables. PDF/export rendering remains client-side and is not part of the provider migration.

## Netlify production configuration

Set these in Netlify server environment variables, never in client-exposed variables:

- `GEMINI_API_KEY`
- Optional `AI_MODEL=gemini-2.5-flash-lite`
- Existing Supabase server configuration
- Existing AI budget settings, if overrides are used

The key must not be placed in `VITE_*`, `EXPO_PUBLIC_*`, source code, GitHub files, logs, or Android builds.

## Test and rollout

1. Run Node tests and production build.
2. Review CI on this branch/PR.
3. Confirm the Netlify environment contains the Gemini key and model setting.
4. Deploy the candidate only after review.
5. Smoke-test authenticated AI Coach on Web and Android with a test account.
6. Generate a monthly report and match report; verify statistics and saved report history.
7. Confirm usage token counts and budget settlement are recorded.
8. Confirm a missing/invalid key, quota error, timeout, and budget-ledger failure return safe errors and do not bypass entitlement/usage checks.

Do not remove or revoke the old provider credential until the Gemini deployment has been verified. Do not use production athlete data for migration testing.
