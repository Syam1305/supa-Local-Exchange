# CLS-05B.4.8 — Targeted Defect Remediation Report (`T18` Collision & Hardening Cleanup)

**Date:** 2026-12-28 (UTC)  
**Target Workspace:** `C:\Projects\LocalExchange`  
**Upstream Review:** [cls05b4_7_independent_remediation_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_7_independent_remediation_review.md) (`NEW-DEF-HIGH-01`, `NEW-DEF-INFO-01`, `NEW-DEF-INFO-02`)  
**Default ACL Acceptance Gate:** `$Post44DefaultAclEvidenceVerified = $false` (unchanged in [cls05b2_isolated_restore_drill_plan.md#L2573](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2573))  
**Scope:** Strictly offline code/test/documentation remediation and Windows PowerShell `5.1` synthetic verification. Zero backup access (`C:\LocalExchangeBackups`), zero decryption, zero Docker/PostgreSQL/`psql`/`pg_restore`/`pg_dump`, zero Supabase CLI/Cloud access, zero operational Stage A–E execution, zero Git mutations.

---

## 1. Executive Summary

All three findings raised in [cls05b4_7_independent_remediation_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_7_independent_remediation_review.md) have been remediated cleanly with narrowly scoped edits to [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1) and [cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md), leaving [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md), [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1), and [cls05b2_restore_readiness_report.json](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_restore_readiness_report.json) byte-for-byte unchanged:

| Review Finding ID | Severity | Status | Remediated Target & Line References |
|---|---|---|---|
| `NEW-DEF-HIGH-01` | `HIGH` | **FIXED** | [cls05b2_static_validation_tests.ps1#L529-L646](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1#L529-L646) (`Test-Stage5DocAndJsonConsistency` + `T18` synthetic self-tests) |
| `NEW-DEF-INFO-01` | `INFO` | **FIXED** | [cls05b4_2_default_acl_evidence_collection_plan.md#L1306-L1308](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1306-L1308) (Stage B2 workspace prose updated from `stageb_plain` to `$plainStageRoot\decrypted`) |
| `NEW-DEF-INFO-02` | `INFO` | **FIXED** | [cls05b4_2_default_acl_evidence_collection_plan.md#L824](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L824), [L894-L907](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L894-L907), [L973](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L973), [L1001](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1001), [L1403-L1407](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1403-L1407) (`Assert-SafeEvidenceWin32Path` fail-closed Win32/ADS/UNC guard + Stage B1 `finally` `Assert-DirectoryTreeAclLocked -DisallowSubdirectories`) |

---

## 2. Root Causes & Exact Remediation Details

### 2.1 `NEW-DEF-HIGH-01` (`HIGH`) — Stage B1 `T18` Unscoped Directory Scan Collision

- **Original Design Purpose of `T18`:** Enforce `AUD-MED-07` documentation and readiness reconciliation across the `cls05b1`/`cls05b2` Stage 5 implementation and readiness suite: zero references to the stale truncated `cls05b1` SHA-256 prefix, obsolete pre-remediation SQL helper filenames (`02b_capture_defacl`, `02c_*`), stale plan labels (`02a/02_acl_reset/02b`, `CLS-05B.3.4 Hardened`), and valid blocked gate flags in [cls05b2_restore_readiness_report.json](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_restore_readiness_report.json) (`NOT_READY`, `BLOCKED`, `READY_FOR_INDEPENDENT_RE_REVIEW`, `P4-01`, `P4-02`).
- **Root Cause:** Previously, `T18` executed an unscoped scan over `Get-ChildItem -LiteralPath $Stage5Dir -File | Where-Object { $_.Name -ne 'cls05b2_static_validation_tests.ps1' }` with `02b_capture_defacl` as an unanchored substring. Under `docs/stage5/`, that produced 30 false-positive hits across 6 CLS-05B.4 files (`cls05b4_2` [`02b_capture_defacl_extended.sql`, 9 hits starting pre-edit `L1614`], plus independent review and remediation reports `cls05b4_3`..`cls05b4_7` referencing the historical defect strings in prose). Because Stage B1 ([cls05b4_2_default_acl_evidence_collection_plan.md#L1368-L1378](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1368-L1378)) invokes `cls05b2_static_validation_tests.ps1` directly and fails closed on any `[FAIL]`, `T18` deterministically aborted Stage B1.
- **Remediation ([cls05b2_static_validation_tests.ps1#L529-L646](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1#L529-L646)):**
  1. Extracted `Test-Stage5DocAndJsonConsistency` (`L529-L581`) with `[AllowEmptyString()][AllowEmptyCollection()]` on `[string[]]$TargetPlanLines` (`L532`, preventing PowerShell `5.1` parameter-binding failures when plan lines include empty strings).
  2. Replaced the unscoped `Get-ChildItem` sweep with an explicit required 8-file `$intendedImplFiles` list (`L535-L544`): `cls05b1_capture_post44_backup.ps1`, `cls05b1_backup_script_review.md`, `cls05b1_security_remediation_report.md`, `cls05b2_1_decrypt_only_security_review.md`, `cls05b2_defect_remediation_report.md`, `cls05b2_independent_backup_verification.md`, `cls05b2_isolated_restore_drill_plan.md`, and `cls05b2_restore_readiness_report.json`.
  3. Enforced fail-closed presence checks (`Missing required Stage 5 implementation/readiness file for T18 scan`, `L548-L550`) and preserved the exact unweakened regex (`1F132422CC9F967B8FA3122EF0E65257C543B2671D7E3C4|02b_capture_defacl|02c_`) across all 8 required implementation/readiness files (`L553-L556`).
  4. Added targeted regression coverage on `cls05b4_2_default_acl_evidence_collection_plan.md` when present (`L558-L564`), permitting its legitimate `02b_capture_defacl_extended.sql` script while still rejecting the legacy bare `02b_capture_defacl.sql` filename (`(?<![A-Za-z0-9_])02b_capture_defacl\.sql\b`), `02c_`, the legacy truncated SHA-256 hash, or `CLS-05B.3.4 Hardened`.
  5. Ignored historical review/remediation reports (`cls05b4_3`..`cls05b4_8`, `cls05b3_*`) while preserving the `PlanLines` check (`L566-L567`) and JSON gate check (`L569-L580`).
  6. Embedded 5 isolated synthetic regression self-tests directly inside `T18` (`L586-L645`, cleaned in `finally`) proving all five required behaviors on every `T18` invocation.

### 2.2 `NEW-DEF-INFO-01` (`INFO`) — Stale Stage B2 Plaintext Directory Prose

- **Root Cause:** In [cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md) (pre-edit `L1295`), the prose under *Secret Handling & Plaintext Workspace Isolation Rules* still referred to the pre-remediation path `%TEMP%\lex_cls05b4_stageb_plain_<stamp>\` instead of the remediated secured parent + non-existing child architecture implemented in Stage B2 (`L1456-L1486`).
- **Remediation ([cls05b4_2_default_acl_evidence_collection_plan.md#L1306-L1308](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1306-L1308)):** Updated the bullet to document `$plainStageRoot = %TEMP%\lex_cls05b4_stageb_root_<stamp>\` (created and ACL-locked via `New-AclLockedDirectory` + `Assert-PathAclLockedToCurrentUser` before decryption) containing the non-existing child `$plainStageTmp = Join-Path $plainStageRoot 'decrypted'` passed to `cls05b1 -DecryptOnly -DecryptOutputDir $plainStageTmp`, leaving the Stage B2 runtime logic (`L1456-L1493`) untouched.

### 2.3 `NEW-DEF-INFO-02` (`INFO`) — Stage B1 `finally` Recursive ACL Check & Fail-Closed ADS/UNC Path Guard

- **Root Causes:**
  1. Stage B1's `finally` block (pre-edit `L1392`) validated only the root `$evidDir` via `Assert-PathAclLockedToCurrentUser -ExpectDirectory`, whereas child evidence files (`stage_b1_*.log`) or unexpected subdirectories inside `$evidDir` were not verified by `Assert-DirectoryTreeAclLocked`.
  2. When Alternate Data Stream (`file.json:ads`), forward-slash UNC (`//evil/share/x`), backslash UNC (`\\evil\share\x`), drive-relative (`C:rel.txt`), or bare root paths were supplied in `EVIDENCE_SHA256SUMS.txt` or `evidence_manifest.json` (`full_path`), calling `[System.IO.Path]::GetFullPath(...)` before validating path syntax threw a raw .NET `System.NotSupportedException` on colon-containing ADS paths instead of a deterministic `VERIFY_*` / `MANIFEST_*` error, and accepted `C:...` anomalies prior to downstream parity checks.
- **Remediations:**
  1. Added `Assert-SafeEvidenceWin32Path` ([cls05b4_2_default_acl_evidence_collection_plan.md#L894-L907](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L894-L907)), enforcing strict local-drive Win32 path form (`^[A-Za-z]:[\\/][^:]+$`) while rejecting empty values, `..` traversal segments, `\\` / `//` UNC prefixes, extra `:` characters (ADS streams), and non-rooted paths with structured `<ErrorCode>: Unsafe, ADS/UNC, traversal, or non-rooted path in <ContextLabel>: ...`.
  2. Wired `Assert-SafeEvidenceWin32Path` before `[System.IO.Path]::GetFullPath(...)` (except canonicalizing `GetFullPath` in `Write-EvidencePackageManifest#L823-L824` where `FileInfo.FullName` already comes from local disk enumeration) at:
     - `Write-EvidencePackageManifest`: [L824](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L824) (`MANIFEST_UNSAFE_PATH`)
     - `Test-EvidencePackageIntegrity` checksum parsing: [L973](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L973) (`VERIFY_UNSAFE_SHASUM_PATH`)
     - `Test-EvidencePackageIntegrity` manifest `full_path` validation: [L1001](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1001) (`VERIFY_PATH_OUTSIDE_EVIDENCE_DIR`)
  3. Upgraded Stage B1 `finally` ([L1403-L1407](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1403-L1407)) to invoke `Assert-DirectoryTreeAclLocked -DirPath $evidDir -DisallowSubdirectories`, preserving exception isolation inside `$b1CleanupErrors` (`STAGE_B1_EVID_ACL_EX`).

*(Note on `cls05b4_6` hash transcription observed during verification: `cls05b4_6` recorded a 63-character hash for `cls05b1_capture_post44_backup.ps1` missing the trailing `0`; the actual untouched file digest verified by `Get-FileHash` is `9D60036B1260FD9D376A9457861BBFC496E2F9EFAF581C849EAEECF225536FE0`.)*

---

## 3. Files Modified, Unchanged Protected Files & SHA-256 Inventory

| File | Action | Before Size / SHA-256 | After Size / SHA-256 |
|---|---|---|---|
| [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1) | **Modified** (`L529-L646`) | `52,501` B / `6CE5BCFA5DB675445656FFAC75F2AE7C7E0798434CD3D8470CE44E51B0B439CF` | `58,934` B / `F8F9EBA14159BDF7DAED550577C24D7BBDD5CAA83A869633FCB6821BE7261A6C` |
| [cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md) | **Modified** (`L824`, `L894-L907`, `L973`, `L1001`, `L1307`, `L1404`) | `141,155` B / `63804E29CBB9BF56ED392A1E22F817623EB96A83A2ED0DF1E194F27AE28770D0` | `142,052` B / `1B44723125B676A8BDAD46489BD8D679903FD3A2E37ADF8CACEFBFC296D132C8` |
| [cls05b4_8_targeted_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_8_targeted_defect_remediation_report.md) | **Created** | *N/A* | *(Reported in delivery summary after final write & validation)* |
| [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) | **Unchanged (Protected)** | `196,097` B / `F91D7F0EAC0897CD67137793E387ED2AD3FFD0AAF853E8EB24DE9897AF7A70D6` | `196,097` B / `F91D7F0EAC0897CD67137793E387ED2AD3FFD0AAF853E8EB24DE9897AF7A70D6` |
| [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) | **Unchanged (Protected)** | `43,828` B / `9D60036B1260FD9D376A9457861BBFC496E2F9EFAF581C849EAEECF225536FE0` | `43,828` B / `9D60036B1260FD9D376A9457861BBFC496E2F9EFAF581C849EAEECF225536FE0` |
| [cls05b2_restore_readiness_report.json](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_restore_readiness_report.json) | **Unchanged (Protected)** | `9,734` B / `48A74E1C6B77BB47B3DA8CE7B21161C1AAA31DF9D31ACAC5CCEDB8E9054C502E` | `9,734` B / `48A74E1C6B77BB47B3DA8CE7B21161C1AAA31DF9D31ACAC5CCEDB8E9054C502E` |

*(No operational code outside `cls05b2_static_validation_tests.ps1` and `cls05b4_2_default_acl_evidence_collection_plan.md` was modified; temporary validation scripts reside outside the repository in the conversation scratch directory.)*

---

## 4. Offline Windows PowerShell `5.1` Validation Results

All validation ran on Windows PowerShell `5.1.26100.10248` with **zero** access to `C:\LocalExchangeBackups`, Docker, PostgreSQL, or Supabase Cloud.

### 4.1 `T18` Inline Synthetic Regression Cases ([cls05b2_static_validation_tests.ps1#L583-L646](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1#L583-L646))

| Case | Scenario Verified in Isolated `%TEMP%\lex_static_t18_*` | Result |
|---|---|---|
| Real Repository Scan (`L584`) | Scans all 8 intended `cls05b1`/`cls05b2` files + `cls05b4_2` (`02b_capture_defacl_extended.sql` allowed) + readiness JSON + ignores `cls05b4_3`..`cls05b4_8` reports | **PASS** |
| Case 1 (`L615`) | Clean intended implementation files + `cls05b4_2` (`02b_capture_defacl_extended.sql`) + `cls05b4_7` review report citing stale `02b_capture_defacl.sql`, `02c_capture_defacl.sql`, and legacy SHA-256 token | **PASS** |
| Case 2 (`L618-L623`) | Missing required intended file (`cls05b1_capture_post44_backup.ps1`) -> throws `Missing required Stage 5 implementation/readiness file` | **PASS** |
| Case 3 (`L626-L630`) | Regression in intended implementation file (`cls05b1` citing legacy hash prefix) -> throws `Found stale Stage 5 reference` | **PASS** |
| Case 4 (`L633-L637`) | Regression in `cls05b4_2` (`02b_capture_defacl.sql`) -> throws `Found stale Stage 5 reference...collection plan` | **PASS** |
| Case 5 (`L640-L642`) | Regression in `$TargetPlanLines` (`CLS-05B.3.4 Hardened`) -> throws `Plan still contains stale` | **PASS** |

### 4.2 Dedicated `CLS-05B.4.8` Offline Suite (`validate_cls05b4_8.ps1`) — `6/6 PASS`

| Check ID | Scope Verified | Observed Outcome |
|---|---|---|
| `VAL48-AST-01` | PS `5.1` `Parser::ParseInput`, PS7-token guard, `RedirectionAst`, non-ASCII byte check, command resolution on `cls05b2_static_validation_tests.ps1` + all 7 `cls05b4_2` PowerShell blocks | **PASS** (`static_tests_ast=CLEAN; cls05b4_2_blocks=7_CLEAN; helper_fns=46; unresolved_cmds=0`) |
| `VAL48-GATE-01` | Integrity of unchanged `cls05b2_isolated_restore_drill_plan.md`, `cls05b1_capture_post44_backup.ps1`, and `$Post44DefaultAclEvidenceVerified = $false` at `L2573` | **PASS** (`cls05b2_hash=INTACT; cls05b1_hash=INTACT; gate_L2573=FALSE`) |
| `VAL48-REAL25-01` | Executed unmodified assertions of real [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1) for `T01`–`T14` and `T16`–`T26` against live `C:\Projects\LocalExchange` (`T15` explicitly skipped so `C:\LocalExchangeBackups` is never read) | **PASS** (`SUMMARY: TOTAL=25 PASS=25 FAIL=0`, including `[PASS] T18`) |
| `VAL48-SYN-B1` | Executed full Stage B1 invocation (`Invoke-NativeChecked` -> `cls05b2_static_validation_tests.ps1`) in an isolated `%TEMP%\lex_syn_ws_*` copy with synthetic backup files + simulated `cls05b4_8` report containing historical tokens + recursive `$evidDir` ACL lock check | **PASS** (`SUMMARY: TOTAL=26 PASS=26 FAIL=0`, including `[PASS] T15`, `[PASS] T18`, `Assert-DirectoryTreeAclLocked -DisallowSubdirectories`) |
| `VAL48-INFO-01` | Zero stale `lex_cls05b4_stageb_plain_` prose; presence of `lex_cls05b4_stageb_root_<stamp>\` description; Stage B1 `finally` calls `Assert-DirectoryTreeAclLocked -DirPath $evidDir -DisallowSubdirectories` (`STAGE_B1_EVID_ACL_EX`) | **PASS** (`prose_updated=true; stage_b1_finally_tree_acl=true`) |
| `VAL48-ADS-01` | Synthetic fail-closed checks on `Assert-SafeEvidenceWin32Path`, `Test-EvidencePackageIntegrity`, and `Assert-DirectoryTreeAclLocked` across 9 invalid `EVIDENCE_SHA256SUMS.txt` paths (ADS `:ads`, `:$DATA`, `//evil/...`, `\\evil\...`, `\\?\C:\...`, `..`, relative, `C:relative.txt`, `C:\`), 3 invalid `evidence_manifest.json` `full_path` entries, rogue child-file SID in `$evidDir`, and unexpected `$evidDir` subdir | **PASS** (`sum_ads_unc_9_cases=VERIFY_UNSAFE_SHASUM_PATH; manifest_ads_unc_3_cases=VERIFY_PATH_OUTSIDE_EVIDENCE_DIR; stage_b1_tree_acl=PASS`) |

### 4.3 Prior `CLS-05B.4.7` Regression Suite Re-Run (`verify_cls05b4_7.ps1`)

Re-running the prior `CLS-05B.4.7` static/synthetic harness against the edited files yielded `TOTAL=11 PASS=10 FAIL=1`:
- **Passed (`10/10` active checks):** `AST-01`, `AST-02`, `AST-03`, `HIGH01-01` (B2 decrypt workspace/rollback), `HIGH02-01` (SQL allowlist 19/19 rejects), `HIGH03-01` (JSON envelope & PS `5.1` array preservation), `LOW01-01` (Query A2 / `02b_capture_defacl_extended.sql` parity), `LOW02-01` (manifest/checksum integrity, including ADS/UNC rejection now throwing structured `VERIFY_UNSAFE_SHASUM_PATH` / `VERIFY_PATH_OUTSIDE_EVIDENCE_DIR` instead of `NotSupportedException`), `INFO01-01` (fast-fail container, `\restrict`, recursive ACL, cleanup isolation), and `XSCRIPT-01` (simulated baseline check of the legacy unscoped `T18` behavior).
- **Expected Failure (`1/1` obsolete defect-detector check):** `XSCRIPT-02` failed specifically because its assertion checked for the pre-remediation defect (`L1295_stale_plainStageTmp_prose` containing `lex_cls05b4_stageb_plain_`), which `NEW-DEF-INFO-01` removed.

---

## 5. Remaining Limitations

1. **No Live Backup / Container / Cloud Execution:** Under task constraints, `T15` was skipped in the real-repo run (`VAL48-REAL25-01`) and verified only inside an offline synthetic `%TEMP%` workspace (`VAL48-SYN-B1`). Live execution against `C:\LocalExchangeBackups`, Docker Engine (`public.ecr.aws/supabase/postgres:17.12.0.002`), interactive passphrase `-DecryptOnly`, `pg_restore`, and Supabase Cloud (`Stage A`) remains unexecuted pending independent re-review and explicit per-stage `GATE-AUTH-*` authorization.
2. **Collection Plan Verdict Banner:** [cls05b4_2_default_acl_evidence_collection_plan.md#L2211](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L2211) still retains its Section 9 label `EXECUTION PLAN REMEDIATED (CLS-05B.4.6) — AWAITING INDEPENDENT RE-REVIEW & SEPARATE AUTHORIZATION`; no operational stage logic is affected.

---

## 6. Verdict

**`READY FOR INDEPENDENT RE-REVIEW`**

*(This remediation report validates offline PowerShell `5.1` static checks and synthetic regressions only; it is not authorization to execute Stage A, B1, B2, C, D, or E, nor to set `$Post44DefaultAclEvidenceVerified = $true`.)*
