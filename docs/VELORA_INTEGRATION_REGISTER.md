# Velora Integration Register

| Integration | Repository state | Actual connection status | Required gate |
|---|---|---|---|
| Supabase Auth/Data | Implemented | Project identified; live credentials not exposed | Authorized staged tenant test |
| Supabase Edge Functions | Implemented, drifted | 72 deployed versus source inventory at prior snapshot | Source recovery and deployment authorization |
| Groq | Adapter implemented | Secret existence only, not provider success | Staged API test |
| Gemini | Fallback implemented | Secret existence only, not provider success | Opt-in and staged API test |
| Paystack | Implemented; blocked | No genuine payment evidenced | Independent review, staging, sandbox transaction |
| Gmail OAuth | Implemented | One connection previously observed; no live send | Staged mock/live no-send authorization |
| Shopify | Implemented; repository-only | No production callback/migration evidence | Production-equivalent staging |
| World Bank | Implemented | Registry and source health not proof of live freshness | Rights and scheduled probe |
| TED | Implemented | Import and lease work requires exact-head CI | Rights and staged import |
| Grants.gov | Implemented | Mocked tests only for some paths | Staged API and status reconciliation |
| CanadaBuys | Implemented | Official reconciliation startup failures observed | Staging and startup diagnosis |
| Remote-work feeds | Implemented | Multiple public feeds; rights need per-source review | Source registry and bounded test |
| Browser ATS portals | Prototype/fill-review | Human-only route, no final submission | Staged portal matrix |
| Vercel | External DNS/project config | This environment could not resolve production DNS | Authorized preview and owner/domain verification |

No "connected" status means merely that code or a secret exists. Only successful authorized behavior
in the relevant environment may advance status.
