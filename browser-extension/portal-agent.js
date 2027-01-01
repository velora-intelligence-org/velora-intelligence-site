(() => {
  if (window.__veloraPortalAgentInstalled) return;
  window.__veloraPortalAgentInstalled = true;

  const normal = (value) => String(value || "").toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();
  const visible = (el) => {
    if (!el || el.disabled || el.readOnly || el.type === "hidden" || el.type === "password") return false;
    const style = getComputedStyle(el);
    return style.display !== "none" && style.visibility !== "hidden" && el.getClientRects().length > 0;
  };
  const labelsFor = (el) => {
    const values = [];
    if (el.labels) values.push(...Array.from(el.labels).map(x => x.innerText));
    const parent = el.closest("label");
    if (parent) values.push(parent.innerText);
    for (const key of ["aria-label", "placeholder", "name", "id", "autocomplete"]) {
      if (el.getAttribute(key)) values.push(el.getAttribute(key));
    }
    const labelledBy = el.getAttribute("aria-labelledby");
    if (labelledBy) for (const id of labelledBy.split(/\s+/)) values.push(document.getElementById(id)?.innerText || "");
    return normal(values.join(" "));
  };
  const blockedLabel = (label) => /(password|captcha|recaptcha|one time code|otp|mfa|two factor|signature|sign here|certify|certification|declar(e|ation)|attest|authorize|authorise|consent|terms and conditions|background check|criminal record|visa sponsorship|work authorization|right to work|legally eligible|disability|ethnicity|race|gender|veteran|date of birth|social security|national id|passport number|salary expectation|desired salary|notice period|relocation|sponsorship)/i.test(label);
  const valueFor = (label, p) => {
    if (/(first name|given name)/.test(label)) return p.fullName.split(/\s+/)[0] || "";
    if (/(last name|family name|surname)/.test(label)) return p.fullName.split(/\s+/).slice(1).join(" ");
    if (/(full name|your name|applicant name|name of applicant)/.test(label)) return p.fullName;
    if (/(e mail|email address|email)/.test(label)) return p.email;
    if (/(phone|mobile|telephone)/.test(label)) return p.phone;
    if (/(city|location|current address|town)/.test(label)) return p.location;
    if (/(linkedin)/.test(label)) return p.linkedinUrl;
    if (/(portfolio|personal website|website url)/.test(label)) return p.portfolioUrl;
    if (/(cover letter|letter of motivation|motivation letter)/.test(label)) return p.coverLetter;
    if (/(why are you interested|why do you want|application message|message to the hiring|additional information|tell us about yourself)/.test(label)) return p.applicationText || p.coverLetter;
    const confirmed = (Array.isArray(p.screeningAnswers) ? p.screeningAnswers : []).find(q => {
      if (q?.answerStatus !== "user_confirmed" || !Array.isArray(q.evidenceRefs) || !q.evidenceRefs.length || !String(q.answer || "").trim()) return false;
      const prompt = normal(q.prompt), key = normal(q.fieldKey);
      return Boolean((prompt && (label === prompt || label.includes(prompt) || prompt.includes(label))) ||
        (key && (label === key || label.includes(key) || key.includes(label))));
    });
    return confirmed ? String(confirmed.answer).slice(0, 12000) : "";
  };
  const setValue = (el, value) => {
    const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype :
      el instanceof HTMLSelectElement ? HTMLSelectElement.prototype : HTMLInputElement.prototype;
    const setter = Object.getOwnPropertyDescriptor(proto, "value")?.set;
    if (setter) setter.call(el, value); else el.value = value;
    el.dispatchEvent(new Event("input", { bubbles: true }));
    el.dispatchEvent(new Event("change", { bubbles: true }));
  };
  const hostMatches = (pkg) => {
    const current = location.hostname.toLowerCase();
    const expected = String(pkg?.targetHost || "").toLowerCase();
    return Boolean(expected && (current === expected || current.endsWith("." + expected)));
  };

  async function run() {
    const response = await chrome.runtime.sendMessage({ type: "VELORA_GET_APPLICATION_PACKAGE" });
    const pkg = response?.package;
    if (!pkg) return;
    if (!hostMatches(pkg)) {
      await chrome.runtime.sendMessage({ type: "VELORA_PORTAL_REPORT", host: location.hostname, filled: 0, blockers: ["This page host does not match the official application URL saved in Velora."] });
      return;
    }
    const filled = [];
    const skipped = [];
    const blockers = [];
    const form = document.querySelector("form") || document;
    const adapterResult = window.VeloraPortalAdapters?.applyKnownFields(form, pkg) || { provider: "generic", filled: 0, fields: [] };
    if (adapterResult.fields?.length) filled.push(...adapterResult.fields);
    const fileInputs = Array.from(form.querySelectorAll('input[type="file"]')).filter(visible);
    const resumeInput = fileInputs.find(el => /(resume|cv|curriculum vitae)/i.test(labelsFor(el)));
    if (resumeInput && pkg.cvBase64 && resumeInput.dataset.veloraFilled !== "1") {
      try {
        const binary = atob(pkg.cvBase64);
        const bytes = Uint8Array.from(binary, ch => ch.charCodeAt(0));
        const file = new File([bytes], pkg.cvFileName || "Velora_Tailored_CV.pdf", { type: "application/pdf" });
        const transfer = new DataTransfer();
        transfer.items.add(file);
        resumeInput.files = transfer.files;
        resumeInput.dispatchEvent(new Event("input", { bubbles: true }));
        resumeInput.dispatchEvent(new Event("change", { bubbles: true }));
        resumeInput.dataset.veloraFilled = "1";
        filled.push("tailored CV attachment");
      } catch { blockers.push("The tailored CV could not be attached automatically. Upload it manually."); }
    }
    const supportDocs = Array.isArray(pkg.supportingDocuments) ? pkg.supportingDocuments : [];
    const usedSupport = new Set();
    for (const input of fileInputs) {
      if (input === resumeInput || !visible(input)) continue;
      const label = labelsFor(input);
      const docIndex = supportDocs.findIndex((doc, index) => !usedSupport.has(index) &&
        [doc.documentType, doc.title, doc.fileName].some(value => {
          const token = normal(value);
          return token && (label.includes(token) || token.split(" ").some(part => part.length > 4 && label.includes(part)));
        }));
      if (docIndex >= 0) {
        try {
          const doc = supportDocs[docIndex];
          const binary = atob(String(doc.base64 || ""));
          const bytes = Uint8Array.from(binary, ch => ch.charCodeAt(0));
          const file = new File([bytes], String(doc.fileName || "supporting-document"), { type: String(doc.mimeType || "application/octet-stream") });
          const transfer = new DataTransfer();
          transfer.items.add(file);
          input.files = transfer.files;
          input.dispatchEvent(new Event("input", { bubbles: true }));
          input.dispatchEvent(new Event("change", { bubbles: true }));
          input.dataset.veloraFilled = "1";
          usedSupport.add(docIndex);
          filled.push("supporting document: " + String(doc.title || doc.fileName || "document").slice(0, 80));
        } catch { blockers.push("A linked supporting document could not be attached; upload it manually."); }
      } else if (input.required || input.getAttribute("aria-required") === "true") {
        blockers.push("A required non-CV attachment has no exact linked document. Upload or resolve it manually.");
      }
    }
    const fields = Array.from(form.querySelectorAll("input:not([type=hidden]):not([type=password]):not([type=submit]):not([type=button]):not([type=file]), textarea, select"));
    for (const el of fields) {
      if (!visible(el) || el.type === "checkbox" || el.type === "radio" || el.dataset.veloraFilled === "1") continue;
      const label = labelsFor(el);
      if (!label) { skipped.push("Unlabelled field"); continue; }
      if (blockedLabel(label)) { skipped.push("Human-only or sensitive field: " + label.slice(0, 100)); continue; }
      const value = valueFor(label, pkg);
      if (!value) continue;
      if (el instanceof HTMLSelectElement) {
        const option = Array.from(el.options).find(o => normal(o.textContent) === normal(value) || normal(o.value) === normal(value));
        if (!option) { skipped.push("No exact select option for: " + label.slice(0, 100)); continue; }
        setValue(el, option.value);
      } else setValue(el, value);
      el.dataset.veloraFilled = "1";
      filled.push(label.slice(0, 100));
    }
    if (form.querySelector('input[type="file"][required], input[type="file"][aria-required="true"]') && !resumeInput?.dataset.veloraFilled) blockers.push("Required CV/document upload remains. Upload the tailored CV manually if the portal rejected the automatic attachment.");
    if (form.querySelector('iframe[src*="captcha"], [class*="captcha" i], [id*="captcha" i], [data-sitekey]')) blockers.push("CAPTCHA detected. Complete it yourself; Velora will not bypass it.");
    if (form.querySelector('input[type="password"], input[autocomplete="one-time-code"]')) blockers.push("Login, password or MFA checkpoint detected. Complete it yourself.");
    if (form.querySelector('input[type="checkbox"][required]')) blockers.push("Required consent/declaration checkbox detected. Review and complete it yourself.");
    if (fileInputs.some(input => input !== resumeInput && !input.required)) blockers.push("Additional document upload fields were not auto-filled. Review them manually.");
    const pageText = String(document.body?.innerText || "").slice(0, 50000);
    const receiptPhrase = pageText.match(/application (?:was )?submitted successfully|thank you for applying|your application has been received|submission (?:was )?received|successfully submitted/i);
    const receiptReference = pageText.match(/(?:confirmation|application|reference)\s*(?:number|id|reference)?\s*[:#-]\s*([A-Z0-9-]{5,})/i);
    const receiptPath = /confirmation|thank-you|success|submitted/i.test(location.pathname);
    const receiptCandidate = receiptPhrase && (receiptPath || receiptReference) ? {
      url: location.href,
      reference: receiptReference?.[1] || "",
      phrase: receiptPhrase[0].slice(0, 120)
    } : null;
    if (pkg.autoSubmitAllowed === true && pkg.autoSubmitPermission?.terms_url && blockers.length === 0) {
      const dispatch = await chrome.runtime.sendMessage({ type: "VELORA_REQUEST_AUTO_SUBMIT" });
      if (dispatch?.ok) return;
      blockers.push(dispatch?.error || "Automatic submission permission gate failed; finish manually on the portal.");
    }
    await chrome.runtime.sendMessage({ type: "VELORA_PORTAL_REPORT", host: location.hostname, filled: filled.length, skipped, blockers, receiptCandidate });
    document.getElementById("velora-portal-assistant-banner")?.remove();
    const banner = document.createElement("div");
    banner.id = "velora-portal-assistant-banner";
    banner.style.cssText = "position:fixed;z-index:2147483647;bottom:16px;right:16px;max-width:340px;padding:14px 16px;background:#10243a;color:#edf4ff;border:1px solid #63e6be;border-radius:12px;font:14px/1.45 system-ui;box-shadow:0 8px 28px #0008";
    banner.textContent = "Velora filled " + filled.length + " supported field(s). Review every answer; no submit button was clicked." + (blockers.length ? " " + blockers.join(" ") : "");
    document.documentElement.appendChild(banner);
    setTimeout(() => banner.remove(), 12000);
  }

  let rescanTimer = null;
  const observer = new MutationObserver(records => {
    const relevant = records.some(record => Array.from(record.addedNodes).some(node => {
      if (node.nodeType !== Node.ELEMENT_NODE) return false;
      if (node.id === "velora-portal-assistant-banner") return false;
      return !node.closest?.("#velora-portal-assistant-banner");
    }));
    if (!relevant) return;
    clearTimeout(rescanTimer);
    rescanTimer = setTimeout(run, 500);
  });
  if (document.documentElement) observer.observe(document.documentElement, { childList: true, subtree: true });
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", run, { once: true });
  else run();
})();