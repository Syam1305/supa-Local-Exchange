# LocalExchange — CLS-04 Phase 1: Comprehensive Supabase Migration Audit (#31–#43)

**Date:** 2026-12-26  
**Auditor:** Independent PostgreSQL Security & Migration Audit (CLS-04 Phase 1)  
**Repository:** `https://github.com/Syam1305/supa-Local-Exchange`  
**Workspace:** `C:\Projects\LocalExchange`  
**Verified Branch / HEAD:** `main` @ `e4427f2e623907dcfd273b2d90879f8139680d5c` (matches `origin/main`)  
**Linked Cloud Project Reference:** `odfnltinkpjwsafvjbon` (strictly read-only metadata check: `30` applied `#01`–`#30`, `13` pending `#31`–`#43`, `0` remote drift, `0` Edge Functions deployed)

---

## 1. Executive Verdict

**VERDICT:** **`B. ACCEPTED WITH NON-BLOCKING WARNINGS`**

All **43** local migrations (`#01`–`#30` applied + `#31`–`#43` pending) replayed cleanly in sequential order against an isolated disposable **PostgreSQL 17.12** instance (`14,391.5 ms` total, `0` errors), passed **28/28** SQL test suites, passed **2/2** live GoTrue `v2.199.0` + Kong `2.8.1` + PostgREST `v16.6` HTTP & TOTP AAL2 suites, passed **2/2** genuine two-session PostgreSQL concurrency suites, passed seeded `EXPLAIN (ANALYZE, BUFFERS)` index checks, and satisfied **100%** of post-replay catalog security invariants (`0` unpinned `SECURITY DEFINER` functions, `0` public tables without RLS outside `spatial_ref_sys`, `public.messages` zero client privileges and removed from `supabase_realtime`, `5/5` CLS-02 RPCs pinned to `TimeZone=UTC`).

Zero blocking database migration or security defects were identified in `#31`–`#43`. Production rollout carries **three non-blocking operational warnings** documented in Section 7:
1. **Cloud Edge Function Co-Deployment & Scheduler Secrets Required (`NBW-01`):** `supabase functions list` confirms `0` Edge Functions deployed remotely on `odfnltinkpjwsafvjbon`, whereas migrations `#37`–`#39` and Flutter self-service account deletion expect `request-account-deletion`, `reconcile-account-deletions`, and `expire-stale-allocations` plus configured cron/Vault/GitHub secrets.
2. **Deno Unit Test Execution on Windows Host (`NBW-02`):** `deno` CLI is not installed on the verification host, so `handler_test.ts` Deno unit tests were not executed locally during this run (`edge-runtime:v1.80.0 bundle` compiled all `3/3` Edge Functions cleanly and all `12/12` backing PostgreSQL RPC signatures/grants were verified in `pg_proc`).
3. **DDL Lock & Residual Historical Informational Notes (`NBW-03`):** `#37` alters `platform_users.auth_user_id` FK/nullability and `#40` backfills `user_reports` / adds `chk_user_reports_resolved_at_consistency` (brief `ACCESS EXCLUSIVE` lock); additionally, historical non-blocking informational finding `R-05` in `docs/stage4/stage4_phase4_3_migration41_independent_security_review.md` remains an open future cleanup note (`user_reports_select_reporter_or_mod` legacy `M6-A` RLS scope, without direct message or PII leakage).

---

## 2. Baseline, SHA-256 Inventory & Cloud Drift Check

- **Supabase CLI:** `3.6.0`
- **Cloud Migration Ledger (`supabase migration list --linked`):** Exact match on `#01` (`202611270001`) through `#30` (`20261218000000`); zero remote-only or mismatched migrations; `#31`–`#43` pending exclusively locally.

| # | Migration File | Lines | Replay (ms) | SHA-256 | Functional Domain |
|---:|---|---:|---:|---|---|
| 31 | `20261220150000_day3_conversations_and_chat_rpcs.sql` | 1,385 | 341.8 | `A52AC841C1F5EE0AC4119D14E3CC7853CDA5352632E867D9C830229BA6B5F47F` | Day 3 conversations, participants & chat RPCs |
| 32 | `20261221120000_day3_messages_security_remediation.sql` | 479 | 277.1 | `C7F1C8C47A10B655E018310C2C86122E6C5CC53881D0547463A5109BB503E657` | RPC-only `messages` boundary, soft-delete guard, Realtime `messages` removal |
| 33 | `20261222120000_day6_7_trust_block_report_foundation.sql` | 977 | 341.1 | `C067794B70736EB7FCD26C6E585D79024A3242E4EA477CF4FF266CB626467D45` | Trust block/report RPCs, indexes & auto location-share revocation trigger |
| 34 | `20261222180000_day6_7_sec_db_01_trust_permission_hardening.sql` | 122 | 251.5 | `9B26BB6FD7E2D2023C91202CEC85FE1D3D16E77E9A1D8EC51F58589695C4373D` | `SEC-DB-01` `user_blocks` table revocation & legacy `submit_user_report` lockdown |
| 35 | `20261222200000_day6_7_sec_db_02_enumeration_remediation.sql` | 452 | 262.0 | `FDFA15644B614B05A9A844A67AF7E70CD49AF90EBDF33A2B1FBB464A1C9BED97` | `SEC-DB-02` neutral counterparty anti-enumeration errors |
| 36 | `20261224120000_phase4_1_moderator_onboarding_hardening.sql` | 597 | 240.3 | `1D89691CDFF561DDA8FBA706AD2667247F1CBFA47A8126729529C301D171F81A` | CLS-01 moderator/admin role onboarding, verified staff email & AAL2 checks |
| 37 | `20261224140000_phase4_2_account_deletion_anonymization.sql` | 1,368 | 333.2 | `418E8DC5B3C390A73B713355CD9B9247F6C1325130357F197726C69A940A0791` | CLS-02 Pt 1 `account_deletion_requests` & 4-tier anonymization engine |
| 38 | `20261224180000_phase4_2_security_remediation.sql` | 976 | 249.5 | `42E5BBC8DCF5127499FD75E37497404B1B4CC35668171D39DEF6436AF8978A14` | DEF-01..07 OTP reauth challenge, allocation blockers & pending-auth list |
| 39 | `20261225120000_phase4_2_def03_def04_remediation.sql` | 1,270 | 296.9 | `9885E22F7A96CB8BE330A483F3B7CCC200998958632712D9DC14EA6AC62E29CD` | DEF-03 worker lease/cron invoke + DEF-04 canonical lock ordering |
| 40 | `20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql` | 1,579 | 326.1 | `5981C8BA4305F0FE1D90681659ABF17E0DCEAFA279C75F73C11C9505E3A7DEBA` | CLS-02 Pt 2 admin-only user-reports triage, D1–D6 RPCs & outbox retry |
| 41 | `20261226140000_phase4_3_migration40_security_remediation.sql` | 1,035 | 250.0 | `EBCC146F5A6BBEDC2443DD3487EBFA1DC495206546F49E98A90671CCCEF528B2` | Audit-log admin/mod split (`F-01`), subtxn error handling (`F-02`), queue SQL (`F-03`) |
| 42 | `20261226160000_phase4_3_r02_messages_allocation_alignment.sql` | 363 | 231.3 | `90AB84F23CC8D3ECAB39052922BA8713E860FC3E0258FBE84713EB5F3B15B8AD` | `R-02` report-allocation-conversation alignment in `get_admin_user_report_messages` |
| 43 | `20261226180000_phase4_3_cls02_utc_serialization.sql` | 115 | 235.4 | `3B364B44037E9FD6EC06891F1B6452E5DD1D31B845AA503BC4EB1547840B73CD` | `TimeZone=UTC` pinning on all 5 CLS-02 Part 2 RPCs |

*(Baseline migrations `#01`–`#30` also replayed cleanly in `9,975.8 ms`; full 43-row SHA-256 and timing ledger is recorded in [stage4_cls04_phase1_migration_test_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase1_migration_test_matrix.json).)*

---

## 3. Domain-by-Domain Technical & Security Audit (#31–#43)

### 3.1 Day 3 Conversations, Chat RPCs & Messages Hardening (`#31`–`#32`)
- **RPC-Only Client Write Boundary:** Migration `#32` enables RLS on `public.messages`, revokes `ALL` privileges on `public.messages` from `PUBLIC`, `anon`, and `authenticated`, and drops direct client policies (`messages_select_participant`, `messages_insert_active_non_blocked`, `messages_update_soft_delete_own`). Live PG17 check confirmed `has_table_privilege('authenticated', 'public.messages', ...)` is `false,false,false` and `anon` `SELECT` is `false`.
- **Evidence Integrity:** `private._messages_before_update_guard()` (`trg_messages_before_update_guard`) prevents un-deletion, forbids mutating immutable columns, and verifies active conversation status via `FOR UPDATE` locking.
- **Realtime Privacy:** `#32` executes `ALTER PUBLICATION supabase_realtime DROP TABLE public.messages` (`L465`) while retaining `public.conversations` (`L475`). Verified live in PG17 (`pg_publication_tables` returns only `public.conversations`).

### 3.2 Trust Block/Report Hardening (`#33`–`#35`)
- **Surface Reduction (`SEC-DB-01`):** `#34` revokes direct `SELECT, INSERT, UPDATE, DELETE` on `public.user_blocks` from clients and revokes legacy `submit_user_report(UUID, ...)` `EXECUTE` from `PUBLIC`, `anon`, `authenticated`, enforcing RPC entry through `block_counterparty`, `unblock_counterparty`, `get_my_blocked_users`, `submit_counterparty_report`, and `get_my_submitted_reports`.
- **Trigger & Anti-Enumeration (`SEC-DB-02`):** `#33` installs `trg_user_blocks_revoke_location_shares` (`private._on_user_block_inserted_revoke_location`) which revokes active `temporary_location_shares` immediately on block creation. `#35` standardizes error codes (`COUNTERPARTY_UNAVAILABLE`, `55000`) to eliminate target existence/status side-channels.

### 3.3 CLS-01 Moderator & Admin Onboarding Hardening (`#36`)
- **Authority & Anti-Self-Elevation:** `grant_moderator_role()` and `revoke_moderator_role()` restrict `'admin'` role grants strictly to `service_role`/DBA (`ADMIN_ROLE_ELEVATION_REQUIRES_SERVICE_ROLE`), allow AAL2 admins to grant/revoke `'moderator'` only, enforce `SELF_ELEVATION_FORBIDDEN` and `SELF_REVOCATION_FORBIDDEN`, require confirmed non-null staff email (`email IS NOT NULL AND email_confirmed_at IS NOT NULL`), log only domain metadata (never raw email PII) to `audit_logs`, and enforce live AAL2 + active role status checks (`get_my_moderation_capabilities()`). Verified end-to-end against live GoTrue `v2.199.0` TOTP enrollment, AAL1 denial (`403 MFA_REQUIRED`), AAL2 acceptance (`200`), and immediate post-revocation rejection (`403`) on previously issued AAL2 JWTs.

### 3.4 CLS-02 Part 1 Self-Service Account Deletion (`#37`–`#39`)
- **Fresh OTP Reauthentication (`DEF-01`):** `account_deletion_reauth_challenges` locks direct client access via fail-closed RLS (`adr_challenges_deny_direct_clients`) and binds `start_account_deletion_reauth()` + `request_account_deletion()` to post-challenge GoTrue `otp` AMR timestamps and session IDs, rejecting stale initial sessions.
- **Canonical Lock Ordering & Cancellation Boundary (`DEF-04`):** `#39` establishes strict ordering across `start_account_deletion_reauth`, `request_account_deletion`, `cancel_my_account_deletion_request`, `process_pending_account_deletion`, and `complete_account_deletion_auth_cleanup`:
  1. Lockless resolve of `platform_user_id`
  2. `pg_advisory_xact_lock(hashtextextended('account_deletion_user:' || v_pu_id::text, 0))`
  3. `public.platform_users FOR UPDATE`
  4. `public.account_deletion_requests FOR UPDATE`
  5. `public.account_deletion_reauth_challenges FOR UPDATE`
- **Recovery Worker & Lease (`DEF-03`):** `#39` introduces `account_deletion_worker_leases` with TTL expiration takeover, `acquire/release_account_deletion_worker_lease`, `list_pending_retention_account_deletions`, and `invoke_account_deletion_reconcile_edge_worker` (fail-closed if Vault/`pg_net` secrets absent).Verified cleanly via two-session PG17 race test (`cancel` vs `process`).

### 3.5 CLS-02 Part 2 Admin User Reports Triage (`#40`–`#43`)
- **Admin-Only Authorization (`D1`):** `_require_cls02_admin_caller()` enforces active `admin` DB role + `_current_jwt_aal() = 'aal2'`, denying `admin`+AAL1 (`403 MFA_REQUIRED`), `moderator`+AAL2 (`403 FORBIDDEN_ADMIN_ONLY`), revoked admins, suspended admins, and ordinary users, while preserving moderator dispute RPCs (`get_moderator_dispute_queue` tested `200 OK` over HTTP).
- **Deleted Message Redaction & Scoped Inspection (`D2`, `D3`, `D6`, `R-02`):** `get_admin_user_report_messages` (`#42`) enforces identical allocation/conversation/participant verification to `get_admin_user_report_detail` (`#41`), sets `body_text = NULL` when `deleted_at IS NOT NULL`, enforces `[report.created_at - 30 days, COALESCE(report.resolved_at, now())]` bounds with non-expansion disclosure, binds `TimeZone=UTC` (`#43`), and denies self-involved reports (`_is_user_report_self_involved`).
- **Lifecycle, Notifications & Audit (`D4`, `D5`, `F-01`–`F-03`):** Immutable `_user_report_priority_rank(TEXT)` (`#40`), whitelisted dynamic queue query with bound params (`#41`), generic reporter notification outbox with `dedup_key` idempotency and subtransaction isolation re-raising `57014`, `40001`, `40P01`, `53*` (`#41`), and split `audit_logs_select_mod_or_admin` policy scoping `user_reports` audit rows strictly to non-self AAL2 admins while preserving moderator dispute audit visibility (`#41`).

---

## 4. Schema Lock, Table-Rewrite & Operational Impact Review (#31–#43)

| Migration | DDL / Backfill Operation | Lock Mode & Risk Assessment |
|---|---|---|
| `#31`, `#32` | `ALTER TABLE messages ENABLE ROW LEVEL SECURITY`, trigger replace, `ALTER PUBLICATION` | Low metadata duration; dropping `messages` from `supabase_realtime` stops raw table broadcasts (app already uses RPC polling/conversations). |
| `#33`, `#34`, `#35` | `CREATE INDEX IF NOT EXISTS` (4 non-concurrent indexes on `user_blocks`, `user_reports`) & trigger/function updates | `SHARE` lock during index build; fast on current greenfield/pre-launch row counts, though production-scale backfill later should prefer `CONCURRENTLY` if tables grow large. |
| `#37` | `ALTER TABLE platform_users ALTER COLUMN auth_user_id DROP NOT NULL`, drop/re-add `fk` `ON DELETE SET NULL` | Brief `ACCESS EXCLUSIVE` lock on `platform_users` (validates existing `auth.users` FK references cleanly). |
| `#40` | Add `review_started_at`, `resolved_at` + backfill existing `user_reports` + `ADD CONSTRAINT chk_user_reports_resolved_at_consistency`; add `notification_events` retry columns + outbox index | Brief `ACCESS EXCLUSIVE` lock on `user_reports` and `notification_events`; existing `user_reports` rows with legacy terminal states are backfilled to `COALESCE(updated_at, created_at)` before constraint validation. |

---

## 5. Edge Function Compatibility Matrix

| Edge Function | Bundle Compile (`edge-runtime:v1.80.0`) | Backing DB Objects / RPCs Verified in PG17 (`pg_proc`) | Remote Status (`odfnltinkpjwsafvjbon`) |
|---|---|---|---|
| `expire-stale-allocations` | **PASS** (`EXIT=0`) | `public.expire_stale_lifecycle_records()` (`secdef=true`, `authenticated=false`, `service_role=true`) | Not deployed (`0` functions) |
| `request-account-deletion` | **PASS** (`EXIT=0`) | `request_account_deletion(...)` (`auth=true`), `complete_account_deletion_auth_cleanup(...)` (`auth=false`, `svc=true`) | Not deployed (`0` functions) |
| `reconcile-account-deletions` | **PASS** (`EXIT=0`) | `acquire_account_deletion_worker_lease`, `release_account_deletion_worker_lease`, `list_pending_retention_account_deletions`, `process_pending_account_deletion`, `list_account_deletions_pending_auth`, `complete_account_deletion_auth_cleanup` (all `secdef=true`, `authenticated=false`, `service_role=true`) | Not deployed (`0` functions) |

---

## 6. Post-Replay PostgreSQL 17.12 Catalog Invariants

| Invariant Check | Expected | Observed on Isolated PG 17.12 | Status |
|---|---|---|---|
| Unpinned `SECURITY DEFINER` in `public, private` | `0` | `0` (`NONE`) | **PASS** |
| `public` tables lacking RLS (excl. `spatial_ref_sys`) | `0` | `0` (`NONE`) | **PASS** |
| `supabase_realtime` publication tables | `public.conversations` only | `public.conversations` | **PASS** |
| Direct `authenticated` privs on `public.messages` (`SELECT,INSERT,UPDATE`) | `false,false,false` | `false,false,false` | **PASS** |
| Direct `anon` `SELECT` on `public.messages` | `false` | `false` | **PASS** |
| `authenticated` `USAGE` on `private` schema | `false` | `false` | **PASS** |
| CLS-02 RPCs pinned `TimeZone=UTC` | `5/5` | `5` | **PASS** |
| `public.disputes` moderator SELECT RLS policy intact | `>= 1` | `1` | **PASS** |

---

## 7. Non-Blocking Warnings & Deployment Recommendations

1. **Deploy `#31`–`#43` + Co-Deploy the 3 Edge Functions in Sequence:** Pending database rollout should be followed immediately by deploying `request-account-deletion`, `reconcile-account-deletions`, and `expire-stale-allocations`, plus configuring production scheduling secrets (`.github/workflows/reconcile_account_deletions.yml` secrets or Supabase Vault + `pg_cron` entries) before enabling self-service deletion in production.
2. **Run Deno Unit Tests in CI / Linux Container:** Execute `deno test` on `supabase/functions/request-account-deletion/handler_test.ts` and `supabase/functions/reconcile-account-deletions/handler_test.ts` in CI before Edge Function deployment (since `deno` CLI was absent from this Windows workstation).
3. **Track `R-05` Future Policy Tightening:** Keep the informational `R-05` item from [stage4_phase4_3_migration41_independent_security_review.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_phase4_3_migration41_independent_security_review.md) for post-release hardening (`user_reports_select_reporter_or_mod` permissive policy scope).

---

## 8. Final Authorization Statement

Migrations `#31`–`#43` (`20261220150000` through `20261226180000`) are **ready for controlled production deployment** under **Verdict B (`ACCEPTED WITH NON-BLOCKING WARNINGS`)** — contingent on normal post-push Edge Function co-deployment and Vault/GitHub scheduler secret provisioning. Production Supabase Cloud (`odfnltinkpjwsafvjbon`) was **NOT modified** during this audit.
