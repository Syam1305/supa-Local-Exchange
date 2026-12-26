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

function jsonResponse(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), { status, headers: JSON_HEADERS });
}

function constantTimeEquals(a: string, b: string): boolean {
  if (a.length !== b.length || a.length === 0) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

function sanitizeCode(raw: string | undefined, fallback: string): string {
  const cleaned = (raw ?? fallback).replace(/[^a-zA-Z0-9_.-]/g, "_").slice(0, 64);
  return cleaned.length > 0 ? cleaned : fallback;
}

export async function handleReconcileAccountDeletions(
  req: Request,
  adapter: ReconcileAdapter,
  options: { serviceRoleKey: string; runId?: string },
): Promise<Response> {
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed", code: "method_not_allowed" }, 405);
  }

  const authHeader = (req.headers.get("Authorization") ?? "").trim();
  const match = /^Bearer\s+(.+)$/i.exec(authHeader);
  const bearer = match?.[1]?.trim() ?? "";

  if (!constantTimeEquals(bearer, options.serviceRoleKey)) {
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
      if (parsed && typeof parsed === "object") {
        if (typeof parsed.limit === "number") {
          limit = Math.max(1, Math.min(200, Math.floor(parsed.limit)));
        }
        if (typeof parsed.leaseSeconds === "number") {
          leaseSeconds = Math.max(15, Math.min(900, Math.floor(parsed.leaseSeconds)));
        }
        if (typeof parsed.includeRetention === "boolean") {
          includeRetention = parsed.includeRetention;
        }
      }
    }
  } catch {
    return jsonResponse({ error: "Malformed JSON request body.", code: "invalid_payload" }, 400);
  }

  const runId = options.runId ?? crypto.randomUUID();
  const lease = await adapter.acquireWorkerLease(runId, leaseSeconds);
  if (lease.errorMessage) {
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
      const retListed = await adapter.listPendingRetentionDeletions(limit);
      if (retListed.errorMessage || !retListed.items) {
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

        const proc = await adapter.processPendingDeletion(reqId);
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

    const listed = await adapter.listPendingAuthDeletions(limit);
    if (listed.errorMessage || !listed.items) {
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

      const lookup = await adapter.getAuthUserById(authUserId);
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

      const del = await adapter.deleteAuthUser(authUserId);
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
