// Supabase Edge Function: request-account-deletion
// Authenticates the caller via Supabase Auth JWT, executes the transactional
// PostgreSQL deletion/anonymization workflow, revokes sessions, and deletes
// the Supabase Auth identity with failure recovery tracking.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  type AuthClientAdapter,
  type DeletionRpcResult,
  handleAccountDeletionRequest,
} from "./handler.ts";

Deno.serve(async (req: Request) => {
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    return new Response(
      JSON.stringify({ error: "Server configuration missing", code: "config_missing" }),
      { status: 500, headers: { "Content-Type": "application/json" } },
    );
  }

  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const adapter: AuthClientAdapter = {
    async getUserByJwt(jwt: string) {
      const { data, error } = await adminClient.auth.getUser(jwt);
      if (error || !data?.user?.id) {
        return { userId: null, errorCode: error?.code ?? "session_expired" };
      }
      return { userId: data.user.id };
    },

    async requestAccountDeletionRpc(jwt, params) {
      const userClient = createClient(supabaseUrl, anonKey, {
        auth: { persistSession: false, autoRefreshToken: false },
        global: { headers: { Authorization: `Bearer ${jwt}` } },
      });
      const { data, error } = await userClient.rpc(
        "request_account_deletion",
        params,
      );
      if (error) {
        return {
          data: null,
          errorMessage: error.message,
          pgCode: error.code,
        };
      }
      return { data: (data ?? null) as DeletionRpcResult | null };
    },

    async globalSignOut(jwt: string) {
      const userClient = createClient(supabaseUrl, anonKey, {
        auth: { persistSession: false, autoRefreshToken: false },
        global: { headers: { Authorization: `Bearer ${jwt}` } },
      });
      await userClient.auth.signOut({ scope: "global" });
    },

    async deleteAuthUser(authUserId: string) {
      const { error } = await adminClient.auth.admin.deleteUser(
        authUserId,
        false,
      );
      if (!error) {
        return { deleted: true };
      }
      const status = (error as { status?: number }).status;
      if (status === 404 || error.message?.toLowerCase().includes("not found")) {
        return { deleted: false, alreadyMissing: true };
      }
      return {
        deleted: false,
        errorCode: error.code ?? `http_${status ?? 500}`,
      };
    },

    async completeAuthCleanupRpc(params) {
      const { data, error } = await adminClient.rpc(
        "complete_account_deletion_auth_cleanup",
        params,
      );
      if (error) {
        return { data: null, errorMessage: error.message };
      }
      return { data: (data ?? null) as Record<string, unknown> | null };
    },
  };

  return await handleAccountDeletionRequest(req, adapter, { serviceRoleKey });
});
