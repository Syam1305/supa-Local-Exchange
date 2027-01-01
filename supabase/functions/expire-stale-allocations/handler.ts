export interface ExpireLifecycleAdapter {
  expireStaleLifecycleRecordsRpc(): Promise<{
    data: unknown;
    errorMessage?: string;
    errorCode?: string;
  }>;
}

const JSON_HEADERS = { "Content-Type": "application/json" };
const TEXT_ENCODER = new TextEncoder();

function jsonResponse(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), { status, headers: JSON_HEADERS });
}

export interface SupabaseExpireClient {
  rpc(
    fn: string,
    params?: Record<string, unknown>,
  ): PromiseLike<{
    data: unknown;
    error: { message: string; code?: string } | null;
  }>;
}

export interface ExpireEdgeEnvDeps {
  getEnv(name: string): string | undefined;
  createClient(
    url: string,
    key: string,
    options?: {
      auth?: { persistSession?: boolean; autoRefreshToken?: boolean };
    },
  ): SupabaseExpireClient;
}

/**
 * Compares a caller-supplied credential against the expected secret without
 * early-returning on mismatches or leaking secret length via timing branches.
 */
export function constantTimeEquals(provided: string, expected: string): boolean {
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

export function createExpireStaleAllocationsEdgeHandler(
  deps: ExpireEdgeEnvDeps,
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

    const client = deps.createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const adapter: ExpireLifecycleAdapter = {
      async expireStaleLifecycleRecordsRpc() {
        const { data, error } = await client.rpc("expire_stale_lifecycle_records");
        if (error) {
          return {
            data: null,
            errorMessage: error.message,
            errorCode: error.code,
          };
        }
        return { data: data ?? null };
      },
    };

    return await handleExpireStaleAllocations(req, adapter, { serviceRoleKey });
  };
}

export async function handleExpireStaleAllocations(
  req: Request,
  adapter: ExpireLifecycleAdapter,
  options: { serviceRoleKey: string },
): Promise<Response> {
  if (req.method !== "POST") {
    return jsonResponse(
      { error: "Method not allowed", code: "method_not_allowed" },
      405,
    );
  }

  if (!options.serviceRoleKey || options.serviceRoleKey.trim().length === 0) {
    return jsonResponse(
      { error: "Server configuration missing", code: "config_missing" },
      500,
    );
  }

  const candidateToken = extractBearerToken(req.headers.get("Authorization"));
  const isAuthorized = constantTimeEquals(candidateToken, options.serviceRoleKey);

  if (!isAuthorized || candidateToken.length === 0) {
    return jsonResponse(
      { error: "Service role authorization required.", code: "unauthorized" },
      401,
    );
  }

  let rpcResult: Awaited<
    ReturnType<ExpireLifecycleAdapter["expireStaleLifecycleRecordsRpc"]>
  >;
  try {
    rpcResult = await adapter.expireStaleLifecycleRecordsRpc();
  } catch {
    return jsonResponse(
      { error: "Expiry sweep failed", code: "expiry_sweep_failed" },
      500,
    );
  }

  if (!rpcResult || rpcResult.errorMessage) {
    return jsonResponse(
      { error: "Expiry sweep failed", code: "expiry_sweep_failed" },
      500,
    );
  }

  return jsonResponse({ ok: true, summary: rpcResult.data ?? null }, 200);
}
