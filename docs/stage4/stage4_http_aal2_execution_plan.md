# LocalExchange — Stage 4 Isolated HTTP & AAL2 Execution Plan

**Date:** 2026-12-20  
**Workspace:** `C:\Projects\LocalExchange`  
**Final Verdict:** **`READY FOR OWNER APPROVAL — ISOLATED INTEGRATION PLAN`**

---

## 1. Proposed Isolated Execution Architecture

All four suites can execute end-to-end inside **one ephemeral, `--internal` Docker bridge network** (`lex_stage4_http_net`) with **zero published host ports (`0` `-p` flags)**, **zero Cloud credentials**, and **zero dependency on `supabase_db_local_exchange`, `supabase_network_local_exchange`, or `postgresql-x64-18`**, using cached Docker images already present on this machine:

```mermaid
flowchart LR
    PS["PowerShell Test Orchestrator (In-Memory Ephemeral Secrets)"] -->|"docker exec psql"| PG["PG 17.12 DB (postgres:17.12.0.002)\n[lex_http_pg17 / alias: stage413a_pg17_db]\n31 Migrations + 26 RLS Tables\n0 Host Ports"]
    PS -->|"docker exec node"| NODE["Node Runner (postgres-meta:v1.1.0)\n[lex_http_node / alias: stage413a_node]\nIn-Memory TOTP & JWT Assertions"]
    NODE -->|"Direct HTTP (4.13A)"| GT["GoTrue v2.199.0\n[lex_http_gotrue / alias: stage413a_gotrue]\nGOTRUE_MFA_TOTP_ENROLL/VERIFY=true"]
    NODE -->|"Direct HTTP (4.13A)"| REST["PostgREST v16.6\n[lex_http_rest / alias: stage413a_postgrest]\nSchemas: public,extensions"]
    NODE -->|"Gateway HTTP (M6-C / M6-D)\nhttp://kong:8000"| KONG["Kong 2.8.1 (DB-less declarative)\n[lex_http_kong / alias: kong]\nRoutes /auth/v1/* & /rest/v1/*"]
    KONG --> GT
    KONG --> REST
    GT -->|"Auth DB Pool\nsearch_path=auth"| PG
    REST -->|"REST DB Pool"| PG
```

---

## 2. Container & Network Configuration Specification

1. **Isolated Network (`lex_stage4_http_net`):**
   - Created with `docker network create --internal lex_stage4_http_net` (`Internal=true`, zero internet/LAN egress).
   - **Zero published host ports** on any container.
2. **Database (`lex_http_pg17`, network alias `stage413a_pg17_db`):**
   - Image: `public.ecr.aws/supabase/postgres:17.12.0.002` (`listen_addresses=*`, `shared_preload_libraries=pg_cron`, `cron.database_name=postgres`).
   - Ephemeral in-memory `POSTGRES_PASSWORD`; `supabase/` mounted read-only (`/lex_supabase:ro`).
   - `31/31` migrations replayed sequentially after `gotrue` initializes `auth.*` schema.
3. **GoTrue (`lex_http_gotrue`, network alias `stage413a_gotrue`):**
   - Image: `public.ecr.aws/supabase/gotrue:v2.199.0`.
   - Crucial env flags: `GOTRUE_DB_DRIVER=postgres`, `GOTRUE_DB_NAMESPACE=auth`, `GOTRUE_DB_MIGRATIONS_PATH=/usr/local/etc/auth/migrations`, `GOTRUE_MAILER_AUTOCONFIRM=true`, `GOTRUE_MFA_MAX_ENROLLED_FACTORS=10`, `GOTRUE_MFA_TOTP_ENROLL_ENABLED=true`, `GOTRUE_MFA_TOTP_VERIFY_ENABLED=true`, plus shared ephemeral `GOTRUE_JWT_SECRET`.
4. **PostgREST (`lex_http_rest`, network alias `stage413a_postgrest`):**
   - Image: `public.ecr.aws/supabase/postgrest:v16.6`.
   - `PGRST_DB_SCHEMAS=public,extensions` *(strictly excludes `private` so `Accept-Profile: private` returns `406`)*, `PGRST_DB_EXTRA_SEARCH_PATH=public,extensions`, `PGRST_DB_ANON_ROLE=anon`, `PGRST_JWT_SECRET=<same ephemeral secret>`.
5. **Kong (`lex_http_kong`, network alias `kong`):**
   - Image: `public.ecr.aws/supabase/kong:2.8.1`, `KONG_DATABASE=off`, read-only declarative `/home/kong/kong.yml` routing `/auth/v1/* -> stage413a_gotrue:9999` and `/rest/v1/* -> stage413a_postgrest:3000`. *(Needed strictly for `m6_c` and `m6_d` which hardcode `http://kong:8000`.)*
6. **Node Client (`lex_http_node`, network alias `stage413a_node`):**
   - Image: `public.ecr.aws/supabase/postgres-meta:v1.1.0` started with idle Node entrypoint (`node -e "setInterval(()=>{},60000)"`) purely so `docker exec -i ... node` executes the synthetic Node HTTP scripts on `lex_stage4_http_net`.

---

## 3. Recommended Pre-Run Edits & Execution Sequence

### Required Pre-Run Code/Script Preparation (On Owner Approval)
1. **`verify_stage4_13_a_http_and_aal2.ps1` (Lines `215–221`):** Update privileged seed SQL so `c1` & `c2` retrieve the `conversations` auto-created by `respond_to_match_request('accept')` (`Day 3`) via `WHERE allocation_id = ...` instead of manual `INSERT INTO public.conversations` (which would fail with `SQLSTATE 23505`).
2. **Parameterization / Wrapper (`m6_b`, `m6_c`, `m6_d`):** Either add optional `$DbContainer` / `$NodeContainer` / `$AnonKey` parameters (defaulting safely) or execute an isolated runner using those identical scripts targeting `lex_http_pg17`, `lex_http_node`, and the ephemeral `ANON_KEY` (zero edits needed to SQL/migration logic).

### Recommended Execution Sequence
1. **Step 1 — Spin up isolated stack + Replay `31/31` migrations:** Bring up network `lex_stage4_http_net` + `lex_http_pg17` -> run `gotrue:v2.199.0` -> replay `31/31` migrations -> start `postgrest:v16.6`, `kong:2.8.1`, and `lex_http_node`.
2. **Step 2 — Run `verify_stage4_45_m6_b_concurrency.ps1` (isolated PG `17.12`):** Executes all 3 multi-connection lock races in ephemeral scratch DB `lex_m6b_conc_verify` (`0` HTTP dependencies).
3. **Step 3 — Run `verify_stage4_13_a_http_and_aal2.ps1` (Post-Day-3 aligned):** Tests direct GoTrue TOTP + PostgREST `F-CLD-03`, `temporary_location_shares`, `messages`, `user_blocks`, disputes, and `AAL1`/`AAL2` across 5 synthetic identities.
4. **Step 4 — Run `verify_stage4_45_m6_c_gotrue_aal2_integration.ps1`:** Tests Kong -> GoTrue/PostgREST `AAL1` denial & logout revocation.
5. **Step 5 — Run `verify_stage4_45_m6_d_gotrue_aal2.ps1`:** Tests Kong -> GoTrue real TOTP enroll/challenge/verify -> `AAL2` queue/detail/RLS isolation -> logout downgrade.
6. **Step 6 — Evidence Capture & Cleanup:** Save `stage4_http_aal2_execution_report.md` & `.json`; run `docker rm -f` on all `lex_http_*` containers + `docker network rm lex_stage4_http_net`; confirm `supabase_db_local_exchange` (`29` migrations, `37` users) and Cloud remain completely untouched.
