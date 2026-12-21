# LocalExchange — Stage 4 Isolated HTTP & AAL2 Integration Execution Report

**Execution Date:** 2026-12-21  
**Workspace:** `C:\Projects\LocalExchange` (`main` @ `4874f3c4e004257d938a66eba182c94e96ad567a`)  
**Overall Integration Verdict:** **`PASS` (`4 / 4` PowerShell suites passed · `37 / 37` checkpoint assertions passed · `0` failed · `0` skipped · `0` blocked)**  
**Cloud & Protected Local Databases:** **UNTOUCHED** (`odfnltinkpjwsafvjbon`, `supabase_db_local_exchange`, `supabase_pg_meta_local_exchange`, `supabase_studio_local_exchange`, and native Windows `postgresql-x64-18` preserved with zero edits)

---

## 1. Isolated Docker Architecture & Verified Image Versions

All containers ran inside an internal-only Docker bridge network (`lex_stage4_http_net`, `Internal = true`) with **zero published host ports**:

| Service | Container Name | Network Alias | Cached Image & ID | Verified Ports |
|---|---|---|---|---|
| **PostgreSQL 17.12** | `lex_http_pg17` | `stage413a_pg17_db` | `public.ecr.aws/supabase/postgres:17.12.0.002` (`0b64586fb841`) | `{"5432/tcp":null}` (`0` host) |
| **GoTrue v2.199.0** | `lex_http_gotrue` | `stage413a_gotrue` | `public.ecr.aws/supabase/gotrue:v2.199.0` (`85c8323c0585`) | `{}` (`0` host) |
| **PostgREST v16.6** | `lex_http_rest` | `stage413a_postgrest` | `public.ecr.aws/supabase/postgrest:v16.6` (`5ce030c15350`) | `{"3000/tcp":null}` (`0` host) |
| **Kong 2.8.1** | `lex_http_kong` | `kong` | `public.ecr.aws/supabase/kong:2.8.1` (`1b53405d8680`) | `0` host mappings |
| **Postgres Meta (Node)** | `lex_http_node` | `stage413a_node` | `public.ecr.aws/supabase/postgres-meta:v1.1.0` (`f17802969c3c`) | `{"8080/tcp":null}` (`0` host) |

- **PostgreSQL Version:** `PostgreSQL 17.12 on x86_64-pc-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`server_version_num = 170012`)
- **Extensions Verified:** `pg_cron = 1.6.4`, `pgcrypto = 1.3`, `postgis = 3.3.7`, `uuid-ossp = 1.1`
- **PostgREST Schema Boundary:** `PGRST_DB_SCHEMAS = public,extensions` (excludes `private`; verified `406 PGRST106` when requesting `Accept-Profile: private`)
- **Internal DNS Probe:** `CONN_OK|gt=200|rest=200|kong_gt=200|kong_rest=200`

---

## 2. Migration Replay & Catalog Invariants (`31 / 31` PASS)

After isolated GoTrue `v2.199.0` initialized `auth.*` runtime columns (`phone`, `phone_confirmed_at`, `email_confirmed_at`), all `31` local migrations (`202611270001` through `20261220150000`) replayed sequentially on PostgreSQL `17.12` with `exit code 0`:

- **`public` tables:** `26` (`26 / 26` RLS enabled)
- **Active `pg_cron` jobs:** `2`
- **`git --no-pager diff --check`:** exited `0` (clean)

---

## 3. Suite Execution Results (`4 / 4` PASS)

Machine-readable matrix: [stage4_http_aal2_execution_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_http_aal2_execution_matrix.json)

| # | Suite | Exit | Duration | Checkpoints Passed | Failed | Skipped | Blocked | Verified Coverage |
|---:|---|---:|---:|---:|---:|---:|---:|---|
| 1 | [verify_stage4_13_a_http_and_aal2.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_http_and_aal2.ps1) | `0` | `5501 ms` | `12` | `0` | `0` | `0` | Anonymous `401` denial, 5 GoTrue signups + 2 TOTP `aal2`, coarse discovery `200`, Day 3 auto-created `conv1`/`conv2` validation, `temporary_location_shares` RLS, negative/positive messages + `F-CLD-03` (`403/42501` & `406/PGRST106`), unblock `204`, duplicate `409/23505`, dispute `read_only` `403`, AAL1 `403` vs AAL2 `200` claim/detail/resolve, reversible cleanup `0|0|0`. |
| 2 | [verify_stage4_45_m6_b_concurrency.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m6_b_concurrency.ps1) | `0` | `32318 ms` | `3` | `0` | `0` | `0` | Cloned ephemeral `lex_m6b_conc_verify`; Race 1 (`PID 1031 vs 1038`: `SAME_ASSIGNED_MODERATOR`), Race 2 (`PID 1058 vs 1072`: serialized `Mod C -> Mod B` + `3` history rows), Race 3 (`PID 1093 vs 1100`: `DISPUTE_NOT_ASSIGNED`); scratch DB cleanly dropped. |
| 3 | [verify_stage4_45_m6_c_gotrue_aal2_integration.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m6_c_gotrue_aal2_integration.ps1) | `0` | `2509 ms` | `8` | `0` | `0` | `0` | Kong -> GoTrue signup `200` (`aal1`), `provision_user` `200`, `get_my_moderation_capabilities` `mfa_required`, `403/42501` AAL1 queue & detail denial, `/auth/v1/factors` TOTP enroll `200`, `/auth/v1/logout` `204` -> post-logout `/auth/v1/user` `403`. |
| 4 | [verify_stage4_45_m6_d_gotrue_aal2.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m6_d_gotrue_aal2.ps1) | `0` | `4460 ms` | `14` | `0` | `0` | `0` | Kong + GoTrue full TOTP enroll/confirm -> fresh AAL1 -> challenge/verify -> genuine `aal2` JWT (`amr=totp,password`), Scenario A/B/C queue isolation (`has_assigned=true`, `has_other_mod=false`, `has_self=false`), assigned detail `200` (`msg_count=1`, `limit=200`, `truncated=false`), other/self `403/42501 DISPUTE_ACCESS_DENIED`, direct RLS `disputes` AAL2 vs AAL1, Scenario D logout `204`/`403` + fresh AAL1 downgrade `403 MFA_REQUIRED`. |
| **Total** | **`4` Suites** | — | **`44788 ms`** | **`37`** | **`0`** | **`0`** | **`0`** | **Zero skipped assertions, zero failures, genuine GoTrue AAL2 verified end-to-end.** |

---

## 4. Security Invariants Verified

1. **Genuine GoTrue TOTP AAL2 Enforcement:** Real RFC 6238 HMAC-SHA1 challenges against `gotrue:v2.199.0` minted genuine `aal2` (`amr=totp,password`) JWTs; `aal1` moderators were denied (`403`, `42501 MFA_REQUIRED`), and logout + password re-login downgraded sessions back to `aal1` (`mfa_required`).
2. **Assignment & Conflict-of-Interest Isolation:** Assigned AAL2 moderators accessed only their assigned dispute (`200`), while unassigned disputes and self-involved disputes returned uniform `403`, `42501 DISPUTE_ACCESS_DENIED`. Direct `/rest/v1/disputes` RLS likewise isolated disputes by assignment and AAL2 assurance.
3. **Bilateral Blocking & PostgREST `F-CLD-03`:** `/rpc/is_blocked_pair` returned `403/42501`, `Accept-Profile: private` returned `406/PGRST106`, `/rpc/is_conversation_pair_unblocked` returned `false` -> `true` on unblock, and blocked message inserts returned `403/42501`.
4. **Day 3 Auto-Conversation Lifecycle:** `respond_to_match_request('accept')` over HTTP provisioned active `conversations` and `conversation_participants`, which frozen disputes locked to `read_only` (`403` on subsequent HTTP `POST /messages`).
5. **Multi-Connection Row-Lock Serialization:** Concurrent `admin_reassign_exchange_dispute` and `admin_recover_stale_exchange_dispute` transactions across distinct Postgres PIDs serialized cleanly without lost updates or history gaps.

---

## 5. Gate 6 Cleanup & Preservation Confirmation

- **Removed Temporary Resources:** `lex_http_pg17`, `lex_http_gotrue`, `lex_http_rest`, `lex_http_kong`, `lex_http_node` (`true` × 5) and `lex_stage4_http_net` (`true`).
- **Post-Cleanup `docker ps -a` & `docker network ls`:** Zero `lex_*` containers or networks remain.
- **Protected `supabase_db_local_exchange`:** Verified intact (`29` applied migrations, `37` `auth.users` rows, `Up 23 minutes (healthy)`).
- **Supabase Cloud (`odfnltinkpjwsafvjbon`) & Windows `postgresql-x64-18`:** Zero connections, zero writes, completely untouched.
