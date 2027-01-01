// Supabase Edge Function: reconcile-account-deletions
// Scheduled / server-only worker authenticated exclusively via SUPABASE_SERVICE_ROLE_KEY.
// Acquires a bounded distributed worker lease, evaluates eligible pending_retention requests,
// and finishes stuck anonymized_pending_auth cleanups independently of any user JWT.

import { createClient } from "@supabase/supabase-js";
import { createReconcileAccountDeletionsEdgeHandler } from "./handler.ts";

Deno.serve(
  createReconcileAccountDeletionsEdgeHandler({
    getEnv: (name: string) => Deno.env.get(name),
    createClient: (url, key, options) => createClient(url, key, options),
  }),
);
