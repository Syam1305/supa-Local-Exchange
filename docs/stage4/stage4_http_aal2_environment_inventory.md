# LocalExchange — Stage 4 PowerShell Integration Environment Inventory

**Inspection Date:** 2026-12-20  
**Workspace:** `C:\Projects\LocalExchange`  
**Inspection Mode:** Strictly **READ-ONLY** (zero containers/networks created, zero scripts executed, zero DB/Auth/Git edits)  
**Baseline Verified Prior:** Flutter analyze (`0` issues), Flutter tests (`176/176` PASS), PostgreSQL `17.12` (`31/31` migrations PASS, `23/23` SQL suites PASS, `26/26` RLS)  
**Machine-Readable Matrix:** [stage4_http_aal2_environment_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_http_aal2_environment_matrix.json)

---

## 1. Local Infrastructure & Cached Docker Images Audited

| Resource | Verified Detail | Relevance to Isolated Integration Stack |
|---|---|---|
| **Docker Engine** | Running (`desktop-linux`, `29.9.3`, `linux`/`x86_64`) | Ready to create an `--internal` isolated network without host ports. |
| **PostgreSQL 17.12 Image** | `public.ecr.aws/supabase/postgres:17.12.0.002` (`0b64586fb841`, `1.57 GB`) | Exact Cloud PG `17.12` parity (`postgis 3.3.7`, `pg_cron 1.6.4`). |
| **GoTrue Image** | `public.ecr.aws/supabase/gotrue:v2.199.0` (`85c8323c0585`, `97.3 MB`) | Exact auth runtime; requires `GOTRUE_DB_MIGRATIONS_PATH=/usr/local/etc/auth/migrations`, `GOTRUE_DB_NAMESPACE=auth`, and TOTP env flags. |
| **PostgREST Image** | `public.ecr.aws/supabase/postgrest:v16.6` (`5ce030c15350`, `41.1 MB`) | Matches local Supabase `supabase_rest_local_exchange` (`PGRST_DB_SCHEMAS=public,extensions`, excluding `private`). |
| **Kong Gateway Image** | `public.ecr.aws/supabase/kong:2.8.1` (`1b53405d8680`, `203 MB`) | Cached locally (`KONG_DATABASE=off`, declarative `kong.yml`); enables unmodified `/auth/v1/*` and `/rest/v1/*` routing for M6-C/M6-D. |
| **Node.js Runtime Image** | `public.ecr.aws/supabase/postgres-meta:v1.1.0` (`f17802969c3c`, `569 MB`) | Runs `node` (`fetch()`-capable), proven as `$NodeContainer` in `m6_c` and `m6_d`. |
| **Supabase CLI & Config** | `supabase@3.6.0` (cached); `supabase/config.toml` has `[auth.mfa.totp]` enabled (`major_version = 15`) | Protected local PG `15.20` stack (`supabase_db_local_exchange`, `29` migrations, `37` users) must remain **untouched**. |

---

## 2. Detailed Inspection of the Four Blocked PowerShell Suites

### 2.1 `supabase/tests/verify_stage4_13_a_http_and_aal2.ps1` (`363` lines)
- **Hardcoded Containers / URLs:** `$DbContainer = 'stage413a_pg17_db'`, `$NodeContainer = 'stage413a_node'`, `GT = 'http://stage413a_gotrue:9999'`, `PG = 'http://stage413a_postgrest:3000'`. **Does NOT use Kong.** Does NOT touch `supabase_db_local_exchange`.
- **Services, Roles & Env Vars:** Requires `postgres:17.12.0.002` + `gotrue:v2.199.0` (TOTP enabled + `GOTRUE_MAILER_AUTOCONFIRM=true`) + `postgrest:v16.6` (`PGRST_DB_SCHEMAS=public,extensions`, `PGRST_DB_ANON_ROLE=anon`) + Node runtime; `supabase_admin` DB role for privileged promotion (`UPDATE platform_users SET role='moderator'`) and seed SQL; ephemeral `SFX`/`PW`/`META_B64` in memory.
- **Auth / TOTP / Fixtures:** Anonymous PostgREST deny checks (`401`/`403`); provisions 5 synthetic users (`SynthA`, `SynthB`, `SynthC`, `SynthMod1`, `SynthMod2`); enrolls + challenges + verifies real RFC 6238 TOTP for `M1` & `M2` (`aal2`); creates 2 match allocations (`al1`, `al2`) over HTTP RPCs; tests `temporary_location_shares`, negative & positive `messages` RLS, `user_blocks`, `F-CLD-03` (`is_blocked_pair` `403`, `private` `406`, `is_conversation_pair_unblocked`), `cancel_allocation`, `open_exchange_dispute`, and `AAL1 403` vs `AAL2 200` claim/detail/resolve.
- **CRITICAL DAY 3 COMPATIBILITY CONFLICT FOUND:** Phase 2 (lines `215–221`) executes raw `INSERT INTO public.conversations (allocation_id, status)` and `INSERT INTO public.conversation_participants` after calling `POST /rpc/respond_to_match_request` (`accept`). Because Day 3 `20261220150000` now auto-creates `conversations` + participants inside `respond_to_match_request('accept')`, running this script against the `31`-migration schema **will fail at line `237`** (`SQLSTATE 23505 conversations_allocation_id_key`) unless updated to look up `c1` / `c2` by `allocation_id` (matching the SQL fixture remediation pattern).
- **Cleanup:** Revokes/deletes reversible items (`conv2`, shares) and relies on container teardown to discard synthetic users/disputes cleanly.

### 2.2 `supabase/tests/verify_stage4_45_m6_b_concurrency.ps1` (`372` lines)
- **Hardcoded Target (`CONFLICT`):** **Hardcodes `$Container = 'supabase_db_local_exchange'`** (line `18`, local PG `15.20`, `29` migrations).
- **Services, Roles & Config:** Pure PostgreSQL CLI (`docker exec ... psql -U supabase_admin`, `pg_dump -U supabase_admin`, PowerShell `Start-Job` parallel connections). **Zero GoTrue, PostgREST, Kong, or Node dependency.**
- **DB Behavior & Fixtures:** Drops/recreates temporary scratch DB `lex_m6b_conc_verify` cloned with `pg_dump --schema-only --exclude-schema=cron`; inserts 10 synthetic `auth.users` (`email`, `email_confirmed_at`, `raw_app_meta_data`, `raw_user_meta_data`, `aud`, `role`), 4 moderators, 2 admins, 4 users, and 2 disputed exchanges via `respond_to_match_request('accept')`; runs 3 genuine parallel lock races (`SAME_ASSIGNED_MODERATOR`, multi-mod serialized reassignment, stale recovery `DISPUTE_NOT_ASSIGNED`). **Zero manual `conversations` inserts -> already compatible with Day 3 `31`-migration schema.**
- **Modification Requirement:** Must be invoked against disposable PG `17.12` container (`lex_pg17_*`) via parameterized copy/wrapper rather than `$Container = 'supabase_db_local_exchange'`.

### 2.3 `supabase/tests/verify_stage4_45_m6_c_gotrue_aal2_integration.ps1` (`210` lines)
- **Hardcoded Targets (`CONFLICT`):** Hardcodes `$DbContainer = 'supabase_db_local_exchange'`, `$NodeContainer = 'supabase_pg_meta_local_exchange'`, `$KongContainer = 'supabase_kong_local_exchange'`, `supabase_studio_local_exchange` (`SUPABASE_ANON_KEY`), and Node URL `http://kong:8000`.
- **Services & Flow:** Requires PG `17.12` + GoTrue + PostgREST + **Kong gateway** (`kong:8000` -> `/auth/v1/*`, `/rest/v1/*`) + Node runtime (`fetch`). Creates 1 synthetic user, promotes to `moderator`, tests `AAL1` capabilities (`mfa_required`), `403` on queue/detail, `/auth/v1/factors` probe (non-challenging), and `/auth/v1/logout` revocation.
- **Cleanup Risk on Non-Disposable DB:** Soft-deletes `platform_users` & sets `banned_until = 'infinity'` in `finally`, leaving persistent tombstones (`auth.users`, `audit_logs`) — safe ONLY inside a disposable container!

### 2.4 `supabase/tests/verify_stage4_45_m6_d_gotrue_aal2.ps1` (`930` lines)
- **Hardcoded Targets (`CONFLICT`):** Hardcodes `$DbContainer = 'supabase_db_local_exchange'`, `$NodeContainer = 'supabase_pg_meta_local_exchange'`, `supabase_studio_local_exchange` (`SUPABASE_ANON_KEY`), and Node URL `http://kong:8000`.
- **Services & Flow:** Requires PG `17.12` + GoTrue (`GOTRUE_MFA_TOTP_ENROLL_ENABLED=true`, `GOTRUE_MFA_TOTP_VERIFY_ENABLED=true`, `GOTRUE_MFA_MAX_ENROLLED_FACTORS=10`) + PostgREST + **Kong (`kong:8000`)** + Node runtime (`fetch` + `crypto`). Provisions 4 synthetic users (`partA`, `partB`, `mod1`, `mod2`); promotes `mod1`/`mod2`; seeds 3 disputes/intents/requests/allocations/sessions/conversations/messages via direct SQL `INSERT`s (`0` `respond_to_match_request` calls -> already Day 3 compatible); executes full TOTP enroll/confirm -> fresh AAL1 login -> challenge/verify -> genuine `aal2` JWT (`amr=password,totp`) -> queue/detail/direct RLS AAL2 vs AAL1 -> logout assurance downgrade `403 MFA_REQUIRED`.
- **Cleanup Risk on Non-Disposable DB:** Deletes synthetic domain rows, **but preserves soft-deleted tombstones in `platform_users`/`auth.users`/`audit_logs`**, making disposable PG `17.12` isolation strictly preferable over the dev DB.

---

## 3. Summary of Conflicts & Required Pre-Execution Remediations

| Conflict / Risk | Affected Script(s) | Impact | Required Resolution Before Safe Execution |
|---|---|---|---|
| **Hardcoded Dev Stack Containers** | `m6_b`, `m6_c`, `m6_d` | Targets protected `supabase_db_local_exchange` (PG `15.20`, `29` migrations, `37` users) & `supabase_studio`/`pg_meta`. | Parameterize or run against disposable PG `17.12` integration stack (`lex_pg17_http_*`), never `*_local_exchange`. |
| **Day 3 `conversations_allocation_id_key` Conflict** | `verify_stage4_13_a_http_and_aal2.ps1` (lines `215–221`) | Fails with `SQLSTATE 23505` after `respond_to_match_request('accept')` on `31`-migration schema. | Update lines `215–221` (with approval) to retrieve `c1`/`c2` by `allocation_id` instead of raw `INSERT`. |
| **Dual Service Routing (`kong:8000` vs Direct)** | `4_13_a_http` vs `m6_c`/`m6_d` | `4_13_a` expects direct `stage413a_gotrue:9999` + `stage413a_postgrest:3000`; `m6_c`/`m6_d` expect `http://kong:8000`. | Single isolated network (`lex_stage4_http_net`) with DNS aliases (`gotrue` + `stage413a_gotrue`, `postgrest` + `stage413a_postgrest`, `kong` + `kong:2.8.1`) serves all 3 HTTP suites without code changes to Kong routing! |
| **PostgREST Schema Boundary** | `4_13_a_http` (`F2` line `274`) | Expects `406` when requesting `Accept-Profile: private`. | Configure PostgREST `PGRST_DB_SCHEMAS=public,extensions` ONLY (exclude `private`). |
