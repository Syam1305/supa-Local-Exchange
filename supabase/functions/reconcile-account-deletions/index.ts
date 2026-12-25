// Supabase Edge Function: reconcile-account-deletions
// Scheduled / server-only worker authenticated exclusively via SUPABASE_SERVICE_ROLE_KEY.
// Independently finishes stuck anonymized_pending_auth deletion requests without any user JWT.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  type PendingAuthDeletionItem,
  type ReconcileAdapter,
  handleReconcileAccountDeletions,
} from "./handler.ts";

Deno.serve(async (req: Request) => {
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

  if (!supabaseUrl || !serviceRoleKey) {
    return new Response(
      JSON.stringify({ error: "Server configuration missing", code: "config_missing" }),
      { status: 500, headers: { "Content-Type": "application/json" } },
    );
  }

  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const adapter: ReconcileAdapter = {
    async listPendingAuthDeletions(limit: number) {
      const { data, error } = await adminClient.rpc(
        "list_account_deletions_pending_auth",
        { p_limit: limit },
      );
      if (error) {
        return { items: null, errorMessage: error.message };
      }
      return {
        items: Array.isArray(data) ? (data as PendingAuthDeletionItem[]) : [],
      };
    },

    async getAuthUserById(authUserId: string) {
      const { data, error } = await adminClient.auth.admin.getUserById(authUserId);
      if (!error && data?.user) {
        return {
          exists: true,
          deletedAt: (data.user as { deleted_at?: string | null }).deleted_at ?? null,
        };
      }
      const status = (error as { status?: number } | null)?.status;
      const msg = error?.message?.toLowerCase() ?? "";
      if (status === 404 || msg.includes("not found")) {
        return { exists: false };
      }
      return {
        exists: false,
        errorCode: error?.code ?? `http_${status ?? 500}`,
      };
    },

    async deleteAuthUser(authUserId: string) {
      const { error } = await adminClient.auth.admin.deleteUser(authUserId, false);
      if (!error) {
        return { deleted: true };
      }
      const status = (error as { status?: number }).status;
      const msg = error.message?.toLowerCase() ?? "";
      if (status === 404 || msg.includes("not found")) {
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

  return await handleReconcileAccountDeletions(req, adapter, { serviceRoleKey });
});
