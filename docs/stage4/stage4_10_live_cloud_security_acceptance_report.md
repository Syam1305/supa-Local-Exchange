# LocalExchange — Stage 4.10: Live Cloud Security Acceptance Testing Report

**Stage:** 4.10 (Live Cloud Security Acceptance Testing)  
**Workspace:** `C:\Projects\LocalExchange`  
**Target Supabase Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · `APP_ENV=staging`)  
**PostgreSQL Version:** `PostgreSQL 17.12` (`server_version_num = 170012`)  
**Date:** 2026-12-19  
**Overall Verdict:** **BLOCKED — REQUIRED AUTHENTICATED SESSIONS UNAVAILABLE**

> **Verdict Rationale:** Every non-authenticated Cloud security inspection (`30` applied migrations, `26/26` RLS tables, `19/19` anonymous PostgREST denials, `F-CLD-03` schema/function revocations, `AAL2` and assignment-ownership RPC/RLS definitions, `4` immutability triggers + zero `MAINTAIN` privileges, and `mods = 0`), local PG `15.20` regression (`5/5`), isolated PG `17.12` regression (`9/9` including `F-CLD-03`), and Flutter regression (`170/170`, `0` analyzer issues) **PASSED**. However, Stage 4.10's core objective is **real authenticated Cloud runtime acceptance** (`RLS-01`–`RLS-09`, authenticated `F-CLD-03` probes, and live Cloud moderator `AAL2` runtime), which is **BLOCKED** because two legitimate non-impersonated Cloud OTP sessions (`env.cloud.local.json` stores no user OTPs/JWTs/passwords) and an authorized Cloud moderator account (`mods = 0`) are unavailable without forging JWTs or creating accounts (explicitly prohibited).

---

## 1. Source Inspection & Live Cloud Baseline Verification (Sections 3 & 4)

Reconciled [stage4_9_staging_cloud_migration_deployment_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_9_staging_cloud_migration_deployment_report.md), [stage4_8_controlled_cloud_deployment_plan.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_8_controlled_cloud_deployment_plan.md), [stage4_7_postgresql_restore_error_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_7_postgresql_restore_error_remediation_report.md), the six deployed SQL migrations, `verify_stage4_3_f_cld_03_blocked_pair.sql`, and Flutter M6-C/M6-D tests, then verified live Cloud (`odfnltinkpjwsafvjbon`) read-only:

| Baseline Check | Observed Live Cloud Evidence | Status |
| :--- | :--- | :---: |
| Project ref & staging env | `odfnltinkpjwsafvjbon` · `env.cloud.local.json` keys (`APP_ENV=staging`, `APP_NAME`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `LIVEKIT_WSS_URL`) | **PASS** |
| PostgreSQL engine | `PostgreSQL 17.12 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`170012`) | **PASS** |
| Migration state | `30` applied (`202611270001`–`20261218000000`), `0` pending, `0` unexpected Cloud-only migrations | **PASS** |
| Public tables & RLS | `26` `public` tables, **`26/26` `relrowsecurity = true`**, `0` `USING (true)`/`WITH CHECK (true)` policies | **PASS** |
| Moderator/admin count | **`0`** (`platform_users = 4`, `mods = 0`) | **PASS** |
| Search path & grants | `unsafe_secdef_cnt = 0` (`public` + `private`), `client_maintain_cnt = 0`, `anon_public_tbl_cnt = 0`, `anon` function execute strictly limited to `public.health_ping()` | **PASS** |
| Live `anon` PostgREST probes | `9/9` table `GET` probes -> `401`; `10/10` RPC `POST` probes -> `401` / `404` (`19/19` denied) | **PASS** |

---

## 2. Two-User Authenticated RLS Acceptance (`RLS-01` – `RLS-09`, Section 5)

Verified policy definitions directly via live Cloud `pg_policies`, while runtime authenticated dual-session probes remain **BLOCKED** (`0` stored user OTPs/JWTs; JWT forging and user impersonation prohibited):

| Test ID | Objective | Live Cloud Runtime Status | Static Policy Evidence Observed on Cloud | Blocker & Follow-Up |
| :--- | :--- | :---: | :--- | :--- |
| **RLS-01** | Own profile access (User A / User B) | **BLOCKED** | `platform_users_select_own`: `auth_user_id = auth.uid()`; `user_profiles_select_own_or_assigned_mod`: `user_id = current_platform_user_id()` | Needs 2 legitimate OTP sessions |
| **RLS-02** | Cross-account profile isolation | **BLOCKED** | Same own-row predicates; blanket `OR is_moderator_or_admin()` removed | Needs 2 legitimate OTP sessions |
| **RLS-03** | Liquidity intent & history isolation | **BLOCKED** | `liquidity_intents_select_owner`: owner only; `intent_status_history_select_owner`: owner via intent | Needs 2 legitimate OTP sessions |
| **RLS-04** | Match request & allocation isolation | **BLOCKED** | `match_requests_select_participants`, `match_allocations_select_participants_or_mod` | Needs 2 legitimate OTP sessions |
| **RLS-05** | Exchange session isolation | **BLOCKED** | `exchange_sessions_select_participants_or_mod` (`is_allocation_participant` or assigned mod) | Needs 2 legitimate OTP sessions |
| **RLS-06** | Dispute & assignment history isolation | **BLOCKED** | `disputes_select_participants_or_mod`, `dispute_assignment_history_select_admin` | Needs 2 legitimate OTP sessions |
| **RLS-07** | Conversation message isolation | **BLOCKED** | `messages_select_participant`, `messages_insert_active_non_blocked` | Needs 2 legitimate OTP sessions |
| **RLS-08** | Location isolation (`location_proposals`, `temporary_location_shares`) | **BLOCKED** | Scoped participant/session/active-share policies only | Needs 2 legitimate OTP sessions |
| **RLS-09** | Blocked-user isolation | **BLOCKED** | `messages_insert_active_non_blocked` enforces `is_conversation_pair_unblocked(conversation_id)` | Needs 2 OTP sessions + approved test block |

---

## 3. `F-CLD-03`, Moderator `AAL2`, Audit Logs & Dispute Workflow Checks (Sections 6–9)

| Control Area | Live Cloud Read-Only / Anon Verification | Live Cloud Authenticated Runtime | Isolated PG 17 / Local PG 15 Verification |
| :--- | :--- | :---: | :--- |
| **`F-CLD-03` Blocked-Pair Protection (`CLD-FCLD03`)** | **PASS:** `public.is_blocked_pair(uuid,uuid)` revoked from `public`/`anon`/`authenticated` (`service_role=true`); `private` schema & `private.is_blocked_pair` inaccessible to `anon`/`authenticated`; `is_conversation_pair_unblocked(uuid)` (`conv_helper_scoped=true`) wired into `messages_insert_active_non_blocked`; anon REST probes -> `404` | **BLOCKED** (requires real authenticated Cloud sessions) | **PASS** in `verify_stage4_3_f_cld_03_blocked_pair.sql` (`PG17 EXIT=0`) |
| **Moderator `AAL2` Enforcement (`CLD-MOD-CAT-01` / `AAL2-01`)** | **PASS:** `_current_jwt_aal()` locked from `authenticated` (`jwt_aal_locked=true`), `is_moderator_or_admin()` checks `_current_jwt_aal() = 'aal2'` (`mod_aal2=true`), M2 queue/detail & `claim_exchange_dispute` / `resolve_exchange_dispute` / `admin_*` guards verified (`mods = 0` preserved) | **BLOCKED** (`mods = 0`; creating/promoting moderators prohibited) | **PASS** in `verify_stage4_45_m1`–`m6_c` (`PG15 5/5`, `PG17 9/9`) |
| **Audit Log & History Immutability (`CLD-AUDIT-01`)** | **PASS:** `al_auth_write=false`, `dah_auth_write=false`, `client_maintain_cnt=0`, `4/4` triggers (`trg_audit_logs_immutable_row`, `trg_audit_logs_immutable_truncate`, `trg_dispute_assignment_history_immutable_row`, `trg_dispute_assignment_history_immutable_truncate`) present | **N/A** (destructive writes on Cloud audit records prohibited) | **PASS** in `m1` & `m6_b` (`PG15`, `PG17`) |
| **Dispute Assignment, Unclaimed Denial, Self-Exclusion, Recovery (`M1`/`M6-A`/`M6-B`/`M6-C`)** | **PASS:** `resolve_exchange_dispute` rejects `open` & non-assigned callers with `42501 DISPUTE_ACCESS_DENIED`; `get_moderator_dispute_detail` emits truncation metadata; `admin_reassign_*` / `admin_recover_stale_*` enforce `is_admin_user()`, stale validation, and row locks | **BLOCKED** (`mods = 0`) | **PASS** in `m1`, `m6_a`, `m6_b`, `m6_c` (`PG15`, `PG17`) |

---

## 4. Flutter Application Verification (Section 10)

Executed cleanly in Stage 4.10:
- `flutter analyze`: **`No issues found!`** (`36.9s`, `ANALYZE_EXIT=0`)
- `flutter test --no-pub -r compact --timeout 30s` (`NO_PROXY=127.0.0.1,localhost`): **`170 / 170` passed** (`FLUTTER_TEST_EXIT=0`), covering:
  - Moderator capability cache invalidation on revocation/MFA/auth/session/token changes & `dispute_access_denied` detail clearing (`test/features/moderation/moderator_m6_c_cache_and_truncation_test.dart`, `moderator_m6_d_mfa_navigation_test.dart`)
  - Moderator dashboard authorization & dispute claim/resolution/detail UI (`test/features/moderation/moderator_dashboard_test.dart`, `moderator_claim_and_resolution_test.dart`)
  - Authentication `PGRST301`/expired-JWT & batch 3/3A.1 security tests (`test/features/matching/matching_repository_auth_error_test.dart`, `test/security/stage4_39_batch3_security_test.dart`, `test/security/stage4_45_3a1_local_http_idempotency_test.dart`)

*(Unit/widget coverage uses fake repositories / local HTTP mocks and is classified strictly under Flutter verification, separate from live Cloud acceptance.)*

---

## 5. Separated Environment Scorecard (Section 11)

| Environment Layer | Passed | Failed | Blocked | Not Applicable | Scope Note |
| :--- | :---: | :---: | :---: | :---: | :--- |
| **1. Live Cloud (Read-Only Baseline, Catalog, `anon` REST)** | `10` | `0` | `0` | `0` | Baseline parity, `19/19` `anon` probes, `F-CLD-03` & `AAL2` catalog/grants, immutability triggers |
| **1b. Live Cloud (Authenticated Runtime Acceptance)** | `0` | `0` | `11` | `0` | `RLS-01`–`RLS-09`, `CLD-FCLD03-02`, `CLD-MOD-AAL2-01` |
| **2. Local PostgreSQL (`15.20`, `supabase_db_local_exchange`)** | `5` | `0` | `0` | `0` | `verify_stage4_45_m1`–`m6_c` (`ROLLBACK;`) |
| **3. Isolated PostgreSQL (`17.12`, disposable `stage410_pg17_sec`)** | `9` | `0` | `0` | `0` | `verify_stage2_schema`, `batch2_disputes`, `idempotency_retention`, `m1`–`m6_c`, `f_cld_03_blocked_pair` |
| **4. Flutter Static Analysis & Unit/Widget Tests (`3.44.8`)** | `170` | `0` | `0` | `0` | `flutter analyze` `0` issues + `170/170` tests |

Machine-readable matrix: [stage4_10_security_acceptance_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_10_security_acceptance_matrix.json)

---

## 6. Discovered Issues, Preservation & Next Requirements

- **New Security Defects Discovered:** `0` (`F-CLD-04` Auth leaked-password protection remains an informational Cloud Dashboard Auth item for password-free OTP auth).
- **Pre-Existing Requirements Blocking Full Live Acceptance:**
  1. Two legitimate authenticated Cloud staging sessions (signed in via interactive Phone OTP) to unblock `RLS-01`–`RLS-09` and `CLD-FCLD03-02`.
  2. Explicit owner approval + Cloud TOTP MFA enablement + Runbook provisioning (`docs/stage4/moderator_provisioning_and_revocation_runbook.md`) to unblock `CLD-MOD-AAL2-01`.
- **Preservation Confirmed:** Zero migrations pushed, zero Cloud schema/policy/function/grant edits, zero user/moderator accounts created (`mods = 0`), zero Auth/Twilio/password edits, zero Git commits/pushes/resets, disposable `stage410_pg17_sec` container removed (`PG17_CLEANUP_EXIT=0`).

**Stopped after Stage 4.10. Awaiting explicit human authorization before provisioning any moderator account or running interactive authenticated Cloud sessions.**
