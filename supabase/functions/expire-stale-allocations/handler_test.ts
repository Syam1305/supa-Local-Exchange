import {
  type ExpireLifecycleAdapter,
  constantTimeEquals,
  createExpireStaleAllocationsEdgeHandler,
  handleExpireStaleAllocations,
} from "./handler.ts";

function assertEquals<T>(actual: T, expected: T): void {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(
      `Expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`,
    );
  }
}

function assertFalse(value: boolean, message: string): void {
  if (value) {
    throw new Error(message);
  }
}

function createSpyAdapter(
  result: { data: unknown; errorMessage?: string; errorCode?: string } = {
    data: { expired_intents: 0, expired_match_requests: 0 },
  },
): {
  adapter: ExpireLifecycleAdapter;
  getRpcCallCount: () => number;
} {
  let rpcCallCount = 0;
  return {
    adapter: {
      async expireStaleLifecycleRecordsRpc() {
        rpcCallCount += 1;
        return result;
      },
    },
    getRpcCallCount: () => rpcCallCount,
  };
}

const SYNTHETIC_SERVICE_ROLE_KEY = "Synthetic-Service-Role-Key-AbC123";
const ENDPOINT_URL = "http://localhost/expire-stale-allocations";

Deno.test("1. accepts valid service-role Bearer token", async () => {
  const { adapter, getRpcCallCount } = createSpyAdapter({
    data: { expired_intents: 1 },
  });

  const response = await handleExpireStaleAllocations(
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY}`,
      },
    }),
    adapter,
    { serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY },
  );

  assertEquals(response.status, 200);
  const body = await response.json();
  assertEquals(body.ok, true);
  assertEquals(body.summary, { expired_intents: 1 });
  assertEquals(getRpcCallCount(), 1);
});

Deno.test("2. rejects missing Authorization header with 401", async () => {
  const { adapter, getRpcCallCount } = createSpyAdapter();

  const response = await handleExpireStaleAllocations(
    new Request(ENDPOINT_URL, { method: "POST" }),
    adapter,
    { serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY },
  );

  assertEquals(response.status, 401);
  assertEquals(await response.json(), {
    error: "Service role authorization required.",
    code: "unauthorized",
  });
  assertEquals(getRpcCallCount(), 0);
});

Deno.test("3. rejects invalid tokens with 401", async () => {
  const invalidHeaders = [
    "Bearer wrong-service-role-token",
    "Bearer user-jwt-header.payload.signature",
    `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY}-extra`,
    `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY.slice(0, -1)}`,
  ];

  for (const header of invalidHeaders) {
    const { adapter, getRpcCallCount } = createSpyAdapter();
    const response = await handleExpireStaleAllocations(
      new Request(ENDPOINT_URL, {
        method: "POST",
        headers: { Authorization: header },
      }),
      adapter,
      { serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY },
    );

    assertEquals(response.status, 401);
    assertEquals(await response.json(), {
      error: "Service role authorization required.",
      code: "unauthorized",
    });
    assertEquals(getRpcCallCount(), 0);
  }
});

Deno.test("4. rejects empty Bearer tokens with 401", async () => {
  const emptyHeaders = [
    "",
    "   ",
    "Bearer",
    "Bearer ",
    "Bearer    ",
  ];

  for (const header of emptyHeaders) {
    const { adapter, getRpcCallCount } = createSpyAdapter();
    const response = await handleExpireStaleAllocations(
      new Request(ENDPOINT_URL, {
        method: "POST",
        headers: { Authorization: header },
      }),
      adapter,
      { serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY },
    );

    assertEquals(response.status, 401);
    assertEquals(await response.json(), {
      error: "Service role authorization required.",
      code: "unauthorized",
    });
    assertEquals(getRpcCallCount(), 0);
  }
});

Deno.test("5. rejects malformed Bearer headers with 401", async () => {
  const malformedHeaders = [
    `Bearer${SYNTHETIC_SERVICE_ROLE_KEY}`,
    `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY} extra-segment`,
    `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY}\textra`,
    `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY}, Bearer ${SYNTHETIC_SERVICE_ROLE_KEY}`,
    SYNTHETIC_SERVICE_ROLE_KEY,
  ];

  for (const header of malformedHeaders) {
    const { adapter, getRpcCallCount } = createSpyAdapter();
    const response = await handleExpireStaleAllocations(
      new Request(ENDPOINT_URL, {
        method: "POST",
        headers: { Authorization: header },
      }),
      adapter,
      { serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY },
    );

    assertEquals(response.status, 401);
    assertEquals(await response.json(), {
      error: "Service role authorization required.",
      code: "unauthorized",
    });
    assertEquals(getRpcCallCount(), 0);
  }
});

Deno.test("6. rejects wrong authorization schemes with 401", async () => {
  const wrongSchemes = [
    `Basic ${SYNTHETIC_SERVICE_ROLE_KEY}`,
    `Token ${SYNTHETIC_SERVICE_ROLE_KEY}`,
    `ApiKey ${SYNTHETIC_SERVICE_ROLE_KEY}`,
  ];

  for (const header of wrongSchemes) {
    const { adapter, getRpcCallCount } = createSpyAdapter();
    const response = await handleExpireStaleAllocations(
      new Request(ENDPOINT_URL, {
        method: "POST",
        headers: { Authorization: header },
      }),
      adapter,
      { serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY },
    );

    assertEquals(response.status, 401);
    assertEquals(await response.json(), {
      error: "Service role authorization required.",
      code: "unauthorized",
    });
    assertEquals(getRpcCallCount(), 0);
  }
});

Deno.test("7. rejects incorrect token casing with 401", async () => {
  const alteredCasingTokens = [
    SYNTHETIC_SERVICE_ROLE_KEY.toLowerCase(),
    SYNTHETIC_SERVICE_ROLE_KEY.toUpperCase(),
    "synthetic-Service-Role-Key-AbC123",
  ];

  for (const alteredToken of alteredCasingTokens) {
    const { adapter, getRpcCallCount } = createSpyAdapter();
    const response = await handleExpireStaleAllocations(
      new Request(ENDPOINT_URL, {
        method: "POST",
        headers: { Authorization: `Bearer ${alteredToken}` },
      }),
      adapter,
      { serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY },
    );

    assertEquals(response.status, 401);
    assertEquals(await response.json(), {
      error: "Service role authorization required.",
      code: "unauthorized",
    });
    assertEquals(getRpcCallCount(), 0);
  }
});

Deno.test("8. handles RPC failures cleanly without leaking internals or secrets", async () => {
  const { adapter, getRpcCallCount } = createSpyAdapter({
    data: null,
    errorMessage: "permission denied for function expire_stale_lifecycle_records",
    errorCode: "42501",
  });

  const response = await handleExpireStaleAllocations(
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: { Authorization: `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY}` },
    }),
    adapter,
    { serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY },
  );

  assertEquals(response.status, 500);
  const rawBody = await response.text();
  assertEquals(JSON.parse(rawBody), {
    error: "Expiry sweep failed",
    code: "expiry_sweep_failed",
  });
  assertFalse(
    rawBody.includes("permission denied"),
    "Database error details must not be exposed in HTTP 500 payload",
  );
  assertFalse(
    rawBody.includes(SYNTHETIC_SERVICE_ROLE_KEY),
    "Service role key must never appear in error payload",
  );
  assertEquals(getRpcCallCount(), 1);
});

Deno.test("9. returns full summary on successful RPC invocation and rejects non-POST methods", async () => {
  const { adapter: methodAdapter, getRpcCallCount: getMethodCalls } =
    createSpyAdapter();
  const getResponse = await handleExpireStaleAllocations(
    new Request(ENDPOINT_URL, {
      method: "GET",
      headers: { Authorization: `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY}` },
    }),
    methodAdapter,
    { serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY },
  );
  assertEquals(getResponse.status, 405);
  assertEquals(await getResponse.json(), {
    error: "Method not allowed",
    code: "method_not_allowed",
  });
  assertEquals(getMethodCalls(), 0);

  const summary = {
    expired_intents: 4,
    expired_match_requests: 3,
    expired_allocations: 2,
    expired_location_shares: 1,
  };
  const { adapter, getRpcCallCount } = createSpyAdapter({ data: summary });
  const postResponse = await handleExpireStaleAllocations(
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: { Authorization: `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY}` },
    }),
    adapter,
    { serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY },
  );

  assertEquals(postResponse.status, 200);
  assertEquals(await postResponse.json(), {
    ok: true,
    summary,
  });
  assertEquals(getRpcCallCount(), 1);
});

Deno.test("10. unauthorized requests and missing server secret never invoke expire_stale_lifecycle_records", async () => {
  const { adapter: emptyConfigAdapter, getRpcCallCount: getEmptyConfigCalls } =
    createSpyAdapter();
  const misconfigured = await handleExpireStaleAllocations(
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: { Authorization: `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY}` },
    }),
    emptyConfigAdapter,
    { serviceRoleKey: "" },
  );
  assertEquals(misconfigured.status, 500);
  assertEquals(await misconfigured.json(), {
    error: "Server configuration missing",
    code: "config_missing",
  });
  assertEquals(getEmptyConfigCalls(), 0);

  const { adapter, getRpcCallCount } = createSpyAdapter();
  const unauthorizedRequests = [
    new Request(ENDPOINT_URL, { method: "POST" }),
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: { Authorization: "Bearer " },
    }),
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: { Authorization: `Basic ${SYNTHETIC_SERVICE_ROLE_KEY}` },
    }),
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY.toLowerCase()}`,
      },
    }),
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: { Authorization: `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY} junk` },
    }),
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: { Authorization: "Bearer invalid-token" },
    }),
  ];

  for (const req of unauthorizedRequests) {
    const resp = await handleExpireStaleAllocations(req, adapter, {
      serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY,
    });
    assertEquals(resp.status, 401);
    const bodyText = await resp.text();
    assertFalse(
      bodyText.includes(SYNTHETIC_SERVICE_ROLE_KEY),
      "Service role key must never appear in unauthorized responses",
    );
  }

  assertEquals(getRpcCallCount(), 0);
});

Deno.test("11. accepts lowercase RFC-compatible bearer scheme while preserving token case sensitivity", async () => {
  const { adapter, getRpcCallCount } = createSpyAdapter({
    data: { expired_intents: 2 },
  });

  const validLowercaseScheme = await handleExpireStaleAllocations(
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: { Authorization: `bearer ${SYNTHETIC_SERVICE_ROLE_KEY}` },
    }),
    adapter,
    { serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY },
  );

  assertEquals(validLowercaseScheme.status, 200);
  assertEquals(await validLowercaseScheme.json(), {
    ok: true,
    summary: { expired_intents: 2 },
  });
  assertEquals(getRpcCallCount(), 1);

  const { adapter: badCaseAdapter, getRpcCallCount: getBadCaseCalls } =
    createSpyAdapter();
  const wrongTokenCase = await handleExpireStaleAllocations(
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: {
        Authorization: `bearer ${SYNTHETIC_SERVICE_ROLE_KEY.toLowerCase()}`,
      },
    }),
    badCaseAdapter,
    { serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY },
  );

  assertEquals(wrongTokenCase.status, 401);
  assertEquals(await wrongTokenCase.json(), {
    error: "Service role authorization required.",
    code: "unauthorized",
  });
  assertEquals(getBadCaseCalls(), 0);
});

Deno.test("12. rejects explicit OPTIONS requests with 405 and zero CORS headers", async () => {
  const { adapter, getRpcCallCount } = createSpyAdapter();

  const response = await handleExpireStaleAllocations(
    new Request(ENDPOINT_URL, {
      method: "OPTIONS",
      headers: { Authorization: `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY}` },
    }),
    adapter,
    { serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY },
  );

  assertEquals(response.status, 405);
  assertEquals(await response.json(), {
    error: "Method not allowed",
    code: "method_not_allowed",
  });
  assertEquals(response.headers.get("Access-Control-Allow-Origin"), null);
  assertEquals(getRpcCallCount(), 0);
});

Deno.test("13. rejects whitespace-only service role key fail-closed with 500", async () => {
  const authHeaders = [
    `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY}`,
    "Bearer    ",
  ];

  for (const authHeader of authHeaders) {
    const { adapter, getRpcCallCount } = createSpyAdapter();
    const response = await handleExpireStaleAllocations(
      new Request(ENDPOINT_URL, {
        method: "POST",
        headers: { Authorization: authHeader },
      }),
      adapter,
      { serviceRoleKey: "   " },
    );

    assertEquals(response.status, 500);
    assertEquals(await response.json(), {
      error: "Server configuration missing",
      code: "config_missing",
    });
    assertEquals(getRpcCallCount(), 0);
  }
});

Deno.test("14. catches thrown RPC exceptions cleanly without leaking errors, stack traces, or secrets", async () => {
  let rpcCallCount = 0;
  const throwingAdapter: ExpireLifecycleAdapter = {
    async expireStaleLifecycleRecordsRpc() {
      rpcCallCount += 1;
      throw new Error(
        `ECONNREFUSED postgresql://db secret=${SYNTHETIC_SERVICE_ROLE_KEY}\n    at internalFrame`,
      );
    },
  };

  const response = await handleExpireStaleAllocations(
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: { Authorization: `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY}` },
    }),
    throwingAdapter,
    { serviceRoleKey: SYNTHETIC_SERVICE_ROLE_KEY },
  );

  assertEquals(response.status, 500);
  const rawBody = await response.text();
  assertEquals(JSON.parse(rawBody), {
    error: "Expiry sweep failed",
    code: "expiry_sweep_failed",
  });
  assertFalse(
    rawBody.includes("ECONNREFUSED"),
    "Transport exception text must not leak in HTTP 500 body",
  );
  assertFalse(
    rawBody.includes("internalFrame"),
    "Stack trace frame must not leak in HTTP 500 body",
  );
  assertFalse(
    rawBody.includes(SYNTHETIC_SERVICE_ROLE_KEY),
    "Service role key must never appear in exception payload",
  );
  assertEquals(rpcCallCount, 1);
});

Deno.test("15. handles UTF-8 multi-byte secret bytes consistently in constantTimeEquals", async () => {
  // Fetch headers accept WhatWG ByteString (<= U+00FF); \u00e9 tests 2-byte UTF-8 vs 1-byte \u0065
  const headerUtf8Key = "svc-role-\u00e9-utf8-key";
  const equalLengthHeaderMismatch = "svc-role-\u0065-utf8-key";

  const { adapter: badAdapter, getRpcCallCount: getBadCalls } = createSpyAdapter();
  const mismatch = await handleExpireStaleAllocations(
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: { Authorization: `Bearer ${equalLengthHeaderMismatch}` },
    }),
    badAdapter,
    { serviceRoleKey: headerUtf8Key },
  );
  assertEquals(mismatch.status, 401);
  assertEquals(getBadCalls(), 0);

  const { adapter: okAdapter, getRpcCallCount: getOkCalls } = createSpyAdapter();
  const valid = await handleExpireStaleAllocations(
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: { Authorization: `Bearer ${headerUtf8Key}` },
    }),
    okAdapter,
    { serviceRoleKey: headerUtf8Key },
  );
  assertEquals(valid.status, 200);
  assertEquals(getOkCalls(), 1);

  // Verify 3-byte UTF-8 code points (> U+00FF) directly at constantTimeEquals
  const snowmanSecret = "svc-role-\u00e9-\u2603-key";
  assertEquals(constantTimeEquals(snowmanSecret, snowmanSecret), true);
  assertEquals(constantTimeEquals("svc-role-\u00e9-\u2602-key", snowmanSecret), false);
});

Deno.test("16. Deno.serve entrypoint factory enforces env vars, method policy, auth boundary, and RPC wiring", async () => {
  const missingEnvHandler = createExpireStaleAllocationsEdgeHandler({
    getEnv: () => "",
    createClient() {
      throw new Error("createClient must not execute when env missing");
    },
  });
  const missingResp = await missingEnvHandler(new Request(ENDPOINT_URL, { method: "POST" }));
  assertEquals(missingResp.status, 500);
  assertEquals((await missingResp.json()).code, "config_missing");

  const rpcCalls: string[] = [];
  const wiredHandler = createExpireStaleAllocationsEdgeHandler({
    getEnv(name) {
      if (name === "SUPABASE_URL") return "https://example.supabase.co";
      if (name === "SUPABASE_SERVICE_ROLE_KEY") return SYNTHETIC_SERVICE_ROLE_KEY;
      return undefined;
    },
    createClient() {
      return {
        async rpc(fn: string) {
          rpcCalls.push(fn);
          return { data: { expired_intents: 2 }, error: null };
        },
      };
    },
  });

  const optResp = await wiredHandler(new Request(ENDPOINT_URL, { method: "OPTIONS" }));
  assertEquals(optResp.status, 405);
  assertEquals(optResp.headers.get("Access-Control-Allow-Origin"), null);

  const badAuth = await wiredHandler(
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: { Authorization: "Bearer wrong-key" },
    }),
  );
  assertEquals(badAuth.status, 401);
  assertEquals(rpcCalls.length, 0);

  const okResp = await wiredHandler(
    new Request(ENDPOINT_URL, {
      method: "POST",
      headers: { Authorization: `Bearer ${SYNTHETIC_SERVICE_ROLE_KEY}` },
    }),
  );
  assertEquals(okResp.status, 200);
  assertEquals(await okResp.json(), { ok: true, summary: { expired_intents: 2 } });
  assertEquals(rpcCalls, ["expire_stale_lifecycle_records"]);
});
