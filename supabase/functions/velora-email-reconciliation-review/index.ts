import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { createEmailReconciliationReviewHandler } from "../_shared/email-reconciliation-review-handler.ts";

const env = (key: string) => Deno.env.get(key) || "";
const handler = createEmailReconciliationReviewHandler({
  env,
  createUserClient: (url, anonKey, bearer) =>
    createClient(url, anonKey, { global: { headers: { Authorization: `Bearer ${bearer}` } } }),
  createServiceClient: (url, serviceKey) =>
    createClient(url, serviceKey, { auth: { persistSession: false } }),
  fetch: (input, init) => fetch(input, init)
});

Deno.serve(handler);
