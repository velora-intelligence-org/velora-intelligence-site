# Browser execution worker: implementation and safety status

## What this change implements
- The signed-in Browser Execution Console sends its short-lived Supabase access token to the extension through the same-origin page/extension bridge. The token is held in `chrome.storage.session`, not committed to source or persisted across browser restarts.
- The Manifest V3 service worker creates a stable extension worker ID and polls the existing authenticated `velora-browser-agent-queue` Edge Function every minute while a valid signed-in session is available.
- The Edge Function registers the worker in `velora_desktop_agent_status` using the authenticated user's RLS-scoped session. It preserves the existing pause flag.
- Queue claims use the existing `velora_claim_browser_application_tasks` RPC, which checks the user's automation-enabled profile, verified HTTPS route and application readiness.
- Active task leases receive one-minute heartbeats through `velora_heartbeat_browser_application_task`. Portal fill/block/error reports are written through `velora_report_browser_application_task`.
- Uncertain post-submit outcomes are reported as `submission_unknown`, never as successful. The extension does not click Submit automatically.
- The extension popup shows worker presence/last heartbeat and lets the user open the queued application. Site permission remains a user gesture.

## Explicit non-goals
- No CAPTCHA, MFA, access-control or rate-limit bypass.
- No unattended acceptance of legal declarations, certifications, signatures, consent, fees or identity checks.
- No automatic submit until a specific portal's current terms, documented automation interface, account session, field mapping, upload behaviour and portal receipt have been verified and recorded.
- No receipt is inferred from a generic success phrase or from an application page URL alone.

## First portal selection: blocked pending permission evidence
- **Greenhouse candidate portal is not eligible for an automated adapter.** The MyGreenhouse User Agreement prohibits automated means (including robots and similar processes) to access or use its services. See https://my.greenhouse.io/users/agreement and source reference https://support.greenhouse.io/hc/en-us/articles/28688386131739-MyGreenhouse-candidate-portal.
- **UNGM is not a blanket submit adapter.** UNGM's official guidance says each procuring UN organization controls its own process; opportunities may direct suppliers to different e-procurement systems or email routes. See https://help.ungm.org/hc/en-us/articles/360012897239-What-is-the-United-Nations-Global-Marketplace-UNGM and https://help.ungm.org/hc/en-us/articles/360012821900-What-are-e-procurement-systems-and-how-are-these-integrated-with-UNGM. UNGM's public terms also restrict access to its Tender Alert Service to the interface provided by UNGM: https://www.ungm.org/Public/Pages/Terms.
- Therefore no Greenhouse or generic UNGM submit adapter is marked verified. The worker remains in prepare/fill/report mode. A tender-specific adapter can be added only after the exact destination system and its permitted method are established.

## Production activation checklist
1. Merge and deploy this worker change.
2. Reload the extension from `browser-extension/` in Chrome and sign into the Browser Execution Console.
3. Confirm the extension popup reports the worker as online and shows a recent heartbeat.
4. Confirm the worker claims only a deliberately prepared, user-owned test application with a verified official URL.
5. Confirm fill/block reports appear in the queue and that the worker pauses when the profile is paused.
6. Select one actual portal only after its current terms and permitted automation method are verified. Test upload and submission response with a portal-provided sandbox/test environment where available.
7. Keep final submit disabled until receipt evidence and duplicate-prevention tests pass.

## Current status
Worker implementation is proposed in this pull request. It has not been deployed to Supabase or installed in the user's browser. No production portal submission has been attempted.
