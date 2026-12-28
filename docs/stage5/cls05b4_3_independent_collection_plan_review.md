# LocalExchange — CLS-05B.4.3: Independent Safety Review of Default ACL Evidence Collection Plan

- **Review ID:** `CLS-05B.4.3`
- **Review Date (Local / UTC):** `2026-12-27T21:44:00+05:30` / `2026-12-27T16:14:00Z`
- **Primary Document Reviewed:** [cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md)
- **Cross-Checked Documents:**
  - [cls05b4_1_default_acl_evidence_readiness_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_1_default_acl_evidence_readiness_review.md)
  - [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md)
  - [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1)
- **Repository:** `C:\Projects\LocalExchange` (`main` @ `98e7b43a7a789e769518ad2cc9f96d971b970c2c`)
- **Final Verdict:** **`NOT READY — DEFECTS FOUND`**

> **Read-Only Audit Notice:** Strictly read-only inspection and PowerShell AST/static verification only. Zero backups in `C:\LocalExchangeBackups` were accessed or decrypted, zero Docker/PostgreSQL/Supabase CLI/migration commands ran, zero source or plan files were edited, and zero Git mutations occurred. Do **not** execute Stage A or any subsequent stage until `PLN42-HIGH-01` and `PLN42-MED-01` are corrected and re-verified.

---

## 1. Executive Summary

Independent line-by-line inspection and cross-checking against [cls05b4_1_default_acl_evidence_readiness_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_1_default_acl_evidence_readiness_review.md), [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md), and [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1) confirmed that the collection plan's **core SQL design, authorization-gate separation, non-execution archive inspection, and `$Post44DefaultAclEvidenceVerified = $false` fail-closed preservation** are sound.

However, adversarial review uncovered **1 `HIGH` defect** (`PLN42-HIGH-01`), **1 `MEDIUM` defect** (`PLN42-MED-01`), and **1 `LOW` defect** (`PLN42-LOW-01`) in [cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md) that prevent safe turnkey execution of Stage A and Stage B as written:

| Finding ID | Severity | Target Location (`cls05b4_2_default_acl_evidence_collection_plan.md`) | Summary |
|---|---|---|---|
| **PLN42-HIGH-01** | **HIGH** | [`L177–L201`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L177-L201), [`L223–L229`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L223-L229), [`L234–L295`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L234-L295), [`L472–L487`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L472-L487) | Stage A/B PowerShell snippets fail under `StrictMode` & `$ErrorActionPreference = 'Stop'` (`2>&1` crash + JSON contamination, unbound `$ownedStageB`/`$dockerRunner`, unloaded ACL/Docker helpers, uncreated `$a1Sql`/`$a2Sql` and Stage B1 `$evidDir`, and unvalidated CLI-to-JSON output). |
| **PLN42-MED-01** | **MEDIUM** | [`L24`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L24), [`L234–L295`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L234-L295), [`L471–L487`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L471-L487) | Stage B2 omits executable `try { ... } finally { Clear-DrillTempFile ... }` plaintext wipe around `-DecryptOnly`/TOC extraction, validates decoded SQL only via narrow `(COPY\|INSERT)` blocklist, leaves `lex_cls05b4_*` collision checks unimplemented in `Test-DrillCollisionFree`, and never creates `evidence_manifest.json` named at `L471`. |
| **PLN42-LOW-01** | **LOW** | [`L167`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L167), [`L352`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L352), [`L362–L369`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L362-L369), [`L388–L458`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L388-L458) | Stage C/D lack executable wrapper commands for `02b_capture_defacl_extended.sql` and Stage D scripts; `jsonb_agg ORDER BY` omits `is_grantable` (and `02b` omits `grantee_oid`); `D1` permits unexpected `service_role`/`custom` global/`private` defaults and `D3` omits `pg_namespace.nspacl` `is_grantable`. |

---

## 2. Detailed Findings With Exact Line Numbers

### `PLN42-HIGH-01` (`HIGH`) — Stage A & Stage B PowerShell Automation Fails Under PS `5.1` `StrictMode` and Mixes CLI Streams Into JSON
- **Exact File & Lines:**
  - [cls05b4_2_default_acl_evidence_collection_plan.md#L177-L201](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L177-L201) (`Stage A`: `L178–L179`, `L184`, `L186–L200`)
  - [cls05b4_2_default_acl_evidence_collection_plan.md#L223-L229](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L223-L229) (`Stage B1`: `L224–L227`)
  - [cls05b4_2_default_acl_evidence_collection_plan.md#L234-L295](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L234-L295) (`Stage B2`: `L236`, `L243–L245`, `L248–L252`, `L265`, `L268`, `L273`, `L277`, `L280–L285`, `L291`, `L293`)
  - [cls05b4_2_default_acl_evidence_collection_plan.md#L472-L487](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L472-L487) (`Section 6`: `L475`, `L480`, `L486`)
- **AST Verification Evidence (Independent Scan Across All `4` PowerShell Blocks):**
  1. **Unloaded Functions & Undefined Variables:** Independent PowerShell `5.1` `Parser::ParseInput` AST variable/command inspection confirmed:
     - `BLK#1` (`L177–L201`): calls `New-AclLockedDirectory` and `Write-LockedUtf8Lines` without defining them or dot-sourcing the Section 7 helper prefix of [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L267-L358); additionally `$a1Sql` and `$a2Sql` (`L188–L189`) rely on comment `# Write Query A1 and Query A2 SQL files under $evidDir` (`L186`) without creating those files.
     - `BLK#2` (`L223–L229`): references `$evidDir` (`L224`) and `Write-LockedUtf8Lines` (`L227`) without initialization if executed standalone under `GATE-AUTH-B1`.
     - `BLK#3` (`L234–L295`): passes **`$ownedStageB`** and **`$dockerRunner`** at `L248`, `L252`, `L280`, and `L285`, neither of which is ever assigned anywhere in the plan (`Set-StrictMode -Version Latest` throws `The variable '$ownedStageB' cannot be retrieved because it has not been set`), and calls `Invoke-OwnedEphemeralDockerHelper` + ACL helpers without loading them.
  2. **PS `5.1` `2>&1` + `$ErrorActionPreference = 'Stop'` Terminating Trap (`L179`, `L194`, `L198`, `L225`):** In Windows PowerShell `5.1`, redirecting stderr (`2>&1`) on native commands (`npx`, `powershell`) while `$ErrorActionPreference = 'Stop'` (`L179`) converts the very first stderr line (such as CLI warnings/notices) into a terminating `RemoteException` `ErrorRecord` before `$LASTEXITCODE` checks (`L195`, `L199`, `L226`) run. By contrast, [cls05b2_isolated_restore_drill_plan.md#L403-L436](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L403-L436) avoids this via `System.Diagnostics.Process` (`Invoke-NativeChecked`), keeping `Stdout` and `Stderr` cleanly separated.
  3. **Unparsed CLI Output Written Directly to `*.json` (`L196`, `L200`):** Writing combined stdout+stderr directly to `cloud_a1_identity_baseline.json` / `cloud_a2_pg_default_acl.json` without separating CLI wrapper/notice text or validating JSON via `ConvertFrom-Json` risks malformed JSON evidence artifacts (compare `Test-CloudBaselineResponse` in [cls05b1_capture_post44_backup.ps1#L632-L656](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1#L632-L656)).
- **Recommended Correction:** Make each stage PowerShell block self-contained: dot-source only the pure helper definitions from [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) (up to `$drillStartUtc`), write `$a1Sql` and `$a2Sql` via `Write-LockedUtf8File`, execute native processes via `Invoke-NativeChecked` (keeping stdout/stderr isolated without `2>&1`), parse/extract JSON cleanly via `ConvertFrom-Json` checks on Stage A outputs, and initialize `$dockerExe`, `$dockerRunner`, and `$ownedStageB = New-DrillResourceTracker -Owner 'cls05b4' ...` explicitly.

---

### `PLN42-MED-01` (`MEDIUM`) — Missing Concrete `try/finally` Plaintext Wipe in Stage B2, Narrow DDL Check, Collision Scope Mismatch & Undefined `evidence_manifest.json`
- **Exact File & Lines:**
  - [cls05b4_2_default_acl_evidence_collection_plan.md#L24](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L24) (vs [cls05b2_isolated_restore_drill_plan.md#L555-L557](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L555-L557))
  - [cls05b4_2_default_acl_evidence_collection_plan.md#L234-L295](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L234-L295) (`L235`, `L288`)
  - [cls05b4_2_default_acl_evidence_collection_plan.md#L471-L488](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L471-L488)
- **Why Unsafe / Incomplete:**
  1. **No Executable `try/finally` Plaintext Wipe in Stage B2 (`L235–L295`):** Line `235` states `# Executed ONLY inside try { ... } finally { Clear-DrillTempFile cleanup + Assert-BackupHashesIntact }` as a comment only; the snippet itself lacks the `try { ... } finally { ... }` wrapper. If `-DecryptOnly`, `pg_restore --list`, or `pg_restore --use-list` fails, decrypted `localexchange_cloud_post_cls04_20261227.dump` and `roles.sql` inside `$plainStageTmp` would remain on disk until manual cleanup. Also, Section 7 (`L497`) assumes `Remove-OwnedDrillResources` runs in Stage B2 `finally`, which requires initializing `$ownedStageB` and wrapping helper cleanup + per-file `Clear-DrillTempFile` + `Assert-BackupHashesIntact` safely without masking `$primaryError`.
  2. **Narrow Decoded-DDL Safety Filter (`L288`):** `if (($decodedSqlLines -join "`n") -match '(?im)^\s*(COPY|INSERT)\b')` blocks `COPY` and `INSERT` only. An unexpected non-`DEFAULT ACL` TOC selection would still permit arbitrary DDL statements (`CREATE`, `GRANT ... ON TABLE`, `ALTER ROLE`). Every non-empty, non-comment (`--`), non-`\restrict`/`\unrestrict`, non-session-boilerplate (`SET ...;`, `SELECT pg_catalog.set_config(...)`) line emitted from `defacl_toc.list` should be verified to begin strictly with `ALTER DEFAULT PRIVILEGES`.
  3. **Collision Filter Mismatch (`L24` vs `L248`/`L280`):** Line `24` requires zero pre-existing `lex_cls05b4_*` resources (`Test-DrillCollisionFree`), yet `cls05b2`'s `Test-DrillCollisionFree` ([cls05b2_isolated_restore_drill_plan.md#L555-L557](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L555-L557)) filters solely `name=lex_cls05b2_drill`! Thus an orphaned `lex_cls05b4_stageb_*` helper container from an aborted Stage B2 run would not be detected unless explicitly checked against `lex_cls05b4_`.
  4. **Missing `evidence_manifest.json` Implementation (`L471` vs `L472–L487`):** Section 6 bullet 2 (`L471`) promises `EVIDENCE_SHA256SUMS.txt + evidence_manifest.json`, whereas the PowerShell block (`L472–L487`) generates only `EVIDENCE_SHA256SUMS.txt` (and requires `$evidDir` + optional `$defAclDiagDir` without checking empty/`$null` errors cleanly).
- **Recommended Correction:** Wrap Stage B2 inside concrete `try { ... } catch { $bErr = $_ } finally { ... }` with `Clear-DrillTempFile` per-file wipe, `Remove-Item $plainStageTmp -Recurse -Force`, `Remove-OwnedDrillResources`, and `Assert-BackupHashesIntact`; tighten `L288` to an `ALTER DEFAULT PRIVILEGES` statement allowlist; add explicit `name=lex_cls05b4_` collision checks before Stage B2 helpers and Stage C; and implement BOM-free `evidence_manifest.json` generation or reconcile `L471`.

---

### `PLN42-LOW-01` (`LOW`) — Minor SQL Tiebreaker, Global/Schema Scope & Stage C/D Command Orchestration Gaps
- **Exact File & Lines:** [cls05b4_2_default_acl_evidence_collection_plan.md#L167](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L167), [`L352`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L352), [`L362–L369`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L362-L369), [`L388–L458`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L388-L458)
- **Details:**
  1. **Deterministic Ordering / Field Parity (`L167`, `L341–L352`):** Both `Query A2` (`L167`) and `02b_capture_defacl_extended.sql` (`L352`) sort `jsonb_agg` without `, is_grantable` (and `02b` omits `grantee_oid`, which `Query A2` includes at `L128`/`L162`), making direct structural diffing slightly asymmetrical.
  2. **Stage D `D1`/`D3` Coverage Nuances (`L394–L455`):** `D1` (`L395–L409`) checks global (`defaclnamespace = 0`) and `private` `pg_default_acl` entries only against `PUBLIC (OID 0)`, `'anon'`, `'authenticated'`, and `is_grantable` — an unexpected global or `private` default ACL granting to `'service_role'`, `'authenticator'`, or `'supabase_realtime_admin'` would pass `D1` silently. `D3` (`L423–L455`) checks `is_grantable` across `pg_class.relacl`, `pg_attribute.attacl`, and `pg_proc.proacl`, omitting `pg_namespace.nspacl` (grantable schema privilege).
  3. **Missing Stage C/D Wrapper Snippets (`L362–L369`, `L374–L389`):** Stage C and Stage D name exact output filenames (`stage_c1_*`..`stage_c5_*`, `stage_d_*`) and SQL files (`02b_capture_defacl_extended.sql`, `stage_d_ext_defacl_and_grantable_audit.sql`), whereas [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1701-L1764) only executes `02a_capture_defacl.sql`, `stage4_cls04_phase4b_post_deployment_validation.sql`, and `$assertSql` on its own paths without staging/invoking `02b` or `stage_d_ext` into `$evidDir` unless supplied with exact wrapper commands.
- **Recommended Correction:** Add `grantee_oid` and `, grantee_oid, is_grantable` to `02b`/`A2`, expand `D1` to fail on any non-empty global/`private` `pg_default_acl` (or any grantee not explicitly allowlisted) and `D3` to include `pg_namespace.nspacl`, and add exact staging/invocation commands for `02b` and `stage_d_ext` in Stages C and D.

---

## 3. Comprehensive Review Across All 11 Objectives

| # | Review Objective | Assessment | Supporting Evidence & Exact Line References |
|---|---|---|---|
| **1** | **Stage A SQL read-only, complete & CLI compatible** | **PASS WITH DEFECT (`PLN42-HIGH-01`)** | `Query A1` (`L51–L98`) and `Query A2` (`L106–L172`) are pure `SELECT` CTE/aggregate JSON queries (`0` DDL/DML) structured as single-statement files matching Supabase CLI `--agent yes db query --remote --read-only` behavior ([stage4_cls04_phase5_production_deployment_report.md#L65](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase5_production_deployment_report.md#L65)). However, the PowerShell invocation wrapper (`L177–L201`) fails due to `2>&1` + `Stop`, unloaded helpers, and missing JSON extraction (`PLN42-HIGH-01`). |
| **2** | **Includes global, `public`, `private`, & other schemas** | **PASS** | `Query A2` (`L138`, `L142–L143`) uses `LEFT JOIN pg_catalog.pg_namespace` with `WHERE d.defaclnamespace = 0 OR COALESCE(n.nspname::text, '') NOT IN ('pg_catalog', 'information_schema')`, labeling `<GLOBAL_DB_WIDE>`, `public`, `private`, and `OTHER_SCHEMA`. `02b` (`L327`, `L331–L332`) covers `0` and all `9` relevant schemas. |
| **3** | **`NULL_DEFAULT`, `EMPTY_ACL`, & `NON_EMPTY` distinguished** | **PASS** | `L122–L127`, `L140` (`Query A2`), and `L320–L322`, `L329` (`02b`) combine `LEFT JOIN LATERAL pg_catalog.aclexplode(d.defaclacl) ON true` with `cardinality(d.defaclacl) = 0 -> 'EMPTY_ACL'` (`0`) and `IS NULL -> 'NULL_DEFAULT'` (`-1`), matching [cls05b2_isolated_restore_drill_plan.md#L1677-L1694](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1677-L1694). |
| **4** | **SQL CTE ordering, joins, duplicates & grant options** | **PASS (MINOR `PLN42-LOW-01`)** | `defacl_rows` (`L106`) and `defacl_ext_rows` (`L312`) materialize all column aliases cleanly prior to `jsonb_agg(... ORDER BY ...)` (`L167`, `L352`), eliminating column-alias resolution errors; `LEFT JOIN` preserves `0` and `NULL`/`{}` rows; `acl.is_grantable` is captured explicitly. Adding `grantee_oid` / `is_grantable` to `ORDER BY` resolves tiebreaking (`PLN42-LOW-01`). |
| **5** | **Stage B archive inspection cannot execute SQL or restore** | **PASS** | Stage B runs `--list` (`L251`) and `--use-list=/bk/defacl_toc.list --file=-` (`L283–L284`) inside `--network none` `postgres:17.12.0.002` containers with `:ro` mounts and no `-d` database target — impossible to execute SQL or write a database. Guard `L288` needs tightening (`PLN42-MED-01`). |
| **6** | **Decryption/plaintext handling, ACLs, failures & cleanup** | **DEFECT FOUND (`PLN42-HIGH-01`, `PLN42-MED-01`)** | Design correctly separates `$plainStageTmp` (`-DecryptOnly` via `Read-Host -AsSecureString`) from `$evidDir` and names `Clear-DrillTempFile` (`L213–L218`, `L300`, `L497`). However, the Stage B2 script omits the actual `try/finally` wipe block, references undefined `$ownedStageB`/`$dockerRunner`, and leaves ACL/wipe helpers unloaded (`PLN42-HIGH-01`, `PLN42-MED-01`). |
| **7** | **Stage C checkpoints cannot affect unrelated Docker/DBs** | **PASS (MINOR GAP `PLN42-LOW-01` / `PLN42-MED-01`)** | Stage C (`L304–L369`) uses [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md)'s `--internal` network (`lex_cls05b2_drill_net`), dedicated volume (`lex_cls05b2_drill_pgvol`), dedicated container (`lex_cls05b2_drill_pg17`), `--pull=never`, `-c cron.database_name=lex_cls05b2_restore_db`, and isolated `$DrillDb` / `$TestDb`, forbidding `docker prune`. However, `Test-DrillCollisionFree` (`cls05b2` `L555`) does not cover `lex_cls05b4_*` Stage B helper names (`PLN42-MED-01`), and Stage C/D need explicit orchestrator commands (`PLN42-LOW-01`). |
| **8** | **Stage D detects PUBLIC, global/`private` defaults & grant options** | **PASS (MINOR `PLN42-LOW-01`)** | Plan `9.5` (`L1890–L1937`), `9.8` (`L1965–L2036`), and `9.9` (`L2038–L2197`) detect `PUBLIC (OID 0)` across `defaclacl`, `relacl`, `attacl`, `proacl`, `nspacl`, and `is_grantable = true` in `public` `pg_default_acl`. Stage D `D1`–`D3` (`L392–L458`) adds global (`0`), `private`, and object/column/function `is_grantable` enforcement, with minor hardening noted in `PLN42-LOW-01`. |
| **9** | **Every authorization gate separate & fail-closed** | **PASS** | Six independent checkpoints (`GATE-AUTH-A`, `GATE-AUTH-B1`, `GATE-AUTH-B2`, `GATE-AUTH-C`, `GATE-AUTH-D`, `GATE-AUTH-E` at `L32–L39`) isolate Cloud access, backup hash reads, decryption, isolated container runs, assertions, and plan edits. |
| **10** | **No stage sets `$Post44DefaultAclEvidenceVerified = $true` unapproved** | **PASS** | Explicitly enforced at `L10`, `L19`, `L39`, `L306`, `L460`, `L520`, and `L523`; [cls05b2_isolated_restore_drill_plan.md#L2573](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2573) remains `$false` throughout all collection stages. |
| **11** | **Rollback, integrity & evidence-preservation safeguards** | **DEFECT FOUND (`PLN42-HIGH-01`, `PLN42-MED-01`)** | Section 6 (`L471`) omits writing `evidence_manifest.json`, Stage B2 lacks `try/finally` around plaintext temp cleanup (`L235–L295`), and Stage A/B PowerShell errors terminate without separate redacted stderr capture (`L194–L200`, `L225`). |

---

## 4. Safety Analyses Summary

### 4.1 SQL & PowerShell `5.1` Safety Analysis
- **PowerShell Syntax Check (`Parser::ParseInput`):** All `4` PowerShell blocks in [cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md) (`L177`, `L223`, `L234`, `L472`) parse cleanly with `0` AST syntax errors, `0` PS7+ operators, and `0` non-ASCII bytes.
- **Runtime Semantic Defects (`PLN42-HIGH-01`):** Despite clean syntax parsing, static AST symbol analysis proves `BLK#1`–`BLK#4` cannot execute standalone due to unloaded helper functions (`New-AclLockedDirectory`, `Write-LockedUtf8Lines`, `Assert-PathAclLockedToCurrentUser`, `Set-FileAclLockedToCurrentUser`, `Invoke-OwnedEphemeralDockerHelper`), unbound `$ownedStageB`/`$dockerRunner`, missing `$a1Sql`/`$a2Sql` file creation, and PowerShell `5.1` `2>&1` + `$ErrorActionPreference = 'Stop'` stderr termination.
- **SQL Safety:** `Query A1`, `Query A2`, `02b_capture_defacl_extended.sql`, and `stage_d_ext_defacl_and_grantable_audit.sql` contain zero SQL syntax errors, zero mutating DDL/DML, proper CTE column materialization prior to `jsonb_agg` ordering, and proper `COALESCE` / `LEFT JOIN LATERAL` empty-row handling.

### 4.2 Authorization Gate, Evidence Integrity & Cleanup Analysis
- **Authorization Isolation:** All `6` gates (`GATE-AUTH-A`, `B1`, `B2`, `C`, `D`, `E`) are cleanly decoupled and preserve `$Post44DefaultAclEvidenceVerified = $false` during collection (`L19`, `L523`).
- **Evidence Integrity & Cleanup Gaps:** `EVIDENCE_SHA256SUMS.txt` uses UTF-8 without BOM (`[System.Text.UTF8Encoding]::new($false)`) and `Assert-PathAclLockedToCurrentUser`; however, fixing `PLN42-MED-01` is mandatory so Stage B2 wraps `$plainStageTmp` in a real `try/finally` wipe (`Clear-DrillTempFile` + `Assert-BackupHashesIntact`), validates decoded `DEFAULT ACL` SQL strictly against an `ALTER DEFAULT PRIVILEGES` allowlist, extends collision checks to `lex_cls05b4_`, and implements `evidence_manifest.json`.

---

## 5. Reviewed File Hashes & Read-Only Git Status

### SHA-256 Hashes of Reviewed Files *(Verified Live Before Authoring This Report)*

| File Path | Bytes | SHA-256 Hash |
|---|---:|---|
| [docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md) | `44,501` | `EC812EF97BE3BF1EEF47EBFC53D852F7E47539B2CA68808614843E12F88014E0` |
| [docs/stage5/cls05b4_1_default_acl_evidence_readiness_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_1_default_acl_evidence_readiness_review.md) | `31,582` | `C161457539E042397EAE72AD33C57D78C06110D0D7B5C49A33BFBF87B6624D90` |
| [docs/stage5/cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) | `196,097` | `F91D7F0EAC0897CD67137793E387ED2AD3FFD0AAF853E8EB24DE9897AF7A70D6` |
| [docs/stage5/cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1) | `52,501` | `6CE5BCFA5DB675445656FFAC75F2AE7C7E0798434CD3D8470CE44E51B0B439CF` |

### Read-Only Git Status (`git -C C:\Projects\LocalExchange status --short --untracked-files=all`)
Observed prior to creating this report:
```text
 M docs/stage5/cls05b2_isolated_restore_drill_plan.md
 M docs/stage5/cls05b2_static_validation_tests.ps1
?? docs/stage5/cls05b3_7_independent_final_static_audit.md
?? docs/stage5/cls05b3_8_targeted_defect_remediation_report.md
?? docs/stage5/cls05b3_9_independent_remediation_review.md
?? docs/stage5/cls05b4_1_default_acl_evidence_readiness_review.md
?? docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md
```
*(After writing this review deliverable, `?? docs/stage5/cls05b4_3_independent_collection_plan_review.md` also appears as untracked in `docs/stage5/`.)*

---

## 6. Final Verdict

**`NOT READY — DEFECTS FOUND`**

Remediation of **`PLN42-HIGH-01`**, **`PLN42-MED-01`**, and **`PLN42-LOW-01`** in [cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md) is required before Stage A (`GATE-AUTH-A`) or any subsequent stage is submitted for execution authorization.
