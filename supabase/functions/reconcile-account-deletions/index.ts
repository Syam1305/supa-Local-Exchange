// Supabase Edge Function: reconcile-account-deletions
// Scheduled / server-only worker authenticated exclusively via SUPABASE_SERVICE_ROLE_KEY.
// Acquires a bounded distributed worker lease, evaluates eligible pending_retention requests,
// and finishes stuck anonymized_pending_auth cleanups independently of any user JWT.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  type PendingAuthDeletionItem,
  type PendingRetentionDeletionItem,
  type ReconcileAdapter,
  handleReconcileAccountDeletions,
} from "./handler.ts";

const WORKER_JOB_NAME = "reconcile_account_deletions";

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
    async acquireWorkerLease(runId: string, leaseSeconds: number) {
      const { data, error } = await adminClient.rpc(
        "acquire_account_deletion_worker_lease",
        {
          p_job_name: WORKER_JOB_NAME,
          p_run_id: runId,
          p_lease_seconds: leaseSeconds,
        },
      );
      if (error) {
        return { acquired: false, errorMessage: error.message };
      }
      const payload = (data ?? {}) as { acquired?: boolean };
      return { acquired: Boolean(payload.acquired) };
    },

    async releaseWorkerLease(runId: string) {
      await adminClient.rpc("release_account_deletion_worker_lease", {
        p_job_name: WORKER_JOB_NAME,
        p_run_id: runId,
      });
    },

    async listPendingRetentionDeletions(limit: number) {
      const { data, error } = await adminClient.rpc(
        "list_pending_retention_account_deletions",
        { p_limit: limit },
      );
      if (error) {
        return { items: null, errorMessage: error.message };
      }
      return {
        items: Array.isArray(data) ? (data as PendingRetentionDeletionItem[]) : [],
      };
    },

    async processPendingDeletion(requestId: string) {
      const { data, error } = await adminClient.rpc(
        "process_pending_account_deletion",
        { p_request_id: requestId },
      );
      if (error) {
        return { errorMessage: error.message, errorCode: error.code };
      }
      const payload = (data ?? {}) as {
        status?: string;
        ready_for_auth_deletion?: boolean;
      };
      return {
        status: payload.status,
        readyForAuthDeletion: Boolean(payload.ready_for_auth_deletion),
      };
    },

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
