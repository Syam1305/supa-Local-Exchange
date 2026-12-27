# CLS-05B.3.6 — Final Restore Plan Safety Corrections Report

**Date:** `2026-12-27`  
**Authoritative Repository:** `C:\Projects\LocalExchange` (`main` @ `acb0310109c4c63c6af8692367476bc6fa196119`)  
**Updated Plan Document:** [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) *(historical `1,960`-line snapshot superseded by the `17`-finding defect remediation in [cls05b2_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_defect_remediation_report.md))*  
**Target Encrypted Backup:** `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227` (untouched)  
**Execution Mode:** Strictly **OFFLINE PLAN CORRECTION & STATIC / MOCK VALIDATION ONLY**  
**Historical Record Status (Superseded):** **`NOT READY`** — **NOTE (`AUD-LOW-07` Reconciliation):** This `CLS-05B.3.6` report is **superseded** by [cls05b2_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_defect_remediation_report.md) (which expands `04_row_sig.sql` to `>= 68` tables, isolates `pg_cron` regression runs onto `lex_cls05b2_test_db`, preserves `defacl_*.log` outside `$drillTmp`, and adds `--network none` tracked helper containers). References below to the external session scratch script `run_cls05b3_6_offline_tests.ps1` reflect an external historical session artifact outside this repository (`NOT PRESENT IN REPOSITORY / NOT INDEPENDENTLY VERIFIABLE FROM REPO FILES`); all current reproducible static validation lives in [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1).

---

## 1. Executive Summary

Independent review findings `1` through `5` against [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) have been resolved:

1. **Regression-suite preservation (`#1`):** Inspected all `28` `supabase/tests/*.sql` files, `schema.sql`, and all `44` SQL migrations for transactional guarantees vs non-transactional side effects (`sequences`, `pg_cron` background daemon ticks under `cron.database_name`, `pg_stat_*`, dead tuples, WAL), removed zero-mutation claims based on row counts alone, and upgraded `04_row_sig.sql` to deterministic privacy-safe SHA-256 content digests across `38` tables (`29` `public` + `9` managed) plus `[CATALOG]`, non-cron `[SEQUENCES]`, and separate `[CRON_BG]` telemetry.
2. **Authoritative post-`#44` default ACL evidence (`#2`):** Explicitly determined that the `48`-privilege reference matrix is supported only by `#30` (`pre_cls04`) [schema.sql](file:///C:/LocalExchangeBackups/localexchange_cloud_pre_cls04_20261226_091350/schema.sql#L11848-L11871) (`L11848–L11871`) + static migration inspection (`0` `ALTER DEFAULT PRIVILEGES` in `#01–#44`), which is **not** authoritative post-`#44` proof. Preserved all fail-closed SQL checks in `9.8` while explicitly **blocking** the Default ACL Acceptance Gate (`$Post44DefaultAclEvidenceVerified = $false`, throwing `DEFAULT_ACL_ACCEPTANCE_BLOCKED` until authoritative post-`#44` evidence is safely obtained).
3. **Partial Docker creation recovery (`#3`):** Separated `CreationAttempted`, `CreationSucceeded`, and `OwnershipVerified` plus `UnresolvedPartial`, `UnresolvedReason`, and `VerifiedId` across `New-DrillResourceTracker`, `New-OwnedDockerNetwork`, `New-OwnedDockerVolume`, and `New-OwnedDockerContainer`, ensuring creation-succeeded-then-inspect-failed resources are **never** deleted without verified identity + both labels and instead emit `UNRESOLVED_PARTIAL_RESOURCE (MANUAL_CLEANUP_REQUIRED)`.
4. **Post-cleanup verification (`#4`):** Updated `Remove-OwnedDrillResources` (`Container -> Volume -> Network`) to perform **independent per-resource post-removal absence checks** (`docker inspect`, `docker volume inspect`, `docker network inspect`), treat inspection failures as `UNRESOLVED_CLEANUP_STATUS`, and preserve `$primaryError` alongside `$CleanupErrors`.
5. **Default ACL reset lifecycle (`#5`):** Documented PG `17.12` pre-reset / post-reset / post-restore behavior, distinguished offline-establishable SQL semantics from evidence requiring isolated PG `17.12` execution, removed claims that the `6` reset statements are pre-proved offline, and added `02a_capture_defacl.sql` snapshots across all three live drill stages (`postgres_initdb`, `template0_pre_reset`, `post_reset`, `post_restore`).

---

## 2. Finding-by-Finding Resolution Matrix

| Finding | Root Issue Identified | Concrete Resolution in [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) | Gate Status |
|---|---|---|---|
| **1. Regression-Suite Data Preservation** | Previous `04_row_sig.sql` checked only row `count(*)`, could not detect in-place `UPDATE`s or sequence advances, and plan wording claimed zero mutations from unchanged row counts without accounting for `sequences`, `pg_cron` background ticks, stats, or WAL. | Audited all `28` `supabase/tests/*.sql` files (`1` Read-Only, `26` `BEGIN;...ROLLBACK;`, `1` `BLOCKED` verbatim `verify_stage4_13_a_fixtures.sql` `L700–L726`), verified `0` `public` sequences in `#30`/migrations and `0` direct `nextval`/`setval` calls in all `28` tests, documented TX rollback guarantees vs non-transactional side effects (`sequences`, `pg_cron` `* * * * *` daemon under `cron.database_name`, `pg_stat_*`, heap dead tuples, WAL), and rewrote `04_row_sig.sql` to compare `[CATALOG]`, non-cron `[SEQUENCES]` (`pg_sequences`), and `38` privacy-safe `[TBL]` `sha256(row_to_json(t))` content digests while reporting `[CRON_BG]` separately. | **Corrected & Offline-Tested** |
| **2. Authoritative Post-`#44` Default ACL Evidence** | The `48`-privilege matrix in `9.8` relied on `#30` `schema.sql` (`L11848–L11871`) + `#01–#44` migration grep, whereas no post-`#44` `DEFAULT ACL` TOC text or live post-`#44` Cloud catalog dump exists offline (and `#30` `schema.sql` omits `REVOKE ALL ON FUNCTIONS FROM PUBLIC`). | Explicitly reclassified the `#30` matrix as `PROVISIONAL_PRE_CLS04_30_REFERENCE` (not authoritative post-`#44` proof), preserved every fail-closed `9.8` check (`PUBLIC` OID `0`, creator allowlist, `supabase_admin` `'f'` self-only, `48`-row matrix comparison), and **explicitly blocked** the Default ACL Acceptance Gate via `## 0`, `## 5`, `## 8`, and `$Post44DefaultAclEvidenceVerified = $false` (`DEFAULT_ACL_ACCEPTANCE_BLOCKED`). | **Fail-Closed Gate `BLOCKED` Pending Post-`#44` Evidence** |
| **3. Partial Docker Creation Recovery** | `New-OwnedDocker*` tracked only `CreateAttempted` and `CreatedByThisRun`, so if `create`/`run` succeeded (`exit 0`) and `inspect` failed or saw missing labels, `Remove-OwnedDrillResources` silently skipped it instead of flagging an unverified partial resource. | Separated `CreationAttempted`, `CreationSucceeded`, and `OwnershipVerified` plus `CreateOutputId`, `VerifiedId`, `UnresolvedPartial`, and `UnresolvedReason` in `New-DrillResourceTracker` and all `3` creation functions. Any unverified/inspection-failed creation is **never deleted** and forces `UNRESOLVED_PARTIAL_RESOURCE (MANUAL_CLEANUP_REQUIRED)` in `$CleanupErrors` while preserving verified partial rollback where both labels match. | **Corrected & Offline-Tested** |
| **4. Post-Cleanup Verification** | `Remove-OwnedDrillResources` relied on `rm` exit code alone without independently inspecting containers, volumes, and networks afterward, and needed PowerShell `5.1` array-unwrapping safety for single-element resource arrays. | Added separate per-resource post-removal absence verification (`docker inspect` on `VerifiedId` + `Name` for Container/Network, `docker volume inspect` for Volume; using explicit `List[object]` to prevent PowerShell `5.1` single-element array unwrapping), treating non-`no such` inspect errors as `UNRESOLVED_CLEANUP_STATUS` and always preserving `$primaryError` alongside `$CleanupErrors`. | **Corrected & Offline-Tested** |
| **5. Default ACL Reset Evidence** | Previous text and synthetic simulations implied the `6` `02_acl_reset.sql` statements were pre-proved safe across PG `17.12` without live PG `17.12` pre-reset / post-reset / post-restore catalog captures. | Documented PG `17.12` state expectations (virgin `template0` / polluted `postgres` DB -> `6` `REVOKE` statements -> `-Fc` replay), explicitly stated complete lifecycle safety **cannot** be established offline, added `02a_capture_defacl.sql` non-secret telemetry at `postgres_initdb`, `template0_pre_reset`, `post_reset`, and `post_restore`, and kept full reset acceptance `BLOCKED` pending isolated PG `17.12` captures. | **Documented & Gate `BLOCKED` Pending Live PG `17.12` Capture** |

---

## 3. Exact Changed Sections & Line Ranges in Target Plan

Modified exclusively [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) (`1,960` lines total):

| Section / Symbol | Verified Line Range | Summary of Change |
|---|---|---|
| Top Status Banner & `## 0. Verification Status Reconciliation` | [`L3–L26`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L3-L26) | Marked status `NOT READY FOR FULL DRILL SIGN-OFF`; added explicit **`BLOCKED — MISSING AUTHORITATIVE EVIDENCE (Default ACL & 6-Statement Reset Acceptance Gate)`** subsection distinguishing `#30` provisional evidence from `#44` proof. |
| `## 4. Step 2` (Steps `4` & `6`) | [`L109–L128`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L109-L128) | Documented 3-state Docker resource separation, independent post-cleanup absence checks, offline vs live PG `17.12` `pg_default_acl` reset lifecycle boundary, and `02a` telemetry capture. |
| `## 5. Step 3` (`9.8` Gate & `28`-Suite Rollback Boundaries) | [`L140–L182`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L140-L182) | Explicit `BLOCKED` Default ACL Acceptance Gate + fail-closed `9.8` SQL preservation; detailed TX rollback guarantees vs non-transactional side effects (`sequences`, `pg_cron` `* * * * *`, `pg_stat_*`, heap dead tuples, WAL) and extended `04_row_sig.sql` spec. |
| Docker 3-State Creation & Post-Cleanup Helpers (`New-DrillResourceTracker` .. `Remove-OwnedDrillResources`) | [`L426–L723`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L426-L723) | Separated `CreationAttempted` / `CreationSucceeded` / `OwnershipVerified` / `UnresolvedPartial` / `RemovedConfirmed`, added creation-succeeded-inspect-failed recovery refusal (`MANUAL_CLEANUP_REQUIRED`), fixed PowerShell `5.1` array unwrapping via `List[object]`, and added independent post-rm absence inspection. |
| `02a_capture_defacl.sql` Lifecycle Telemetry & `9.8` Header | [`L1086–L1135`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1086-L1135), [`L1340`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1340) | Added live pre-reset / post-reset / post-restore `pg_default_acl` non-secret logging and marked `9.8` matrix explicitly as provisional `#30` reference (`BLOCKED` until `#44` + live PG `17.12` evidence pinned). |
| Part `10`: Extended `04_row_sig.sql`, `Get-ComparableSnapshotLines`, & Blocked Gate Enforcer | [`L1754–L1905`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1754-L1905) | Upgraded `04_row_sig.sql` (`40` core lines: `CATALOG`, non-cron `SEQUENCES`, `38` `TBL` content SHA-256 digests + separate `CRON_BG`), added diff reporter, removed `"0 baseline mutations"`, and wired `$Post44DefaultAclEvidenceVerified = $false` -> `DEFAULT_ACL_ACCEPTANCE_BLOCKED`. |
| `## 8. Acceptance Criteria` | [`L1945–L1960`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1945-L1960) | Aligned acceptance gates with `BLOCKED` Default ACL gate, privacy-safe content + sequence signatures, non-transactional side-effect reporting, and post-cleanup absence verification. |

---

## 4. Regression-Suite Preservation & Default ACL Evidence Limitations (`Requirements 1, 2, 5`)

### 4.1 What Transaction Rollback Guarantees vs Does Not Guarantee Across the 28 Suites
- **Reviewed Inventory:** All `28` `C:\Projects\LocalExchange\supabase\tests\*.sql` files (`1` Read-Only: `verify_stage2_schema.sql`; `26` `BEGIN;...ROLLBACK;` with `0` `COMMIT` and `0` post-`ROLLBACK` SQL; `1` `BLOCKED` verbatim: `verify_stage4_13_a_fixtures.sql` due to post-`ROLLBACK` `'0|0|...|0'` check at `L700–L726`, with `/drill/inner_413a.sql` `L1–L698` verified as safe alternative). Static scans confirmed `0` `public` sequences in `#30`/all `44` migrations, `0` direct `nextval`/`setval` calls across all `28` suites, `verify_stage4_cls02_part2_admin_user_reports.sql`'s temporary `pg_temp` functions and `notification_events` triggers roll back inside its `BEGIN...ROLLBACK` block, `verify_stage4_39_batch1.sql` and `verify_stage4_42_idempotency_retention.sql` guard `cron.schedule` behind `IF NOT EXISTS` (no-oping when Cloud's `2` existing jobs are present), and each SQL suite runs in its own isolated `psql` session.
- **What `BEGIN...ROLLBACK` Guarantees:** Atomic reversal of DML (`INSERT`/`UPDATE`/`DELETE`), transactional DDL (`CREATE TEMP TABLE`, tx-local `CREATE/DROP FUNCTION` & `TRIGGER`), `TRUNCATE` inside the TX, and `SET LOCAL ROLE`/`set_config(..., true)`.
- **Non-Transactional / Out-of-Band Side Effects NOT Rolled Back:**
  1. **`pg_sequences` (`nextval`/`setval`):** Managed-schema sequences (`cron.jobid_seq`, `cron.runid_seq`, `realtime.subscription_id_seq`, `auth.refresh_tokens_id_seq`) or any future `SERIAL`/`IDENTITY` sequence do **not** roll back if invoked (`04_row_sig.sql` checks all non-cron `pg_sequences` before & after every suite).
  2. **Asynchronous `pg_cron` Daemon Execution:** Booting `lex_cls05b2_drill_pg17` with `-c cron.database_name=lex_cls05b2_restore_db` leaves `lex_expire_stale_lifecycle_records` (`* * * * *`) active; minute ticks execute in independent **committed** background transactions modifying `cron.job_run_details` (`cron.runid_seq`) and potentially expiring aged snapshot rows in `public.*`. `04_row_sig.sql` isolates `[CRON_BG]` telemetry so `cron.job_run_details` ticks neither mask domain changes nor false-alarm as test leaks, while catching any resulting domain table drift explicitly.
  3. **`pg_stat_statements`, `pg_stat_*`, Heap Dead Tuples & WAL:** Statement statistics, dead tuple counters (`n_dead_tup`), physical page allocations, and `pg_wal` writes persist across `ROLLBACK`. Zero row-count delta is **never** claimed as proof of zero PostgreSQL side effects.

### 4.2 Authoritative Post-`#44` Default ACL & Reset Evidence Gaps (Remaining Blockers)
1. **Missing Post-`#44` Archive / Cloud Evidence:** `#30` `schema.sql` (`L11848–L11871`) + `#01–#44` migration checks cannot rule out out-of-band Cloud/platform default ACL changes between `#30` and `#44`, and `#30` `schema.sql` lacks `REVOKE ALL ON FUNCTIONS FROM PUBLIC;`. No decoded post-`#44` `DEFAULT ACL` TOC SQL or live post-`#44` Cloud `pg_default_acl` dump exists offline (`cls05b2_independent_backup_verification.md` verified TOC count `1,907` / `1,892` entries without saving `DEFAULT ACL` lines).
2. **Missing Isolated PG `17.12` Lifecycle Captures:** Pre-reset (`TEMPLATE template0` vs `postgres` DB), post-`02_acl_reset.sql`, and post-restore `pg_default_acl` rows from `public.ecr.aws/supabase/postgres:17.12.0.002` have not been captured offline; full lifecycle safety of the `6` reset statements cannot be certified until collected via `02a_capture_defacl.sql` inside an authorized isolated run and reviewed.
3. **`verify_stage4_13_a_fixtures.sql` Verbatim `L1–L726`:** Remains `BLOCKED` on populated Cloud snapshots (`L700–L726` requires empty database).
4. **Live Runtime Execution:** No PostgreSQL `17.12` SQL or Docker container command has been executed under offline-only constraints.

---

## 5. Offline Validation Commands & Historical Note *(Superseded)*

### Reproducible In-Repo Suite Notice (`AUD-LOW-07`)
- The earlier session script referenced below (`run_cls05b3_6_offline_tests.ps1` under `AppData/.../brain/eff295b1-.../scratch/`) is **not stored in this Git repository and is not claimed as current independently reproducible verification**.
- All current offline static and mocked validation runs against [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1), with current observed outputs documented in [cls05b2_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_defect_remediation_report.md).

### Historical Session Command Reference *(External Scratch Artifact — Superseded)*
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Users\nsyam\.gemini\antigravity\brain\eff295b1-75ed-444a-83ae-40201b35ac37\scratch\run_cls05b3_6_offline_tests.ps1"
git -C "C:\Projects\LocalExchange" --no-pager diff --check
```

### Summary of Observed Results
- **`run_cls05b3_6_offline_tests.ps1`:** Exit code `0` — **`43/43 passed, 0 failed`** (`PowerShell 5.1.26100.10248`).
- **`git diff --check`:** Checked cleanly with zero whitespace/conflict errors.

| Test Category | Cases | Passed | Failed | What Was Verified |
|---|---:|---:|---:|---|
| **PS `5.1` AST & Stale Token Consistency** | 9 | 9 | 0 | `0` PS `5.1` parser syntax errors; `0` hits for deprecated identifiers, `'0 baseline mutations'`, `'0\|0\|'` verbatim expectation in PS, or `has_*_privilege('public', ...)`. |
| **Req `2` & `5`: Blocked Gate + SQL & Reset Fixtures** | 10 | 10 | 0 | Confirmed `$Post44DefaultAclEvidenceVerified = $false`, `DEFAULT_ACL_ACCEPTANCE_BLOCKED`, `02a_capture_defacl.sql`, `6` exact `02_acl_reset.sql` statements, provisional `9.8` `48`-row matrix pass, plus `6/6` negative rejections (`service_role MAINTAIN`, `authenticator ALL`, `WITH GRANT OPTION`, `PUBLIC OID 0`, `supabase_admin` table grant, unexpected creator). |
| **Req `1`: Extended Signatures & 28-Suite Audit** | 6 | 6 | 0 | `04_row_sig.sql` covers `38` table digests (`29` `public` + `9` managed), `CATALOG`, non-cron `pg_sequences`, `CRON_BG`, and zero invalid `is_called` reference; exact `28`-file inventory (`1` RO, `26` TX-RB, `1` `BLOCKED` verbatim, `0` direct `nextval`/`setval`); `4/4` synthetic signature comparator tests catching identical-count in-place `UPDATE`, non-transactional `nextval` drift, catalog drift, and `CRON_BG` isolation. |
| **Req `3` & `4`: Mocked Docker 3-State Creation & Post-Cleanup Absence** | 12 | 12 | 0 | Collision abort with `0` removes; network create-ok + inspect-fail marks `UnresolvedPartial` with `0` `rm` + `MANUAL_CLEANUP_REQUIRED`; container create-ok + missing owner marks `UnresolvedPartial` refusing ctr `rm` while cleaning `Vol -> Net`; volume create-fail + inspect-fail marks `UnresolvedPartial` while cleaning `Net`; partial container start fail (valid dual labels) cleans `Ctr -> Vol -> Net` & confirms `3/3` absent; container foreign race preserves foreign ctr; post-cleanup `still_present` (Ctr) & post-cleanup `inspect_fail` (Vol & Net) trigger `POST_CLEANUP_PRESENT_FAIL` / `UNRESOLVED_CLEANUP_STATUS` while preserving `OriginalError`; pre-delete owner/ID mismatches refuse `rm`; clean lifecycle sets `RemovedConfirmed = $true` on all `3` resources and preserves unrelated containers. *(Caught and fixed a real PowerShell `5.1` single-element array-unwrapping bug in `Remove-OwnedDrillResources`'s `Volume` post-cleanup inspect array during testing.)* |
| **Carried-Over Security & Parser Regressions** | 6 | 6 | 0 | PG `17.12` `PUBLIC OID 0` / `MAINTAIN` SQL tokens; `20/20` triggers match `supabase/migrations`; Win32 `CommandLineToArgvW` quoting; role parser positive + `7` fail-closed rejections; ACL-locked restricted failure log redactions + `Clear-DrillTempFile`. |
| **Total** | **43** | **43** | **0** | **`43/43 passed, 0 failed`** |

---

## 6. Non-Execution Confirmations

- **No restore drill executed:** Zero `pg_restore` or `psql` commands executed against any database.
- **No backup decryption or modification:** All encrypted and prior backup artifacts under `C:\LocalExchangeBackups\*` remain untouched.
- **No Docker resource mutations:** Zero `docker network create`, `docker volume create`, `docker create/run/start/stop/restart/rm` operations executed.
- **No Supabase CLI / Cloud / Git mutations:** Zero Supabase Cloud connections, migrations, PITR/billing changes, or Git `add`/`commit`/`push`/`reset`/`rebase` operations occurred.

---

## 7. Historical Verdict (Superseded)

**Superseded Status:** Refer to [cls05b2_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_defect_remediation_report.md) for current finding-by-finding remediation status (`17/17` findings addressed, plan revision `READY FOR INDEPENDENT RE-REVIEW`, drill execution readiness `NOT_READY` with Default ACL gate `BLOCKED`).
