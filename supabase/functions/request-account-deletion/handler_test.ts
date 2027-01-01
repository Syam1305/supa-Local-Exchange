import {
  type AuthClientAdapter,
  createRequestAccountDeletionEdgeHandler,
  handleAccountDeletionRequest,
} from "./handler.ts";

function assertEquals<T>(actual: T, expected: T): void {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`Expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
  }
}

function createAdapter(overrides: Partial<AuthClientAdapter> = {}): AuthClientAdapter {
  return {
    async getUserByJwt(_jwt: string) {
      return { userId: "auth-uid-1" };
    },
    async requestAccountDeletionRpc(_jwt, _params) {
      return {
        data: {
          request_id: "req-1",
          status: "anonymized_pending_auth",
          account_status: "deleted",
          ready_for_auth_deletion: true,
        },
      };
    },
    async globalSignOut(_jwt) {},
    async deleteAuthUser(_authUserId) {
      return { deleted: true };
    },
    async completeAuthCleanupRpc(_params) {
      return { data: { request_id: "req-1", status: "completed" } };
    },
    ...overrides,
  };
}

Deno.test("rejects unauthenticated and service_role caller tokens", async () => {
  const noAuth = await handleAccountDeletionRequest(
    new Request("http://localhost/request-account-deletion", { method: "POST" }),
    createAdapter(),
    { serviceRoleKey: "svc-secret" },
  );
  assertEquals(noAuth.status, 401);

  const svcToken = await handleAccountDeletionRequest(
    new Request("http://localhost/request-account-deletion", {
      method: "POST",
      headers: { Authorization: "Bearer svc-secret" },
      body: JSON.stringify({ confirmationPhrase: "DELETE" }),
    }),
    createAdapter(),
    { serviceRoleKey: "svc-secret" },
  );
  assertEquals(svcToken.status, 401);
});

Deno.test("surfaces REAUTHENTICATION_REQUIRED without mutating Auth", async () => {
  let deleteCalled = false;
  const resp = await handleAccountDeletionRequest(
    new Request("http://localhost/request-account-deletion", {
      method: "POST",
      headers: { Authorization: "Bearer user-jwt" },
      body: JSON.stringify({ confirmationPhrase: "DELETE" }),
    }),
    createAdapter({
      async requestAccountDeletionRpc() {
        return {
          data: null,
          errorMessage: "REAUTHENTICATION_REQUIRED: Recent phone OTP required",
          pgCode: "42501",
        };
      },
      async deleteAuthUser() {
        deleteCalled = true;
        return { deleted: true };
      },
    }),
    { serviceRoleKey: "svc-secret" },
  );
  assertEquals(resp.status, 403);
  const body = await resp.json();
  assertEquals(body.code, "reauthentication_required");
  assertEquals(deleteCalled, false);
});

Deno.test("preserves Auth identity when pending_retention blocker exists", async () => {
  let deleteCalled = false;
  const resp = await handleAccountDeletionRequest(
    new Request("http://localhost/request-account-deletion", {
      method: "POST",
      headers: { Authorization: "Bearer user-jwt" },
      body: JSON.stringify({ confirmationPhrase: "DELETE" }),
    }),
    createAdapter({
      async requestAccountDeletionRpc() {
        return {
          data: {
            request_id: "req-hold",
            status: "pending_retention",
            account_status: "pending_deletion",
            ready_for_auth_deletion: false,
            blocker_summary: {
              unresolved_exchange_count: 0,
              open_dispute_count: 1,
              open_investigation_count: 0,
              open_appeal_count: 0,
              has_blockers: true,
            },
          },
        };
      },
      async deleteAuthUser() {
        deleteCalled = true;
        return { deleted: true };
      },
    }),
    { serviceRoleKey: "svc-secret" },
  );
  assertEquals(resp.status, 200);
  const body = await resp.json();
  assertEquals(body.status, "pending_retention");
  assertEquals(body.ready_for_auth_deletion, false);
  assertEquals(deleteCalled, false);
});

Deno.test("records recoverable failure when GoTrue Auth deletion fails, and recovers on retry", async () => {
  const cleanupCalls: Array<{ p_auth_deleted: boolean; p_error_code: string | null }> = [];
  let attempt = 0;

  const adapter = createAdapter({
    async deleteAuthUser() {
      attempt++;
      if (attempt === 1) {
        return { deleted: false, errorCode: "http_503" };
      }
      return { deleted: true };
    },
    async completeAuthCleanupRpc(params) {
      cleanupCalls.push({
        p_auth_deleted: params.p_auth_deleted,
        p_error_code: params.p_error_code,
      });
      return { data: { request_id: params.p_request_id } };
    },
  });

  const first = await handleAccountDeletionRequest(
    new Request("http://localhost/request-account-deletion", {
      method: "POST",
      headers: { Authorization: "Bearer user-jwt" },
      body: JSON.stringify({ confirmationPhrase: "DELETE", idempotencyKey: "k-1" }),
    }),
    adapter,
    { serviceRoleKey: "svc-secret" },
  );
  assertEquals(first.status, 503);
  const firstBody = await first.json();
  assertEquals(firstBody.code, "auth_deletion_retry_pending");
  assertEquals(cleanupCalls[0].p_auth_deleted, false);
  assertEquals(cleanupCalls[0].p_error_code, "http_503");

  const retry = await handleAccountDeletionRequest(
    new Request("http://localhost/request-account-deletion", {
      method: "POST",
      headers: { Authorization: "Bearer user-jwt" },
      body: JSON.stringify({ confirmationPhrase: "DELETE", idempotencyKey: "k-1" }),
    }),
    adapter,
    { serviceRoleKey: "svc-secret" },
  );
  assertEquals(retry.status, 200);
  const retryBody = await retry.json();
  assertEquals(retryBody.status, "completed");
  assertEquals(retryBody.auth_deleted, true);
  assertEquals(cleanupCalls[1].p_auth_deleted, true);
});

Deno.test("DEF-02: never returns completed if completeAuthCleanupRpc fails after deleteAuthUser succeeds", async () => {
  const cleanupAttempts: Array<boolean> = [];
  const adapter = createAdapter({
    async deleteAuthUser() {
      return { deleted: true };
    },
    async completeAuthCleanupRpc(params) {
      cleanupAttempts.push(params.p_auth_deleted);
      if (params.p_auth_deleted) {
        return { data: null, errorMessage: "db_connection_lost" };
      }
      return { data: { request_id: params.p_request_id, retry_pending: true } };
    },
  });

  const resp = await handleAccountDeletionRequest(
    new Request("http://localhost/request-account-deletion", {
      method: "POST",
      headers: { Authorization: "Bearer user-jwt" },
      body: JSON.stringify({ confirmationPhrase: "DELETE", idempotencyKey: "k-def02" }),
    }),
    adapter,
    { serviceRoleKey: "svc-secret" },
  );

  assertEquals(resp.status, 503);
  const body = await resp.json();
  assertEquals(body.status, "anonymized_pending_auth");
  assertEquals(body.auth_deleted, true);
  assertEquals(body.retry_pending, true);
  assertEquals(body.code, "auth_cleanup_finalization_pending");
  assertEquals(cleanupAttempts, [true, false]);
});

Deno.test("enforces strict Bearer parsing, UTF-8 service-role guard, and whitespace config fail-closed", async () => {
  const utf8Secret = "svc-key-\u00e9-utf8";
  const blankCfg = await handleAccountDeletionRequest(
    new Request("http://localhost/request-account-deletion", {
      method: "POST",
      headers: { Authorization: "Bearer user-jwt" },
      body: JSON.stringify({ confirmationPhrase: "DELETE" }),
    }),
    createAdapter(),
    { serviceRoleKey: "   " },
  );
  assertEquals(blankCfg.status, 500);
  assertEquals((await blankCfg.json()).code, "config_missing");

  const malformedAndSvcHeaders = [
    "Bearer user-jwt extra-segment",
    "Bearer",
    "Basic user-jwt",
    "user-jwt",
    `Bearer ${utf8Secret}`,
    `bearer ${utf8Secret}`,
  ];
  for (const authHeader of malformedAndSvcHeaders) {
    const resp = await handleAccountDeletionRequest(
      new Request("http://localhost/request-account-deletion", {
        method: "POST",
        headers: { Authorization: authHeader },
        body: JSON.stringify({ confirmationPhrase: "DELETE" }),
      }),
      createAdapter(),
      { serviceRoleKey: utf8Secret },
    );
    assertEquals(resp.status, 401);
  }
});

Deno.test("sanitizes adapter exceptions without leaking stack frames or credentials", async () => {
  const secret = "svc-secret-leak-check";

  const authThrowResp = await handleAccountDeletionRequest(
    new Request("http://localhost/request-account-deletion", {
      method: "POST",
      headers: { Authorization: "Bearer user-jwt" },
      body: JSON.stringify({ confirmationPhrase: "DELETE" }),
    }),
    createAdapter({
      async getUserByJwt() {
        throw new Error(`GoTrue down secret=${secret}\n    at frame1`);
      },
    }),
    { serviceRoleKey: secret },
  );
  assertEquals(authThrowResp.status, 503);
  const authThrowText = await authThrowResp.text();
  if (authThrowText.includes("GoTrue") || authThrowText.includes("frame1") || authThrowText.includes(secret)) {
    throw new Error("Auth exception leaked internal details");
  }

  const rpcThrowResp = await handleAccountDeletionRequest(
    new Request("http://localhost/request-account-deletion", {
      method: "POST",
      headers: { Authorization: "Bearer user-jwt" },
      body: JSON.stringify({ confirmationPhrase: "DELETE" }),
    }),
    createAdapter({
      async requestAccountDeletionRpc() {
        throw new Error(`postgres://db secret=${secret}\n    at frame2`);
      },
    }),
    { serviceRoleKey: secret },
  );
  assertEquals(rpcThrowResp.status, 500);
  const rpcThrowText = await rpcThrowResp.text();
  if (rpcThrowText.includes("postgres") || rpcThrowText.includes("frame2") || rpcThrowText.includes(secret)) {
    throw new Error("RPC exception leaked internal details");
  }

  const recordedCleanup: Array<{ deleted: boolean; code: string | null }> = [];
  const delThrowResp = await handleAccountDeletionRequest(
    new Request("http://localhost/request-account-deletion", {
      method: "POST",
      headers: { Authorization: "Bearer user-jwt" },
      body: JSON.stringify({ confirmationPhrase: "DELETE" }),
    }),
    createAdapter({
      async deleteAuthUser() {
        throw new Error(`deleteUser timeout secret=${secret}\n    at frame3`);
      },
      async completeAuthCleanupRpc(params) {
        recordedCleanup.push({ deleted: params.p_auth_deleted, code: params.p_error_code });
        return { data: { request_id: params.p_request_id, retry_pending: true } };
      },
    }),
    { serviceRoleKey: secret },
  );
  assertEquals(delThrowResp.status, 503);
  const delThrowText = await delThrowResp.text();
  assertEquals(JSON.parse(delThrowText).code, "auth_deletion_retry_pending");
  assertEquals(recordedCleanup, [{ deleted: false, code: "auth_delete_exception" }]);
  if (delThrowText.includes("deleteUser") || delThrowText.includes("frame3") || delThrowText.includes(secret)) {
    throw new Error("Auth delete exception leaked internal details");
  }
});

Deno.test("Deno.serve entrypoint factory enforces env fail-closed, CORS/methods, adapter wiring, and mandatory serviceRoleKey", async () => {
  const missingEnvHandler = createRequestAccountDeletionEdgeHandler({
    getEnv: (k) => (k === "SUPABASE_URL" ? "https://example.supabase.co" : "   "),
    createClient() {
      throw new Error("createClient must not run when env config is incomplete");
    },
  });
  const missingCfgResp = await missingEnvHandler(
    new Request("http://localhost/request-account-deletion", { method: "POST" }),
  );
  assertEquals(missingCfgResp.status, 500);
  assertEquals((await missingCfgResp.json()).code, "config_missing");

  const rpcCalls: Array<{ fn: string; params: Record<string, unknown> | undefined; authHeader?: string }> = [];
  const deleteCalls: Array<{ uid: string; soft?: boolean }> = [];
  let signOutScope: string | undefined;

  const wiredHandler = createRequestAccountDeletionEdgeHandler({
    getEnv(name) {
      if (name === "SUPABASE_URL") return "https://example.supabase.co";
      if (name === "SUPABASE_ANON_KEY") return "anon-key";
      if (name === "SUPABASE_SERVICE_ROLE_KEY") return "svc-secret-wired";
      return undefined;
    },
    createClient(_url, key, opts) {
      const userAuthHeader = opts?.global?.headers?.Authorization;
      return {
        auth: {
          async getUser(jwt?: string) {
            if (key === "svc-secret-wired" && jwt === "user-jwt-123") {
              return { data: { user: { id: "auth-u-99" } }, error: null };
            }
            return { data: { user: null }, error: { message: "bad jwt", code: "invalid_jwt" } };
          },
          async signOut(options?: { scope?: "global" | "local" | "others" }) {
            signOutScope = options?.scope;
          },
          admin: {
            async deleteUser(uid: string, shouldSoftDelete?: boolean) {
              deleteCalls.push({ uid, soft: shouldSoftDelete });
              return { data: {}, error: { message: "User not found", status: 404 } };
            },
          },
        },
        async rpc(fn: string, params?: Record<string, unknown>) {
          rpcCalls.push({ fn, params, authHeader: userAuthHeader });
          if (fn === "request_account_deletion") {
            return {
              data: {
                request_id: "req-wired-1",
                status: "anonymized_pending_auth",
                account_status: "deleted",
                ready_for_auth_deletion: true,
              },
              error: null,
            };
          }
          return { data: { request_id: "req-wired-1", status: "completed" }, error: null };
        },
      };
    },
  });

  const optResp = await wiredHandler(new Request("http://localhost/x", { method: "OPTIONS" }));
  assertEquals(optResp.status, 204);
  assertEquals(optResp.headers.get("Access-Control-Allow-Origin"), null);

  const getResp = await wiredHandler(new Request("http://localhost/x", { method: "GET" }));
  assertEquals(getResp.status, 405);

  const svcRejected = await wiredHandler(
    new Request("http://localhost/x", {
      method: "POST",
      headers: { Authorization: "Bearer svc-secret-wired" },
      body: JSON.stringify({ confirmationPhrase: "DELETE" }),
    }),
  );
  assertEquals(svcRejected.status, 401);

  const okResp = await wiredHandler(
    new Request("http://localhost/x", {
      method: "POST",
      headers: { Authorization: "Bearer user-jwt-123" },
      body: JSON.stringify({ confirmationPhrase: "DELETE", reason: "done", idempotencyKey: "idem-9" }),
    }),
  );
  assertEquals(okResp.status, 200);
  const okBody = await okResp.json();
  assertEquals(okBody.status, "completed");
  assertEquals(signOutScope, "global");
  assertEquals(deleteCalls, [{ uid: "auth-u-99", soft: false }]);
  assertEquals(rpcCalls[0].fn, "request_account_deletion");
  assertEquals(rpcCalls[0].authHeader, "Bearer user-jwt-123");
  assertEquals(rpcCalls[1].fn, "complete_account_deletion_auth_cleanup");
  assertEquals(rpcCalls[1].params, {
    p_request_id: "req-wired-1",
    p_auth_deleted: true,
    p_error_code: null,
  });

  const emptyOptsResp = await handleAccountDeletionRequest(
    new Request("http://localhost/x", {
      method: "POST",
      headers: { Authorization: "Bearer user-jwt-123" },
    }),
    createAdapter(),
    { serviceRoleKey: "" },
  );
  assertEquals(emptyOptsResp.status, 500);
  assertEquals((await emptyOptsResp.json()).code, "config_missing");
});
