export interface PendingAuthDeletionItem {
  request_id: string;
  auth_user_id_snapshot: string | null;
  anonymized_at?: string | null;
  auth_cleanup_attempts?: number;
  last_auth_cleanup_error?: string | null;
}

export interface PendingRetentionDeletionItem {
  request_id: string;
  requested_at?: string | null;
  updated_at?: string | null;
}

export interface ReconcileAdapter {
  acquireWorkerLease(
    runId: string,
    leaseSeconds: number,
  ): Promise<{ acquired: boolean; errorMessage?: string }>;
  releaseWorkerLease(runId: string): Promise<void>;
  listPendingRetentionDeletions(limit: number): Promise<{
    items: PendingRetentionDeletionItem[] | null;
    errorMessage?: string;
  }>;
  processPendingDeletion(requestId: string): Promise<{
    status?: string;
    readyForAuthDeletion?: boolean;
    errorCode?: string;
    errorMessage?: string;
  }>;
  listPendingAuthDeletions(limit: number): Promise<{
    items: PendingAuthDeletionItem[] | null;
    errorMessage?: string;
  }>;
  getAuthUserById(authUserId: string): Promise<{
    exists: boolean;
    deletedAt?: string | null;
    errorCode?: string;
  }>;
  deleteAuthUser(authUserId: string): Promise<{
    deleted: boolean;
    alreadyMissing?: boolean;
    errorCode?: string;
  }>;
  completeAuthCleanupRpc(params: {
    p_request_id: string;
    p_auth_deleted: boolean;
    p_error_code: string | null;
  }): Promise<{ data: Record<string, unknown> | null; errorMessage?: string }>;
}

const JSON_HEADERS = { "Content-Type": "application/json" };
const TEXT_ENCODER = new TextEncoder();

function jsonResponse(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), { status, headers: JSON_HEADERS });
}

/**
 * Compares a caller-supplied credential against the expected secret without
 * early-returning on mismatches or leaking secret length via timing branches.
 */
function constantTimeEquals(provided: string, expected: string): boolean {
  const providedBytes = TEXT_ENCODER.encode(provided);
  const expectedBytes = TEXT_ENCODER.encode(expected);
  if (expectedBytes.length === 0) {
    return false;
  }

  let diff = providedBytes.length ^ expectedBytes.length;
  for (let i = 0; i < expectedBytes.length; i++) {
    diff |= (providedBytes[i] ?? 0) ^ expectedBytes[i];
  }
  return diff === 0;
}

/**
 * Parses a strict single-token Bearer credential from an Authorization header.
 * Rejects missing headers, non-Bearer schemes, empty tokens, and trailing values.
 */
function extractBearerToken(authHeader: string | null): string {
  if (!authHeader) {
    return "";
  }
  const trimmed = authHeader.trim();
  const match = /^Bearer\s+(\S+)$/i.exec(trimmed);
  return match?.[1] ?? "";
}

function sanitizeCode(raw: string | undefined, fallback: string): string {
  const cleaned = (raw ?? fallback).replace(/[^a-zA-Z0-9_.-]/g, "_").slice(0, 64);
  return cleaned.length > 0 ? cleaned : fallback;
}

export interface SupabaseReconcileClient {
  auth: {
    admin: {
      getUserById(uid: string): PromiseLike<{
        data: { user: { deleted_at?: string | null } | null };
        error: { message?: string; code?: string; status?: number } | null;
      }>;
      deleteUser(
        uid: string,
        shouldSoftDelete?: boolean,
      ): PromiseLike<{
        data: unknown;
        error: { message?: string; code?: string; status?: number } | null;
      }>;
    };
  };
  rpc(
    fn: string,
    params?: Record<string, unknown>,
  ): PromiseLike<{
    data: unknown;
    error: { message: string; code?: string } | null;
  }>;
}

export interface ReconcileEdgeEnvDeps {
  getEnv(name: string): string | undefined;
  createClient(
    url: string,
    key: string,
    options?: {
      auth?: { persistSession?: boolean; autoRefreshToken?: boolean };
    },
  ): SupabaseReconcileClient;
}

const WORKER_JOB_NAME = "reconcile_account_deletions";

export function createReconcileAccountDeletionsEdgeHandler(
  deps: ReconcileEdgeEnvDeps,
): (req: Request) => Promise<Response> {
  return async (req: Request): Promise<Response> => {
    const supabaseUrl = deps.getEnv("SUPABASE_URL");
    const serviceRoleKey = deps.getEnv("SUPABASE_SERVICE_ROLE_KEY");

    if (!supabaseUrl?.trim() || !serviceRoleKey?.trim()) {
      return jsonResponse(
        { error: "Server configuration missing", code: "config_missing" },
        500,
      );
    }

    const adminClient = deps.createClient(supabaseUrl, serviceRoleKey, {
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
            deletedAt: data.user.deleted_at ?? null,
          };
        }
        const status = error?.status;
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
        const status = error.status;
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
  };
}

export async function handleReconcileAccountDeletions(
  req: Request,
  adapter: ReconcileAdapter,
  options: { serviceRoleKey: string; runId?: string },
): Promise<Response> {
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed", code: "method_not_allowed" }, 405);
  }

  if (!options.serviceRoleKey || options.serviceRoleKey.trim().length === 0) {
    return jsonResponse(
      { error: "Server configuration missing", code: "config_missing" },
      500,
    );
  }

  const bearer = extractBearerToken(req.headers.get("Authorization"));

  if (!constantTimeEquals(bearer, options.serviceRoleKey) || bearer.length === 0) {
    return jsonResponse(
      { error: "Service role authorization required.", code: "unauthorized" },
      401,
    );
  }

  let limit = 50;
  let leaseSeconds = 120;
  let includeRetention = true;
  try {
    const rawText = await req.text();
    if (rawText.trim().length > 0) {
      const parsed = JSON.parse(rawText);
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        return jsonResponse({ error: "Invalid request payload.", code: "invalid_payload" }, 400);
      }
      if (typeof parsed.limit === "number" && Number.isFinite(parsed.limit)) {
        limit = Math.max(1, Math.min(200, Math.floor(parsed.limit)));
      }
      if (typeof parsed.leaseSeconds === "number" && Number.isFinite(parsed.leaseSeconds)) {
        leaseSeconds = Math.max(15, Math.min(900, Math.floor(parsed.leaseSeconds)));
      }
      if (typeof parsed.includeRetention === "boolean") {
        includeRetention = parsed.includeRetention;
      }
    }
  } catch {
    return jsonResponse({ error: "Malformed JSON request body.", code: "invalid_payload" }, 400);
  }

  const runId = options.runId ?? crypto.randomUUID();
  let lease: { acquired: boolean; errorMessage?: string };
  try {
    lease = await adapter.acquireWorkerLease(runId, leaseSeconds);
  } catch {
    lease = { acquired: false, errorMessage: "lease_acquisition_exception" };
  }
  if (!lease || lease.errorMessage) {
    return jsonResponse(
      {
        ok: false,
        run_id: runId,
        code: "lease_acquisition_failed",
        error: "Unable to acquire account deletion worker lease.",
      },
      500,
    );
  }

  if (!lease.acquired) {
    return jsonResponse(
      {
        ok: true,
        run_id: runId,
        skipped: true,
        reason: "worker_lease_active",
      },
      200,
    );
  }

  try {
    let retentionScanned = 0;
    let retentionTransitioned = 0;
    let retentionStillBlocked = 0;
    let retentionSkippedRace = 0;
    let retentionFailed = 0;
    const retentionResults: Array<{
      request_id: string;
      outcome:
        | "transitioned_to_anonymized"
        | "still_blocked"
        | "skipped_state_changed"
        | "process_failed";
      error_code?: string;
    }> = [];

    if (includeRetention) {
      let retListed: Awaited<ReturnType<ReconcileAdapter["listPendingRetentionDeletions"]>>;
      try {
        retListed = await adapter.listPendingRetentionDeletions(limit);
      } catch {
        retListed = { items: null, errorMessage: "list_retention_exception" };
      }
      if (!retListed || retListed.errorMessage || !retListed.items) {
        return jsonResponse(
          {
            ok: false,
            run_id: runId,
            code: "list_retention_failed",
            error: "Unable to query pending_retention account deletions.",
          },
          500,
        );
      }

      retentionScanned = retListed.items.length;
      for (const item of retListed.items) {
        const reqId = item.request_id?.trim() ?? "";
        if (!reqId) continue;

        let proc: Awaited<ReturnType<ReconcileAdapter["processPendingDeletion"]>>;
        try {
          proc = await adapter.processPendingDeletion(reqId);
        } catch {
          retentionFailed++;
          retentionResults.push({
            request_id: reqId,
            outcome: "process_failed",
            error_code: "retention_process_exception",
          });
          continue;
        }
        if (proc.errorMessage) {
          const msg = proc.errorMessage;
          if (msg.includes("INVALID_DELETION_STATE") || msg.includes("DELETION_REQUEST_NOT_FOUND")) {
            retentionSkippedRace++;
            retentionResults.push({
              request_id: reqId,
              outcome: "skipped_state_changed",
            });
          } else {
            retentionFailed++;
            retentionResults.push({
              request_id: reqId,
              outcome: "process_failed",
              error_code: sanitizeCode(proc.errorCode, "retention_process_failed"),
            });
          }
          continue;
        }

        if (proc.readyForAuthDeletion || proc.status === "anonymized_pending_auth") {
          retentionTransitioned++;
          retentionResults.push({
            request_id: reqId,
            outcome: "transitioned_to_anonymized",
          });
        } else {
          retentionStillBlocked++;
          retentionResults.push({
            request_id: reqId,
            outcome: "still_blocked",
          });
        }
      }
    }

    let listed: Awaited<ReturnType<ReconcileAdapter["listPendingAuthDeletions"]>>;
    try {
      listed = await adapter.listPendingAuthDeletions(limit);
    } catch {
      listed = { items: null, errorMessage: "list_pending_exception" };
    }
    if (!listed || listed.errorMessage || !listed.items) {
      return jsonResponse(
        {
          ok: false,
          run_id: runId,
          retention_scanned: retentionScanned,
          retention_transitioned: retentionTransitioned,
          retention_still_blocked: retentionStillBlocked,
          retention_skipped_race: retentionSkippedRace,
          retention_failed: retentionFailed,
          code: "list_pending_failed",
          error: "Unable to query pending account deletion cleanups.",
        },
        500,
      );
    }

    let completed = 0;
    let alreadyMissingCompleted = 0;
    let retryPending = 0;
    let failed = 0;
    const results: Array<{
      request_id: string;
      outcome:
        | "completed"
        | "completed_already_missing"
        | "retry_pending"
        | "finalization_failed";
      error_code?: string;
    }> = [];

    for (const item of listed.items) {
      const requestId = item.request_id;
      const authUserId = item.auth_user_id_snapshot?.trim() ?? "";

      if (!requestId) {
        continue;
      }

      if (!authUserId) {
        const fin = await safeCompleteCleanup(adapter, requestId, true, null);
        if (fin.ok) {
          alreadyMissingCompleted++;
          results.push({ request_id: requestId, outcome: "completed_already_missing" });
        } else {
          failed++;
          results.push({
            request_id: requestId,
            outcome: "finalization_failed",
            error_code: fin.errorCode,
          });
        }
        continue;
      }

      let lookup: Awaited<ReturnType<ReconcileAdapter["getAuthUserById"]>>;
      try {
        lookup = await adapter.getAuthUserById(authUserId);
      } catch {
        const code = "auth_lookup_exception";
        await safeCompleteCleanup(adapter, requestId, false, code);
        retryPending++;
        results.push({ request_id: requestId, outcome: "retry_pending", error_code: code });
        continue;
      }
      if (lookup.errorCode) {
        const code = sanitizeCode(lookup.errorCode, "auth_lookup_failed");
        await safeCompleteCleanup(adapter, requestId, false, code);
        retryPending++;
        results.push({ request_id: requestId, outcome: "retry_pending", error_code: code });
        continue;
      }

      if (!lookup.exists || Boolean(lookup.deletedAt)) {
        const fin = await safeCompleteCleanup(adapter, requestId, true, null);
        if (fin.ok) {
          alreadyMissingCompleted++;
          results.push({ request_id: requestId, outcome: "completed_already_missing" });
        } else {
          failed++;
          results.push({
            request_id: requestId,
            outcome: "finalization_failed",
            error_code: fin.errorCode,
          });
        }
        continue;
      }

      let del: Awaited<ReturnType<ReconcileAdapter["deleteAuthUser"]>>;
      try {
        del = await adapter.deleteAuthUser(authUserId);
      } catch {
        const delErr = "auth_delete_exception";
        await safeCompleteCleanup(adapter, requestId, false, delErr);
        retryPending++;
        results.push({ request_id: requestId, outcome: "retry_pending", error_code: delErr });
        continue;
      }
      if (del.deleted || del.alreadyMissing) {
        const fin = await safeCompleteCleanup(adapter, requestId, true, null);
        if (fin.ok) {
          if (del.alreadyMissing) {
            alreadyMissingCompleted++;
            results.push({ request_id: requestId, outcome: "completed_already_missing" });
          } else {
            completed++;
            results.push({ request_id: requestId, outcome: "completed" });
          }
        } else {
          failed++;
          results.push({
            request_id: requestId,
            outcome: "finalization_failed",
            error_code: fin.errorCode,
          });
        }
        continue;
      }

      const delErr = sanitizeCode(del.errorCode, "auth_delete_failed");
      await safeCompleteCleanup(adapter, requestId, false, delErr);
      retryPending++;
      results.push({ request_id: requestId, outcome: "retry_pending", error_code: delErr });
    }

    const allOk = failed === 0 && retryPending === 0 && retentionFailed === 0;
    const statusCode = failed === 0 && retentionFailed === 0 ? 200 : 207;

    console.info(
      `[reconcile-account-deletions] run=${runId} retention_scanned=${retentionScanned} ` +
        `retention_transitioned=${retentionTransitioned} retention_still_blocked=${retentionStillBlocked} ` +
        `retention_failed=${retentionFailed} scanned=${listed.items.length} completed=${completed} ` +
        `already_missing=${alreadyMissingCompleted} retry_pending=${retryPending} failed=${failed}`,
    );

    return jsonResponse(
      {
        ok: allOk,
        run_id: runId,
        skipped: false,
        retention_scanned: retentionScanned,
        retention_transitioned: retentionTransitioned,
        retention_still_blocked: retentionStillBlocked,
        retention_skipped_race: retentionSkippedRace,
        retention_failed: retentionFailed,
        retention_results: retentionResults,
        scanned: listed.items.length,
        completed,
        already_missing_completed: alreadyMissingCompleted,
        retry_pending: retryPending,
        failed,
        results,
      },
      statusCode,
    );
  } finally {
    try {
      await adapter.releaseWorkerLease(runId);
    } catch {
      // Lease expires automatically via TTL if release RPC fails transiently.
    }
  }
}

async function safeCompleteCleanup(
  adapter: ReconcileAdapter,
  requestId: string,
  authDeleted: boolean,
  errorCode: string | null,
): Promise<{ ok: boolean; errorCode?: string }> {
  try {
    const res = await adapter.completeAuthCleanupRpc({
      p_request_id: requestId,
      p_auth_deleted: authDeleted,
      p_error_code: errorCode,
    });
    if (res.errorMessage || !res.data) {
      if (authDeleted) {
        try {
          await adapter.completeAuthCleanupRpc({
            p_request_id: requestId,
            p_auth_deleted: false,
            p_error_code: "reconcile_finalization_failed",
          });
        } catch {
          // Best effort error counter recording.
        }
      }
      return { ok: false, errorCode: "reconcile_finalization_failed" };
    }
    return { ok: true };
  } catch {
    return { ok: false, errorCode: "reconcile_finalization_exception" };
  }
}
