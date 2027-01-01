import {
  type PendingAuthDeletionItem,
  type PendingRetentionDeletionItem,
  type ReconcileAdapter,
  createReconcileAccountDeletionsEdgeHandler,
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

Deno.test("L-02 hardening enforces strict Bearer parsing, token casing, OPTIONS 405, whitespace secret 500, and lowercase bearer compatibility", async () => {
  let leaseCalled = false;
  const spyOverrides: Partial<ReconcileAdapter> = {
    async acquireWorkerLease() {
      leaseCalled = true;
      return { acquired: false };
    },
  };

  const optionsResp = await handleReconcileAccountDeletions(
    new Request("http://localhost/reconcile-account-deletions", {
      method: "OPTIONS",
      headers: { Authorization: `Bearer ${SVC}` },
    }),
    createAdapter([], spyOverrides),
    { serviceRoleKey: SVC },
  );
  assertEquals(optionsResp.status, 405);

  const blankKeyResp = await handleReconcileAccountDeletions(
    new Request("http://localhost/reconcile-account-deletions", {
      method: "POST",
      headers: { Authorization: `Bearer ${SVC}` },
    }),
    createAdapter([], spyOverrides),
    { serviceRoleKey: "   " },
  );
  assertEquals(blankKeyResp.status, 500);
  assertEquals((await blankKeyResp.json()).code, "config_missing");

  const rejectedHeaders = [
    "Bearer ",
    `Basic ${SVC}`,
    `Bearer ${SVC} extra-segment`,
    `Bearer ${SVC.toUpperCase()}`,
  ];
  for (const authHeader of rejectedHeaders) {
    const resp = await handleReconcileAccountDeletions(
      new Request("http://localhost/reconcile-account-deletions", {
        method: "POST",
        headers: { Authorization: authHeader },
      }),
      createAdapter([], spyOverrides),
      { serviceRoleKey: SVC },
    );
    assertEquals(resp.status, 401);
  }
  assertEquals(leaseCalled, false);

  const lowercaseSchemeResp = await handleReconcileAccountDeletions(
    new Request("http://localhost/reconcile-account-deletions", {
      method: "POST",
      headers: { Authorization: `bearer ${SVC}` },
    }),
    createAdapter([]),
    { serviceRoleKey: SVC, runId: "run-rfc-scheme" },
  );
  assertEquals(lowercaseSchemeResp.status, 200);
  assertEquals((await lowercaseSchemeResp.json()).ok, true);
});

Deno.test("validates UTF-8 byte secrets, equal/unequal-length rejections, and non-object JSON payloads", async () => {
  const utf8Secret = "svc-\u00e9-utf8-key";
  const wrongUtf8SameCodePoints = "svc-\u0065-utf8-key";

  const badSecret = await handleReconcileAccountDeletions(
    new Request("http://localhost/reconcile-account-deletions", {
      method: "POST",
      headers: { Authorization: `Bearer ${wrongUtf8SameCodePoints}` },
    }),
    createAdapter([]),
    { serviceRoleKey: utf8Secret },
  );
  assertEquals(badSecret.status, 401);

  const okUtf8 = await handleReconcileAccountDeletions(
    new Request("http://localhost/reconcile-account-deletions", {
      method: "POST",
      headers: { Authorization: `Bearer ${utf8Secret}` },
    }),
    createAdapter([]),
    { serviceRoleKey: utf8Secret, runId: "run-utf8-ok" },
  );
  assertEquals(okUtf8.status, 200);

  const arrayBody = await handleReconcileAccountDeletions(
    new Request("http://localhost/reconcile-account-deletions", {
      method: "POST",
      headers: { Authorization: `Bearer ${SVC}` },
      body: JSON.stringify([1, 2, 3]),
    }),
    createAdapter([]),
    { serviceRoleKey: SVC, runId: "run-arr-400" },
  );
  assertEquals(arrayBody.status, 400);
  assertEquals((await arrayBody.json()).code, "invalid_payload");
});

Deno.test("catches thrown adapter exceptions without leaking internals and always releases lease", async () => {
  const leaseThrow = await handleReconcileAccountDeletions(
    new Request("http://localhost/reconcile-account-deletions", {
      method: "POST",
      headers: { Authorization: `Bearer ${SVC}` },
    }),
    createAdapter([], {
      async acquireWorkerLease() {
        throw new Error(`pg error secret=${SVC}\n    at leaseFrame`);
      },
    }),
    { serviceRoleKey: SVC, runId: "run-lease-throw" },
  );
  assertEquals(leaseThrow.status, 500);
  const leaseThrowText = await leaseThrow.text();
  if (leaseThrowText.includes("pg error") || leaseThrowText.includes("leaseFrame") || leaseThrowText.includes(SVC)) {
    throw new Error("Lease exception leaked sensitive details");
  }

  let released = false;
  const itemThrow = await handleReconcileAccountDeletions(
    new Request("http://localhost/reconcile-account-deletions", {
      method: "POST",
      headers: { Authorization: `Bearer ${SVC}` },
    }),
    createAdapter(
      [{ request_id: "req-throw", auth_user_id_snapshot: "uid-throw" }],
      {
        async releaseWorkerLease() {
          released = true;
        },
        async processPendingDeletion() {
          throw new Error(`ret throw secret=${SVC}\n    at retFrame`);
        },
        async deleteAuthUser() {
          throw new Error(`del throw secret=${SVC}\n    at delFrame`);
        },
      },
      [{ request_id: "ret-throw" }],
    ),
    { serviceRoleKey: SVC, runId: "run-item-throw" },
  );
  assertEquals(itemThrow.status, 207);
  const itemText = await itemThrow.text();
  const parsed = JSON.parse(itemText);
  assertEquals(parsed.retention_failed, 1);
  assertEquals(parsed.retry_pending, 1);
  assertEquals(released, true);
  if (itemText.includes("ret throw") || itemText.includes("del throw") || itemText.includes(SVC)) {
    throw new Error("Item exception leaked sensitive details");
  }
});

Deno.test("Deno.serve entrypoint factory validates env, RPC adapter wiring, lease release, and auth 404 recovery", async () => {
  const missingHandler = createReconcileAccountDeletionsEdgeHandler({
    getEnv: () => "   ",
    createClient() {
      throw new Error("createClient must not execute when env missing");
    },
  });
  const cfgResp = await missingHandler(new Request("http://localhost/rec", { method: "POST" }));
  assertEquals(cfgResp.status, 500);
  assertEquals((await cfgResp.json()).code, "config_missing");

  const rpcLog: Array<{ fn: string; params: Record<string, unknown> | undefined }> = [];
  const wiredHandler = createReconcileAccountDeletionsEdgeHandler({
    getEnv(name) {
      if (name === "SUPABASE_URL") return "https://example.supabase.co";
      if (name === "SUPABASE_SERVICE_ROLE_KEY") return SVC;
      return undefined;
    },
    createClient() {
      return {
        auth: {
          admin: {
            async getUserById(uid: string) {
              if (uid === "uid-soft") {
                return { data: { user: { deleted_at: "2026-12-30T00:00:00Z" } }, error: null };
              }
              return { data: { user: null }, error: { message: "User not found", status: 404 } };
            },
            async deleteUser() {
              return { data: {}, error: null };
            },
          },
        },
        async rpc(fn: string, params?: Record<string, unknown>) {
          rpcLog.push({ fn, params });
          if (fn === "acquire_account_deletion_worker_lease") {
            return { data: { acquired: true }, error: null };
          }
          if (fn === "list_pending_retention_account_deletions") {
            return { data: [], error: null };
          }
          if (fn === "list_account_deletions_pending_auth") {
            return {
              data: [{ request_id: "req-wired-missing", auth_user_id_snapshot: "uid-soft" }],
              error: null,
            };
          }
          return { data: { ok: true }, error: null };
        },
      };
    },
  });

  const optResp = await wiredHandler(new Request("http://localhost/rec", { method: "OPTIONS" }));
  assertEquals(optResp.status, 405);
  assertEquals(optResp.headers.get("Access-Control-Allow-Origin"), null);

  const okResp = await wiredHandler(
    new Request("http://localhost/rec", {
      method: "POST",
      headers: { Authorization: `Bearer ${SVC}` },
    }),
  );
  assertEquals(okResp.status, 200);
  const body = await okResp.json();
  assertEquals(body.ok, true);
  assertEquals(body.already_missing_completed, 1);
  assertEquals(
    rpcLog.map((r) => r.fn),
    [
      "acquire_account_deletion_worker_lease",
      "list_pending_retention_account_deletions",
      "list_account_deletions_pending_auth",
      "complete_account_deletion_auth_cleanup",
      "release_account_deletion_worker_lease",
    ],
  );
});
