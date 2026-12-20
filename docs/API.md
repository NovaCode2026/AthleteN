# 🔌 AthleteN API

AthleteN uses Supabase for authenticated application data and Netlify Functions for operations that require server-side secrets.

## Authentication

Protected Netlify endpoints require:

```http
Authorization: Bearer <Supabase access token>
```

The server must resolve the authenticated user using Supabase Auth. Do not trust a user ID supplied in the JSON body for authorization.

## 🤖 POST `/.netlify/functions/ai-coach`

Performs a server-side Groq AI request during the free-launch phase.

Example:

```json
{
  "topic": "Match Analysis",
  "prompt": "Review this match result and the observations I recorded.",
  "providerConsent": true
}
```

Supported topics include Training Coach, Tournament Preparation, Match Analysis, Nutrition Advice, Recovery Advice, Goal Suggestions, Performance Reports, Motivational Feedback and Emotional Support.

The function:
1. Requires an explicit providerConsent=true acknowledgement before sending data to the AI provider.
2. Validates method, topic and bounded request size/history.
3. Requires a valid Supabase access token and an existing account profile.
4. Loads only records authorized for the signed-in account.
5. Calls Groq using the server-side GROQ_API_KEY.
6. Returns the answer; no subscription entitlement or per-user monthly quota is applied during free launch.

Groq provider rate limits and service availability apply. AthleteN also enforces authenticated access, allowed topics, prompt/history/context bounds, a request timeout and bounded output tokens. Client-side consent controls are not an authorization boundary; the endpoint independently requires the providerConsent flag.

## 🧠 AI Intelligence Reports

The web and mobile report screens use the AI Coach server function for report generation.

### AI Match Report
The client supplies event, opponent/style where known, result, recorded score and user observations. The AI response is structured into summary, observations, review areas, tactical lessons and practice priorities.

This workflow does not imply video ingestion or automated video analysis. The AI must not invent match events or statistics absent from the source details.

### AI Monthly Report
The client builds a period snapshot for the previous completed calendar month from the data visible to the signed-in account. Current snapshot fields include:
- Training session count and recorded training minutes
- Attendance record count and status breakdown
- Medal count and medal-type breakdown
- Competition entries
- Goals not marked completed or cancelled
- Active Academy coach count and new athlete/coach memberships for Academy reports
- Athlete count for Coach/Academy report scope

The client passes only those totals and categories to the AI. The model must not infer unprovided physiology, match events or attendance.

The generation interface is currently user-initiated. Scheduled monthly delivery is not described as live functionality.

### Report storage

Reports are stored in `public.ai_intelligence_reports`:

| Column | Purpose |
|---|---|
| `user_id` | Owner of the saved report |
| `report_type` | `match` or `monthly` |
| `subject_role` | `athlete`, `coach` or `academy_admin` |
| `title` | Display title |
| `period_start`, `period_end` | Monthly reporting period where applicable |
| `input_snapshot` | Source facts used to generate the report |
| `content` | AI-generated report text |
| `created_at` | Saved timestamp |

RLS controls private report history. During free launch, inserts require:
- The authenticated user owns the row.
- The report role matches the user's current profile role (with the legacy Academy role alias normalized to Academy Admin).
- The caller's existing row-level security and workspace permissions permit access to the source records used in the report.

No paid plan, active subscription or per-user monthly AI allowance is required during free launch. Coach and Academy roles remain Admin-assigned; Coach-athlete links, active Academy memberships, workspace ownership, age approval and existing data-access policies continue to govern access to other athletes' records.

The user's saved report history is not a shared team feed. Coach/Academy reports can include authorized athletes in the generated snapshot, but the report record itself remains owned by the generating account.

## 💳 POST `/.netlify/functions/create-checkout`

Creates a provider checkout session after checking:
- Signed-in user
- Selected plan ID
- Matching account role
- Student Admin approval for Student
- Confirmed account email for Coach and Academy
- Existing Academy owner/workspace setup and verified contact email for Academy
- Supported payment provider configuration

The request body uses `planId` and optional `billingPeriod` (`monthly` or `yearly`; defaults to monthly). The server owns the price calculation and accepts only recurring adapters configured for the selected period. Currently, the route supports Razorpay and Stripe subscriptions. Cashfree's separate recurring Subscriptions API is not yet integrated; the Cashfree Payment Gateway one-time `/pg/orders` flow is deliberately not exposed as a recurring subscription.

Before creating a provider session, the server requires a confirmed account email, a successful server-side `is_age_approved` check (including guardian approval where required), the matching product role, and completed Academy owner/setup/contact-email verification when purchasing Academy.

**Current launch gate:** the function contains `FREE_LAUNCH = true`. Paid checkout is intentionally blocked until provider onboarding, monthly/yearly recurring plan IDs, webhook lifecycle, refund handling and acceptance testing are completed. Do not switch this off simply to make the button work.

## 💳 Payment webhook

`POST /.netlify/functions/payment-webhook`

The webhook validates the configured provider signature before accepting provider events. It updates the payment order and calls the database subscription activation function. Browser redirects are not treated as proof of payment.

## 🗄️ Supabase data modules

The platform includes data modules for:
- Profiles and role identities
- Academies, memberships, coach/athlete links and coach seats
- Training sessions, training plans and attendance records
- Tournaments, match records, medals and certificates
- Goals, weight logs and athlete records
- Documents and private verification proofs
- Student verification and age verification
- Messaging, receipts, notifications and push tokens
- AI usage events, subscription usage and subscriptions
- AI intelligence reports
- Payment orders and payment events
- Badges, referrals, feedback, roadmap and support
- Announcements, feature flags and audit logs

The authoritative table definitions and access rules are in `supabase/migrations/`, `supabase/schema.sql`, `supabase/policies.sql` and `supabase/storage.sql`.

## 🔒 Secret handling

Server-only variables include Supabase service-role credentials, OpenAI API key, payment-provider API credentials and webhook signing secrets. Never expose these through `VITE_*`, `EXPO_PUBLIC_*`, client source or mobile bundles.


### Period-end subscription cancellation

Authenticated customers can request cancellation of their own active Stripe or Razorpay recurring subscription:

`POST /.netlify/functions/cancel-subscription`

```json
{ "subscriptionId": "the-athleten-subscription-row-id" }
```

The server derives the provider subscription ID from the caller-owned database row; the client cannot select another account's provider reference. Stripe is updated with `cancel_at_period_end=true`; Razorpay receives `cancel_at_cycle_end=true`. The endpoint records `cancel_at_period_end=true` only after the provider confirms the request. Current access remains active through `current_period_end`. Repeated requests are idempotent at the AthleteN layer. The Stripe `customer.subscription.updated` webhook synchronizes the provider's cancellation flag.

Cashfree one-time Payment Gateway orders, manual subscriptions and records without a verified future period are not eligible for automated recurring cancellation. Direct clients cannot mutate this flag; service-role server code performs the update. The new column is introduced by the candidate migration `20261118000500_subscription_cancel_at_period_end.sql` and is not live until the migration-history gate is completed.
