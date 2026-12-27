const VELORA_ORIGINS = new Set([
  "https://odorhenry002.github.io",
  "https://velora-intelligence-site.netlify.app",
  "https://velora-intelligence-site.vercel.app"
]);
const PACKAGE_KEY = "veloraApplicationPackage";
const MAX_AGE_MS = 24 * 60 * 60 * 1000;

function cleanPackage(input) {
  if (!input || typeof input !== "object") throw new Error("Application package is missing.");
  const sourceUrl = new URL(String(input.sourceUrl || ""));
  if (sourceUrl.protocol !== "https:") throw new Error("Only HTTPS application targets are accepted.");
  const fields = {};
  for (const key of ["fullName", "email", "phone", "location", "roleTitle", "organisation", "coverLetter", "applicationText", "linkedinUrl", "portfolioUrl"]) {
    const value = String(input[key] || "").trim();
    fields[key] = value.slice(0, key === "applicationText" || key === "coverLetter" ? 18000 : 500);
  }
  const cvBase64 = String(input.cvBase64 || "");
  if (!cvBase64.startsWith("JVBERi0") || cvBase64.length > 5.5 * 1024 * 1024) throw new Error("A valid, size-limited tailored CV PDF is required.");
  const supportingDocuments = Array.isArray(input.supportingDocuments) ? input.supportingDocuments.slice(0,4).map(doc => {
    const base64 = String(doc?.base64 || "");
    if (!base64 || base64.length > 3.7 * 1024 * 1024) throw new Error("A supporting document is too large for the browser assistant.");
    return {
      documentType: String(doc.documentType || "supporting").slice(0,80),
      title: String(doc.title || "Supporting document").slice(0,120),
      fileName: String(doc.fileName || "supporting-document").replace(/[^a-z0-9._ -]/gi, "_").slice(0,100),
      mimeType: String(doc.mimeType || "application/octet-stream").slice(0,120),
      base64
    };
  }) : [];
  if (supportingDocuments.reduce((n, doc) => n + doc.base64.length, 0) > 2.7 * 1024 * 1024) {
    throw new Error("Supporting documents exceed the combined browser transfer limit.");
  }
  return {
    ...fields,
    supportingDocuments,
    cvBase64,
    cvFileName: String(input.cvFileName || "Velora_Tailored_CV.pdf").replace(/[^a-z0-9._ -]/gi, "_").slice(0, 100),
    cvMimeType: "application/pdf",
    applicationId: String(input.applicationId || "").slice(0, 80),
    sourceUrl: sourceUrl.href,
    targetHost: sourceUrl.hostname.toLowerCase(),
    createdAt: Date.now(),
    autoSubmitAllowed: input.autoSubmitAllowed === true &&
      Boolean(input.autoSubmitPermission?.terms_url && /^https:\/\//i.test(String(input.autoSubmitPermission.terms_url))),
    autoSubmitPermission: input.autoSubmitAllowed === true && input.autoSubmitPermission ? {
      terms_url: String(input.autoSubmitPermission.terms_url).slice(0, 2048),
      checked_at: String(input.autoSubmitPermission.checked_at || "").slice(0, 80),
      permission_basis: String(input.autoSubmitPermission.permission_basis || "").slice(0, 1000),
      adapter_tested_at: String(input.autoSubmitPermission.adapter_tested_at || "").slice(0, 80)
    } : null,
    routeMode: input.autoSubmitAllowed === true ? "permitted_auto_submit" : "fill_and_review",
    source: "velora_signed_in_application_engine"
  };
}

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  (async () => {
    try {
      if (message?.type === "VELORA_SAVE_APPLICATION_PACKAGE") {
        const origin = new URL(sender.url || "").origin;
        if (!VELORA_ORIGINS.has(origin)) throw new Error("Only the signed-in Velora application page can send a package.");
        const value = cleanPackage(message.payload);
        await chrome.storage.local.set({ [PACKAGE_KEY]: value, ...(sender.tab?.id ? { veloraAgentConsoleTabId: sender.tab.id } : {}) });
        sendResponse({ ok: true, applicationId: value.applicationId, targetHost: value.targetHost });
        return;
      }
      if (message?.type === "VELORA_GET_APPLICATION_PACKAGE") {
        const { [PACKAGE_KEY]: value } = await chrome.storage.local.get(PACKAGE_KEY);
        if (!value || Date.now() - Number(value.createdAt || 0) > MAX_AGE_MS) {
          await chrome.storage.local.remove(PACKAGE_KEY);
          sendResponse({ ok: true, package: null });
          return;
        }
        const fromPopup = String(sender.url || "").startsWith(chrome.runtime.getURL(""));
        const senderHost = (() => { try { return new URL(sender.url || "").hostname.toLowerCase(); } catch { return ""; } })();
        if (!fromPopup && !(senderHost === value.targetHost || senderHost.endsWith("." + value.targetHost))) {
          throw new Error("Application data is available only to the Velora popup and the saved target website.");
        }
        sendResponse({ ok: true, package: value });
        return;
      }
      if (message?.type === "VELORA_SET_APPLICATION_TARGET") {
        if (!String(sender.url || "").startsWith(chrome.runtime.getURL(""))) throw new Error("Only the extension popup can change the application target.");
        const target = new URL(String(message.targetUrl || ""));
        if (target.protocol !== "https:" || target.username || target.password) throw new Error("Only credential-free HTTPS application pages are accepted.");
        const { [PACKAGE_KEY]: saved } = await chrome.storage.local.get(PACKAGE_KEY);
        if (!saved || Date.now() - Number(saved.createdAt || 0) > MAX_AGE_MS) throw new Error("No active application package is available.");
        const updated = { ...saved, sourceUrl: target.href, targetHost: target.hostname.toLowerCase(), targetConfirmedAt: Date.now() };
        await chrome.storage.local.set({ [PACKAGE_KEY]: updated });
        sendResponse({ ok: true, targetHost: updated.targetHost });
        return;
      }
      if (message?.type === "VELORA_CLEAR_APPLICATION_PACKAGE") {
        if (!String(sender.url || "").startsWith(chrome.runtime.getURL(""))) throw new Error("Only the extension popup can clear the saved package.");
        await chrome.storage.local.remove([PACKAGE_KEY, "veloraLastPortalReport"]);
        sendResponse({ ok: true });
        return;
      }
      if (message?.type === "VELORA_LOCK_SUBMISSION_ATTEMPT") {
        const { [PACKAGE_KEY]: saved } = await chrome.storage.local.get(PACKAGE_KEY);
        const senderHost = (() => { try { return new URL(sender.url || "").hostname.toLowerCase(); } catch { return ""; } })();
        if (!saved || Date.now() - Number(saved.createdAt || 0) > MAX_AGE_MS) throw new Error("No active application package is available.");
        if (!sender.tab?.id || !(senderHost === saved.targetHost || senderHost.endsWith("." + saved.targetHost))) {
          throw new Error("Only the saved official application tab can request a submission lock.");
        }
        if (!saved.applicationId) throw new Error("This application has no stable ID; submission is blocked to prevent duplicates.");
        const legacyKey = "veloraSubmissionAttemptedForApplicationId";
        const { [legacyKey]: legacyAttempt, veloraSubmissionAttemptLocks = {} } = await chrome.storage.local.get([legacyKey, "veloraSubmissionAttemptLocks"]);
        if (veloraSubmissionAttemptLocks[saved.applicationId] || legacyAttempt === saved.applicationId) {
          throw new Error("A submission attempt is already locked for this application. Do not retry.");
        }
        const lock = { applicationId: saved.applicationId, host: senderHost, lockedAt: new Date().toISOString(), state: "locked_before_click" };
        await chrome.storage.local.set({
          [legacyKey]: saved.applicationId,
          veloraSubmissionAttemptLocks: { ...veloraSubmissionAttemptLocks, [saved.applicationId]: lock }
        });
        sendResponse({ ok: true, lock });
        return;
      }
      if (message?.type === "VELORA_PORTAL_REPORT") {
        const { [PACKAGE_KEY]: saved } = await chrome.storage.local.get(PACKAGE_KEY);
        const senderHost = (() => { try { return new URL(sender.url || "").hostname.toLowerCase(); } catch { return ""; } })();
        if (!saved || !(senderHost === saved.targetHost || senderHost.endsWith("." + saved.targetHost))) {
          throw new Error("Portal reports are accepted only from the saved application target website.");
        }
        const report = {
          at: new Date().toISOString(),
          host: String(message.host || "").slice(0, 255),
          filled: Number(message.filled || 0),
          skipped: Array.isArray(message.skipped) ? message.skipped.slice(0, 30).map(x => String(x).slice(0, 180)) : [],
          blockers: Array.isArray(message.blockers) ? message.blockers.slice(0, 20).map(x => String(x).slice(0, 180)) : [],
          submissionAttempted: message.submissionAttempted === true,
          submissionState: String(message.submissionState || "").slice(0, 80),
          submissionButton: String(message.submissionButton || "").slice(0, 120),
          receiptCandidate: message.receiptCandidate && typeof message.receiptCandidate === "object" ? {
            url: String(message.receiptCandidate.url || "").startsWith("https://") ? String(message.receiptCandidate.url).slice(0, 2048) : "",
            reference: String(message.receiptCandidate.reference || "").slice(0, 120),
            phrase: String(message.receiptCandidate.phrase || "").slice(0, 120)
          } : null
        };
        await chrome.storage.local.set({ veloraLastPortalReport: report });
        await reportQueueTaskFromPortal(report).catch(error => chrome.storage.local.set({ veloraWorkerPresence: { state: "error", last_error: String(error?.message || error).slice(0, 500), last_seen_at: new Date().toISOString() } }));
        const { veloraAgentConsoleTabId } = await chrome.storage.local.get("veloraAgentConsoleTabId");
        if (Number.isInteger(veloraAgentConsoleTabId)) {
          chrome.tabs.sendMessage(veloraAgentConsoleTabId, { type: "VELORA_AGENT_REPORT", report }).catch(() => {});
        }
        sendResponse({ ok: true });
        return;
      }
      if (message?.type === "VELORA_GET_PORTAL_REPORT") {
        const { veloraLastPortalReport } = await chrome.storage.local.get("veloraLastPortalReport");
        sendResponse({ ok: true, report: veloraLastPortalReport || null });
        return;
      }
      if (message?.type === "VELORA_REQUEST_AUTO_SUBMIT") {
        const savedData = await chrome.storage.local.get(PACKAGE_KEY);
        const pkg = savedData[PACKAGE_KEY];
        const senderHost = (() => { try { return new URL(sender.url || "").hostname.toLowerCase(); } catch { return ""; } })();
        const expected = String(pkg?.targetHost || "").toLowerCase();
        const permission = pkg?.autoSubmitPermission;
        if (!sender.tab?.id || !pkg || pkg.autoSubmitAllowed !== true ||
            !permission?.terms_url || !/^https:\/\//i.test(String(permission.terms_url)) ||
            !(senderHost === expected || senderHost.endsWith("." + expected))) {
          throw new Error("Automatic submission is not permitted for this saved portal route.");
        }
        await chrome.scripting.executeScript({ target: { tabId: sender.tab.id }, files: ["portal-submit.js"] });
        sendResponse({ ok: true, dispatched: true });
        return;
      }
      sendResponse({ ok: false, error: "Unsupported extension message." });
    } catch (error) {
      sendResponse({ ok: false, error: error?.message || "Extension operation failed." });
    }
  })();
  return true;
});

// Authenticated queue worker. The short-lived user access token is supplied by
// the signed-in Velora page and kept in chrome.storage.session, never in source.
const QUEUE_SESSION_KEY = "veloraQueueSession";
const WORKER_ID_KEY = "veloraQueueWorkerId";
const ACTIVE_TASK_KEY = "veloraActiveQueueTask";
const QUEUE_URL = "https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/velora-browser-agent-queue";
const QUEUE_ANON_KEY = "sb_publishable_WrQjDmjWUQJBhOsvDK_jpg_gG_dIoJM";
const WORKER_VERSION = "0.6.2";
let queueBusy = false;

async function getWorkerId() {
  const saved = await chrome.storage.local.get(WORKER_ID_KEY);
  if (saved[WORKER_ID_KEY]) return saved[WORKER_ID_KEY];
  const id = "velora-extension-" + crypto.randomUUID();
  await chrome.storage.local.set({ [WORKER_ID_KEY]: id });
  return id;
}
async function queueSession() {
  const saved = await chrome.storage.session.get(QUEUE_SESSION_KEY);
  const session = saved[QUEUE_SESSION_KEY];
  if (!session?.access_token || Number(session.expires_at || 0) * 1000 < Date.now() + 60000) return null;
  return session;
}
async function queueRequest(action, extra = {}) {
  const session = await queueSession();
  if (!session) throw new Error("Velora sign-in session expired; open the Browser Execution Console and sign in again.");
  const workerId = await getWorkerId();
  const response = await fetch(QUEUE_URL, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "apikey": QUEUE_ANON_KEY,
      "Authorization": "Bearer " + session.access_token
    },
    body: JSON.stringify({ action, worker_id: workerId, ...extra })
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok || data.error) throw new Error(data.error || ("Queue request failed (" + response.status + ")."));
  return data;
}
async function registerQueueWorker() {
  const workerId = await getWorkerId();
  const data = await queueRequest("register_worker", { agent_version: WORKER_VERSION });
  await chrome.storage.local.set({ veloraWorkerPresence: { worker_id: workerId, state: "online", last_seen_at: new Date().toISOString(), result: data } });
}
async function pollVeloraQueue() {
  if (queueBusy) return;
  queueBusy = true;
  try {
    const session = await queueSession();
    if (!session) {
      await chrome.storage.local.set({ veloraWorkerPresence: { state: "waiting_for_sign_in", last_seen_at: new Date().toISOString() } });
      return;
    }
    await registerQueueWorker();
    const saved = await chrome.storage.local.get(ACTIVE_TASK_KEY);
    const active = saved[ACTIVE_TASK_KEY];
    if (active?.job_id) {
      await queueRequest("heartbeat", { job_id: active.job_id });
      await chrome.storage.local.set({ veloraWorkerPresence: { worker_id: active.worker_id, state: "working", job_id: active.job_id, last_seen_at: new Date().toISOString() } });
      return;
    }
    const claimed = await queueRequest("claim", { limit: 1 });
    if (!claimed.claimed) {
      await chrome.storage.local.set({ veloraWorkerPresence: { worker_id: await getWorkerId(), state: "online_idle", last_seen_at: new Date().toISOString(), message: claimed.message || "" } });
      return;
    }
    const pkg = cleanPackage(claimed.package);
    const task = { job_id: claimed.job_id, worker_id: claimed.worker_id, application_id: claimed.application_id, claimed_at: new Date().toISOString() };
    await chrome.storage.local.set({
      [PACKAGE_KEY]: pkg,
      [ACTIVE_TASK_KEY]: task,
      veloraAgentConsoleTabId: null,
      veloraWorkerPresence: { ...task, state: "task_claimed", last_seen_at: new Date().toISOString() }
    });
    // Open each claimed official route once. A previously granted host
    // permission lets the registered content agent run; otherwise the user
    // is prompted by the extension UI to grant that site's permission.
    const targetOrigin = new URL(pkg.sourceUrl).origin;
    const hasSitePermission = await chrome.permissions.contains({ origins: [targetOrigin + "/*"] });
    const tab = await chrome.tabs.create({ url: pkg.sourceUrl, active: false });
    const taskWithTab = { ...task, tab_id: tab.id };
    await chrome.storage.local.set({
      [ACTIVE_TASK_KEY]: taskWithTab,
      veloraWorkerPresence: {
        ...taskWithTab, state: hasSitePermission ? "task_opened" : "waiting_for_site_permission",
        last_seen_at: new Date().toISOString(),
        message: hasSitePermission ? "Waiting for the official portal page to finish loading." : "Grant this website permission from the extension popup before Velora can fill the form."
      }
    });
  } catch (error) {
    await chrome.storage.local.set({ veloraWorkerPresence: { state: "error", last_seen_at: new Date().toISOString(), last_error: String(error?.message || error).slice(0, 500) } });
  } finally {
    queueBusy = false;
  }
}
async function reportQueueTaskFromPortal(report) {
  const saved = await chrome.storage.local.get(ACTIVE_TASK_KEY);
  const active = saved[ACTIVE_TASK_KEY];
  if (!active?.job_id) return;
  let outcome = "filled";
  if (report.receiptCandidate && (report.receiptCandidate.reference || report.receiptCandidate.url)) outcome = "receipt_candidate";
  else if (report.submissionAttempted === true) outcome = "submission_unknown";
  else if ((report.blockers || []).length) outcome = "blocked";
  const result = await queueRequest("report", {
    job_id: active.job_id,
    outcome,
    report: {
      host: report.host || "",
      filled: Number(report.filled || 0),
      skipped: (report.skipped || []).slice(0, 30),
      blockers: (report.blockers || []).slice(0, 20),
      submission_attempted: report.submissionAttempted === true,
      submission_state: report.submissionState || "",
      receipt_candidate_observed: Boolean(report.receiptCandidate),
      receipt_requires_manual_verification: Boolean(report.receiptCandidate),
      confirmation_reference: report.receiptCandidate?.reference || "",
      confirmation_url: report.receiptCandidate?.url || "",
      confirmation_phrase: report.receiptCandidate?.phrase || "",
      reported_at: new Date().toISOString()
    }
  });
  await chrome.storage.local.remove(ACTIVE_TASK_KEY);
  await chrome.storage.local.set({ veloraWorkerPresence: { state: outcome === "filled" || outcome === "receipt_candidate" ? "online_idle" : "paused", last_seen_at: new Date().toISOString(), last_report: result, message: outcome === "receipt_candidate" ? "Portal confirmation candidate recorded; verify it in the Submission Hub. It is not yet marked Submitted." : "" } });
}
function scheduleQueueWorker() {
  // MV3 workers are event-driven and may be suspended by Chrome. A one-minute
  // alarm is the supported persistence mechanism; no background loop is used.
  chrome.alarms.create("velora-queue-poll", { periodInMinutes: 1 });
}
chrome.runtime.onInstalled.addListener(scheduleQueueWorker);
chrome.runtime.onStartup.addListener(scheduleQueueWorker);
chrome.alarms.onAlarm.addListener(alarm => { if (alarm.name === "velora-queue-poll") pollVeloraQueue(); });

chrome.tabs.onUpdated.addListener((tabId, changeInfo, tab) => {
  if (changeInfo.status !== "complete") return;
  (async () => {
    const saved = await chrome.storage.local.get([ACTIVE_TASK_KEY, PACKAGE_KEY]);
    const task = saved[ACTIVE_TASK_KEY], pkg = saved[PACKAGE_KEY];
    if (!task?.job_id || task.tab_id !== tabId || !pkg?.sourceUrl) return;
    let current;
    try { current = new URL(tab.url || ""); } catch { return; }
    const expected = String(pkg.targetHost || "").toLowerCase();
    if (current.protocol !== "https:" || !(current.hostname.toLowerCase() === expected || current.hostname.toLowerCase().endsWith("." + expected))) return;
    const originPattern = current.origin + "/*";
    const permitted = await chrome.permissions.contains({ origins: [originPattern] });
    if (!permitted) {
      await chrome.storage.local.set({ veloraWorkerPresence: {
        ...task, state: "waiting_for_site_permission", last_seen_at: new Date().toISOString(),
        message: "Open the extension popup on this portal and grant its optional website permission."
      } });
      return;
    }
    try {
      await chrome.scripting.executeScript({ target: { tabId }, files: ["portal-adapters.js", "portal-agent.js"] });
      await chrome.storage.local.set({ veloraWorkerPresence: {
        ...task, state: "portal_agent_injected", last_seen_at: new Date().toISOString(),
        message: "Portal assistant injected on the verified official route."
      } });
    } catch (error) {
      await chrome.storage.local.set({ veloraWorkerPresence: {
        ...task, state: "error", last_seen_at: new Date().toISOString(),
        last_error: String(error?.message || error).slice(0, 500)
      } });
    }
  })();
});

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (message?.type === "VELORA_SET_QUEUE_SESSION") {
    (async () => {
      try {
        const origin = new URL(sender.url || "").origin;
        if (!VELORA_ORIGINS.has(origin)) throw new Error("Queue session can only be supplied by a signed-in Velora page.");
        if (!message.session) { await chrome.storage.session.remove(QUEUE_SESSION_KEY); await chrome.storage.local.set({ veloraWorkerPresence: { state: "waiting_for_sign_in", last_seen_at: new Date().toISOString() } }); sendResponse({ ok: true, signed_out: true }); return; }
        if (!message.session.access_token || !Number.isFinite(Number(message.session.expires_at))) throw new Error("A valid short-lived Supabase session is required.");
        await chrome.storage.session.set({ [QUEUE_SESSION_KEY]: { access_token: message.session.access_token, expires_at: Number(message.session.expires_at) } });
        scheduleQueueWorker();
        await pollVeloraQueue();
        sendResponse({ ok: true, worker_id: await getWorkerId() });
      } catch (error) { sendResponse({ ok: false, error: error?.message || "Could not sync queue session." }); }
    })();
    return true;
  }
  if (message?.type === "VELORA_GET_WORKER_STATUS") {
    (async () => {
      const data = await chrome.storage.local.get(["veloraWorkerPresence", WORKER_ID_KEY, ACTIVE_TASK_KEY]);
      sendResponse({ ok: true, worker_id: data[WORKER_ID_KEY] || null, presence: data.veloraWorkerPresence || { state: "not_registered" }, active_task: data[ACTIVE_TASK_KEY] || null });
    })();
    return true;
  }
  if (message?.type === "VELORA_OPEN_ACTIVE_TASK") {
    (async () => {
      const data = await chrome.storage.local.get(PACKAGE_KEY);
      if (!data[PACKAGE_KEY]?.sourceUrl) { sendResponse({ ok: false, error: "No queued application is ready to open." }); return; }
      await chrome.tabs.create({ url: data[PACKAGE_KEY].sourceUrl, active: true });
      sendResponse({ ok: true });
    })();
    return true;
  }
});
