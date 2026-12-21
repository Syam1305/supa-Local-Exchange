# LocalExchange — Stage 4 HTTP/AAL2 PowerShell Script Remediation Report

**Date:** 2026-12-21  
**Workspace:** `C:\Projects\LocalExchange`  
**Scope:** Authorized compatibility updates to the four Stage 4 PowerShell integration suites only (`git diff --check` exit `0`, PowerShell AST `ParseFile` `0` errors across all four files). Zero application files, SQL migrations, or SQL regression suites were altered.

---

## 1. Script Hash Registry (Before vs. After)

| Script File | Original SHA-256 (Gate 0) | Updated SHA-256 (Gate 5) |
|---|---|---|
| [verify_stage4_13_a_http_and_aal2.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_http_and_aal2.ps1) | `6518A4DEF2B18955EEF8FDC9B65C318C9BDB6ECBBDB82B0536FEC9FBAD1709D3` | `CFB8AE5D6F68901FE193CC303865EEA23D70C36B2CE6F5B6081700A88BD98C44` |
| [verify_stage4_45_m6_b_concurrency.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m6_b_concurrency.ps1) | `E9A1215FC53F60BBDF5BF3446E1988FE2590983C11BAB7CA486A7FEA166EA3B7` | `FAF2B7BFCEADF6F5BB36195C486DB6C9F533FD1918B675860CA9FD5B14AECC9E` |
| [verify_stage4_45_m6_c_gotrue_aal2_integration.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m6_c_gotrue_aal2_integration.ps1) | `376ABE45F70A9F8E3191F3F7F6F152EF3B54C9E1182270B52CB278FF76316E5D` | `56115BBB19E5CF54BA3DECAAC6F035B40877300059F8FA9E620EEEBBFABE083D` |
| [verify_stage4_45_m6_d_gotrue_aal2.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m6_d_gotrue_aal2.ps1) | `7F9C706BDF88BC608719B1C4B1DC3C24C2159E4239BF1851039FFE7840C2B195` | `1623A16C8FBBEB10D34EA894F7351B7A51F28E6694FBC44E2C75BBAE5AA556C8` |

---

## 2. Detailed Changes & Necessity

### 2.1 `verify_stage4_13_a_http_and_aal2.ps1`
- **Why Changes Were Necessary:**
  1. Hardcoded `stage413a_pg17_db` / `stage413a_node` container names for `docker exec`, preventing invocation against parameterized container names (`lex_http_pg17` / `lex_http_node`) without aliasing container names verbatim.
  2. Lines `215–221` executed manual `INSERT INTO public.conversations` and `INSERT INTO public.conversation_participants` right after HTTP `POST /rpc/respond_to_match_request` (`accept`). Under Day 3 migration `20261220150000`, `respond_to_match_request('accept')` already creates those rows automatically via `_ensure_allocation_conversation`, which would fail with `SQLSTATE 23505 conversations_allocation_id_key`.
- **Exact Modifications:**
  - Added `param([string]$DbContainer = 'lex_http_pg17', [string]$NodeContainer = 'lex_http_node')` plus a fail-closed guard throwing if either name contains `local_exchange`.
  - Replaced manual `c1`/`cp1`/`c2`/`cp2` `INSERT`s with `SELECT c.id FROM public.conversations AS c WHERE c.allocation_id = ... AND c.status = 'active'` queries enforcing `count(*) = 2` auto-created `conversation_participants` and non-null checks in PowerShell before proceeding.
  - Preserved all `12` HTTP security checkpoints (`ANON-DENY`, `GOTRUE-TOTP`, `HTTP-DISCOVERY`, `SCN-D-SHARES`, `SCN-E-NEG`, `SCN-C-FCLD03`, `SCN-C-UNBLOCK`, `SCN-B-E-POS`, `SCN-A-DISPUTE`, `SCN-F-AAL2`).

### 2.2 `verify_stage4_45_m6_b_concurrency.ps1`
- **Why Changes Were Necessary:** Hardcoded `$Container = 'supabase_db_local_exchange'` (`PG 15.20`, `29` migrations, protected local dev DB).
- **Exact Modifications:** Added `param([string]$Container = 'lex_http_pg17', [string]$ScratchDb = 'lex_m6b_conc_verify')` and a fail-closed check rejecting `*local_exchange*`. Preserved all `pg_dump --schema-only --exclude-schema=cron` cloning, synthetic fixture seeding, parallel `Start-Job` connection locking, all 3 race assertions, and `lex_m6b_conc_verify` teardown.

### 2.3 `verify_stage4_45_m6_c_gotrue_aal2_integration.ps1`
- **Why Changes Were Necessary:** Hardcoded `supabase_db_local_exchange`, `supabase_pg_meta_local_exchange`, `supabase_kong_local_exchange`, and `docker inspect supabase_studio_local_exchange` for `SUPABASE_ANON_KEY`.
- **Exact Modifications:**
  - Added `param([string]$DbContainer = 'lex_http_pg17', [string]$NodeContainer = 'lex_http_node', [string]$AnonKey = $env:LEX_TEST_ANON_KEY)` with fail-closed `*local_exchange*` guard and required in-memory `$AnonKey`.
  - Expanded `finally` cleanup to delete ephemeral `auth.mfa_challenges`, `auth.mfa_factors`, `auth.refresh_tokens`, `auth.sessions`, and `public.user_profiles` before soft-deactivating the `audit_logs`-referenced synthetic user inside the disposable DB (container subsequently destroyed in Gate 6).
  - Preserved all `8` AAL1/capability/TOTP-enroll/logout assertions verbatim.

### 2.4 `verify_stage4_45_m6_d_gotrue_aal2.ps1`
- **Why Changes Were Necessary:** Hardcoded `supabase_db_local_exchange`, `supabase_pg_meta_local_exchange`, and `docker inspect supabase_studio_local_exchange` for `SUPABASE_ANON_KEY`.
- **Exact Modifications:** Added `param([string]$DbContainer = 'lex_http_pg17', [string]$NodeContainer = 'lex_http_node', [string]$AnonKey = $env:LEX_TEST_ANON_KEY)` with fail-closed `*local_exchange*` guard and removed `supabase_studio_local_exchange` env inspection. Preserved real GoTrue TOTP enrollment/challenge/verify, `aal2` JWT minting, Scenarios A/B/C/D, direct RLS checks, and `finally` cleanup verbatim.
