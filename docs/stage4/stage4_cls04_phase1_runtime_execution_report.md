# LocalExchange — CLS-04 Phase 1: Isolated Runtime Verification Execution Report

**Date:** 2026-12-26  
**Environment:** Ephemeral, isolated Docker Desktop (`29.9.3`) stack (`lex_cls04_*`) on Windows 11  
**Loopback Bindings Only:** Kong `127.0.0.1:54551->8000/tcp`, PostgreSQL `127.0.0.1:54552->5432/tcp`  
**Protected Environments Untouched:** Supabase Cloud (`odfnltinkpjwsafvjbon`), native Windows PostgreSQL 18 (`postgresql-x64-18`), pre-existing local stack (`supabase_*_local_exchange`), and historical `lex_stg_p3_*` containers/volumes.

---

## 1. Isolated Infrastructure Stack

| Resource Name | Image / Driver | Purpose | Status at Completion |
|---|---|---|---|
| `lex_cls04_net` | Bridge network | Isolated container DNS & traffic | Removed (`0` remaining) |
| `lex_cls04_pgvol` | Local volume | Ephemeral PG 17.12 data directory | Removed (`0` remaining) |
| `lex_cls04_pg17` | `public.ecr.aws/supabase/postgres:17.12.0.002` | PostgreSQL 17.12 + PostGIS + `pg_cron` | Removed (`0` remaining) |
| `lex_cls04_gotrue` | `public.ecr.aws/supabase/gotrue:v2.199.0` | Real Phone OTP + TOTP MFA + AAL1/AAL2 JWT issuance | Removed (`0` remaining) |
| `lex_cls04_postgrest` | `public.ecr.aws/supabase/postgrest:v16.6` | REST / RPC enforcement layer (`public,extensions`) | Removed (`0` remaining) |
| `lex_cls04_kong` | `public.ecr.aws/supabase/kong:2.8.1` | Loopback API gateway (`127.0.0.1:54551`) | Removed (`0` remaining) |

---

## 2. Sequential 43/43 Migration Replay

Executed via `psql -U supabase_admin -d postgres -v ON_ERROR_STOP=1` from `202611270001_extensions_and_helpers.sql` (`#01`) through `20261226180000_phase4_3_cls02_utc_serialization.sql` (`#43`):
- **Result:** `REPLAY_ALL_43_PASS total_ms=14391.5` (`43/43` exit code `0`, `0` failures).
- **Pending Slice `#31`–`#43` Timing:** Range `231.3 ms` (`#42`) to `341.8 ms` (`#31`).
- **Post-Replay Reload:** `lex_cls04_postgrest` restarted to load full `#43` schema cache prior to HTTP tests.

---

## 3. SQL Verification Suites (`28/28 PASS`)

All `28` SQL suites under `supabase/tests/*.sql` executed against the replayed PG 17.12 schema (`27` atomic `BEGIN ... ROLLBACK` transactional suites + `verify_stage2_schema.sql` read-only schema check):

- **Day 3 Chat & Messages Hardening:** `verify_day3_conversations_and_chat.sql` (`431.1 ms` — `PASS`)
- **Day 6–7 Trust, Block & Anti-Enumeration:** `verify_stage4_day6_7_block_and_report.sql` (`454.8 ms` — `PASS`)
- **CLS-01 Moderator Onboarding & MFA:** `verify_stage4_phase4_1_moderator_onboarding.sql` (`257.8 ms` — `PASS`)
- **CLS-02 Part 1 Account Deletion & DEF-01..DEF-07:**
  - `verify_stage4_phase4_2_account_deletion.sql` (`571.5 ms` — `PASS`)
  - `verify_stage4_phase4_2_def03_def04.sql` (`444.0 ms` — `PASS`)
- **CLS-02 Part 2 Admin User Reports Triage:** `verify_stage4_cls02_part2_admin_user_reports.sql` (`639.1 ms` — `PASS`)
- **Stage 2 & Stage 4 Regression Baseline Suites (`22/22` additional suites):** `verify_stage2_schema.sql`, `verify_stage4_13_a_fixtures.sql`, `verify_stage4_3_f_cld_03_blocked_pair.sql`, `verify_stage4_35_hardening.sql`, `verify_stage4_39_batch1.sql`, `verify_stage4_39_batch2_disputes.sql`, `verify_stage4_40_intent_idempotency.sql`, `verify_stage4_42_idempotency_retention.sql`, `verify_stage4_45_m1_moderator_hardening.sql`, `verify_stage4_45_m2_moderator_rpcs.sql`, `verify_stage4_45_m6_a_authorization_remediation.sql`, `verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql`, `verify_stage4_45_m6_c_detail_truncation_metadata.sql`, `verify_stage4_notification_permissions.sql`, `verify_stage4_overdue_intent_fix.sql`, `verify_stage4_phase1_identity.sql`, `verify_stage4_phase2_intents.sql`, `verify_stage4_phase3_discovery.sql`, `verify_stage4_phase4_matching.sql`, `verify_stage4_phase5_lifecycle.sql`, `verify_stage4_phase6_final.sql`, `verify_stage4_phase7_exchange_session.sql` — all **PASS**.

---

## 4. Live GoTrue HTTP, TOTP AAL2 & Multi-Session Concurrency

1. **CLS-01 GoTrue Onboarding & MFA (`verify_stage4_phase4_1_gotrue_onboarding_mfa.ps1`):**
   - Outcome: **`PASS`** (`CLS01_LIVE_GOTRUE_ONBOARDING_MFA_E2E_PASSED=true`)
   - Verified ordinary Phone OTP stays `user` (`200` on ordinary intents, `403` on moderation), unverified/missing email staff rejected (`403 STAFF_EMAIL_REQUIRED` / `403 STAFF_EMAIL_UNVERIFIED`), unauthorized/self-elevation blocked (`403`), real RFC 6238 TOTP enroll (`200`), wrong TOTP rejected (`422`), AAL2 verified (`jwt_aal=aal2`), AAL2 queue allowed (`200`), and post-revocation previously issued AAL2 JWT immediately denied (`403`).
2. **CLS-02 Part 2 GoTrue + PostgREST E2E (`verify_stage4_cls02_part2_gotrue_aal2.ps1`):**
   - Outcome: **`PASS`** (`CLS02_PART2_GOTRUE_AAL2_E2E_PASS`)
   - Verified `v2.199.0` health, `403 MFA_REQUIRED` at AAL1 across all 5 admin report RPCs, `200 OK` at AAL2 with deleted-message redaction (`body_text: null`, `is_deleted: true`), Moderator AAL2 denied `403` on user reports while retaining `200` on `get_moderator_dispute_queue`, self-involved report denial (`403`), immediate AAL2 JWT invalidation after `revoke_moderator_role`, and PostgREST direct write/read rejection on `messages`, `user_reports`, and `audit_logs`.
3. **CLS-02 Part 2 Two-Session Concurrency (`verify_stage4_cls02_part2_concurrency.ps1`):**
   - Outcome: **`PASS`** (`CLS02_PART2_CONCURRENCY_PASS ... winner=SessionA loser=REPORT_ALREADY_RESOLVED res_audits=1 notifs=1 deadlock_detected=true`)
   - Confirmed `FOR UPDATE` single terminal winner, exact 1 audit/notification row, fault isolation for non-critical notification failures, propagation of `57014`/`40001`/`53100`, and genuine PG deadlock detector coverage.
4. **CLS-02 Part 1 Phase 4.2 Cancel-vs-Process Two-Session Race:**
   - Outcome: **`PASS`** (`P42_CONCURRENCY_PASS state=active|cancelled|false winner=cancel`)
   - Confirmed canonical lock ordering prevents deadlock and enforces mutually exclusive state transitions between `cancel_my_account_deletion_request()` and `process_pending_account_deletion()`.

---

## 5. Seeded `EXPLAIN (ANALYZE, BUFFERS)` Plan Checks

Executed inside an atomic `BEGIN ... ROLLBACK` block over 135 seeded `user_reports` rows (`enable_seqscan = off`):
- **Single-status queue (`idx_user_reports_queue_created_desc`):** `Index Only Scan using idx_user_reports_queue_created_desc on user_reports ur` (`Execution Time: 0.081 ms`).
- **Pending outbox retry (`idx_notification_events_outbox_pending`):** `Index Scan using idx_notification_events_outbox_pending on notification_events ne` (`Execution Time: 0.024 ms`).
- **Active priority queue (`submitted, under_review`):** Planned `Bitmap Index Scan` + `Sort` (`Memory: 25kB`, `Execution Time: 0.306 ms`) on low synthetic cardinality (`12` active rows), using `idx_user_reports_priority_queue` once selectivity threshold favors covering B-tree traversal.

---

## 6. Secret Hygiene & Disposable Teardown Evidence

- **Container Logs Audited Prior to Teardown:**
  - `lex_cls04_pg17` (`1,725` lines): `has_jwt=False`, `has_totp_uri=False`, `has_bearer=False`
  - `lex_cls04_gotrue` (`1,107` lines): `has_jwt=False`, `has_totp_uri=False`, `has_bearer=False`
  - `lex_cls04_postgrest` (`681` lines): `has_jwt=False`, `has_totp_uri=False`, `has_bearer=False`
  - `lex_cls04_kong` (`510` lines): `has_jwt=False`, `has_totp_uri=False`, `has_bearer=False`
- **Teardown & Scratch Secret Purge:**
  - `TEARDOWN_DONE REMAINING_CLS04_CONTAINERS=0 NETWORKS=0 VOLUMES=0`
  - `EPHEMERAL_SECRETS_SCRATCH_REMOVED=true` (`ephemeral_env.json` and `kong_cls04.yml` deleted)
