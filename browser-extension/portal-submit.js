(() => {
  if (window.__veloraSubmitAttemptRunning) return;
  window.__veloraSubmitAttemptRunning = true;
  const send = (data) => chrome.runtime.sendMessage({ type: "VELORA_PORTAL_REPORT", host: location.hostname, ...data });
  const norm = (s) => String(s || "").toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();
  const visible = (el) => !!el && !el.disabled && el.getClientRects().length > 0 && getComputedStyle(el).visibility !== "hidden";
  const labelOf = (el) => norm(el.innerText || el.value || el.getAttribute("aria-label") || el.getAttribute("title") || "");
  const reportStop = async (reason) => {
    await send({ submissionAttempted: false, submissionState: "blocked_before_click", blockers: [reason] });
    window.__veloraSubmitAttemptRunning = false;
  };
  (async () => {
    try {
      const response = await chrome.runtime.sendMessage({ type: "VELORA_GET_APPLICATION_PACKAGE" });
      const pkg = response?.package;
      if (!pkg) return reportStop("No active Velora application package is available.");
      if (pkg.autoSubmitAllowed !== true || !pkg.autoSubmitPermission?.terms_url ||
          !/^https:\/\//i.test(String(pkg.autoSubmitPermission.terms_url))) {
        return reportStop("This portal has no verified explicit automation permission. Complete submission manually on the official portal.");
      }
      const expected = String(pkg.targetHost || "").toLowerCase();
      const actual = location.hostname.toLowerCase();
      if (location.protocol !== "https:" || !(actual === expected || actual.endsWith("." + expected))) {
        return reportStop("The current page is not the saved official application host.");
      }
      if (document.querySelector('iframe[src*="captcha" i], [class*="captcha" i], [id*="captcha" i], [data-sitekey], textarea[name*="captcha" i]')) {
        return reportStop("CAPTCHA detected. Complete the challenge yourself; Velora will not bypass it.");
      }
      if (document.querySelector('input[type="password"], input[autocomplete="one-time-code"]')) {
        return reportStop("Login, password or MFA checkpoint detected. Complete it yourself.");
      }
      const forms = Array.from(document.forms);
      const submitWords = new Set(["submit", "submit application", "submit my application", "send application", "apply", "apply now"]);
      const candidates = [];
      for (const form of forms) {
        const controls = Array.from(form.querySelectorAll('button, input[type="submit"], input[type="button"]')).filter(visible);
        for (const control of controls) {
          const label = labelOf(control);
          const type = String(control.type || "").toLowerCase();
          const exact = submitWords.has(label);
          const submitType = type === "submit" && (!label || submitWords.has(label));
          if (exact || submitType) candidates.push({ form, control, label: label || "Submit" });
        }
      }
      if (!candidates.length) return reportStop("No unambiguous application submit button was found. The form may need a site-specific adapter.");
      if (candidates.length !== 1) return reportStop("More than one possible submit button was found. Choose the correct action manually.");
      const { form, control, label } = candidates[0];
      const uncheckedRequired = Array.from(form.querySelectorAll('input[type="checkbox"][required], input[type="checkbox"][aria-required="true"]')).filter(el => !el.checked);
      if (uncheckedRequired.length) return reportStop("A required declaration or consent checkbox is incomplete. Review and tick it yourself only if accurate.");
      const legalUnchecked = Array.from(form.querySelectorAll('input[type="checkbox"]')).filter(el => {
        if (el.checked) return false;
        const context = norm([el.labels ? Array.from(el.labels).map(x => x.innerText).join(" ") : "", el.closest("label")?.innerText, el.parentElement?.innerText].join(" "));
        return /(agree|consent|declare|certify|attest|terms|privacy|accurate|truthful|authori[sz]e)/.test(context);
      });
      if (legalUnchecked.length) return reportStop("An unchecked legal declaration or consent was detected. Review it personally.");
      if (!form.checkValidity()) {
        form.reportValidity();
        return reportStop("The browser reports required or invalid fields. Complete and review them before submission.");
      }
      if (control.dataset.veloraSubmitAttempted === "1") return reportStop("This submit control has already been used in this page session.");
      const lock = await chrome.runtime.sendMessage({ type: "VELORA_LOCK_SUBMISSION_ATTEMPT" });
      if (!lock?.ok) return reportStop(lock?.error || "A one-time submission lock could not be acquired.");
      control.dataset.veloraSubmitAttempted = "1";
      const beforeUrl = location.href;
      control.click();
      const startedAt = Date.now();
      let confirmation = null;
      while (Date.now() - startedAt < 10000) {
        await new Promise(resolve => setTimeout(resolve, 500));
        const text = String(document.body?.innerText || "").slice(0, 60000);
        const phrase = text.match(/application (?:was )?submitted successfully|thank you for applying|your application has been received|submission (?:was )?received|successfully submitted|we have received your application/i);
        const ref = text.match(/(?:confirmation|application|reference)\s*(?:number|id|reference)?\s*[:#-]\s*([A-Z0-9-]{5,})/i);
        const successPath = /confirmation|thank-you|success|submitted/i.test(location.pathname);
        if (phrase && (successPath || ref)) {
          confirmation = { url: location.href, reference: ref?.[1] || "", phrase: phrase[0].slice(0, 120) };
          break;
        }
        if (location.href !== beforeUrl && successPath) {
          confirmation = { url: location.href, reference: "", phrase: "Portal navigated to a confirmation-style page." };
          break;
        }
      }
      if (confirmation) {
        await send({ submissionAttempted: true, submissionState: "portal_confirmation_detected", submissionButton: label, receiptCandidate: confirmation, blockers: [] });
        const banner = document.createElement("div");
        banner.style.cssText = "position:fixed;z-index:2147483647;bottom:16px;right:16px;max-width:360px;padding:14px 16px;background:#10243a;color:#edf4ff;border:2px solid #63e6be;border-radius:12px;font:14px/1.45 system-ui;box-shadow:0 8px 28px #0008";
        banner.textContent = "Velora detected a portal confirmation. Save the reference or confirmation page in the Velora Submission Hub. Verify the receipt before treating the application as submitted.";
        document.documentElement.appendChild(banner);
      } else {
        await send({ submissionAttempted: true, submissionState: "outcome_uncertain_no_receipt", submissionButton: label, blockers: ["The submit action was clicked, but no reliable portal receipt was detected within 10 seconds. Do not retry automatically; check the portal application history."] });
        const banner = document.createElement("div");
        banner.style.cssText = "position:fixed;z-index:2147483647;bottom:16px;right:16px;max-width:360px;padding:14px 16px;background:#10243a;color:#edf4ff;border:2px solid #ffd58a;border-radius:12px;font:14px/1.45 system-ui;box-shadow:0 8px 28px #0008";
        banner.textContent = "Submission outcome uncertain. Do not click Submit again. Check the portal's application history or confirmation email.";
        document.documentElement.appendChild(banner);
      }
    } catch (error) {
      await send({ submissionAttempted: false, submissionState: "error", blockers: [String(error?.message || "Submission attempt failed.").slice(0, 240)] }).catch(() => {});
    } finally {
      window.__veloraSubmitAttemptRunning = false;
    }
  })();
})();