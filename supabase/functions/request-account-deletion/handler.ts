export interface DeletionRpcResult {
  request_id?: string;
  status?: string;
  account_status?: string;
  ready_for_auth_deletion?: boolean;
  idempotent_replay?: boolean;
  blocker_summary?: Record<string, unknown>;
}

export interface AuthClientAdapter {
  getUserByJwt(jwt: string): Promise<{ userId: string | null; errorCode?: string }>;
  requestAccountDeletionRpc(
    jwt: string,
    params: {
      p_confirmation_phrase: string;
      p_reason: string | null;
      p_idempotency_key: string | null;
    },
  ): Promise<{ data: DeletionRpcResult | null; errorMessage?: string; pgCode?: string }>;
  globalSignOut(jwt: string): Promise<void>;
  deleteAuthUser(authUserId: string): Promise<{ deleted: boolean; alreadyMissing?: boolean; errorCode?: string }>;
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

export async function handleAccountDeletionRequest(
  req: Request,
  adapter: AuthClientAdapter,
  options?: { serviceRoleKey?: string },
): Promise<Response> {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204 });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed", code: "method_not_allowed" }, 405);
  }

  const authHeader = req.headers.get("Authorization") ?? "";
  const match = /^Bearer\s+(.+)$/i.exec(authHeader.trim());
  const jwt = match?.[1]?.trim() ?? "";

  if (!jwt || (options?.serviceRoleKey && jwt === options.serviceRoleKey)) {
    return jsonResponse(
      { error: "Authenticated user session required.", code: "unauthorized" },
      401,
    );
  }

  const caller = await adapter.getUserByJwt(jwt);
  if (!caller.userId) {
    return jsonResponse(
      {
        error: "Your authentication session has expired. Please sign in again.",
        code: caller.errorCode ?? "session_expired",
      },
      401,
    );
  }

  let parsedBody: Record<string, unknown>;
  try {
    const raw = await req.json();
    if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
      return jsonResponse({ error: "Invalid request payload.", code: "invalid_payload" }, 400);
    }
    parsedBody = raw as Record<string, unknown>;
  } catch {
    return jsonResponse({ error: "Malformed JSON request body.", code: "invalid_payload" }, 400);
  }

  const confirmationPhrase =
    typeof parsedBody.confirmationPhrase === "string"
      ? parsedBody.confirmationPhrase
      : "";
  const reason =
    typeof parsedBody.reason === "string" && parsedBody.reason.trim().length > 0
      ? parsedBody.reason.trim()
      : null;
  const idempotencyKey =
    typeof parsedBody.idempotencyKey === "string" &&
      parsedBody.idempotencyKey.trim().length > 0
      ? parsedBody.idempotencyKey.trim()
      : null;

  const rpcRes = await adapter.requestAccountDeletionRpc(jwt, {
    p_confirmation_phrase: confirmationPhrase,
    p_reason: reason,
    p_idempotency_key: idempotencyKey,
  });

  if (rpcRes.errorMessage || !rpcRes.data) {
    const msg = rpcRes.errorMessage ?? "Deletion request failed";
    if (msg.includes("REAUTHENTICATION_REQUIRED")) {
      return jsonResponse(
        {
          error:
            "Please re-verify your mobile number with a fresh OTP code before deleting your account.",
          code: "reauthentication_required",
        },
        403,
      );
    }
    if (msg.includes("INVALID_CONFIRMATION_PHRASE")) {
      return jsonResponse(
        {
          error: "Type DELETE exactly to confirm account deletion.",
          code: "invalid_confirmation_phrase",
        },
        400,
      );
    }
    if (msg.includes("INVALID_DELETION_REASON")) {
      return jsonResponse(
        {
          error: "Reason must be 300 characters or fewer.",
          code: "invalid_deletion_reason",
        },
        400,
      );
    }
    if (msg.includes("ACCOUNT_BANNED")) {
      return jsonResponse(
        {
          error:
            "Banned accounts require support review before deletion processing.",
          code: "account_banned",
        },
        403,
      );
    }
    if (msg.includes("ACCOUNT_DELETED")) {
      return jsonResponse(
        {
          error: "This account has already been deleted and anonymized.",
          code: "account_deleted",
        },
        409,
      );
    }
    if (msg.includes("UNAUTHORIZED") || msg.includes("NOT_PROVISIONED")) {
      return jsonResponse(
        {
          error: "Authentication session could not be verified.",
          code: "unauthorized",
        },
        401,
      );
    }
    return jsonResponse(
      { error: "Unable to process deletion request.", code: "deletion_rpc_error" },
      400,
    );
  }

  const rpcData = rpcRes.data;
  const requestId = rpcData.request_id ?? "";
  if (!rpcData.ready_for_auth_deletion || !requestId) {
    return jsonResponse(
      {
        ok: true,
        request_id: requestId,
        status: rpcData.status ?? "pending_retention",
        account_status: rpcData.account_status ?? "pending_deletion",
        ready_for_auth_deletion: false,
        idempotent_replay: Boolean(rpcData.idempotent_replay),
        blocker_summary: rpcData.blocker_summary ?? {},
      },
      200,
    );
  }

  // Best-effort global session logout before hard-deleting auth.users
  try {
    await adapter.globalSignOut(jwt);
  } catch {
    // Non-fatal: DB status is already 'deleted' and hard auth delete follows.
  }

  const authDel = await adapter.deleteAuthUser(caller.userId);
  const authGone = authDel.deleted || Boolean(authDel.alreadyMissing);

  if (!authGone) {
    const errCode = (authDel.errorCode ?? "auth_delete_failed")
      .replace(/[^a-zA-Z0-9_.-]/g, "_")
      .slice(0, 64) || "auth_delete_failed";
    try {
      await adapter.completeAuthCleanupRpc({
        p_request_id: requestId,
        p_auth_deleted: false,
        p_error_code: errCode,
      });
    } catch {
      // Best effort; independent recovery worker will reconcile anonymized_pending_auth.
    }
    return jsonResponse(
      {
        ok: false,
        request_id: requestId,
        status: "anonymized_pending_auth",
        account_status: "deleted",
        ready_for_auth_deletion: true,
        auth_deleted: false,
        retry_pending: true,
        code: "auth_deletion_retry_pending",
        error:
          "Your profile has been anonymized and deactivated, but final authentication cleanup encountered a temporary error. Retrying safely preserves your anonymized state.",
      },
      503,
    );
  }

  let cleanupRes: { data: Record<string, unknown> | null; errorMessage?: string };
  try {
    cleanupRes = await adapter.completeAuthCleanupRpc({
      p_request_id: requestId,
      p_auth_deleted: true,
      p_error_code: null,
    });
  } catch {
    cleanupRes = { data: null, errorMessage: "cleanup_rpc_exception" };
  }

  if (cleanupRes.errorMessage || !cleanupRes.data) {
    try {
      await adapter.completeAuthCleanupRpc({
        p_request_id: requestId,
        p_auth_deleted: false,
        p_error_code: "cleanup_finalization_failed",
      });
    } catch {
      // Best effort; independent recovery worker reconciles anonymized_pending_auth.
    }
    return jsonResponse(
      {
        ok: false,
        request_id: requestId,
        status: "anonymized_pending_auth",
        account_status: "deleted",
        ready_for_auth_deletion: false,
        auth_deleted: true,
        retry_pending: true,
        code: "auth_cleanup_finalization_pending",
        error:
          "Your profile has been anonymized and your sign-in identity removed, while final deletion confirmation is queued for server reconciliation.",
      },
      503,
    );
  }

  return jsonResponse(
    {
      ok: true,
      request_id: requestId,
      status: "completed",
      account_status: "deleted",
      ready_for_auth_deletion: false,
      auth_deleted: true,
    },
    200,
  );
}
