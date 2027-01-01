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
const TEXT_ENCODER = new TextEncoder();

function jsonResponse(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), { status, headers: JSON_HEADERS });
}

/**
 * Compares two credentials in fixed time across expected UTF-8 bytes without
 * short-circuiting on length or byte mismatch.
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

/**
 * Minimal structural Supabase client contract needed by the entrypoint wrapper
 * without introducing direct third-party imports inside handler.ts.
 */
export interface SupabaseDeletionClient {
  auth: {
    getUser(jwt?: string): PromiseLike<{
      data: { user: { id: string } | null };
      error: { message?: string; code?: string; status?: number } | null;
    }>;
    signOut(options?: { scope?: "global" | "local" | "others" }): PromiseLike<unknown>;
    admin: {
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

export interface RequestAccountDeletionEnvDeps {
  getEnv(name: string): string | undefined;
  createClient(
    url: string,
    key: string,
    options?: {
      auth?: { persistSession?: boolean; autoRefreshToken?: boolean };
      global?: { headers?: Record<string, string> };
    },
  ): SupabaseDeletionClient;
}

export function createRequestAccountDeletionEdgeHandler(
  deps: RequestAccountDeletionEnvDeps,
): (req: Request) => Promise<Response> {
  return async (req: Request): Promise<Response> => {
    const supabaseUrl = deps.getEnv("SUPABASE_URL");
    const anonKey = deps.getEnv("SUPABASE_ANON_KEY");
    const serviceRoleKey = deps.getEnv("SUPABASE_SERVICE_ROLE_KEY");

    if (!supabaseUrl?.trim() || !anonKey?.trim() || !serviceRoleKey?.trim()) {
      return jsonResponse(
        { error: "Server configuration missing", code: "config_missing" },
        500,
      );
    }

    const adminClient = deps.createClient(supabaseUrl, serviceRoleKey, {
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
        const userClient = deps.createClient(supabaseUrl, anonKey, {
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
        const userClient = deps.createClient(supabaseUrl, anonKey, {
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
        const status = error.status;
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
  };
}

export async function handleAccountDeletionRequest(
  req: Request,
  adapter: AuthClientAdapter,
  options: { serviceRoleKey: string },
): Promise<Response> {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204 });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed", code: "method_not_allowed" }, 405);
  }

  if (!options?.serviceRoleKey || options.serviceRoleKey.trim().length === 0) {
    return jsonResponse(
      { error: "Server configuration missing", code: "config_missing" },
      500,
    );
  }

  const jwt = extractBearerToken(req.headers.get("Authorization"));
  const usesServiceRoleKey = constantTimeEquals(jwt, options.serviceRoleKey);

  if (!jwt || usesServiceRoleKey) {
    return jsonResponse(
      { error: "Authenticated user session required.", code: "unauthorized" },
      401,
    );
  }

  let caller: { userId: string | null; errorCode?: string };
  try {
    caller = await adapter.getUserByJwt(jwt);
  } catch {
    return jsonResponse(
      {
        error: "Authentication service temporarily unavailable.",
        code: "auth_verification_failed",
      },
      503,
    );
  }
  if (!caller || !caller.userId) {
    return jsonResponse(
      {
        error: "Your authentication session has expired. Please sign in again.",
        code: sanitizeCode(caller?.errorCode, "session_expired"),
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

  let rpcRes: Awaited<ReturnType<AuthClientAdapter["requestAccountDeletionRpc"]>>;
  try {
    rpcRes = await adapter.requestAccountDeletionRpc(jwt, {
      p_confirmation_phrase: confirmationPhrase,
      p_reason: reason,
      p_idempotency_key: idempotencyKey,
    });
  } catch {
    return jsonResponse(
      { error: "Unable to process deletion request.", code: "deletion_rpc_error" },
      500,
    );
  }

  if (!rpcRes || rpcRes.errorMessage || !rpcRes.data) {
    const msg = rpcRes?.errorMessage ?? "Deletion request failed";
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

  let authDel: Awaited<ReturnType<AuthClientAdapter["deleteAuthUser"]>>;
  try {
    authDel = await adapter.deleteAuthUser(caller.userId);
  } catch {
    authDel = { deleted: false, errorCode: "auth_delete_exception" };
  }
  const authGone = Boolean(authDel?.deleted || authDel?.alreadyMissing);

  if (!authGone) {
    const errCode = sanitizeCode(authDel?.errorCode, "auth_delete_failed");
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
