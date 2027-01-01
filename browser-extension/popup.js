const $ = (id) => document.getElementById(id);

async function refresh() {
  const worker = await chrome.runtime.sendMessage({ type: "VELORA_GET_WORKER_STATUS" });
  const presence = worker?.presence || {};
  $("worker-status").textContent = "Queue worker: " + (presence.state || "not registered") + (presence.last_seen_at ? "\\nLast heartbeat: " + presence.last_seen_at : "") + (presence.last_error ? "\\nError: " + presence.last_error : "") + (worker?.active_task?.job_id ? "\\nActive task: " + worker.active_task.job_id : "");
  $("open-task").disabled = !worker?.active_task?.job_id;
  const data = await chrome.runtime.sendMessage({ type: "VELORA_GET_APPLICATION_PACKAGE" });
  const p = data?.package;
  $("package").textContent = p
    ? "Prepared: " + (p.roleTitle || "Application") + "\nTarget: " + p.targetHost + "\nExpires after 24 hours."
    : "No application package saved. Open Velora Application Engine and choose “Send to browser assistant”.";
  const report = await chrome.runtime.sendMessage({ type: "VELORA_GET_PORTAL_REPORT" });
  $("report").textContent = report?.report
    ? "Last page: " + report.report.host + "\nFields filled: " + report.report.filled + "\nSubmission: " + (report.report.submissionState || "not attempted") + "\nBlockers: " + ((report.report.blockers || []).join("; ") || "None reported")
    : "No page report yet.";
  const attempted = await chrome.storage.local.get(["veloraSubmissionAttemptedForApplicationId", "veloraSubmissionAttemptLocks"]);
  const locks = attempted.veloraSubmissionAttemptLocks || {};
  $("submit").disabled = !p || attempted.veloraSubmissionAttemptedForApplicationId === p.applicationId || Boolean(locks[p.applicationId]);
}

$("target").addEventListener("click", async () => {
  try {
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
    const url = new URL(tab.url);
    if (url.protocol !== "https:") throw new Error("Only HTTPS application pages are supported.");
    const result = await chrome.runtime.sendMessage({ type: "VELORA_SET_APPLICATION_TARGET", targetUrl: url.href });
    if (!result?.ok) throw new Error(result?.error || "Could not confirm this application host.");
    $("status").textContent = "Application target confirmed: " + result.targetHost + ". Now enable this website.";
    await refresh();
  } catch (e) { $("status").textContent = e.message || "Could not confirm this application target."; }
});

$("enable").addEventListener("click", async () => {
  try {
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
    const url = new URL(tab.url);
    if (url.protocol !== "https:") throw new Error("Only HTTPS websites are supported.");
    const originPattern = url.origin + "/*";
    const granted = await chrome.permissions.request({ origins: [originPattern] });
    if (!granted) throw new Error("Website permission was not granted.");
    await chrome.scripting.registerContentScripts([{
      id: "velora-portal-agent-" + url.hostname.replace(/[^a-z0-9]/gi, "-"),
      matches: [originPattern],
      js: ["portal-agent.js"],
      runAt: "document_idle",
      persistAcrossSessions: true
    }]).catch((error) => {
      if (!String(error.message).toLowerCase().includes("duplicate")) throw error;
    });
    await chrome.scripting.executeScript({ target: { tabId: tab.id }, files: ["portal-adapters.js", "portal-agent.js"] });
    $("status").textContent = "Enabled on " + url.hostname + ". Review the filled fields and attachments.";
  } catch (e) { $("status").textContent = e.message || "Could not enable this website."; }
});

$("fill").addEventListener("click", async () => {
  try {
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
    await chrome.scripting.executeScript({ target: { tabId: tab.id }, files: ["portal-adapters.js", "portal-agent.js"] });
    $("status").textContent = "Form scan started. Review the Velora banner on the page.";
  } catch (e) { $("status").textContent = e.message || "Could not scan this page."; }
});

$("submit").addEventListener("click", async () => {
  try {
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
    const p = (await chrome.runtime.sendMessage({ type: "VELORA_GET_APPLICATION_PACKAGE" }))?.package;
    if (!p) throw new Error("No active application package.");
    const current = new URL(tab.url);
    if (current.protocol !== "https:" || !(current.hostname === p.targetHost || current.hostname.endsWith("." + p.targetHost))) {
      throw new Error("Open the saved official application form on " + p.targetHost + " first.");
    }
    if (!confirm("FINAL SUBMISSION\n\nRole: " + (p.roleTitle || "Application") + "\nWebsite: " + current.hostname + "\n\nI have reviewed every field and attachment and authorize one submission attempt now. Continue?")) return;
    $("submit").disabled = true;
    await chrome.scripting.executeScript({ target: { tabId: tab.id }, files: ["portal-submit.js"] });
    $("status").textContent = "One submission attempt was dispatched. Wait for the portal result. If uncertain, do not retry.";
    await refresh();
  } catch (e) { $("status").textContent = e.message || "Could not start the submission attempt."; }
});

$("clear").addEventListener("click", async () => {
  await chrome.runtime.sendMessage({ type: "VELORA_CLEAR_APPLICATION_PACKAGE" });
  $("status").textContent = "Saved application package cleared. The one-time submission lock is retained to prevent duplicate attempts.";
  await refresh();
});

refresh();
$("open-task").addEventListener("click", async () => { const result = await chrome.runtime.sendMessage({ type: "VELORA_OPEN_ACTIVE_TASK" }); $("status").textContent = result?.ok ? "Opened queued application. Enable this website and review the form." : (result?.error || "Could not open queued application."); });
