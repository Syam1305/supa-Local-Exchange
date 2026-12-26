import {
  type PendingAuthDeletionItem,
  type PendingRetentionDeletionItem,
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
  retentionItems: PendingRetentionDeletionItem[] = [],
): ReconcileAdapter {
  return {
    async acquireWorkerLease() {
      return { acquired: true };
    },
    async releaseWorkerLease() {},
    async listPendingRetentionDeletions() {
      return { items: retentionItems };
    },
    async processPendingDeletion(requestId) {
      return { status: "pending_retention", readyForAuthDeletion: false };
    },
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

Deno.test("DEF-03 skips overlapping worker cleanly when lease is already held", async () => {
  let listCalled = false;
  let releaseCalled = false;
  const resp = await handleReconcileAccountDeletions(
    new Request("http://localhost/reconcile-account-deletions", {
      method: "POST",
      headers: { Authorization: `Bearer ${SVC}` },
    }),
    createAdapter([], {
      async acquireWorkerLease() {
        return { acquired: false };
      },
      async releaseWorkerLease() {
        releaseCalled = true;
      },
      async listPendingRetentionDeletions() {
        listCalled = true;
        return { items: [] };
      },
      async listPendingAuthDeletions() {
        listCalled = true;
        return { items: [] };
      },
    }),
    { serviceRoleKey: SVC, runId: "run-overlap-1" },
  );
  assertEquals(resp.status, 200);
  const body = await resp.json();
  assertEquals(body.skipped, true);
  assertEquals(body.reason, "worker_lease_active");
  assertEquals(listCalled, false);
  assertEquals(releaseCalled, false);
});

Deno.test("DEF-03 processes eligible pending_retention, skips concurrent cancel races, and completes Auth cleanup + releases lease", async () => {
  const authQueue: PendingAuthDeletionItem[] = [];
  let releasedRunId = "";

  const resp = await handleReconcileAccountDeletions(
    new Request("http://localhost/reconcile-account-deletions", {
      method: "POST",
      headers: { Authorization: `Bearer ${SVC}` },
    }),
    createAdapter(
      authQueue,
      {
        async releaseWorkerLease(runId) {
          releasedRunId = runId;
        },
        async processPendingDeletion(requestId) {
          if (requestId === "ret-eligible") {
            authQueue.push({
              request_id: "ret-eligible",
              auth_user_id_snapshot: "uid-ret-1",
            });
            return { status: "anonymized_pending_auth", readyForAuthDeletion: true };
          }
          if (requestId === "ret-cancelled-race") {
            return {
              errorMessage: "INVALID_DELETION_STATE: Request cannot be processed from state cancelled",
              errorCode: "42501",
            };
          }
          return { status: "pending_retention", readyForAuthDeletion: false };
        },
        async listPendingAuthDeletions() {
          return { items: authQueue };
        },
      },
      [
        { request_id: "ret-eligible" },
        { request_id: "ret-still-blocked" },
        { request_id: "ret-cancelled-race" },
      ],
    ),
    { serviceRoleKey: SVC, runId: "run-ret-1" },
  );

  assertEquals(resp.status, 200);
  const body = await resp.json();
  assertEquals(body.ok, true);
  assertEquals(body.retention_scanned, 3);
  assertEquals(body.retention_transitioned, 1);
  assertEquals(body.retention_still_blocked, 1);
  assertEquals(body.retention_skipped_race, 1);
  assertEquals(body.completed, 1);
  assertEquals(releasedRunId, "run-ret-1");
});

Deno.test("retries and completes when Auth user still exists, handles already-missing Auth, survives cleanup RPC failure, and releases lease", async () => {
  const cleaned: Array<{ id: string; deleted: boolean; err: string | null }> = [];
  let released = false;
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
      async releaseWorkerLease() {
        released = true;
      },
      async getAuthUserById(uid) {
        if (uid === "uid-2") return { exists: false };
        return { exists: true, deletedAt: null };
      },
      async deleteAuthUser() {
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
    { serviceRoleKey: SVC, runId: "run-mixed-1" },
  );

  assertEquals(resp.status, 207);
  const body = await resp.json();
  assertEquals(body.completed, 1);
  assertEquals(body.already_missing_completed, 1);
  assertEquals(body.failed, 1);
  assertEquals(cleaned.length, 4);
  assertEquals(released, true);
});

Deno.test("DEF-03 records retry_pending on transient getAuthUserById/deleteAuthUser errors, reports 207 on retention process failure, and always releases lease", async () => {
  const errRecorded: Array<{ id: string; deleted: boolean; err: string | null }> = [];
  let releasedRunId = "";

  const resp = await handleReconcileAccountDeletions(
    new Request("http://localhost/reconcile-account-deletions", {
      method: "POST",
      headers: { Authorization: `Bearer ${SVC}` },
    }),
    createAdapter(
      [
        { request_id: "req-lookup-err", auth_user_id_snapshot: "uid-lkp" },
        { request_id: "req-delete-err", auth_user_id_snapshot: "uid-del" },
      ],
      {
        async releaseWorkerLease(runId) {
          releasedRunId = runId;
        },
        async processPendingDeletion() {
          return {
            errorMessage: "unexpected_db_error",
            errorCode: "XX000",
          };
        },
        async getAuthUserById(uid) {
          if (uid === "uid-lkp") {
            return { exists: false, errorCode: "http_502" };
          }
          return { exists: true, deletedAt: null };
        },
        async deleteAuthUser() {
          return { deleted: false, errorCode: "http_503" };
        },
        async completeAuthCleanupRpc(params) {
          errRecorded.push({
            id: params.p_request_id,
            deleted: params.p_auth_deleted,
            err: params.p_error_code,
          });
          return { data: { request_id: params.p_request_id, retry_pending: true } };
        },
      },
      [{ request_id: "ret-proc-fail" }],
    ),
    { serviceRoleKey: SVC, runId: "run-transient-1" },
  );

  assertEquals(resp.status, 207);
  const body = await resp.json();
  assertEquals(body.ok, false);
  assertEquals(body.retention_failed, 1);
  assertEquals(body.retry_pending, 2);
  assertEquals(errRecorded, [
    { id: "req-lookup-err", deleted: false, err: "http_502" },
    { id: "req-delete-err", deleted: false, err: "http_503" },
  ]);
  assertEquals(releasedRunId, "run-transient-1");
});
