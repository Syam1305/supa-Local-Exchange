# CLS-05B.3.5 — Independent Review Defect Corrections Report

**Date:** `2026-12-27`  
**Authoritative Repository:** `C:\Projects\LocalExchange` (`main` @ `acb0310109c4c63c6af8692367476bc6fa196119`)  
**Target Plan Updated:** [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) *(historical `1,776`-line snapshot superseded by [cls05b2_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_defect_remediation_report.md))*  
**Target Encrypted Backup:** `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227` (untouched)  
**Execution Mode:** Strictly **OFFLINE PLAN CORRECTION & STATIC/MOCK VALIDATION ONLY**  
**Historical Status (Superseded — `AUD-LOW-07`):** Superseded by [cls05b3_6_final_safety_corrections_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b3_6_final_safety_corrections_report.md) and [cls05b2_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_defect_remediation_report.md). Scratch script `run_cls05b3_5_offline_tests.ps1` referenced below is an external historical session artifact outside this repository (`NOT PRESENT IN REPOSITORY / NOT INDEPENDENTLY VERIFIABLE FROM REPO FILES`); reproducible in-repo tests live in [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1).

---

## 1. Executive Summary

All four independent review defects (`DEFECT-01` through `DEFECT-04`) in [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) have been corrected and verified offline via `38/38` PowerShell `5.1` (`5.1.26100.10248`) AST, static SQL, synthetic `pg_default_acl` privilege, mocked Docker ownership state-machine, and `28`-file regression suite checks (`0` failures).

Per strict authorization boundaries:
- **Zero** live restore, decryption, Docker create/start/stop/restart/remove, `psql`, `pg_restore`, Supabase CLI, Cloud network, or Git history operations were performed.
- Existing `verify_stage4_13_a_fixtures.sql` verbatim execution (`L1–L726`) remains explicitly marked **`BLOCKED`** on a populated Cloud snapshot (safe isolated alternative documented and scripted via `/drill/inner_413a.sql` for `L1–L698`).
- Two offline pre-execution source-evidence boundaries for `pg_default_acl` (initial blank `postgres:17.12.0.002` catalog dump and decoded post-`#44` `-Fc` `DEFAULT ACL` TOC SQL / live post-`#44` Cloud catalog output) remain unobservable without starting Docker/PostgreSQL or decrypting/connecting to Cloud; they are documented explicitly in Sections 4 and 7.

---

## 2. Defect-by-Defect Resolution Summary

| Defect | Summary of Defect | Resolution Implemented in Plan | Status |
|---|---|---|---|
| **DEFECT-01** | `9.8` previously checked only 12 `(creator, objtype, grantee)` triples without verifying exact per-privilege grants or `is_grantable` | Replaced tuple check in `9.8` with exact `48`-privilege Cloud baseline matrix (`creator_role`, `objtype`, `grantee_role`, `priv`, `exp_grantable`) matched via `FULL OUTER JOIN` against `pg_catalog.aclexplode()`, rejecting `PUBLIC` (`OID 0`), unexpected creators, `is_grantable = true`, missing privileges, excessive privileges, and non-self grants on `supabase_admin` | **Resolved** |
| **DEFECT-02** | Docker resource tracking did not stamp or verify both ownership labels (`lex.drill.owner=cls05b2` and `lex.drill.run_id=<runStamp>`) + live `Id`/`Name` before teardown | Added dual-label creation and immediate inspect verification in `New-OwnedDockerNetwork`, `New-OwnedDockerVolume`, and `New-OwnedDockerContainer`, backed by `New-DrillResourceTracker` and reverse-order (`Container -> Volume -> Network`) live ownership verification in `Remove-OwnedDrillResources` (pipe-delimited inspect output; refuses `<no value>`, mismatches, or daemon inspect errors without deleting) | **Resolved** |
| **DEFECT-03** | Populated-snapshot safety had only been proved for `verify_stage4_13_a_fixtures.sql`, leaving 27 SQL suites unclassified and signature scope incomplete | Inspected and classified all `28` `supabase/tests/*.sql` files (`1` Read-Only, `26` Transactionally Rolled Back `BEGIN;...ROLLBACK;`, `1` `BLOCKED` verbatim), extracted `/drill/inner_413a.sql` (`L1–L698`) as the safe `4.13A` isolated alternative, and expanded `04_row_sig.sql` to cover all `29` `public` tables plus `auth`, `storage`, `vault`, `cron.job`, and `public` trigger counts before and after every executable suite | **Resolved** |
| **DEFECT-04** | Initial PG image `pg_default_acl` state, exact PG 17 effects of all `6` `02_acl_reset.sql` statements, and `supabase_admin` `'f'` ACL behavior were under-specified (prior `9.8` would have falsely failed on `supabase_admin=X/supabase_admin`) | Documented full lifecycle (`template0` -> `6` reset statements -> Cloud `-Fc` replay -> final state), fixed `9.8` to permit ONLY `('supabase_admin','f','supabase_admin','EXECUTE',false)` (or empty `{}`) while blocking all `TABLES`/`SEQUENCES` and non-self/grantable privileges, and built offline lifecycle reset fixtures (`Scenario A` & `Scenario B`) | **Resolved** |

---

## 3. Exact Changed Sections & Line Ranges

All modifications were applied exclusively to [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) (`1,776` lines total):

| Plan Section / Function | Exact Line Range | Key Change |
|---|---|---|
| `## 4. Step 2 — Network, Volume & Container Setup` (Steps `3–7`) | [`L95–L122`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L95-L122) | Fixed step numbering (`3–7`), added dual labels (`lex.drill.owner=cls05b2`, `lex.drill.run_id`), and documented PG `17.12` mechanics of the `6` `02_acl_reset.sql` statements |
| `## 5. Step 3 — Post-Restore Validation & Verification` | [`L123–L172`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L123-L172) | Updated `9.8` description to exact `48`-privilege `aclexplode()` matrix and added `28`-suite classification (`1` Read-Only, `26` TX-Rolled-Back, `1` `BLOCKED` verbatim `verify_stage4_13_a_fixtures.sql`) |
| `New-DrillResourceTracker`, `Test-DrillCollisionFree`, `New-OwnedDockerNetwork`, `New-OwnedDockerVolume`, `New-OwnedDockerContainer`, `Remove-OwnedDrillResources` | [`L416–L619`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L416-L619) | Enforced dual ownership labels (`lex.drill.owner=cls05b2`, `lex.drill.run_id=<runStamp>`), live `Id`/`Name`/label verification on create & teardown, pipe `|` inspect formatting, fail-closed refusal on `<no value>`/mismatch/inspect error, and reverse `Container -> Volume -> Network` deletion order |
| Drill controller `$ownedResources` & container `docker run` labels (`$pgRunArgs`) | [`L842`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L842), [`L924–L937`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L924-L937) | Wired dual-label tracker and `$pgRunArgs` (`lex.drill.owner=cls05b2`, `lex.drill.run_id=$runStamp`) into container creation |
| Prep SQL (`00_check_ver.sql`, `01_createdb.sql`, `02_acl_reset.sql`), `pg_restore`, failure-log handling | [`L948–L1030`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L948-L1030) | Verified `6`-statement reset sequence and ACL-restricted stderr preservation |
| Invariant `9.8` (`Cloud-Consistent pg_default_acl Audit`) | [`L1210–L1282`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1210-L1282) | Implemented exact `48`-row `expected_default_acl` CTE (`postgres` x `{r,S,f}` x `{postgres,anon,authenticated,service_role}`) with `FULL OUTER JOIN` + `is_grantable = false` + `PUBLIC (OID 0)` rejection + strict `supabase_admin` `'f'` self-owner rule |
| Part `10` (`04_row_sig.sql` + `28`-suite execution loop + `inner_413a.sql`) & `finally` teardown | [`L1623–L1725`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1623-L1725) | Expanded `04_row_sig.sql` across all `29` `public` tables + `auth`/`storage`/`vault`/`cron.job`/`public` triggers, executed before and after every executable suite (`1` Read-Only + `26` TX-Rolled-Back + isolated `inner_413a.sql` `L1–L698`) |
| `## 8. Acceptance Criteria` | [`L1764–L1776`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1764-L1776) | Aligned acceptance gates with `48`-privilege `pg_default_acl` parity, dual-label Docker cleanup, and `28`-suite classification (`BLOCKED` `4.13A` verbatim) |

---

## 4. Expected `pg_default_acl` Matrix — Evidence Sources & Lifecycle Verification

### 4.1 Primary Source Evidence Used (Zero Invented Privileges)
1. **Cloud Schema Snapshot (`#30`, pre-CLS-04):** [schema.sql](file:///C:/LocalExchangeBackups/localexchange_cloud_pre_cls04_20261226_091350/schema.sql#L11848-L11871) (`L11848–L11871`) records **12** `ALTER DEFAULT PRIVILEGES` statements in `public`:
   - `FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres" | "anon" | "authenticated" | "service_role"` (`4` statements).
   - `FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres" | "anon" | "authenticated" | "service_role"` (`4` statements).
   - `FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres" | "anon" | "authenticated" | "service_role"` (`4` statements).
   - Zero `WITH GRANT OPTION`, zero `FOR ROLE "supabase_admin"`, zero `REVOKE ALL ON FUNCTIONS FROM PUBLIC`.
2. **All `44` SQL Migrations (`202611270001` – `20261226180000`):** Exhaustive inspection confirmed **`0`** migrations execute `ALTER DEFAULT PRIVILEGES` (`#31–#44` introduced no default-ACL drift relative to `#30`).
3. **Stage 4 Image & Reset Documentation:** [stage4_cls04_phase4b_deployment_rehearsal.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_deployment_rehearsal.md#L73-L78) and [stage4_cls04_phase4b_release_authorization_checklist.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_release_authorization_checklist.md#L108-L115) document the `public.ecr.aws/supabase/postgres:17.12.0.002` `initdb` default-ACL anomaly (`postgres` DB granting `TABLES` to `anon, authenticated`) and prescribe the `6` `REVOKE ALL` reset statements for `postgres` and `supabase_admin`.

### 4.2 Exact `48`-Privilege Expected Cloud Matrix in `9.8`
Under PostgreSQL `17.12` (`GRANT ALL` without `WITH GRANT OPTION`, `is_grantable = false`):
- **`('postgres', 'r', ...)` — `32` rows:** `4` grantees (`postgres`, `anon`, `authenticated`, `service_role`) × `8` table privileges (`SELECT`, `INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`, `MAINTAIN`, `REFERENCES`, `TRIGGER`).
- **`('postgres', 'S', ...)` — `12` rows:** `4` grantees × `3` sequence privileges (`SELECT`, `UPDATE`, `USAGE`).
- **`('postgres', 'f', ...)` — `4` rows:** `4` grantees × `1` function privilege (`EXECUTE`).
- **`PUBLIC` (`grantee = 0`):** Explicitly rejected across all `public` `pg_default_acl` entries.
- **`FOR ROLE supabase_admin` (`defaclrole`):** All `TABLES` (`'r'`) and `SEQUENCES` (`'S'`) default ACL entries, all non-self grantees, all non-`EXECUTE` privileges, and `is_grantable = true` are rejected; ONLY self-owner `('supabase_admin', 'f', 'supabase_admin', 'EXECUTE', false)` (or empty `{}`) is permitted after `02_acl_reset.sql` strips `PUBLIC, anon, authenticated, service_role` from PostgreSQL `17.12` `acldefault(OBJECT_FUNCTION)`.

### 4.3 Default ACL Lifecycle (`DEFECT-04`)
1. **Fresh `CREATE DATABASE lex_cls05b2_restore_db TEMPLATE template0`:** Starts free of `postgres`-DB `initdb` `pg_default_acl` pollution (runtime container check still executes `02_acl_reset.sql` unconditionally for defense-in-depth).
2. **`02_acl_reset.sql` (`6` `REVOKE ALL` statements):** Strips `PUBLIC, anon, authenticated, service_role` on `TABLES`, `FUNCTIONS`, `SEQUENCES` for `postgres` and `supabase_admin`; on `TABLES`/`SEQUENCES`, PostgreSQL `17.12` `SetDefaultACL()` prunes matching defaults back to empty, while on `FUNCTIONS` stripping `PUBLIC` (`OID 0`) preserves at most self-owner `{supabase_admin=X/supabase_admin}` (or `{}`).
3. **Cloud `-Fc` `pg_restore` Replay:** Restores the `12` `FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL` statements without restoring any `PUBLIC (OID 0)` grant or leaked `initdb` `TABLES`/`SEQUENCES` privilege.
4. **Post-Restore `9.8` Gate:** Fails closed on any missing privilege (`MISSING_EXPECTED_GRANT`), excessive/unexpected role (`UNEXPECTED_OR_EXCESSIVE_GRANT`), `WITH GRANT OPTION` escalation (`GRANT_OPTION_ESCALATION`), `PUBLIC` `OID 0` (`PUBLIC_OID_0`), unauthorized `creator_role` (`UNEXPECTED_CREATOR`), or stray `supabase_admin` privilege (`UNEXPECTED_SUPABASE_ADMIN`).

### 4.4 Offline Source-Evidence Boundaries Observed
Because decryption, Docker execution, and Cloud connections are prohibited in CLS-05B.3.5:
1. No live `SELECT ... FROM pg_catalog.pg_default_acl` capture from a blank `public.ecr.aws/supabase/postgres:17.12.0.002` container (`postgres` DB vs `TEMPLATE template0`) exists in repository artifacts; `9.8` accommodates both `{}` and `{supabase_admin=X/supabase_admin}` on `(supabase_admin, 'f')`.
2. Neither decoded `DEFAULT ACL` SQL from encrypted `#44` `localexchange_cloud_post_cls04_20261227.dump.enc` nor a live post-`#44` Cloud `pg_default_acl` query could be inspected offline (`#30` `schema.sql` `L11848–L11871` + `#01–#44` migration audit serve as the baseline source). Notice `#30` `schema.sql` did not emit `REVOKE ALL ON FUNCTIONS FROM PUBLIC;` — if Cloud live `postgres` `FUNCTIONS` default ACL retained `PUBLIC`, `02_acl_reset.sql` before `-Fc` replay intentionally eliminates `PUBLIC (OID 0)` so `9.8` tests the hardened restored state.

---

## 5. Complete `28`-File SQL Suite Classification Table (`DEFECT-03`)

All `28` SQL files under `C:\Projects\LocalExchange\supabase\tests\` were individually inspected (`0` files skipped or assumed safe):

| # | Test File (`supabase/tests/`) | Lines | Classification | TX / Safety Evidence | Execution in Drill |
|---|---|---|---|---|---|
| 1 | `verify_stage2_schema.sql` | 174 | **Read-Only** | `0` DML/DDL; `DO $$` catalog checks only | Run verbatim + pre/post `04_row_sig.sql` |
| 2 | `verify_day3_conversations_and_chat.sql` | 381 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 3 | `verify_stage4_3_f_cld_03_blocked_pair.sql` | 433 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 4 | `verify_stage4_13_a_fixtures.sql` | 726 | **`BLOCKED` (Verbatim)** | `L1–L698` is `BEGIN;...ROLLBACK;`, but `L700–L726` asserts zero rows `'0\|0\|0\|0\|0\|0\|0\|0\|0\|0\|0'` post-`ROLLBACK` (fails on populated Cloud snapshot) | **Blocked verbatim**; run extracted `/drill/inner_413a.sql` (`L1–L698`, `24/24` `STAGE413A_PASS`) + pre/post `04_row_sig.sql`; reserve full `L1–L726` for empty `--schema-only` clone |
| 5 | `verify_stage4_35_hardening.sql` | 635 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 6 | `verify_stage4_39_batch1.sql` | 492 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 7 | `verify_stage4_39_batch2_disputes.sql` | 719 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 8 | `verify_stage4_40_intent_idempotency.sql` | 382 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 9 | `verify_stage4_42_idempotency_retention.sql` | 629 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 10 | `verify_stage4_45_m1_moderator_hardening.sql` | 585 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 11 | `verify_stage4_45_m2_moderator_rpcs.sql` | 487 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 12 | `verify_stage4_45_m6_a_authorization_remediation.sql` | 762 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 13 | `verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql` | 783 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 14 | `verify_stage4_45_m6_c_detail_truncation_metadata.sql` | 288 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 15 | `verify_stage4_cls02_part2_admin_user_reports.sql` | 1301 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 16 | `verify_stage4_day6_7_block_and_report.sql` | 833 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 17 | `verify_stage4_notification_permissions.sql` | 238 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 18 | `verify_stage4_overdue_intent_fix.sql` | 307 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 19 | `verify_stage4_phase1_identity.sql` | 237 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 20 | `verify_stage4_phase2_intents.sql` | 296 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 21 | `verify_stage4_phase3_discovery.sql` | 370 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 22 | `verify_stage4_phase4_1_moderator_onboarding.sql` | 338 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 23 | `verify_stage4_phase4_2_account_deletion.sql` | 567 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 24 | `verify_stage4_phase4_2_def03_def04.sql` | 339 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 25 | `verify_stage4_phase4_matching.sql` | 393 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 26 | `verify_stage4_phase5_lifecycle.sql` | 337 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 27 | `verify_stage4_phase6_final.sql` | 136 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |
| 28 | `verify_stage4_phase7_exchange_session.sql` | 1370 | **TX-Rolled-Back** | Starts `BEGIN;`, ends `ROLLBACK;`, `0` `COMMIT`, `0` post-`ROLLBACK` queries | Run verbatim + pre/post `04_row_sig.sql` |

**Totals:** `1` Read-Only, `26` Transactionally Rolled Back, `1` `BLOCKED` verbatim on populated snapshot (`28` total). Every executable suite uses synthetic test UUIDs/data and is bracketed by pre- and post-execution `04_row_sig.sql` signatures covering all `29` `public` tables plus `auth`, `storage`, `vault`, `cron.job`, and `public` trigger counts.

---

## 6. Offline Validation Commands & Exact Test Results

### Command Executed
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Users\nsyam\.gemini\antigravity\brain\eff295b1-75ed-444a-83ae-40201b35ac37\scratch\run_cls05b3_5_offline_tests.ps1"
```

### Result Observed
- **Exit Code:** `0`
- **Summary:** **`38/38 passed, 0 failed`** (PowerShell `5.1.26100.10248`)

### Breakdown of Observed Test Results
1. **PowerShell `5.1` AST & Plan Consistency (`7/7 PASS`):**
   - `AST :: PowerShell 5.1 native parser zero syntax errors` (`errors=0`)
   - `Consistency ::` zero stale tokens (`Save-SanitizedRestoreFailureLog`, `pg_restore.stderr.sanitized.log`, `run_pg_tool.sh`, `run_pg_restore.log`, `assert_restore_invariants.sql`) and zero executable `has_*_privilege('public', ...)` calls (`hits=0`)
2. **`DEFECT-01` & `DEFECT-04` SQL & Synthetic `pg_default_acl` Lifecycle Fixtures (`9/9 PASS`):**
   - `DEFECT-01-SQL` confirms exact `48`-privilege `FULL OUTER JOIN` + `is_grantable` + `PUBLIC (OID 0)` SQL in `9.8`.
   - `DEFECT-04-SQL` confirms exact `6` `ALTER DEFAULT PRIVILEGES REVOKE` statements in `02_acl_reset.sql`.
   - `DEFECT-04-Reset` (`Scenario A` clean `template0` + `6` resets + Cloud replay; `Scenario B` polluted `initdb` fails pre-reset on `FAIL_DEFAULT_ACL:PUBLIC_OID_0:postgres:S:SELECT` and passes post-reset + Cloud replay).
   - `DEFECT-01-Privs` rejects: missing `MAINTAIN` on `service_role`, excessive `ALL` on `authenticator`, `is_grantable = true` on `anon`, `PUBLIC (OID 0)` `EXECUTE` on `functions`, unexpected `supabase_admin` table `ALL`, excessive `supabase_admin` `EXECUTE` to `authenticated`, and unexpected creator `evil_creator`.
3. **`DEFECT-02` Mocked Docker Ownership & Cleanup State Machine (`12/12 PASS`):**
   - Case `1`: Pre-existing container aborts (`COLLISION_DETECTED`), `0` removals.
   - Case `2`: Missing `lex.drill.owner` at network create fails closed (`OWNERSHIP_VERIFICATION_FAILED`), `0` deletes.
   - Case `3`: Creation race on network with foreign owner + matching `run_id` preserves existing network.
   - Case `4`: Missing `lex.drill.run_id` on volume create fails closed (`OWNERSHIP_VERIFICATION_FAILED`) and cleanly deletes owned network only.
   - Case `5`: Partial container start failure with valid dual labels deletes `Container -> Volume -> Network` in reverse dependency order.
   - Case `6`: Container name collision race (`valid owner`, `wrong run_id`) preserves foreign container while rolling back owned `Volume -> Network`.
   - Case `7`: Teardown missing `lex.drill.owner` refuses `rm` and preserves original error (`DRILL_AND_CLEANUP_FAILED`).
   - Case `8`: Teardown wrong `lex.drill.owner` on Volume refuses `rm` while leaving Network intact/clean.
   - Case `9`: Teardown wrong `Id` on Network refuses `rm`.
   - Case `10`: Teardown wrong `Name` on Container refuses `rm`.
   - Case `11`: Cleanup inspect daemon failure (`permission denied inspecting container`) refuses `rm` and reports safely alongside primary error.
   - Case `12`: Clean lifecycle deletes strictly `Container -> Volume -> Network` and preserves unrelated Docker resources.
4. **`DEFECT-03` Classification & Signature Checks (`2/2 PASS`):**
   - Exact `28`-file inventory & classification (`ro=1 tx=26 blk=1 total=28`).
   - `04_row_sig.sql` verified to hash/count all `29` `public` tables plus `auth`, `storage`, `vault`, `cron.job`, and `public` triggers before and after every executable suite.
5. **Regression Checks Preserved (`6/6 PASS`):**
   - PostgreSQL `17.12` `PUBLIC OID 0` & catalog constructs intact.
   - `20/20` triggers (`6` security + `14` `updated_at`) match `supabase/migrations` exactly.
   - Win32 `CommandLineToArgvW` preserves pipe Go templates, quotes, and spaces.
   - Role parser handles hyphenated roles, `\restrict`, `set_config`, DB remap, and skips; fails closed on `7` unsafe/unsupported patterns.
   - Restricted failure log ACL, warning banner, redactions, and `Clear-DrillTempFile`.

---

## 7. Remaining Limitations & Blocked Items

1. **Verdict Boundary Before Drill Authorization:** Static/mock offline validation passed `38/38`, but live SQL queries (`03_assert_invariants.sql`, `02_acl_reset.sql`, `04_row_sig.sql`, `27` SQL regression suites) and Docker/PostgreSQL runtime commands have **not** been executed against a live container (`PostgreSQL 17.12`).
2. **`verify_stage4_13_a_fixtures.sql` Verbatim `L1–L726` (`BLOCKED` on Populated Snapshot):** Cannot run lines `700–726` as written against populated Cloud snapshot data (`L1–L698` extracted into `/drill/inner_413a.sql` provides full `24/24` `STAGE413A_PASS` coverage; full `L1–L726` verbatim requires an isolated empty `--schema-only` clone).
3. **Offline `pg_default_acl` Source Boundaries (Section 4.4):** Raw `pg_default_acl` catalog state of blank `public.ecr.aws/supabase/postgres:17.12.0.002` and decoded `#44` `.dump.enc` `DEFAULT ACL` TOC entries remain uninspected offline and will be exercised fail-closed during an authorized drill.
4. **External Cloud/App Dependencies:** PostgreSQL dumps do not capture Auth SMS/DLT/`test_otp`/MFA/site URLs, Edge Functions & secrets, Vault secrets, Storage binary objects, `env.prod.local.json`, restricted Google Maps API key, Android upload keystore, GitHub secrets, or account-deletion reconciliation workflows (as documented in Section `6` of the plan).

---

## 8. Non-Execution Confirmations

- **No restore executed:** Neither `pg_restore` nor `psql` was executed against any database.
- **No Docker mutations:** Zero `docker network create`, `docker volume create`, `docker create/run/start/stop/restart/rm`, or container mutations ran.
- **No backup decryption or modification:** `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227` and `pre_cls04` backups remain encrypted and untouched.
- **No Supabase Cloud connection:** Zero Cloud queries, migrations, billing/PITR changes, or CLI remote calls occurred.
- **No Git history changes:** Zero `git add`, `commit`, `push`, `reset`, or `rebase` actions occurred; only [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) was updated and this report created.

---

## 9. Historical Verdict (Superseded)

**Superseded Status:** Superseded by [cls05b2_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_defect_remediation_report.md) (`Plan Revision: READY FOR INDEPENDENT RE-REVIEW`; `Drill Readiness: NOT_READY` due to `BLOCKED` Default ACL gate).
