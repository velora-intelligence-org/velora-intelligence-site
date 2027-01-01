import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import test from "node:test";

const root = fileURLToPath(new URL("../supabase/functions/", import.meta.url));

function collectFiles(directory) {
  const directoryPath = directory instanceof URL ? fileURLToPath(directory) : directory;
  return readdirSync(directoryPath, { withFileTypes: true }).flatMap((entry) => {
    const path = join(directoryPath, entry.name);
    if (entry.isDirectory()) return collectFiles(path);
    return entry.isFile() && /\.(?:ts|js|sql)$/.test(entry.name) ? [path] : [];
  });
}

test("no Edge Function writes store_orders.status=paid outside the isolated database verifier", () => {
  const violations = [];
  const files = collectFiles(root);
  assert.ok(files.length > 0, "No Edge Function source files were scanned; refusing a vacuous pass.");
  for (const path of files) {
    const source = readFileSync(path, "utf8");
    const directRestWrite = /\.from\(["']store_orders["']\)\s*\.update\s*\(\s*\{[^}]{0,1200}\bstatus\s*:\s*["']paid["']/is;
    const directSqlUpdate = /\bUPDATE\s+(?:public\.)?store_orders\s+SET\s+status\s*=\s*['"]paid['"]/i;
    const directSqlInsertPaid = /\bINSERT\s+INTO\s+(?:public\.)?store_orders\b[\s\S]{0,1600}\bstatus\b[\s\S]{0,500}['"]paid['"]/i;
    if (directRestWrite.test(source) || directSqlUpdate.test(source) || directSqlInsertPaid.test(source)) {
      violations.push(path);
    }
  }
  assert.deepEqual(violations, [], "Paid-state writes must occur only inside private.velora_process_paystack_webhook_core.");
});
