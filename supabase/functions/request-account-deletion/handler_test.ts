import {
  type AuthClientAdapter,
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
  );

  assertEquals(resp.status, 503);
  const body = await resp.json();
  assertEquals(body.status, "anonymized_pending_auth");
  assertEquals(body.auth_deleted, true);
  assertEquals(body.retry_pending, true);
  assertEquals(body.code, "auth_cleanup_finalization_pending");
  assertEquals(cleanupAttempts, [true, false]);
});
