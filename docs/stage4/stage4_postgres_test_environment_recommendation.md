# LocalExchange — Stage 4 PostgreSQL Test Environment Recommendation

**Date:** 2026-12-20  
**Workspace:** `C:\Projects\LocalExchange`  
**Final Verdict:** **`READY FOR OWNER APPROVAL — DISPOSABLE DATABASE IDENTIFIED`**

---

## 1. Recommended Disposable Test Target

Recommend provisioning **`DISPOSABLE_ISOLATED_PG17_TARGET`**: a dedicated, newly created ephemeral **PostgreSQL `17.12`** container (`lex_pg17_stage4_verify`) launched from the already-cached local image `public.ecr.aws/supabase/postgres:17.12.0.002` (`0b64586fb841`) inside an isolated `--internal` Docker network (`lex_stage4_isolated_net`).

### Connection Target & Spec (Without Credentials)
- **Container Name:** `lex_pg17_stage4_verify`
- **Network:** Isolated internal bridge network `lex_stage4_isolated_net` (`--internal`, zero outbound WAN/LAN access)
- **Host / Endpoint:** `lex_pg17_stage4_verify:5432` (via `docker exec` or internal network DNS only — **zero `-p` host port bindings**)
- **Database:** `postgres`
- **PostgreSQL Version:** `17.12` (exact match to Cloud staging `odfnltinkpjwsafvjbon`)
- **Required Extensions (verified bundled in `17.12.0.002`):** `postgis` (`3.3.7`), `pgcrypto`, `uuid-ossp`, `pg_cron` (preloaded via `shared_preload_libraries`)
- **Credentials Policy:** Ephemeral in-memory password generated at container creation, never written to repo files or logs, container destroyed with `docker rm -f` immediately after verification.

### Why Neither Existing Local Database May Be Used
- **`LOCAL_SUPABASE_PG15` (`supabase_db_local_exchange`)** is **`PROTECTED`**: it contains `37` user accounts (`4` intents, `1` allocation), exposes host port `54322` on `0.0.0.0`, runs PostgreSQL `15.20` (incompatible with runtime PG `17` `REVOKE MAINTAIN` checks), and sits at `29` migrations (missing `20261218000000_stage_4_2_f_cld_03_option_a.sql`).
- **`NATIVE_WINDOWS_PG18` (`postgresql-x64-18`)** is **`PROTECTED`**: standalone Windows PostgreSQL `18.4` (`PID 7372`, `0.0.0.0:5432`), external ownership, non-Supabase roles/extensions.
- **`CLOUD_STAGING` (`odfnltinkpjwsafvjbon`)** is **`PROTECTED`**: production-linked remote Cloud staging (`30` applied migrations).

---

## 2. Phase 3 — Migration Compatibility & Replay Analysis (`31` Local Files)

Static inspection of all `31` files in `supabase/migrations/` and [20261220150000_day3_conversations_and_chat_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql):

1. **Sequential Parity (`30` Cloud -> `31` Local):** No numbering conflicts (`202611270001` through `20261220150000`).
2. **Mandatory Prerequisite Chain for `20261220150000`:**
   - [20261220150000_day3_conversations_and_chat_rpcs.sql:L1098](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql#L1098) (`send_exchange_message`) calls **`private.is_blocked_pair(UUID, UUID)`**, which was introduced in **`20261218000000_stage_4_2_f_cld_03_option_a.sql`** (`migration #30`).
   - [20261220150000_day3_conversations_and_chat_rpcs.sql:L567](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql#L567) (`respond_to_match_request`) calls `public.is_blocked_pair(UUID, UUID)` as `SECURITY DEFINER` (`postgres`), which also relies on `20261218000000` preserving `postgres` / `service_role` `EXECUTE` while revoking `PUBLIC`/`anon`/`authenticated`.
   - `20261220150000` also depends on `_idempotency_request_hash`, `_idempotency_prepare`, `_idempotency_store` (`20261210160000`), `conversations` / `conversation_participants` / `messages` (`202611270004`), and `conversations_select_participant_or_reported_mod` (`20261216150000`).
   - *Conclusion:* Day 3 **cannot** run against `supabase_db_local_exchange` (`29` migrations) without `20261218000000`; full sequential `31/31` replay in `DISPOSABLE_ISOLATED_PG17_TARGET` is required.
3. **Standalone PG `17.12` Initialization Requirement (`auth.users` & `supabase_realtime`):**
   - As established in [stage4_1_postgresql_17_runtime_compatibility_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_1_postgresql_17_runtime_compatibility_report.md), standalone `postgres:17.12.0.002` `initdb` creates `auth.users` without GoTrue runtime columns (`phone`, `phone_confirmed_at`, `email_confirmed_at`, etc.) that [verify_day3_conversations_and_chat.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_day3_conversations_and_chat.sql) and [verify_stage4_13_a_fixtures.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_fixtures.sql) insert into.
   - **Recommended Mitigation:** Pair `lex_pg17_stage4_verify` on the `--internal` network with an ephemeral `public.ecr.aws/supabase/gotrue:v2.199.0` container (already cached: `85c8323c0585`) — matching the proven Stage `4.13A` setup — or execute GoTrue startup migrations before running the SQL suites so `auth.users` matches Cloud GoTrue `100%` without modifying any SQL test files.
   - **Realtime Guard Compatibility:** `20261220150000` wraps `ALTER PUBLICATION supabase_realtime ADD TABLE ...` inside `IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime')`, making it safe whether or not the Realtime publication exists.
4. **Clean Replay vs. Backup Restore Decision:**
   - **Recommend clean `31/31` migration replay** (NOT restoring the Cloud `.dump` backup into the regression target) so test execution remains completely isolated from Cloud staging records while verifying clean DDL forward-application of migrations `1..31` on PG `17.12`.

---

## 3. Exact Approved Next Execution Steps (Wait for Owner Approval First)

Once the owner explicitly approves provisioning `DISPOSABLE_ISOLATED_PG17_TARGET`:

1. Create isolated internal Docker network `lex_stage4_isolated_net` (`--internal`) and start `lex_pg17_stage4_verify` (`postgres:17.12.0.002`) with zero `-p` host ports, read-only mount of `supabase/`, and an ephemeral in-memory password (`cron.database_name=postgres`).
2. Run isolated `gotrue:v2.199.0` startup on `lex_stage4_isolated_net` (reproducing Stage `4.13A` `auth.*` schema parity + optional TOTP AAL2 checks if desired, zero host ports).
3. Apply all `31` migrations sequentially (`202611270001` through `20261220150000`) via `psql -v ON_ERROR_STOP=1` and verify `public` table count = `26`, RLS = `26/26`, `MAINTAIN` grants = `0`, and `pg_cron` jobs = `2`.
4. Execute `verify_day3_conversations_and_chat.sql`, `verify_stage4_3_f_cld_03_blocked_pair.sql`, `verify_stage4_42_idempotency_retention.sql`, `verify_stage4_13_a_fixtures.sql`, and all remaining Stage 4 SQL suites inside clean rolled-back transactions.
5. Verify RLS, `SECURITY DEFINER`, SHA-256 idempotency, match lifecycle, dispute read-only lock, and conversation/message authorization pass `100%`.
6. Destroy `lex_pg17_stage4_verify`, any temporary `gotrue`/`postgrest` test containers, and `lex_stage4_isolated_net`, leaving `supabase_db_local_exchange`, `postgresql-x64-18`, and Cloud `odfnltinkpjwsafvjbon` completely untouched.
