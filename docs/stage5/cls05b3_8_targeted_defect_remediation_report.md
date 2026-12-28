# LocalExchange — CLS-05B.3.8: Targeted Defect Remediation Report

- **Remediation ID:** `CLS-05B.3.8`
- **Source Audit:** [cls05b3_7_independent_final_static_audit.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b3_7_independent_final_static_audit.md)
- **Target Directory:** `C:\Projects\LocalExchange\docs\stage5\`
- **PowerShell Version:** `5.1.26100.10248`
- **Verdict:** **`READY FOR INDEPENDENT RE-REVIEW`**

> **Execution Scope Notice:** This remediation covered static file edits and offline static validation only. Passing offline tests and PowerShell `5.1` AST checks does **not** verify runtime execution, certify restore readiness, or authorize running the `CLS-05B.2` restore drill.

---

## 1. Findings Addressed and Exact Corrections Applied

All four findings raised in `CLS-05B.3.7` (`AUD37-MED-01`, `AUD37-LOW-01`, `AUD37-LOW-02`, and `AUD37-LOW-03`) were resolved strictly within `docs/stage5/cls05b2_isolated_restore_drill_plan.md` and `docs/stage5/cls05b2_static_validation_tests.ps1`.

### 1.1 `AUD37-MED-01` (MEDIUM) — Single-Quoted `search_path` Empty-Segment Bypass

- **Audit Target:** `Resolve-SafeGucClause` in [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) (`L1099–L1104` / `L1102`, plus single-quoted element branch `L1155–L1160`).
- **Root Cause:** PowerShell pipeline unwrapping turned a single-element match from `($items | Where-Object { $_ -eq '' })` into scalar `[string]''`, which evaluated to `$false` in Boolean `-or` context. As a result, `'public, '`, `', public'`, and `''` bypassed `REJECTED_UNSAFE_GUC_VALUE`.
- **Correction Applied:**
  - In `Resolve-SafeGucClause` whole-string single-quoted `search_path` validation (`L1099–L1111`), replaced scalar pipeline check `($items | Where-Object { $_ -eq '' })` with explicit array-counted whitespace/empty check `@($items | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count -gt 0`.
  - In the single-quoted element branch (`L1155–L1160`), replaced `$inner -eq ''` with `[string]::IsNullOrWhiteSpace($inner)`.
- **Offline Test Proof:** Verified in new negative test `T26` (`'public, '`, `', public'`, and `''` all throw `REJECTED_UNSAFE_GUC_VALUE`).

### 1.2 `AUD37-LOW-01` (LOW) — `pg_toast` Asymmetry and Case-Sensitivity Inconsistency

- **Audit Target:** [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) (`L1106`, `L1163`, `L1321`, `L1366`, `L1372`, `L1386`, `L1405`).
- **Correction Applied:**
  - Unified `pg_temp` and `pg_toast` blocking across both single-quoted `search_path` branches (`L1099–L1111` whole-string and `L1155–L1160` element branch) by updating `'(?i)^"?pg_temp'` to `'(?i)^"?pg_(?:temp|toast)'`, matching the unquoted `search_path` check.
  - Updated `L94` documentation prose in Section 1 to explicitly state rejection of both `pg_temp` and `pg_toast` and empty segments.
  - Standardized role allowlist checks in `CREATE ROLE` (`L1321`), cluster-wide `ALTER ROLE SET|RESET` (`L1366`, `L1372`), and `ALTER ROLE <attr>` (`L1386`) from case-insensitive `-contains` to case-sensitive `-ccontains` on `$excludedManagedRoles` and `$safeGucRoles` (consistent with `ALTER ROLE ... IN DATABASE` and `GRANT ... GRANTED BY`).
  - Standardized `$LineNo` casing to `$lineNo` at `L1405`.
- **Offline Test Proof:** Verified in `T26` (`'public, pg_toast'` and `public, 'pg_toast'` throw `REJECTED_UNSAFE_GUC_VALUE`, and quoted mixed-case `"Postgres"` is rejected consistently rather than skipped via `-contains`).

### 1.3 `AUD37-LOW-02` (LOW) — Incomplete HTTP String-Literal Documentation Note

- **Audit Target:** [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) (`L194`, cited as `L190` in `CLS-05B.3.7`).
- **Correction Applied:** Updated `L194` to explicitly note that `verify_stage4_phase4_2_account_deletion.sql` also contains only the literal `'http_503'` error code string with zero outbound HTTP dispatch, alongside `verify_stage4_phase4_2_def03_def04.sql`.

### 1.4 `AUD37-LOW-03` (LOW) — Doc-to-Code Drift, Stale Commit Metadata, and Negative Test Assertions

- **Audit Target:** [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) (`L4`, `L90`, `L122`) and [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1) (`T06`, `T07`, `T21`, `T24`, `T26`).
- **Corrections Applied:**
  - Updated `L4` in `cls05b2_isolated_restore_drill_plan.md` from stale commit SHA `acb0310109c4c63c6af8692367476bc6fa196119` to `98e7b43a7a789e769518ad2cc9f96d971b970c2c`. *(Unrelated file `cls05b2_restore_readiness_report.json` was left unmodified to preserve unrelated files.)*
  - Corrected stale helper name at `L90` from `Test-SafeRoleOptionTokens` to `Test-SafeRoleAttributeTail`.
  - Aligned readiness check prose at `L122` to `CASE WHEN pg_catalog.pg_is_in_recovery() THEN 0 ELSE 1 END;` matching Section 7.
  - Updated negative assertions in `T06`, `T07`, `T21`, and `T24` in `cls05b2_static_validation_tests.ps1` to verify exact expected `REJECTED_*` / `UNSUPPORTED_*` error-code prefixes rather than accepting any exception.
  - Added `T26` to explicitly validate rejection codes for `'public, '`, `', public'`, `''`, `'public, pg_toast'`, `public, 'pg_toast'`, and mixed-case `"Postgres"` handling.

---

## 2. Changed Files and SHA-256 Integrity Hashes

Only the two target remediation files were modified prior to creating this report; `cls05b3_7_independent_final_static_audit.md` and unrelated files (`cls05b2_defect_remediation_report.md`, `cls05b2_restore_readiness_report.json`, etc.) were not modified.

| File Path | Status | Before Size / SHA-256 (`HEAD` `98e7b43a...`) | After Size / SHA-256 |
|---|---|---|---|
| `C:\Projects\LocalExchange\docs\stage5\cls05b2_isolated_restore_drill_plan.md` | Modified | `195,771` bytes<br>`1A2930DB5601A7D7DA739551C1A68CC2C4DE1C3D10E699DCF0D030D240AAFF01` | `196,097` bytes<br>`F91D7F0EAC0897CD67137793E387ED2AD3FFD0AAF853E8EB24DE9897AF7A70D6` |
| `C:\Projects\LocalExchange\docs\stage5\cls05b2_static_validation_tests.ps1` | Modified | `46,242` bytes<br>`B283C22275A757795BF08C7757E5569F131CC8123B570F8C07D230DAA09CBC4D` | `52,501` bytes<br>`6CE5BCFA5DB675445656FFAC75F2AE7C7E0798434CD3D8470CE44E51B0B439CF` |
| `C:\Projects\LocalExchange\docs\stage5\cls05b3_8_targeted_defect_remediation_report.md` | Created (Report) | N/A | Computed after creation |

Reference audit input `C:\Projects\LocalExchange\docs\stage5\cls05b3_7_independent_final_static_audit.md` remained unchanged (`34,396` bytes, SHA-256 `E694D925A59E71476AF582F79BEE5877C2E06227E41DE38538AAC3F2C9E7CB07`).

---

## 3. Offline Static Validation Results

### 3.1 PowerShell 5.1 AST, Encoding, and Compatibility Checks

- **PowerShell Version:** `5.1.26100.10248`
- **AST & Compatibility Method:** `[System.Management.Automation.Language.Parser]::ParseInput(...)` + token check for PS7-only operators (`QuestionQuestion`, `QuestionQuestionEquals`, `AmpersandAmpersand`, `PipePipe`) + UTF-8 non-ASCII scan.
  - `cls05b2_static_validation_tests.ps1` (`797` lines): **`0` AST errors, `0` non-ASCII characters, `0` PS7 tokens** (`PASS`).
  - `cls05b2_isolated_restore_drill_plan.md` Section 7 controller (`2,429` lines): **`0` AST errors, `0` non-ASCII characters, `0` PS7 tokens** (`PASS`).

### 3.2 Filtered Offline Static Validation Suite (`25/25 PASS`, `T15` Excluded)

To strictly honor the `CLS-05B.3.8` operational prohibition against accessing `C:\LocalExchangeBackups`, lines `14–15` (`$BackupDir`, `$PrevBkDir`) and `T15` (`Assert-BackupHashesIntact`) were excluded in memory before execution (without editing `T15` out of the committed test file), and `$PSCommandPath` inside `T25` was bound in memory to the on-disk test file path so `T25`'s AST/non-ASCII check validated the unmodified on-disk script.

- **Suite Summary (excluding `T15`):** `TOTAL=25 PASS=25 FAIL=0` (exit code `0`).

| Test ID | Test Name | Result |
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
| `T15` | `Assert-BackupHashesIntact returns non-unwrapped [string[]] under StrictMode and verifies real backups` | `NOT RUN (Excluded in memory: Do NOT access C:\LocalExchangeBackups)` |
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

## 4. Read-Only Git Status

Executed read-only `git -C C:\Projects\LocalExchange status --short --untracked-files=all` prior to writing this report:

```text
 M docs/stage5/cls05b2_isolated_restore_drill_plan.md
 M docs/stage5/cls05b2_static_validation_tests.ps1
?? docs/stage5/cls05b3_7_independent_final_static_audit.md
```

*(Following creation of this report, `?? docs/stage5/cls05b3_8_targeted_defect_remediation_report.md` is also present as an untracked file in `docs/stage5/`.)*

---

## 5. Confirmation of Strict Operational Restrictions

The following confirmations apply to the entire `CLS-05B.3.8` session:

- **No restore drill executed.**
- **No encrypted backup accessed or decrypted; `C:\LocalExchangeBackups` was not accessed** (`T15` intentionally excluded during test execution).
- **No Docker commands executed.**
- **No PostgreSQL, `psql`, `pg_restore`, or `pg_dump` executed.**
- **No Supabase CLI or Supabase Cloud operations executed.**
- **No migrations run and no database state modified.**
- **No encrypted backups modified.**
- **No Git mutations performed** (no `stage`, `add`, `commit`, `push`, `pull`, `reset`, `rebase`, `checkout`, `merge`, or `clean`).
- **No unrelated files modified.**

---

## 6. Remaining Blockers Before Runtime Drill Authorization

1. **Mandatory Default ACL Evidence Gate (`BLOCKED`):** `$Post44DefaultAclEvidenceVerified` at `L2573` of `cls05b2_isolated_restore_drill_plan.md` intentionally remains `$false`, causing the controller to fail closed with `DEFAULT_ACL_ACCEPTANCE_BLOCKED` until authoritative post-`#44` `DEFAULT ACL` TOC entries and isolated PG `17.12` pre/post-reset `pg_default_acl` captures are supplied and independently verified.
2. **Real-Backup Hash Test (`T15`) Not Run Here:** Because `C:\LocalExchangeBackups` was off-limits in `CLS-05B.3.8`, `T15` (`Assert-BackupHashesIntact`) must be executed in an authorized verification context that is permitted read-only hash access to `C:\LocalExchangeBackups`.
3. **No Runtime Verification Claimed:** Docker isolation, PostgreSQL `17.12` readiness, `00a_check_superusers.sql`, `pg_restore`, `03_assert_invariants.sql`, `04_row_sig.sql`, and host cleanup remain verified **statically / with mocks only** until separately authorized and executed.

---

## 7. Final Verdict

**`READY FOR INDEPENDENT RE-REVIEW`**
