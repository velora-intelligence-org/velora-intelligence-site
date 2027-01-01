# Velora AI Agent — Groq primary, Gemini fallback

The agent calls Groq first for text-only tasks and falls back to Google Gemini when Groq is unavailable, rate-limited, or returns an error. Provider keys remain server-side in Supabase Edge Function Secrets; they are never sent to the browser or committed to GitHub.

## What it does
- Drafts proposals, service descriptions and business plans.
- Analyses user-supplied job and tender notices.
- Produces supplier research plans, qualification questions and RFQ checklists.
- Identifies missing evidence, risks and approval checkpoints.
- Saves completed runs to the signed-in organisation workspace.
- Returns the provider/model used and whether fallback was needed.

## Important limits
- This is a text-only agent route. It does not yet increase PDF-based application-preparation throughput.
- It has no live web search or external browsing.
- It does not submit applications or bids, contact third parties, sign contracts or process payments.
- Groq quotas depend on the account plan and model. Free access is not production capacity: verify current RPM, RPD and TPM in the Groq Console.
- Gemini fallback shares the existing Gemini account quota; it is a resilience fallback, not additional quota.
- Do not use it for sensitive personal, financial, medical or government data.

## Supabase secrets
Required:
- `GROQ_API_KEY` — Groq API key (server-side only).
- `GEMINI_API_KEY` — fallback provider key.

Optional:
- `GROQ_MODEL` — defaults to `openai/gpt-oss-20b`.
- `GEMINI_MODEL` — defaults to `gemini-3.5-flash-lite`.

## Test
1. Sign in at https://odorhenry002.github.io/velora-intelligence-site/auth.html
2. Open https://odorhenry002.github.io/velora-intelligence-site/agent.html
3. Keep live search off and run a text-only proposal-drafting task.
4. Confirm the response shows `provider: Groq` or `provider: Google Gemini` with `fallback_used`, and that history is saved.
5. Check Supabase Edge Function logs and Groq Console usage/limits. Never expose provider keys in browser code or logs.

## Deployment
Deploy `supabase/functions/velora-agent/index.ts` as the `velora-agent` Edge Function with JWT verification enabled. Do not turn off JWT verification.
