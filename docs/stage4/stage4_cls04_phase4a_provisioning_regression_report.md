# LocalExchange — CLS-04 Phase 4A: Provisioning Isolated Regression Report

**Date:** 2026-12-26  
**Environment:** Isolated disposable Docker stack `lex_cls04_p4a_*` (`PostgreSQL 17.12.0.002`, `GoTrue v2.199.0`, `PostgREST v16.6`, `Kong 2.8.1` on loopback `127.0.0.1:54553`)  
**Migration Scope Tested:** Full `44`-migration sequence (`#01`–`#43` + corrective [20261226132352_phase4_4_provision_user_phone_verification_hardening.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261226132352_phase4_4_provision_user_phone_verification_hardening.sql))  
**Cloud Database Touched:** **None** (`odfnltinkpjwsafvjbon` never modified)

---

## 1. Migration Replay Result

- Sequential replay of all `44` SQL migrations via `psql -v ON_ERROR_STOP=1`: **`REPLAY_44_PASS count=44`** (`0` errors, `0` skipped).
- Post-condition `DO` block confirmed `public.provision_user()` has `prosecdef = true`, pinned `search_path = pg_catalog, public, extensions`, `PUBLIC`/`anon` `EXECUTE = false`, `authenticated` `EXECUTE = true`, and strict `v_phone_confirmed_at IS NOT NULL AND NULLIF(...)` logic.

---

## 2. Step 2 Regression Matrix (All 9 Scenarios + Live GoTrue HTTP)

| Case | Scenario | Expected Behavior | Observed Isolated PG 17.12 Result | Status |
|---|---|---|---|---|
| **TC-01** | Confirmed phone (`phone` set + `phone_confirmed_at IS NOT NULL`) | `basic_verification_status = 'phone_verified'`; `1` `verification_records` row (`phone_otp`, `verified`, `verified_at = phone_confirmed_at`) | `phone_verified`, `1` verified record matching `phone_confirmed_at` | **PASS** |
| **TC-02** | Unconfirmed phone with `phone` populated (`phone_confirmed_at IS NULL`) + subsequent OTP confirmation | Remains `'unverified'` with `0` `verification_records`; when `phone_confirmed_at` later becomes non-null, re-call promotes cleanly to `'phone_verified'` + `1` `'verified'` record | Initial: `'unverified'`, `0` records. Post-confirmation re-call: promoted to `'phone_verified'`, `1` verified record | **PASS** |
| **TC-03** | Empty / blank phone (`''`) | `'unverified'`, `0` `verification_records` | `'unverified'`, `0` `verification_records` | **PASS** |
| **TC-04** | Missing `auth.users` row (valid JWT `sub` absent from `auth.users`) | Fails closed with `42501 UNAUTHORIZED` | Rejected cleanly (`SQLSTATE 42501`) | **PASS** |
| **TC-05** | Repeated `provision_user()` calls | Idempotent return payload (`platform_user_id`, `public_id`), `1` `user.provisioned` audit row | Exact same IDs, `audit_logs` count = `1` | **PASS** |
| **TC-06** | Concurrent `provision_user()` calls (2 parallel PG 17.12 `Start-Job` sessions on same `auth_user_id`) | Advisory lock serializes cleanly; zero duplicate errors; exact `1` `platform_users`, `1` `user_profiles`, `1` `verification_records`, `1` `user.provisioned` audit row | `STEP2_TC06_CONCURRENCY_PASS=1\|1\|1\|1` | **PASS** |
| **TC-07** | Existing verified profile re-invoked after `auth.users` phone/confirmation cleared (`phone = NULL`, `phone_confirmed_at = NULL`) | Existing `'phone_verified'` profile NEVER downgraded; existing `verification_records` unmodified (`1` row) | `basic_verification_status = 'phone_verified'`, `verification_records = 1` | **PASS** |
| **TC-08** | Suspended account (`account_status = 'suspended'`) | Rejected with `42501 ACCOUNT_SUSPENDED` | Rejected cleanly (`ACCOUNT_SUSPENDED`) | **PASS** |
| **TC-09** | Authenticated user attempting to provision another identity / `anon` call / direct `verification_records` insert | `provision_user()` takes 0 caller ID args (derives `auth.uid()`), denies `anon` (`42501`), denies direct DML on identity tables (`42501`) | All unauthorized paths rejected (`insufficient_privilege` / `42501`) | **PASS** |
| **HTTP** | Live GoTrue `v2.199.0` SMS OTP verify -> PostgREST `/rest/v1/rpc/provision_user` | HTTP `200`, `basic_verification_status = 'phone_verified'` | `STEP2_LIVE_GOTRUE_HTTP_PROVISION_PASS=true status=phone_verified` | **PASS** |

---

## 3. Existing SQL Regression Suites (`6/6 PASS` on 44-Migration Schema)

- `verify_stage4_phase1_identity.sql` — **PASS**
- `verify_stage4_phase4_2_account_deletion.sql` — **PASS**
- `verify_stage4_phase4_2_def03_def04.sql` — **PASS**
- `verify_stage4_cls02_part2_admin_user_reports.sql` — **PASS**
- `verify_day3_conversations_and_chat.sql` — **PASS**
- `verify_stage4_day6_7_block_and_report.sql` — **PASS**

---

## 4. Disposable Teardown Confirmation

`P4A_TEARDOWN_REM=0` — all `lex_cls04_p4a_*` containers, network, volume, and ephemeral Kong config removed cleanly.
