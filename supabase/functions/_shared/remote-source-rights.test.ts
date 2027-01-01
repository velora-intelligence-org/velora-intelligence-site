import { assertEquals } from "jsr:@std/assert@1";
import { sanitizeUnicode, selectApprovedRemoteFeeds } from "./remote-source-rights.ts";

const jobicy = {
  source_name: "Jobicy", source_url: "https://jobicy.com/api/jobs?count=50",
  enabled: true, health_status: "healthy", rights_status: "open_data", access_mode: "public_no_key"
};
const himalayas = {
  source_name: "Himalayas", source_url: "https://himalayas.app/jobs/api?limit=20",
  enabled: true, health_status: "healthy", rights_status: "open_data", access_mode: "public_no_key"
};

Deno.test("allows only exact enabled healthy open-data Jobicy and Himalayas registry entries", () => {
  const rows = [
    jobicy, himalayas,
    { ...jobicy, enabled: false },
    { ...jobicy, health_status: "degraded" },
    { ...jobicy, rights_status: "unreviewed" },
    { ...jobicy, rights_status: "restricted" },
    { ...jobicy, access_mode: "manual" },
    { ...jobicy, source_url: "https://jobicy.com/api/v2/remote-jobs?count=50" },
    { source_name: "Remote OK", source_url: "https://remoteok.com/api", enabled: true, health_status: "healthy", rights_status: "open_data" },
    { source_name: "Arbeitnow", source_url: "https://www.arbeitnow.com/api/job-board-api?page=1", enabled: true, health_status: "healthy", rights_status: "open_data" },
    { source_name: "We Work Remotely", source_url: "https://weworkremotely.com/remote-jobs.rss", enabled: true, health_status: "healthy", rights_status: "open_data" }
  ];
  const result = selectApprovedRemoteFeeds(rows);
  assertEquals(result.map(x => x.source_name), ["Jobicy", "Himalayas"]);
});

Deno.test("fails closed for missing, malformed, or empty registry results", () => {
  assertEquals(selectApprovedRemoteFeeds(null), []);
  assertEquals(selectApprovedRemoteFeeds({}), []);
  assertEquals(selectApprovedRemoteFeeds([null, "Jobicy", {}, { ...jobicy, enabled: "true" }]), []);
});

Deno.test("does not mutate source registry rows", () => {
  const row = { ...jobicy };
  selectApprovedRemoteFeeds([row]);
  assertEquals(row, jobicy);
});

Deno.test("sanitizes isolated UTF-16 surrogates while preserving valid pairs and multilingual text", () => {
  assertEquals(sanitizeUnicode("bad" + String.fromCharCode(0xd800) + "title"), "bad" + String.fromCharCode(0xfffd) + "title");
  assertEquals(sanitizeUnicode("bad" + String.fromCharCode(0xdc00) + "description"), "bad" + String.fromCharCode(0xfffd) + "description");
  assertEquals(sanitizeUnicode("valid " + String.fromCharCode(0xd83d, 0xde80) + " emoji"), "valid 🚀 emoji");
  assertEquals(sanitizeUnicode("日本語 العربية हिन्दी français"), "日本語 العربية हिन्दी français");
  assertEquals(sanitizeUnicode("plain ASCII"), "plain ASCII");
});
