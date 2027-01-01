// Supabase Edge Function: expire-stale-allocations
// Optional scheduled HTTP trigger (for hosted Edge Runtime / Supabase Cron)
// invoking public.expire_stale_lifecycle_records() using service_role.

import { createClient } from "@supabase/supabase-js";
import { createExpireStaleAllocationsEdgeHandler } from "./handler.ts";

Deno.serve(
  createExpireStaleAllocationsEdgeHandler({
    getEnv: (name: string) => Deno.env.get(name),
    createClient: (url, key, options) => createClient(url, key, options),
  }),
);
