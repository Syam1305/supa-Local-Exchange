// Supabase Edge Function: request-account-deletion
// Authenticates the caller via Supabase Auth JWT, executes the transactional
// PostgreSQL deletion/anonymization workflow, revokes sessions, and deletes
// the Supabase Auth identity with failure recovery tracking.

import { createClient } from "@supabase/supabase-js";
import { createRequestAccountDeletionEdgeHandler } from "./handler.ts";

Deno.serve(
  createRequestAccountDeletionEdgeHandler({
    getEnv: (name: string) => Deno.env.get(name),
    createClient: (url, key, options) => createClient(url, key, options),
  }),
);
