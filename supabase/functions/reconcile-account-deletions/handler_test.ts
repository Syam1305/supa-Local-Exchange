import {
  type PendingAuthDeletionItem,
  type ReconcileAdapter,
  handleReconcileAccountDeletions,
} from "./handler.ts";

function assertEquals<T>(actual: T, expected: T): void {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`Expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
  }
}

function createAdapter(
  items: PendingAuthDeletionItem[],
  overrides: Partial<ReconcileAdapter> = {},
): ReconcileAdapter {
  return {
    async listPendingAuthDeletions() {
      return { items };
    },
    async getAuthUserById() {
      return { exists: true, deletedAt: null };
    },
    async deleteAuthUser() {
      return { deleted: true };
    },
    async completeAuthCleanupRpc(params) {
      return { data: { request_id: params.p_request_id, status: "completed" } };
    },
    ...overrides,
  };
}

const SVC = "service-role-secret";

Deno.test("rejects missing or non-service-role authorization", async () => {
  const noAuth = await handleReconcileAccountDeletions(
    new Request("http://localhost/reconcile-account-deletions", { method: "POST" }),
    createAdapter([]),
    { serviceRoleKey: SVC },
  );
  assertEquals(noAuth.status, 401);

  const userJwt = await handleReconcileAccountDeletions(
    new Request("http://localhost/reconcile-account-deletions", {
      method: "POST",
      headers: { Authorization: "Bearer user-jwt-not-allowed" },
    }),
    createAdapter([]),
    { serviceRoleKey: SVC },
  );
  assertEquals(userJwt.status, 401);
});

Deno.test("retries and completes when Auth user still exists, handles already-missing Auth, and survives cleanup RPC failure", async () => {
  const cleaned: Array<{ id: string; deleted: boolean; err: string | null }> = [];
  const items: PendingAuthDeletionItem[] = [
    { request_id: "req-still-exists", auth_user_id_snapshot: "uid-1" },
    { request_id: "req-already-gone", auth_user_id_snapshot: "uid-2" },
    { request_id: "req-rpc-fails", auth_user_id_snapshot: "uid-3" },
  ];
  const resp = await handleReconcileAccountDeletions(
    new Request("http://localhost/reconcile-account-deletions", {
      method: "POST",
      headers: { Authorization: `Bearer ${SVC}` },
    }),
    createAdapter(items, {
      async getAuthUserById(uid) {
        if (uid === "uid-2") return { exists: false };
        return { exists: true, deletedAt: null };
      },
      async deleteAuthUser(uid) {
        return { deleted: true };
      },
      async completeAuthCleanupRpc(params) {
        cleaned.push({
          id: params.p_request_id,
          deleted: params.p_auth_deleted,
          err: params.p_error_code,
        });
        if (params.p_request_id === "req-rpc-fails" && params.p_auth_deleted) {
          return { data: null, errorMessage: "rpc_timeout" };
        }
        return { data: { request_id: params.p_request_id, status: "completed" } };
      },
    }),
    { serviceRoleKey: SVC },
  );

  assertEquals(resp.status, 207);
  const body = await resp.json();
  assertEquals(body.completed, 1);
  assertEquals(body.already_missing_completed, 1);
  assertEquals(body.failed, 1);
  assertEquals(cleaned.length, 4);
});
