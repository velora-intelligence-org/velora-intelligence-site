import { checkOutboundRecipientSafety, evaluateProspectSafety, normalizeRecipient, isValidEvidenceUrl, sendWithOutboundSafety, claimApprovedEmailAction, claimQueuedEmailAction, claimAndSendEmailAction, checkAndClaimEmailAction } from "./outbound-email-safety.ts";
Deno.test("normalizes recipient case and whitespace", () => {
  if (normalizeRecipient("  Sales@Example.com ") !== "sales@example.com") throw new Error("normalization failed");
});
const base = { id:"p1", organization_id:"o1", email:"sales@example.com", contact_basis:"public_business_contact", verification_status:"verified", lead_status:"approved_to_contact", source_url:"https://example.com/contact" };
Deno.test("validates evidence URLs with a real HTTPS host", () => {
  for (const value of [
    "https://", "https://   ", "https://?x=1", "http://example.com",
    "https://user:pass@example.com", "https://-bad.example", "https://bad-.example",
    "https://bad..example", "https://bad host.example", "https://bad_.example",
    "https://example.com:443/path", " https://example.com", "https://example.com "
  ]) {
    if (isValidEvidenceUrl(value)) throw new Error("invalid evidence URL accepted: " + value);
  }
  for (const value of [
    "https://example.com/contact",
    "HTTPS://sub.example.com/path?source=directory#contact"
  ]) {
    if (!isValidEvidenceUrl(value)) throw new Error("valid HTTPS URL rejected: " + value);
  }
});
Deno.test("allows only matching verified, approved public business prospect", () => {
  const result = evaluateProspectSafety(base, "o1", "p1", "SALES@example.com");
  if (!result.ok) throw new Error("expected eligible prospect: " + result.reason);
});
for (const [name,row,org,id,email,reason] of [
  ["missing prospect",null,"o1","p1","sales@example.com","prospect_not_found"],
  ["wrong organization",base,"o2","p1","sales@example.com","prospect_scope_mismatch"],
  ["wrong prospect id",base,"o1","p2","sales@example.com","prospect_scope_mismatch"],
  ["email mismatch",base,"o1","p1","other@example.com","prospect_email_mismatch"],
  ["unverified",{...base,verification_status:"in_review"},"o1","p1","sales@example.com","prospect_not_verified"],
  ["not approved",{...base,lead_status:"qualified"},"o1","p1","sales@example.com","prospect_not_approved_to_contact"],
  ["do not contact",{...base,lead_status:"do_not_contact"},"o1","p1","sales@example.com","prospect_do_not_contact"],
  ["bad evidence",{...base,source_url:"http://example.com"},"o1","p1","sales@example.com","prospect_evidence_url_missing_or_invalid"]
] as const) {
  Deno.test("blocks " + name, () => {
    const result = evaluateProspectSafety(row, org, id, email);
    if (result.ok || result.reason !== reason) throw new Error("expected " + reason + ", got " + JSON.stringify(result));
  });
}

function fakeDb(suppression: any, prospect: any = { data: base, error: null }) {
  return {
    from(table: string) {
      let activeHoldFilter = "";
      const query: any = {
        select() { return query; }, eq() { return query; },
        or(value: string) { activeHoldFilter = value; return query; }, limit() { return query; },
        maybeSingle() {
          if (table !== "velora_email_suppressions") return Promise.resolve(prospect);
          const row = suppression?.data;
          if (row?.reason === "temporary_deferral" && row.hold_until) {
            const match = activeHoldFilter.match(/hold_until\.gt\.(.+)$/);
            const cutoff = match ? Date.parse(match[1]) : NaN;
            if (!Number.isFinite(cutoff) || Date.parse(row.hold_until) <= cutoff) {
              return Promise.resolve({ data: null, error: suppression.error || null });
            }
          }
          return Promise.resolve(suppression);
        }
      };
      return query;
    }
  };
}
Deno.test("blocks an actively suppressed recipient", async () => {
  const result = await checkOutboundRecipientSafety(fakeDb({ data: { reason: "hard_bounce" }, error: null }), {
    organizationId: "o1", recipient: "sales@example.com", businessOutreach: false
  });
  if (result.ok || !String(result.reason).startsWith("recipient_suppressed:")) throw new Error("active suppression was not enforced");
});
Deno.test("fails closed when suppression lookup fails", async () => {
  const result = await checkOutboundRecipientSafety(fakeDb({ data: null, error: { message: "table unavailable" } }), {
    organizationId: "o1", recipient: "sales@example.com", businessOutreach: false
  });
  if (result.ok || result.reason !== "suppression_lookup_failed") throw new Error("suppression lookup failure did not fail closed");
});
Deno.test("fails closed when the live prospect lookup fails", async () => {
  const result = await checkOutboundRecipientSafety(fakeDb({ data: null, error: null }, { data: null, error: { message: "query failed" } }), {
    organizationId: "o1", recipient: "sales@example.com", businessOutreach: true, prospectId: "p1"
  });
  if (result.ok || result.reason !== "prospect_lookup_failed") throw new Error("prospect lookup failure did not fail closed");
});

for (const reason of ["hard_bounce", "complaint", "unsubscribe", "manual_do_not_contact"] as const) {
  Deno.test("active permanent suppression blocks recipient: " + reason, async () => {
    const result = await checkOutboundRecipientSafety(fakeDb({
      data: { reason, hold_until: null }, error: null
    }), { organizationId: "o1", recipient: "sales@example.com", businessOutreach: false });
    if (result.ok || !String(result.reason).startsWith("recipient_suppressed:" + reason))
      throw new Error("active permanent suppression was not enforced: " + reason + " " + result.reason);
  });
}

Deno.test("provider callback is never invoked when suppression lookup fails", async () => {
  let providerCalls = 0;
  const result = await sendWithOutboundSafety(
    fakeDb({ data: null, error: { message: "table unavailable" } }),
    { organizationId: "o1", recipient: "sales@example.com", businessOutreach: false },
    async () => { providerCalls++; return { id: "mock-message" }; }
  );
  if (result.ok || result.reason !== "suppression_lookup_failed" || providerCalls !== 0)
    throw new Error("provider callback ran or lookup failure did not block: " + JSON.stringify({ result, providerCalls }));
});
Deno.test("provider callback is never invoked for an actively suppressed recipient", async () => {
  let providerCalls = 0;
  const result = await sendWithOutboundSafety(
    fakeDb({ data: { reason: "complaint", hold_until: null }, error: null }),
    { organizationId: "o1", recipient: "sales@example.com", businessOutreach: false },
    async () => { providerCalls++; return { id: "mock-message" }; }
  );
  if (result.ok || !result.reason.startsWith("recipient_suppressed:") || providerCalls !== 0)
    throw new Error("suppressed recipient reached provider callback: " + JSON.stringify({ result, providerCalls }));
});
Deno.test("provider callback runs for a recipient that passes the safety gate", async () => {
  let providerCalls = 0;
  const result = await sendWithOutboundSafety(
    fakeDb({ data: null, error: null }),
    { organizationId: "o1", recipient: "sales@example.com", businessOutreach: false },
    async () => { providerCalls++; return { id: "mock-message" }; }
  );
  if (!result.ok || result.value.id !== "mock-message" || providerCalls !== 1)
    throw new Error("eligible send callback did not run exactly once: " + JSON.stringify({ result, providerCalls }));
});


function fakeClaimDb(initialStatus = "approved", initialExecutedAt: string | null = null) {
  const row: any = { id: "action-1", status: initialStatus, executed_at: initialExecutedAt };
  return {
    row,
    async rpc(name: string, _args: any) {
      if (name !== "velora_claim_approved_email_action") throw new Error("unexpected RPC " + name);
      if (row.status !== "approved" || row.executed_at !== null) return { data: false, error: null };
      row.status = "sending";
      return { data: true, error: null };
    },
    from(table: string) {
      if (table !== "velora_action_requests") throw new Error("unexpected table " + table);
      const filters: Record<string, unknown> = {};
      let patch: any = {};
      const query: any = {
        update(value: any) { patch = value; return query; },
        eq(key: string, value: unknown) { filters[key] = value; return query; },
        is(key: string, value: unknown) { filters[key] = value; return query; },
        select() { return query; },
        maybeSingle() {
          const matches = row.id === filters.id && row.status === filters.status &&
            (filters.executed_at === null ? row.executed_at === null : true);
          if (!matches) return Promise.resolve({ data: null, error: null });
          Object.assign(row, patch);
          return Promise.resolve({ data: { id: row.id }, error: null });
        }
      };
      return query;
    }
  };
}
Deno.test("atomic email action claim succeeds once and rejects a concurrent claimant", async () => {
  const db = fakeClaimDb();
  const [first, second] = await Promise.all([
    claimApprovedEmailAction(db, "action-1"),
    claimApprovedEmailAction(db, "action-1")
  ]);
  if (!first.ok || second.ok || db.row.status !== "sending")
    throw new Error("concurrent claim was not exclusive: " + JSON.stringify({ first, second, row: db.row }));
});
Deno.test("atomic email action claim rejects non-approved or already-executed actions", async () => {
  const pending = await claimApprovedEmailAction(fakeClaimDb("pending_approval"), "action-1");
  const executed = await claimApprovedEmailAction(fakeClaimDb("approved", "2026-12-24T00:00:00Z"), "action-1");
  if (pending.ok || executed.ok) throw new Error("claim accepted an ineligible action");
});


Deno.test("atomic queued email claim succeeds once and rejects a competing claimant", async () => {
  const db = fakeClaimDb("queued");
  const [first, second] = await Promise.all([
    claimQueuedEmailAction(db, "action-1"),
    claimQueuedEmailAction(db, "action-1")
  ]);
  if (!first.ok || second.ok || db.row.status !== "sending")
    throw new Error("concurrent queued claim was not exclusive: " + JSON.stringify({ first, second, row: db.row }));
});

Deno.test("atomic queued email claim rejects non-queued actions", async () => {
  const approved = await claimQueuedEmailAction(fakeClaimDb("approved"), "action-1");
  const sending = await claimQueuedEmailAction(fakeClaimDb("sending"), "action-1");
  if (approved.ok || sending.ok) throw new Error("queued claim accepted an ineligible action");
});


Deno.test("fails closed when suppression lookup rejects", async () => {
  const db = { from() { return { select() { return this; }, eq() { return this; }, or() { return this; }, limit() { return this; }, maybeSingle() { return Promise.reject(new Error("connection reset")); } }; } };
  let providerCalls = 0;
  const result = await sendWithOutboundSafety(db, {
    organizationId: "o1", recipient: "sales@example.com", businessOutreach: false
  }, async () => { providerCalls++; return { id: "must-not-send" }; });
  if (result.ok || result.reason !== "suppression_lookup_failed" || providerCalls !== 0)
    throw new Error("rejected suppression lookup did not fail closed: " + JSON.stringify({ result, providerCalls }));
});

Deno.test("fails closed when prospect lookup rejects", async () => {
  const db = {
    from(table: string) {
      const query: any = { select() { return query; }, eq() { return query; }, or() { return query; }, limit() { return query; } };
      query.maybeSingle = () => table === "velora_email_suppressions"
        ? Promise.resolve({ data: null, error: null })
        : Promise.reject(new Error("connection reset"));
      return query;
    }
  };
  let providerCalls = 0;
  const result = await sendWithOutboundSafety(db, {
    organizationId: "o1", recipient: "sales@example.com", businessOutreach: true, prospectId: "p1"
  }, async () => { providerCalls++; return { id: "must-not-send" }; });
  if (result.ok || result.reason !== "prospect_lookup_failed" || providerCalls !== 0)
    throw new Error("rejected prospect lookup did not fail closed: " + JSON.stringify({ result, providerCalls }));
});

for (const [name, prospect] of [
  ["missing prospect", { data: null, error: null }],
  ["unverified prospect", { data: { ...base, verification_status: "in_review" }, error: null }],
  ["prospect not approved", { data: { ...base, lead_status: "qualified" }, error: null }],
  ["do-not-contact prospect", { data: { ...base, lead_status: "do_not_contact" }, error: null }]
] as const) {
  Deno.test("provider callback is never invoked for " + name, async () => {
    let providerCalls = 0;
    const result = await sendWithOutboundSafety(
      fakeDb({ data: null, error: null }, prospect),
      { organizationId: "o1", recipient: "sales@example.com", businessOutreach: true, prospectId: "p1" },
      async () => { providerCalls++; return { id: "must-not-send" }; }
    );
    if (result.ok || providerCalls !== 0)
      throw new Error(name + " reached provider callback: " + JSON.stringify({ result, providerCalls }));
  });
}


// Exercises the exact shared gate now used by the authenticated action-dispatcher email route.
function fakeRouteDb(suppression: any, prospect: any, actionStatus = "approved") {
  const recipientDb = fakeDb(suppression, prospect);
  const claimDb = fakeClaimDb(actionStatus);
  return {
    row: claimDb.row,
    rpc(name: string, args: any) { return claimDb.rpc(name, args); },
    from(table: string) {
      return table === "velora_action_requests" ? claimDb.from(table) : recipientDb.from(table);
    }
  };
}
for (const [name, suppression, prospect, actionStatus] of [
  ["active suppression", { data: { reason: "unsubscribe", hold_until: null }, error: null }, { data: base, error: null }, "approved"],
  ["suppression lookup failure", { data: null, error: { message: "table unavailable" } }, { data: base, error: null }, "approved"],
  ["missing prospect", { data: null, error: null }, { data: null, error: null }, "approved"],
  ["unverified prospect", { data: null, error: null }, { data: { ...base, verification_status: "in_review" }, error: null }, "approved"],
  ["unapproved prospect", { data: null, error: null }, { data: { ...base, lead_status: "qualified" }, error: null }, "approved"],
  ["do-not-contact prospect", { data: null, error: null }, { data: { ...base, lead_status: "do_not_contact" }, error: null }, "approved"],
  ["already claimed action", { data: null, error: null }, { data: base, error: null }, "sending"]
] as const) {
  Deno.test("action-dispatcher route gate never calls provider for " + name, async () => {
    const db = fakeRouteDb(suppression, prospect, actionStatus);
    let providerCalls = 0;
    const result = await claimAndSendEmailAction(
      db,
      { organizationId: "o1", recipient: "sales@example.com", businessOutreach: true, prospectId: "p1" },
      "action-1",
      "approved",
      async () => { providerCalls++; return { id: "mock-only" }; }
    );
    if (result.ok || providerCalls !== 0)
      throw new Error(name + " reached provider callback: " + JSON.stringify({ result, providerCalls }));
  });
}
Deno.test("action-dispatcher route gate invokes only the mocked provider for an approved action", async () => {
  const db = fakeRouteDb({ data: null, error: null }, { data: base, error: null });
  let providerCalls = 0;
  const result = await claimAndSendEmailAction(
    db,
    { organizationId: "o1", recipient: "sales@example.com", businessOutreach: true, prospectId: "p1" },
    "action-1",
    "approved",
    async () => { providerCalls++; return { id: "mock-only" }; }
  );
  if (!result.ok || result.value.id !== "mock-only" || providerCalls !== 1 || db.row.status !== "sending")
    throw new Error("approved route did not claim once and invoke mocked provider: " + JSON.stringify({ result, providerCalls, row: db.row }));
});
Deno.test("action-dispatcher route gate prevents concurrent workers from invoking provider twice", async () => {
  const db = fakeRouteDb({ data: null, error: null }, { data: base, error: null });
  let providerCalls = 0;
  const send = () => claimAndSendEmailAction(
    db,
    { organizationId: "o1", recipient: "sales@example.com", businessOutreach: true, prospectId: "p1" },
    "action-1",
    "approved",
    async () => { providerCalls++; return { id: "mock-only" }; }
  );
  const results = await Promise.all([send(), send()]);
  if (results.filter(x => x.ok).length !== 1 || providerCalls !== 1)
    throw new Error("concurrent route workers invoked provider more than once: " + JSON.stringify({ results, providerCalls }));
});

Deno.test("scheduled sender preflight fails closed before claiming a queued action", async () => {
  const db = fakeRouteDb({ data: { reason: "hard_bounce", hold_until: null }, error: null }, { data: base, error: null }, "queued");
  const result = await checkAndClaimEmailAction(
    db,
    { organizationId: "o1", recipient: "sales@example.com", businessOutreach: true, prospectId: "p1" },
    "action-1",
    "queued"
  );
  if (result.ok || result.phase !== "safety" || db.row.status !== "queued")
    throw new Error("scheduled sender claimed a suppressed action: " + JSON.stringify({ result, row: db.row }));
});
Deno.test("scheduled sender preflight atomically claims a valid queued action", async () => {
  const db = fakeRouteDb({ data: null, error: null }, { data: base, error: null }, "queued");
  const result = await checkAndClaimEmailAction(
    db,
    { organizationId: "o1", recipient: "sales@example.com", businessOutreach: true, prospectId: "p1" },
    "action-1",
    "queued"
  );
  if (!result.ok || db.row.status !== "sending")
    throw new Error("scheduled sender did not atomically claim approved queued action: " + JSON.stringify({ result, row: db.row }));
});


// Scheduled-sender route contract: preflight must claim first, then the provider
// callback remains behind the same live recipient gate. These are mocked calls only.
for (const [name, suppression, prospect] of [
  ["active suppression", { data: { reason: "hard_bounce", hold_until: null }, error: null }, { data: base, error: null }],
  ["suppression lookup failure", { data: null, error: { message: "database unavailable" } }, { data: base, error: null }],
  ["prospect lookup failure", { data: null, error: null }, { data: null, error: { message: "database unavailable" } }],
  ["missing prospect", { data: null, error: null }, { data: null, error: null }],
] as const) {
  Deno.test("scheduled-sender route never calls provider for " + name, async () => {
    const db = fakeRouteDb(suppression, prospect, "queued");
    let providerCalls = 0;
    const preflight = await checkAndClaimEmailAction(
      db,
      { organizationId: "o1", recipient: "sales@example.com", businessOutreach: true, prospectId: "p1" },
      "action-1",
      "queued"
    );
    if (preflight.ok) {
      await sendWithOutboundSafety(
        db,
        { organizationId: "o1", recipient: "sales@example.com", businessOutreach: true, prospectId: "p1" },
        async () => { providerCalls++; return { id: "mock-only" }; }
      );
    }
    if (providerCalls !== 0)
      throw new Error(name + " reached the mocked provider: " + providerCalls);
  });
}

Deno.test("expired temporary deferral does not block scheduled sender provider callback", async () => {
  const db = fakeRouteDb(
    { data: { reason: "temporary_deferral", hold_until: "2000-01-01T00:00:00.000Z" }, error: null },
    { data: base, error: null },
    "queued"
  );
  let providerCalls = 0;
  const preflight = await checkAndClaimEmailAction(
    db,
    { organizationId: "o1", recipient: "sales@example.com", businessOutreach: true, prospectId: "p1" },
    "action-1",
    "queued"
  );
  if (preflight.ok) {
    const result = await sendWithOutboundSafety(
      db,
      { organizationId: "o1", recipient: "sales@example.com", businessOutreach: true, prospectId: "p1" },
      async () => { providerCalls++; return { id: "mock-only" }; }
    );
    if (!result.ok) throw new Error("expired temporary deferral remained active: " + result.reason);
  }
  if (!preflight.ok || providerCalls !== 1)
    throw new Error("expired deferral should permit exactly one mocked provider callback: " + JSON.stringify({ preflight, providerCalls }));
});
