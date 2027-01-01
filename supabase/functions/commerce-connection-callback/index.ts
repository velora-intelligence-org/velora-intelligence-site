import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { handleShopifyCallback } from "../_shared/shopify-callback-handler.ts";

Deno.serve((req: Request) => handleShopifyCallback(req, {
  env: (name: string) => Deno.env.get(name) || "",
  createAdmin: (url: string, key: string) => createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
  }),
  fetcher: fetch,
  now: () => Date.now(),
}));
