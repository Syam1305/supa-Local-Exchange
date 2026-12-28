# LocalExchange — CLS-05B.3.9: Independent Re-Review of CLS-05B.3.8

- **Review ID:** `CLS-05B.3.9`
- **Review Date (Local / UTC):** `2026-12-27T21:25:00+05:30` / `2026-12-27T15:55:00Z`
- **Repository:** `C:\Projects\LocalExchange` (`main` @ `98e7b43a7a789e769518ad2cc9f96d971b970c2c`)
- **PowerShell Runtime Verified:** Windows PowerShell `5.1.26100.10248`
- **Final Verdict:** **`REMEDIATION VERIFIED — READY FOR NEXT GATE REVIEW`**

> **Strict Authorization & Safety Boundary:** This independent re-review performed read-only inspection and offline static/mock validation only. Nothing in this review executes the `CLS-05B.2` restore drill, accesses or decrypts `C:\LocalExchangeBackups`, invokes Docker/PostgreSQL/Supabase, claims runtime verification, asserts restore readiness, or authorizes drill execution.

---

## 1. Reviewed Files & Integrity Hashes (Observed Prior to Writing This Report)

| File Path | Git Status (Read-Only) | Size (Bytes) | SHA-256 Hash |
|---|---|---:|---|
| [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) | `M` (`+14/-14` vs `HEAD`) | `196,097` | `F91D7F0EAC0897CD67137793E387ED2AD3FFD0AAF853E8EB24DE9897AF7A70D6` |
| [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1) | `M` (`+138/-107` vs `HEAD`) | `52,501` | `6CE5BCFA5DB675445656FFAC75F2AE7C7E0798434CD3D8470CE44E51B0B439CF` |
| [cls05b3_7_independent_final_static_audit.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b3_7_independent_final_static_audit.md) | `??` (Unchanged) | `34,396` | `E694D925A59E71476AF582F79BEE5877C2E06227E41DE38538AAC3F2C9E7CB07` |
| [cls05b3_8_targeted_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b3_8_targeted_defect_remediation_report.md) | `??` (Reviewed) | `13,665` | `0E16CAD30079719A7A29FCF603D479893127B89B71FD1120AAEFC7AD7EAC4B17` |

*(Read-only inspection of [cls05b2_restore_readiness_report.json](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_restore_readiness_report.json) also confirmed it remained untouched; its `head_sha` at `L9` reflects prior phase `acb0310109c4c63c6af8692367476bc6fa196119` as originally recorded.)*

---

## 2. Finding-by-Finding Independent Verification

### 2.1 `AUD37-MED-01` (`MEDIUM`) — Single-Quoted `search_path` Empty-Segment Bypass — **VERIFIED FIXED**

- **Inspected Locations:** [cls05b2_isolated_restore_drill_plan.md#L1097-L1173](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1097-L1173) (`Resolve-SafeGucClause`), specifically `L1099–L1111`, `L1151–L1159`, and `L1161–L1171`.
- **Code Inspection:**
  - Single-quoted whole-string branch (`L1099–L1104`): `$items = @($innerSearch -split ',' | ForEach-Object { $_.Trim() })` now checks:
    `if ($items.Count -eq 0 -or @($items | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count -gt 0)`
    Wrapping `Where-Object` in `@(...)` and testing `.Count -gt 0` defeats PowerShell 5.1's 1-element pipeline scalar unwrapping (where scalar `[string]''` previously evaluated to `$false`).
  - Comma-tokenizer multi-element branch (`L1151–L1159`): empty/whitespace elements are rejected in both unquoted/bare tokens (`[string]::IsNullOrWhiteSpace($tok)` at `L1152`), single-quoted elements (`[string]::IsNullOrWhiteSpace($inner)` at `L1157`), and empty double-quoted identifiers (`""` -> `Resolve-PgIdentToken` returns `$null` -> rejected at `L1163`).
- **Independent Adversarial Probe Evidence (Executed Against Extracted Helper Prefix):**
  - `'public, '`, `', public'`, `''`, `'   '`, `'public, , pg_catalog'` -> all threw `REJECTED_UNSAFE_GUC_VALUE: Malformed search_path string`.
  - `'public', ''` (two single-quoted items) -> threw `REJECTED_UNSAFE_GUC_VALUE: Disallowed search_path element`.
  - `public, ;` -> threw `REJECTED_UNSAFE_GUC_VALUE: Empty/dangling comma in search_path`.
  - `""` -> threw `REJECTED_UNSAFE_GUC_VALUE: Invalid or disallowed search_path schema token`.
  - Control/regression check: `"foo, bar", public` (escaped comma inside double-quoted identifier) still succeeds and emits `ALTER ROLE "authenticator" SET "search_path" TO "foo, bar", "public";`.

### 2.2 `AUD37-LOW-01` (`LOW`) — `pg_toast` Symmetry & Case-Sensitivity Consistency — **VERIFIED FIXED**

- **Inspected Locations:** [cls05b2_isolated_restore_drill_plan.md#L94](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L94), [L1106-L1108](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1106-L1108), [L1157-L1165](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1157-L1165), [L1248](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1248), [L1321](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1321), [L1348-L1354](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1348-L1354), [L1366-L1374](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1366-L1374), [L1386](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1386), [L1405](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1405), [L1417-L1429](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1417-L1429), [L1440](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1440).
- **Code Inspection:**
  - `pg_temp` and `pg_toast` restrictions are now symmetrical across single-quoted whole strings (`(?i)^"?pg_(?:temp|toast)` at `L1106`), single-quoted elements (`(?i)^"?pg_(?:temp|toast)` at `L1157`), and unquoted/double-quoted tokens (`(?i)^pg_(?:temp|toast)` after `Resolve-PgIdentToken` at `L1163`).
  - Excluded managed role and GUC allowlist checks (`$excludedManagedRoles`, `$safeGucRoles`) consistently use `-ccontains` across `CREATE ROLE` (`L1321`), `ALTER ROLE ... IN DATABASE` (`L1348`, `L1352`), cluster-wide `ALTER ROLE SET|RESET` (`L1366`, `L1372`), `ALTER ROLE <attr>` (`L1386`), and `GRANT` (`L1417`), alongside `-cin` at `L1418`/`L1427` and `-ccontains` on `$approvedGrantorRoles` at `L1248`/`L1440`.
  - Cosmetic `$LineNo` variable casing at `L1405` was standardized to `$lineNo`.
  - *Minor non-defect `INFO` note:* `L1326` checks `$rn -eq 'supabase_realtime_admin'` after `[void]$declaredRoles.Add($rn)`, whereas `$declaredRoles` uses `Ordinal`; this does not affect `$excludedManagedRoles`/`$safeGucRoles`/`$approvedGrantorRoles` case-sensitivity or lowercase `supabase_realtime_admin`.
- **Independent Adversarial Probe Evidence:**
  - `'public, pg_toast'`, `'public, "pg_toast"'`, `'pg_toast_temp_1, public'`, `'public', 'pg_toast'`, and `"pg_toast", public` -> all threw `REJECTED_UNSAFE_GUC_VALUE`.
  - `CREATE ROLE "Supabase_Admin" WITH NOLOGIN;` -> declared as `Supabase_Admin` (`skipped_managed_roles` empty).
  - `ALTER ROLE "Postgres" IN DATABASE postgres SET statement_timeout TO '10s';` -> `REJECTED_ALTER_ROLE_IN_DATABASE`.
  - `ALTER ROLE "Supabase_Admin" SET statement_timeout TO '10s';` -> `REJECTED_ROLE_GUC_TARGET`.
  - `ALTER ROLE "RdsAdmin" WITH NOLOGIN;` -> `REJECTED_UNDECLARED_ALTER_ROLE`.
  - `GRANT anon TO service_role GRANTED BY "Postgres";` -> `REJECTED_GRANTED_BY_ROLE`.

### 2.3 `AUD37-LOW-02` (`LOW`) — Regression HTTP Documentation Note — **VERIFIED FIXED**

- **Inspected Location:** [cls05b2_isolated_restore_drill_plan.md#L194](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L194).
- **Evidence:** Line `194` accurately documents both `verify_stage4_phase4_2_def03_def04.sql` (negative assertions checking zero Vault/pg_net secret dispatch) and `verify_stage4_phase4_2_account_deletion.sql` (literal `'http_503'` error-code string argument only, zero outbound HTTP calls), consistent with `CLS-05B.3.7`.

### 2.4 `AUD37-LOW-03` (`LOW`) — Doc/Metadata Drift, Test Assertions & `T26` Coverage — **VERIFIED FIXED**

- **Inspected Locations:** [cls05b2_isolated_restore_drill_plan.md#L4](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L4), [L90](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L90), [L122](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L122), and [cls05b2_static_validation_tests.ps1#L183-L244](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1#L183-L244), [L589-L624](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1#L589-L624), [L682-L790](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1#L682-L790).
- **Code & Diff Inspection:**
  - Plan `L4` updated from stale SHA `acb03101...` to `98e7b43a7a789e769518ad2cc9f96d971b970c2c`.
  - Plan `L90` corrected from stale `Test-SafeRoleOptionTokens` to actual helper `Test-SafeRoleAttributeTail` (`L1025–L1056`).
  - Plan `L122` aligned to `SELECT CASE WHEN pg_catalog.pg_is_in_recovery() THEN 0 ELSE 1 END;` matching Section 7.
  - Test script `T06` (`L183–L214`), `T07` (`L216–L244`), `T21` (`L589–L624`), and `T24` (`L682–L731`): `git diff` confirms zero negative cases were dropped or weakened; every vector now asserts its exact expected `REJECTED_*` or `UNSUPPORTED_*` error code.
  - New `T26` (`L761–L790`) genuinely exercises:
    - Single-quoted whole-string (`L1099`) & multi-element (`L1157`) `search_path` checks (`'public, '`, `', public'`, `''`, `'public, pg_toast'`, `public, 'pg_toast'`) in both cluster-wide and `IN DATABASE postgres` paths (`REJECTED_UNSAFE_GUC_VALUE`).
    - Case-sensitive `$excludedManagedRoles` (`-ccontains`) across `ALTER ROLE "Postgres" SET ...` (`REJECTED_ROLE_GUC_TARGET`), `ALTER ROLE "Postgres" WITH NOLOGIN` (`REJECTED_UNDECLARED_ALTER_ROLE`), and `CREATE ROLE "Postgres"` (`declared_non_super_roles`, not `skipped_managed_roles`).

---

## 3. Additional Core Safety & Scope Checks

- **`GRANTED BY` & `ALTER ROLE ... IN DATABASE` Intact:** Verified in `L1180–L1264`, `L1333–L1360`, and `L1397–L1448`. `Resolve-SafeRoleGrantOptions` runs (`L1411–L1415`) strictly before any privileged-destination skip (`L1418`, `L1427`) and limits approved grantors strictly (`-ccontains`) to `postgres` and `supabase_admin`; `rdsadmin` is rejected (`REJECTED_GRANTED_BY_ROLE`) on both emitted and skipped-destination grants (`GRANT anon TO supabase_admin GRANTED BY rdsadmin;` probe confirmed). `ALTER ROLE ... IN DATABASE` enforces non-null/`PUBLIC`/`pg_*` rejection, strict `postgres` source DB (`-cne`), pre-skip GUC validation, and remapping to `$TargetDatabase`.
- **No Unintended Diffs / No New Defects:** `git diff -- docs/stage5/cls05b2_isolated_restore_drill_plan.md` confirms strictly `+14/-14` lines matching the remediations above; zero modifications occurred in cleanup, NTFS ACL locking, Docker ownership state tracking, backup hashing (`L450–L473`), `00a_check_superusers.sql`, `03_assert_invariants.sql`, `04_row_sig.sql`, or `$Post44DefaultAclEvidenceVerified = $false` (`L2573`).
- **PowerShell `5.1` Compatibility:** Independent `Parser::ParseInput` execution in PowerShell `5.1.26100.10248` found:
  - [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1): `6,029` tokens, **`0` AST errors, `0` non-ASCII characters, `0` PS7 tokens**.
  - Section 7 controller in [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md): `12,658` tokens, **`0` AST errors, `0` non-ASCII characters, `0` PS7 tokens**.

---

## 4. Independent Test Harness Inspection (`T15` Exclusion & `T25` `$PSCommandPath`)

Full inspection of [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1#L1-L796) established that the in-memory execution wrapper used to honor `Do NOT access C:\LocalExchangeBackups` does **not** weaken or invalidate `T01`–`T14` or `T16`–`T26`:

1. **`T15` Isolation (`L14–L15`, `L485–L496`):** AST statement scan verified `$BackupDir`, `$PrevBkDir`, and `LocalExchangeBackups` appear **only** on `L14–L15` and inside `T15` (`L485–L496`). Replacing those 3 statements in memory isolates all backup-directory access (and was guarded with `if ($filtered -match 'LocalExchangeBackups') { throw ... }`) while leaving every shared setup object (`$PlanPath`, `$B1Path`, `$ReadJson`, `$Stage5Dir`, `$TestsDir`, `$helperOnlyScript`, `$extractedScript`, `$results`) untouched.
2. **`T25` `$PSCommandPath` Binding (`L753`):** `$PSCommandPath` appears once in the entire script (`L753`: `[System.IO.File]::ReadAllText($PSCommandPath, [System.Text.Encoding]::UTF8)`). Because `[scriptblock]::Create(...)` leaves `$PSCommandPath` empty, binding `$PSCommandPath` in memory strictly to `'C:\Projects\LocalExchange\docs\stage5\cls05b2_static_validation_tests.ps1'` directs `T25` to read, AST-parse, and UTF-8-scan the **actual on-disk test script** without altering any assertion or any other test (`T01`–`T24`, `T26`).

---

## 5. Independent Offline Test Results (`25/25` Executed `PASS`; `T15` `NOT RUN`)

- **Executed Summary (`T01`–`T14`, `T16`–`T26`):** `TOTAL=25 PASS=25 FAIL=0` (PowerShell `5.1.26100.10248`, `Set-StrictMode -Version Latest`, exit code `0`).

| Test ID | Test Name | Independent Status |
|---|---|---|
| `T01` | `PS 5.1 AST parse on cls05b1 and extracted cls05b2 controller` | `PASS` |
| `T02` | `Zero PowerShell 7-only operators and StrictMode active in cls05b2` | `PASS` |
| `T03` | `Mandatory Default ACL gate kept BLOCKED and evidence stored outside $drillTmp` | `PASS` |
| `T04` | `PostgreSQL readiness uses localhost TCP, bounded timer, live psql probe & exited-container check` | `PASS` |
| `T05` | `Role parser preserves WITH INHERIT/SET FALSE, ADMIN FALSE, and GRANTED BY without widening` | `PASS` |
| `T06` | `Role parser fails closed on ADMIN OPTION, malformed commas, bad GRANTED BY, and pre-skip bypasses` | `PASS` |
| `T07` | `Role parser rejects multi-statements, comments, unquoted hyphens, and asymmetric PASSWORD/GUC vectors` | `PASS` |
| `T08` | `Role parser symmetric ALTER/IN DATABASE RESET ALL, negative integers & multi-schema search_path` | `PASS` |
| `T09` | `NTFS ACL dir inheritance, per-file lock/verify, ReadOnly wipe & standalone failure log banner` | `PASS` |
| `T10` | `Cleanup resilience: locked file does not block sibling wipes and Assert-PathAclLocked detects inherited ACE` | `PASS` |
| `T11` | `cls05b1 ACL inheritance flags, per-file ACL locking, ReadOnly wipe, and UTF-8 process encoding present` | `PASS` |
| `T12` | `Mock Docker rejects CreateOutputId mismatch (Net/Vol/Ctr) without deleting unverified resources` | `PASS` |
| `T13` | `Mock Docker helper enforces --network none, dual labels, create-ID parity & tracked cleanup` | `PASS` |
| `T14` | `Mock Docker container rejects immediate exit (AUD-LOW-05), PublishAllPorts & multi-net attachment` | `PASS` |
| `T15` | `Assert-BackupHashesIntact returns non-unwrapped [string[]] under StrictMode and verifies real backups` | **`NOT RUN`** *(Excluded per `Do NOT access C:\LocalExchangeBackups` restriction)* |
| `T16` | `Invoke-NativeChecked decodes non-ASCII UTF-8 accurately and ACL-locks output log` | `PASS` |
| `T17` | `SQL static checks: 02a EMPTY_ACL handling, pg_cron TestDb isolation & 04_row_sig dynamic scanner` | `PASS` |
| `T18` | `Stage 5 docs & JSON consistency: zero stale hashes/filenames/readiness states` | `PASS` |
| `T19` | `Standalone cleanup snippet parses in PS 5.1 & has zero script-local dependencies` | `PASS` |
| `T20` | `Role parser skips valid postgres and supabase_admin IN DATABASE postgres GUCs into skipped_managed_roles without SQL` | `PASS` |
| `T21` | `Role parser rejects pg_* roles, invalid GUCs, non-postgres DBs, and unapproved roles in ALTER ROLE IN DATABASE` | `PASS` |
| `T22` | `Role parser correctly remaps allowlisted application roles IN DATABASE postgres to target database` | `PASS` |
| `T23` | `Role parser rejects GRANTED BY rdsadmin on both normal and privileged-destination grants without silent skip` | `PASS` |
| `T24` | `Role parser restricts GRANTED BY grantors to postgres and supabase_admin and preserves security restrictions` | `PASS` |
| `T25` | `Static plan includes documented runtime preflight gate verifying postgres and supabase_admin superusers` | `PASS` |
| `T26` | `Role parser rejects malformed single-quoted search_path, pg_toast, and mixed-case managed-role spoofing with expected codes` | `PASS` |

---

## 6. Read-Only Git Status & Remaining Blockers

### Read-Only Git Status (`git -C C:\Projects\LocalExchange status --short --untracked-files=all`)
Observed prior to creating this deliverable (re-checked after creating it):
```text
 M docs/stage5/cls05b2_isolated_restore_drill_plan.md
 M docs/stage5/cls05b2_static_validation_tests.ps1
?? docs/stage5/cls05b3_7_independent_final_static_audit.md
?? docs/stage5/cls05b3_8_targeted_defect_remediation_report.md
```
*(Plus `?? docs/stage5/cls05b3_9_independent_remediation_review.md` upon creation of this file.)*

### Remaining Runtime & Default ACL Blockers
1. **Default ACL Acceptance Gate (`BLOCKED`):** `$Post44DefaultAclEvidenceVerified` at [cls05b2_isolated_restore_drill_plan.md#L2573](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2573) remains `$false` (`DEFAULT_ACL_ACCEPTANCE_BLOCKED`), pending authoritative post-`#44` `DEFAULT ACL` TOC evidence and isolated PostgreSQL `17.12` pre/post-reset/post-restore `pg_default_acl` captures.
2. **Backup Hash Test (`T15`) `NOT RUN`:** `T15` (`Assert-BackupHashesIntact` against `C:\LocalExchangeBackups`) was intentionally excluded in memory to obey the backup non-access restriction and remains unexecuted in this session.
3. **Runtime Execution Unverified & Unauthorized:** Live Docker Desktop isolation, PostgreSQL `17.12.0.002` readiness, `00a_check_superusers.sql`, decryption, `pg_restore`, `03_assert_invariants.sql`, `04_row_sig.sql`, and host teardown remain untested at runtime and are **not** authorized by this review.

---

## 7. Final Verdict

**`REMEDIATION VERIFIED — READY FOR NEXT GATE REVIEW`**
