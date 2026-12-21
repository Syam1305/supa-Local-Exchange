# LocalExchange — Stage 4.9: Controlled Staging Cloud Migration Deployment Report

**Stage:** 4.9 (Controlled Staging Cloud Migration Deployment)  
**Workspace:** `C:\Projects\LocalExchange`  
**Target Supabase Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project`)  
**Environment Scope:** Staging (`env.cloud.local.json`: `APP_ENV=staging`, `SUPABASE_URL=https://odfnltinkpjwsafvjbon.supabase.co`)  
**PostgreSQL Engine:** `PostgreSQL 17.12 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`server_version_num = 170012`)  
**Deployment Window (UTC):** `2026-12-19T14:25:17Z` -> `2026-12-19T14:25:38Z` (`21s`)  
**Final Verdict:** **PASS WITH CONDITIONS**

> **Verdict Rationale:** All six explicitly authorized Stage 4 security migrations (`20261211120000`–`20261218000000`) deployed sequentially and cleanly to staging Cloud project `odfnltinkpjwsafvjbon` (`PUSH_EXIT=0`, `30` applied / `0` pending), every post-deployment schema, RLS, immutability trigger, `REVOKE MAINTAIN`, `SECURITY DEFINER`, `F-CLD-03`, and `anon` PostgREST check passed, `mods = 0` was preserved, `flutter analyze` (`0` issues) + `flutter test` (`170/170`) passed, local PG `15.20` (`5/5`) passed, and isolated PG `17.12` (`9/9`, including `F-CLD-03`) passed. Verdict is **PASS WITH CONDITIONS** solely because live Cloud authenticated two-user cross-account isolation and live Cloud `AAL2` moderator runtime tests remain **BLOCKED** pending two non-impersonated participant JWT sessions and separate authorization to provision a dedicated TOTP-enrolled moderator account, and `auth.*` recorded a single existing-session token refresh (`16:18:34 UTC`) after the `2026-12-18 16:08 UTC` backup (with zero `public.*` domain writes).

---

## 1. Authorization & Target Confirmation

- **Authorized Operations Performed:** Final read-only Cloud preflight, backup freshness audit, sequential deployment of the exact six approved migrations via linked Supabase CLI (`supabase db push --remote --skip-vault --yes`), read-only Cloud post-deployment verification, local Flutter and SQL regression runs, and report creation.
- **Unauthorized Operations Confirmed Not Performed:** Zero production deployment, zero moderator/admin account creation or promotion (`mods = 0`), zero test/user account modifications, zero Twilio/SMS or database password changes, zero Auth settings changes, zero unrelated migrations, zero Git commits or pushes, and zero destructive restores/rollbacks.

---

## 2. Final Pre-Deployment Gate & Backup Freshness Verification

### 2.1 Pre-Push Cloud Gate (`2026-12-19 14:21 UTC` – `14:24 UTC`)
| Gate | Verified Result | Status |
| :--- | :--- | :---: |
| Linked project & env | `supabase/.temp/project-ref` = `odfnltinkpjwsafvjbon`; `env.cloud.local.json`: `APP_ENV=staging` | **PASS** |
| PostgreSQL version | `PostgreSQL 17.12` (`server_version_num = 170012`) | **PASS** |
| Remote migration baseline | `24` applied (`202611270001`–`20261210160000`), exact `6` pending (`20261211120000`–`20261218000000`), `0` unexpected Cloud-only migrations | **PASS** |
| Cloud moderator/admin count | `0` (`platform_users = 4`, `mods = 0`) | **PASS** |
| Protected `supabase/config.toml` | SHA-256 unchanged: `5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E` | **PASS** |
| Dry-run deployment plan | `npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes db push --remote --skip-vault --dry-run` (`DRY_RUN_EXIT=0`): exact 6 migrations, `seeds: []`, `roles: []` | **PASS** |

### 2.2 Backup Integrity & Post-Backup Write Audit (`2026-12-18 16:08 UTC`)
- **Verified Backup:** `C:\LocalExchangeBackups\localexchange_cloud_pre_stage4_5_20261218_160752.dump` (`1,406,567` bytes, `SHA-256: 3CB1D19C343887A2EB2BC893E08B3A42DC2D7AF19479DFF679E4E9AC9EA2CF57`, PG 17 `pg_restore --list` exit `0`, `1,714` TOC entries, Stage 4.7 clean isolated PG 17 restore exit `0`).
- **`public.*` Domain & Identity Data Freshness:** **Zero writes after `2026-12-18 13:21:40 UTC`** (~`2h 46m` **before** the `16:08:10 UTC` dump header). Exact row counts and max timestamps matched the backup snapshot across all `25` `public` tables (`platform_users = 4` `13:20:08`, `user_profiles = 4` `13:21:40`, `audit_logs = 21` `13:21:40`, `liquidity_intents = 2` `Dec 11`, `match_requests = 1` `Dec 11`, `match_allocations = 1` `Dec 11`, `exchange_sessions = 1` `Dec 11`, `location_proposals = 1` `Dec 11`, `disputes = 0`, `reports = 0`, `messages = 0`, `idempotency_keys = 0`).
- **Observed Non-Domain Auth / Scheduler Activity After `16:08 UTC`:**
  1. Existing user `1b4842af` (`auth.users = 6`, `0` creations, `0` deletions, `0` new sign-ins, `max_last_signin = 13:20:06 UTC`) recorded an ephemeral GoTrue token refresh at `2026-12-18 16:18:34 UTC` (`auth.sessions.refreshed_at`, `auth.refresh_tokens`, `auth.users.updated_at`).
  2. `cron.job_run_details` recorded `1,357` normal 1-minute scheduler ticks (`lex_expire_stale_lifecycle_records`, touching zero domain rows).
  - *Assessment:* Because all `25/25` `public` domain tables and user identities remained 100% frozen before `16:08 UTC` (and automated non-interactive `pg_dump` cannot run without the rotated DB password), pre-push backup freshness for LocalExchange application data was confirmed.

---

## 3. Six Migration Checksums & Sequential Execution Results

Executed atomically inside one window via:
`npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes db push --remote --skip-vault --yes`

- **Start Timestamp (UTC):** `2026-12-19T14:25:17Z`
- **End Timestamp (UTC):** `2026-12-19T14:25:38Z` (`21s` total, `PUSH_EXIT=0`)
- **Pre -> Post Migration Count:** `24` -> **`30`**

| Order | Version | Filename | Pre-Push Verified SHA-256 (Matches Stage 4.3) | Cloud Result |
| :---: | :---: | :--- | :--- | :---: |
| **1** | `20261211120000` | `20261211120000_stage_4_45_m1_moderator_security_hardening.sql` | `64117266B4B08939477A2E471AA3D172F3B2AFFEE1FD426990BF439AB86FD7DD` | **APPLIED** |
| **2** | `20261211130000` | `20261211130000_stage_4_45_m2_moderator_rpcs.sql` | `667E1F3F7DE952F09B442E896D51124140D83BB81CB36551E47569ABF6AA2CDB` | **APPLIED** |
| **3** | `20261216150000` | `20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql` | `F09844B4133B3DF1521BFD73CDC3EBAD006F9AA3E4131270B4E291879C63D537` | **APPLIED** |
| **4** | `20261216160000` | `20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql` | `C922B69DFF98DBD7C5EEADAA555CD2A182937E942F20EF0CFDB47FF677A6CFB0` | **APPLIED** |
| **5** | `20261216170000` | `20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql` | `AF91A6B2703296BE299C20A7FFA1AC93871F71AFC4D45D1C531BFBC738DF842A` | **APPLIED** |
| **6** | `20261218000000` | `20261218000000_stage_4_2_f_cld_03_option_a.sql` | `FE51B036DF2ABE482282A9BA9030D72A5187842777923223F4A20479FABACD14` | **APPLIED** |

---

## 4. Final Remote Migration History (`odfnltinkpjwsafvjbon`)

Verified via `npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes migration list --linked` (`exit 0`) and `supabase_migrations.schema_migrations`:
- **Total Applied Migrations:** **`30`** (`min = 202611270001`, `max = 20261218000000`)
- **Pending Local Migrations:** **`0`**
- **Unexpected Cloud-Only Migrations:** **`0`**
- **Complete Ordered History (`30/30`):** `202611270001`, `202611270002`, `202611270003`, `202611270004`, `202611270005`, `202611300001`, `202611300002`, `202611300003`, `202612020001`, `202612020002`, `202612020003`, `202612020004`, `202612020005`, `20261205072725`, `20261206033449`, `20261206082200`, `20261206102611`, `20261207100825`, `20261207100919`, `20261209064322`, `20261209154000`, `20261209162000`, `20261210150000`, `20261210160000`, `20261211120000`, `20261211130000`, `20261216150000`, `20261216160000`, `20261216170000`, `20261218000000`.

---

## 5. Post-Deployment Database Security, Moderator Safety & Data Integrity (`--read-only`)

| Control / Invariant Verified on Live Cloud | Observed Evidence | Status |
| :--- | :--- | :---: |
| Public tables & RLS coverage | `pub_tables = 26` (`25` core + `dispute_assignment_history`), **`pub_rls = 26/26`** (`relrowsecurity = true`) | **PASS** |
| Blanket moderator RLS bypass removal (`M1`/`M6-A`) | `total_policies = 34`; `mod_fn_policy_cnt = 1` (`audit_logs:audit_logs_select_mod_or_admin`, strictly assignment-scoped to `target_table = 'disputes'` for non-self `assigned_moderator_id = caller`) | **PASS** |
| Audit log & assignment history immutability (`M1`/`M6-B`) | `audit_trigs = 2` (`trg_audit_logs_immutable_row`, `trg_audit_logs_immutable_truncate`); `hist_trigs = 2` (`trg_dispute_assignment_history_immutable_row`, `trg_dispute_assignment_history_immutable_truncate`); `prevent_audit_log_mutation()` and `prevent_dispute_assignment_history_mutation()` revoke `authenticated` | **PASS** |
| PG 17 `REVOKE MAINTAIN` & client grants | `client_maintain_cnt = 0` across all `26` tables; `anon_public_priv_cnt = 0` | **PASS** |
| AAL2 & assignment enforcement (`M1`/`M6-A`) | `is_moderator_or_admin()` checks `_current_jwt_aal() = 'aal2'` (`true`); `resolve_exchange_dispute` enforces `v_dispute.status = 'open'` / `assigned_moderator_id` rejection with `42501 DISPUTE_ACCESS_DENIED` (`true`); `disputes` adds `assigned_moderator_id`, `claimed_at` (`2/2`); `_current_jwt_aal()` revokes `authenticated` | **PASS** *(DDL/catalog)* |
| M2 & M6-B RPC privileges | All `8` moderator/admin RPCs (`claim_exchange_dispute`, `resolve_exchange_dispute`, `get_my_moderation_capabilities`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail`, `admin_list_stale_exchange_disputes`, `admin_reassign_exchange_dispute`, `admin_recover_stale_exchange_dispute`) grant `authenticated` only | **PASS** |
| M6-C message truncation metadata | `get_moderator_dispute_detail(uuid)` live definition includes `LIMIT 201` probe, `messages_truncated`, `returned_message_count` (`detail_has_truncation = true`) | **PASS** |
| `F-CLD-03` blocked-pair lockdown | `private` schema: `public=false, anon=false, authenticated=false, service_role=true`; `private.is_blocked_pair(uuid,uuid)`: `public/anon/authenticated=false`; `public.is_blocked_pair(uuid,uuid)`: `public/anon/authenticated=false, service_role=true`; `public.is_conversation_pair_unblocked(uuid)`: `anon=false, authenticated=true` | **PASS** |
| `SECURITY DEFINER` `search_path` & `anon` RPC lock | `unsafe_secdef_cnt = 0` across `public` + `private`; `anon_exec_fns = ["public.health_ping"]` only; `pub_exec_fns = null` | **PASS** |
| Live `anon` PostgREST HTTP probes (`env.cloud.local.json`) | `GET /rest/v1/{dispute_assignment_history,platform_users,audit_logs}` -> `401`; `POST /rest/v1/rpc/{get_my_moderation_capabilities,get_moderator_dispute_queue,admin_list_stale_exchange_disputes}` -> `401`; `POST /rest/v1/rpc/{is_blocked_pair,is_conversation_pair_unblocked,get_moderator_dispute_detail,claim_exchange_dispute,resolve_exchange_dispute}` -> `404` | **PASS** |
| **Moderator/admin count preserved at zero** | **`mods = 0`** (`0` moderator or admin accounts created) | **PASS** |
| Domain & PostGIS/financial integrity | `platform_users=4`, `user_profiles=4`, `intents=2`, `match_requests=1`, `allocations=1`, `sessions=1`, `disputes=0`, `audit_logs=21`, `rep_events=2`, `auth_users=6`, `active_cron_jobs=2`; `PostGIS 3.3` (`3` `geography(Point,4326)` cols); `9/9` `*_paise` `bigint` (`non_bigint_paise_cols=0`); `expected_idx_cnt=8/8` | **PASS** |

---

## 6. Local Regression & Isolated PG 17.12 Verification

### 6.1 Flutter Static Analysis & Full Test Suite
- `flutter analyze`: **`No issues found!`** (`138.9s`, `ANALYZE_EXIT=0`)
- `flutter test --no-pub -r compact --timeout 30s` (with `NO_PROXY=127.0.0.1,localhost`): **`170 / 170` passed** (`FLUTTER_TEST_EXIT=0`, `0` failures, `0` skips)

### 6.2 Stage 4.45 & `F-CLD-03` SQL Verification Suites (Rolled Back)
1. **Local Supabase Stack (`supabase_db_local_exchange`, PostgreSQL `15.20`, `29` applied migrations through `M6-C`):** **`5 / 5` PASSED (`exit 0`)**:
   - `verify_stage4_45_m1_moderator_hardening.sql` — `EXIT=0`
   - `verify_stage4_45_m2_moderator_rpcs.sql` — `EXIT=0`
   - `verify_stage4_45_m6_a_authorization_remediation.sql` — `EXIT=0`
   - `verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql` — `EXIT=0`
   - `verify_stage4_45_m6_c_detail_truncation_metadata.sql` — `EXIT=0`
2. **Isolated PostgreSQL `17.12` Verification (`stage49_pg17_verify`, restored Cloud dump + all `6` migrations applied sequentially, container deleted cleanly `PG17_CLEANUP_EXIT=0`):** **`9 / 9` PASSED (`exit 0`)**:
   - `verify_stage2_schema.sql` (`26/26` tables + RLS) — `EXIT=0`
   - `verify_stage4_39_batch2_disputes.sql` — `EXIT=0`
   - `verify_stage4_42_idempotency_retention.sql` — `EXIT=0`
   - `verify_stage4_45_m1_moderator_hardening.sql` — `EXIT=0`
   - `verify_stage4_45_m2_moderator_rpcs.sql` — `EXIT=0`
   - `verify_stage4_45_m6_a_authorization_remediation.sql` — `EXIT=0`
   - `verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql` — `EXIT=0`
   - `verify_stage4_45_m6_c_detail_truncation_metadata.sql` — `EXIT=0`
   - `verify_stage4_3_f_cld_03_blocked_pair.sql` — `EXIT=0`

*(Note: During `stage49_pg17_verify` disposable restore, `PG17_RESTORE_EXIT=1` reflected only non-`stage49_verify_db` `cron` metadata lines already documented in Stage 4.7; all 6 migrations applied with `EXIT=0` and all 9 SQL test suites passed with `EXIT=0`.)*

---

## 7. Live Cloud Acceptance Tests & Blocked Checks

| Cloud Acceptance Check | Status | Reason / Evidence |
| :--- | :---: | :--- |
| Anonymous (`anon`) PostgREST table & RPC boundary probes (`11` endpoints) | **PASS** | All `11/11` denied with HTTP `401` / `404` |
| **Live two-user authenticated cross-account Cloud RLS & `F-CLD-03` probe isolation** | **BLOCKED** | Two independent non-impersonated authenticated staging JWT sessions are not available without interactive Phone OTP login or JWT forgery (prohibited). |
| **Live Cloud `AAL1` / `AAL2` moderator acceptance testing** | **BLOCKED** | Cloud moderator/admin account count is intentionally **`0`** (`mods = 0`), and creating/promoting moderator accounts was unauthorized in Stage 4.9. |

---

## 8. Final Safety & Preservation Confirmations

- **Only Six Approved Migrations Deployed:** `20261211120000`–`20261218000000` deployed in exact sequence (`30` total on `odfnltinkpjwsafvjbon`); zero unrelated migrations pushed.
- **No Production Project Touched:** `supabase/.temp/project-ref` and `env.cloud.local.json` (`APP_ENV=staging`) locked strictly to staging ref `odfnltinkpjwsafvjbon`.
- **Zero Moderator/Admin Accounts Created:** Confirmed `mods = 0` pre- and post-deployment.
- **Zero Unrelated Auth, Twilio, User, or Password Changes:** `auth.users = 6`, `supabase/config.toml` SHA-256 unchanged (`5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E`).
- **Git Discipline & Secret Hygiene:** Zero commits, pushes, resets, or exposed secrets; temporary `stage49_pg17_verify` Docker resources removed cleanly.

**Stopped after Stage 4.9. Do not proceed to moderator provisioning, live Cloud OTP sessions, or further changes without separate explicit human authorization.**
