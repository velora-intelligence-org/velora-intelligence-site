# UI application preparer

This JWT-protected endpoint is invoked by the Application Engine UI. It now uses selectable text extraction via `unpdf`, calls Groq first, and permits Gemini only when `VELORA_ALLOW_GEMINI_CV_FALLBACK=true`. The user's `auto_prepare_enabled` profile flag is checked before provider calls. Email actions are created only when `auto_email_enabled=true` and always require human approval. This endpoint drafts only; it does not submit applications or send email.
