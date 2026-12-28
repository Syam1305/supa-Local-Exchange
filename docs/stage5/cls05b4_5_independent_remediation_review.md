# LocalExchange — CLS-05B.4.5: Independent Review of Default ACL Plan Remediation

- **Review ID:** `CLS-05B.4.5`
- **Review Date (Local / UTC):** `2026-12-27T22:18:00+05:30` / `2026-12-27T16:48:00Z`
- **Repository:** `C:\Projects\LocalExchange` (`main` @ `98e7b43a7a789e769518ad2cc9f96d971b970c2c`)
- **Primary Remediated Plan Reviewed:** [cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md)
- **Remediation Report Reviewed:** [cls05b4_4_targeted_plan_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_4_targeted_plan_remediation_report.md)
- **Prior Independent Review:** [cls05b4_3_independent_collection_plan_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_3_independent_collection_plan_review.md)
- **Cross-Checked Baseline Files:** [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md), [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1), [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1)
- **Final Verdict:** **`NOT READY — DEFECTS FOUND`**

> **Strict Read-Only Audit & Non-Execution Notice:** This review used strictly read-only file inspection and offline PowerShell `5.1.26100.10248` AST/synthetic unit verification. Zero backups in `C:\LocalExchangeBackups` were accessed or decrypted, zero Docker or PostgreSQL commands ran, zero Supabase CLI or Cloud queries executed, zero database migrations ran, zero existing repository files were modified (`$Post44DefaultAclEvidenceVerified` remains `$false`), zero Git mutations occurred, and no operational stage (`Stage A`–`Stage D` or restore drill) was executed or authorized. Offline synthetic checks do **not** constitute runtime verification.

---

## 1. Executive Summary

Independent line-by-line inspection and adversarial offline testing (`IND-01`–`IND-08`) confirm that [cls05b4_4_targeted_plan_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_4_targeted_plan_remediation_report.md) resolved the major structural omissions flagged in [cls05b4_3_independent_collection_plan_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_3_independent_collection_plan_review.md) (`Section 1.4` helper module, `$ownedStageB`/`$dockerRunner`/`$evidDir` initialization, `-EncodedCommand` stream separation, `Set-EvidenceFileAclLocked` idempotent NTFS ACL writes, Stage B2 `try/catch/finally` plaintext cleanup, strict SQL allowlist grammar, `lex_cls05b4_*` collision checks, `evidence_manifest.json` + secret scanning, Stage C+D orchestrator, `grantee_oid` + `is_grantable` deterministic sorting, `D1` `service_role` guard, and `D3` `pg_namespace.nspacl` check).

However, **three newly introduced `HIGH` operational defects** (`DEF-NEW-HIGH-01`, `DEF-NEW-HIGH-02`, `DEF-NEW-HIGH-03`) cause both **Stage A** (`Query A2`) and **Stage B2** to abort deterministically on real execution, alongside **two `LOW` defects** (`DEF-NEW-LOW-01`, `DEF-NEW-LOW-02`) and **one `INFO` hardening note** (`DEF-NEW-INFO-01`). Because these blockers were missed by the mock tests in `CLS-05B.4.4`, `CLS-05B.4.2` cannot be cleared for `GATE-AUTH-A` or any subsequent stage until remediated and re-reviewed.

---

## 2. Verification of `CLS-05B.4.3` Prior Findings

| Prior Finding | Claimed Status (`CLS-05B.4.4`) | Independent Verification Result | Basis & Remaining Gaps |
|---|---|---|---|
| **`PLN42-HIGH-01`** *(HIGH)* | Remediated | **PARTIALLY REMEDIATED — `2` NEW `HIGH` DEFECTS INTRODUCED (`DEF-NEW-HIGH-01`, `DEF-NEW-HIGH-03`)** | Bootstrap prefix boundary (`< $drillStartUtc`), variable initialization (`Initialize-StageEvidenceContext`), `$a1Sql`/`$a2Sql` creation, `2>&1` removal (`Invoke-SupabaseReadOnlyJsonQuery`), and idempotent `[System.IO.File]::SetAccessControl` (`Set-EvidenceFileAclLocked`) are verified (`IND-01`, `IND-03`). **However**, Stage B2 pre-creates `$plainStageTmp` before calling `cls05b1 -DecryptOnly` (`DEF-NEW-HIGH-01`), and `ConvertFrom-CliJsonPayload` disables `{"rows":[...]}` CLI unwrapping for Stage A Query A2 (`DEF-NEW-HIGH-03`). |
| **`PLN42-MED-01`** *(MEDIUM)* | Remediated | **SUBSTANTIALLY REMEDIATED — `1` NEW `HIGH` + `1` `LOW` DEFECT (`DEF-NEW-HIGH-02`, `DEF-NEW-LOW-02`)** | Stage B2 now uses `try/catch/finally` with non-masking cleanup + `Clear-DrillTempFile` (`IND-06`), `Test-Cls05b4DockerCollisionFree` covers `lex_cls05b2_drill*`, `lex_cls05b4_*`, and owner labels, and `Write-EvidencePackageManifest` generates secret-screened `evidence_manifest.json` preserving `1`-element PS `5.1` arrays (`IND-07`). **However**, `Test-DecodedDefaultAclSqlAllowlist` omits `[AllowEmptyString()]` and crashes Stage B2 whenever split `pg_restore` stdout contains any blank line `''` (`DEF-NEW-HIGH-02`), and `Test-EvidencePackageIntegrity` does not reject unmanifested rogue files or duplicate checksum keys (`DEF-NEW-LOW-02`). |
| **`PLN42-LOW-01`** *(LOW)* | Remediated | **VERIFIED WITH MINOR GAPS (`DEF-NEW-LOW-01`, `DEF-NEW-LOW-02`)** | Stage C+D orchestrator (`L1485–L1763`), `grantee_oid`, symmetric `ORDER BY ... grantee_oid NULLS FIRST, grantee_role, privilege_type, is_grantable NULLS FIRST`, `D1` owner-only/`service_role` guard (`L1789–L1810`), and `D3` `pg_namespace.nspacl` check (`L1854–L1864`) are verified. Remaining minor issues: schema filter drift in `02b_capture_defacl_extended.sql` (`DEF-NEW-LOW-01`) and unanchored Stage D Markdown extraction regex (`DEF-NEW-LOW-02`). |

---

## 3. Newly Discovered Defects

### `DEF-NEW-HIGH-01` (`HIGH`) — Stage B2 Pre-Creates `$plainStageTmp` Causing `cls05b1 -DecryptOnly` to Throw 100% of the Time
- **Exact File & Line References:**
  - [cls05b4_2_default_acl_evidence_collection_plan.md#L1253](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1253), [`L1271–L1275`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1271-L1275) (`Stage B2`)
  - Cross-reference: [cls05b1_capture_post44_backup.ps1#L466-L477](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1#L466-L477) (`Invoke-VerifyManifestAndDecryptDirectory`)
  - Working contrast: [cls05b4_2_default_acl_evidence_collection_plan.md#L1524](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1524), [`L1565`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1565) (`Stage C+D`)
- **Verbatim Defect Code (`cls05b4_2#L1270–L1275` vs `cls05b1#L475–L477`):**
  ```powershell
  # cls05b4_2 Stage B2 (L1271-L1275):
  [void](New-AclLockedDirectory -DirPath $plainStageTmp)
  ...
  & $ctx.PsExe -NoProfile -ExecutionPolicy Bypass -File $ctx.B1CapturePath -DecryptOnly -DecryptOutputDir $plainStageTmp
  if ($LASTEXITCODE -ne 0) { throw "STAGE_B2_DECRYPT_FAILED (exit $LASTEXITCODE)" }
  ```
  ```powershell
  # cls05b1 Invoke-VerifyManifestAndDecryptDirectory (L475-L477):
  if (Test-Path -LiteralPath $OutputDir) {
      throw "Refusing to overwrite existing decrypt output directory: $OutputDir"
  }
  ```
- **Why Unsafe / Broken:** Creating `$plainStageTmp` at `L1271` immediately triggers `cls05b1`'s pre-existing-directory guard (`L475–L477`), causing Stage B2 to abort deterministically with `STAGE_B2_DECRYPT_FAILED` on every single run before decryption begins. (`CLS-05B.4.4`'s `CLN-01` missed this because it simulated temp directories directly instead of testing `cls05b1`'s `-DecryptOnly` path.)
- **Reproduced Offline (`IND-05`):** Extracting `Invoke-VerifyManifestAndDecryptDirectory` AST from `cls05b1` and passing a directory created by `New-AclLockedDirectory` deterministically threw `Refusing to overwrite existing decrypt output directory`.
- **Recommended Correction:** Remove `[void](New-AclLockedDirectory -DirPath $plainStageTmp)` at `L1271`. Instead assert `if (Test-Path -LiteralPath $plainStageTmp) { throw "STAGE_B2_PREEXISTING_TEMP_DIR: $plainStageTmp" }` before calling `cls05b1 -DecryptOnly` (allowing `cls05b1`'s `New-LockedDirectory` to create it cleanly, matching `Stage C+D` `L1524`/`L1565`), immediately verify `Assert-PathAclLockedToCurrentUser` + `Set-EvidenceFileAclLocked` on its contents after `-DecryptOnly`, and keep the `finally` `if (Test-Path -LiteralPath $plainStageTmp)` wipe/removal.

---

### `DEF-NEW-HIGH-02` (`HIGH`) — `Test-DecodedDefaultAclSqlAllowlist` Missing `[AllowEmptyString()]` Crashes Stage B2 on Any Blank Line
- **Exact File & Line References:**
  - [cls05b4_2_default_acl_evidence_collection_plan.md#L555-L559](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L555-L559) (`Test-DecodedDefaultAclSqlAllowlist`)
  - Call site: [cls05b4_2_default_acl_evidence_collection_plan.md#L1330-L1331](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1330-L1331)
- **Verbatim Defect Code (`cls05b4_2#L555–L559` & `L1330–L1331`):**
  ```powershell
  function Test-DecodedDefaultAclSqlAllowlist {
      param(
          [AllowEmptyCollection()][Parameter(Mandatory)][string[]]$SqlLines,
          [int]$ExpectedTocEntryCount = 0
      )
  ...
  # Stage B2 call site (L1330-L1331):
  $decodedSqlLines = @($decAclRes.Stdout -split "\r?\n")
  $allowCheck = Test-DecodedDefaultAclSqlAllowlist -SqlLines $decodedSqlLines -ExpectedTocEntryCount $defAclTocLines.Count
  ```
- **Why Unsafe / Broken:** Although `L600` (`if ($trimmedLine -eq '' -or $trimmedLine.StartsWith('--')) { continue }`) explicitly expects empty lines, the `[Parameter(Mandatory)][string[]]$SqlLines` binding omits `[AllowEmptyString()]` (unlike `Write-EvidenceUtf8Lines` at `L127`). Every real `pg_restore --use-list=... --file=-` stdout contains blank separator lines and a trailing `\n` producing empty string `''` elements under `-split "\r?\n"`. Windows PowerShell `5.1` throws `ParameterBindingValidationException: Cannot bind argument to parameter 'SqlLines' because it is an empty string` at `L1331` before entering the function, aborting Stage B2 cleanly decoded archives (`ALW-01` in `CLS-05B.4.4` passed only because its synthetic inputs omitted `''` lines).
- **Reproduced Offline (`IND-04`):** Passing `@('-- header', '', 'SET statement_timeout = 0;', 'ALTER DEFAULT PRIVILEGES ...;')` threw `Cannot bind argument to parameter 'SqlLines' because it is an empty string`.
- **Recommended Correction:** Add `[AllowEmptyString()]` directly above `[AllowEmptyCollection()]` on `$SqlLines` at `cls05b4_2#L557` (`[AllowEmptyString()][AllowEmptyCollection()][Parameter(Mandatory)][string[]]$SqlLines`).

---

### `DEF-NEW-HIGH-03` (`HIGH`) — `ConvertFrom-CliJsonPayload` Skips `{"rows":[...]}` CLI Envelope Unwrap When Inner Payload Also Contains `rows` (`Stage A2`)
- **Exact File & Line References:**
  - [cls05b4_2_default_acl_evidence_collection_plan.md#L331-L342](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L331-L342) (`ConvertFrom-CliJsonPayload`)
  - Stage A2 caller: [cls05b4_2_default_acl_evidence_collection_plan.md#L1077-L1085](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1077-L1085)
  - Stage C `02b` caller: [cls05b4_2_default_acl_evidence_collection_plan.md#L1542-L1547](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1542-L1547)
- **Verbatim Defect Code (`cls05b4_2#L331–L334` & `L1083–L1085`):**
  ```powershell
  # ConvertFrom-CliJsonPayload (L331-L334):
  $propNames = @($parsed.PSObject.Properties.Name)
  if (($propNames -contains 'rows') -and ($RequiredProperties -notcontains 'rows')) {
      $rowsArr = @($parsed.rows)
  ...
  # Stage A Query A2 call site (L1083-L1085):
      -ExpectedWrapperKey 'cloud_a2_pg_default_acl' `
      -RequiredProperties @('capture_utc', 'total_expanded_rows', 'public_rows', 'private_rows', 'global_db_wide_rows', 'rows') `
      -SchemaKind 'A2'
  ```
- **Why Unsafe / Broken:** `ConvertFrom-CliJsonPayload` explicitly implements `{"rows":[...]}` envelope unwrapping (`L332–L342`) for Supabase CLI `db query` JSON output, but disables that unwrapping whenever `$RequiredProperties -contains 'rows'`. Both `cloud_a2_pg_default_acl` (`L1084`) and `defacl_extended_snapshot` (`L1546`) include an inner `'rows'` property inside `$RequiredProperties`. Therefore, when Supabase CLI emits `{"rows":[{"cloud_a2_pg_default_acl":{"capture_utc":...,"rows":[...]}}]}`, `L332` is skipped, `$propNames` remains `@('rows')`, `L349` wrapper extraction fails to see `'cloud_a2_pg_default_acl'`, and `L366` throws `STAGE_A2_SCHEMA_MISSING_FIELD: Required property 'capture_utc' is missing from parsed JSON payload.`
- **Reproduced Offline (`IND-02`):** Verified direct-JSON succeeds while any `{"rows":[{"cloud_a2_pg_default_acl":{...}}]}` CLI envelope throws `STAGE_A2_SCHEMA_MISSING_FIELD` under Stage A2's exact parameters (`L1083–L1085`).
- **Recommended Correction:** Determine whether `$parsed` already satisfies all `$RequiredProperties` first; unwrap `$parsed.rows` whenever `($propNames -contains 'rows')` AND `$parsed` does **not** already contain all `$RequiredProperties` (or when `($propNames -notcontains $ExpectedWrapperKey)` and `$parsed` is not already the unwrapped target object).

---

### `DEF-NEW-LOW-01` (`LOW`) — `02b_capture_defacl_extended.sql` Schema Filter Narrower Than `Query A2` and `cls05b2`
- **Exact File & Line References:** [cls05b4_2_default_acl_evidence_collection_plan.md#L967-L968](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L967-L968) (`Query A2`) vs [`L1444–L1445`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1444-L1445) (`02b_capture_defacl_extended.sql`)
- **Details:** `Query A2` captures `d.defaclnamespace = 0 OR COALESCE(n.nspname::text, '') NOT IN ('pg_catalog', 'information_schema')`. By contrast, `02b_capture_defacl_extended.sql` restricts `WHERE d.defaclnamespace = 0 OR COALESCE(n.nspname::text, '') IN ('public', 'private', 'auth', 'storage', 'extensions', 'realtime', 'vault', 'cron', 'supabase_migrations')`, omitting `graphql`/`graphql_public` (referenced in `cls05b2` checks) and any unexpected non-system schema created during `initdb`/`template0`/restore (`IND-08` confirmed).
- **Recommended Correction:** Align `02b_capture_defacl_extended.sql` (`L1444–L1445`) to `NOT IN ('pg_catalog', 'information_schema')`.

### `DEF-NEW-LOW-02` (`LOW`) — Unanchored Stage D Markdown Extractor & `Test-EvidencePackageIntegrity` Unmanifested-File / Duplicate-Line Gaps
- **Exact File & Line References:** [cls05b4_2_default_acl_evidence_collection_plan.md#L828-L860](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L828-L860) (`Test-EvidencePackageIntegrity`), [`L1608`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1608) vs [`L1712`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1712) / [`L1783`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1783)
- **Details:**
  1. `Get-MarkdownCodeBlockAfterHeading ... -HeadingPattern 'stage_d_ext_defacl_and_grantable_audit\.sql'` (`L1608`) lacks a heading anchor, so it matches `L1712` inside the Stage C+D PowerShell block rather than the Stage D heading at `L1783` (today it still extracts `L1786–L1866` solely because no `` ```sql `` fence sits between `L1712` and `L1786`).
  2. `Test-EvidencePackageIntegrity` (`L828–L860`) validates every entry recorded in `evidence_manifest.json` (`$manifest.files`) and checks `$sumMap.Count -eq (@($manifest.files).Count + 1)`, **but**:
     - Does not re-enumerate `$EvidenceDir` or `$DefAclDiagDir` (`$manifest.collection_metadata.defacl_diag_dir_leaf`) to reject rogue unmanifested files dropped post-sealing (`IND-07` verified adding `rogue_unmanifested.txt` still returns `EVIDENCE_INTEGRITY_VERIFIED`).
     - Assigns `$sumMap[$Matches[2]] = $Matches[1]` (`L834`) without checking `$sumMap.ContainsKey($Matches[2])` first, allowing silent key overwrite on duplicate paths unless count mismatches.
- **Recommended Correction:** Anchor `L1608` (`'^2\.\s+\*\*Stage D Companion'`), check `$sumMap.ContainsKey($Matches[2])` before insertion in `Test-EvidencePackageIntegrity`, and verify `$EvidenceDir` (and optional sibling `$DefAclDiagDir`) file sets + forbidden file/content regexes match `$manifest.files` `1:1`.

### `DEF-NEW-INFO-01` (`INFO`) — Minor Hardening Opportunities (Non-Blocking)
- **PG Readiness Fast-Fail (`L1624–L1631`):** `STAGE_C` readiness loop waits the full `45s` on immediate Postgres startup failure because it polls `pg_isready` without checking `docker container inspect -f '{{.State.Running}}'`.
- **`\restrict` Regex Charset Alignment (`L607` vs `cls05b2#L1306`):** `cls05b4_2#L607` permits `[A-Za-z0-9]{16,128}` whereas `cls05b2#L1306` uses `[A-Za-z0-9_-]+`; aligning to `[A-Za-z0-9_-]{16,128}` prevents false aborts if hyphen/underscore keys ever appear.
- **Retained Directory Child ACL Timing (`L1747–L1752`):** Stage C+D `finally` validates directory ACLs on `$evidDir` and `$defAclDiagDir`, while child files rely on Section 6 (`L740`, `L841`); validating all retained child files in Stage C+D too provides earlier feedback.

---

## 4. Audit Summary Across All 9 Priority Areas

| # | Priority Audit Area | Audit Verdict | Evidence, Exact Line References & Caveats |
|---|---|---|---|
| **1** | **PowerShell bootstrap & helper extraction** | **PASS** *(StrictMode & AST clean; controller isolated)* | `L1012–L1030`, `L1121–L1139`, `L1227–L1245`, `L1499–L1517`, `L1891–L1909`, `L1929–L1947` cut `cls05b2` cleanly at `^\$drillStartUtc\s*=` (`cls05b2#L1458`) before `L1475` (`Assert-BackupHashesIntact`), keeping only `FunctionDefinitionAst`, `Set-StrictMode`, and constant strings/SQL here-strings (`IND-01`: `7/7` PS blocks `0` syntax errors, `0` `RedirectionAst`, `0` side-effecting top-level calls). Minor heading-anchor fragility noted (`DEF-NEW-LOW-02`). |
| **2** | **Native command execution & CLI JSON extraction** | **DEFECT FOUND (`DEF-NEW-HIGH-03`)** | `-EncodedCommand` wrapper (`L484–L492`) cleanly disables PS `5.1` stderr-as-terminating-error (`$ErrorActionPreference = 'Continue'` inside child, separated `Stdout`/`Stderr`/`ExitCode`). However, `ConvertFrom-CliJsonPayload` (`L332`) breaks `{"rows":[...]}` CLI unwrapping whenever `-RequiredProperties` contains `'rows'` — directly breaking Stage A Query A2 (`L1084`, `IND-02`). |
| **3** | **Windows NTFS ACL handling** | **PASS** | `Set-EvidenceFileAclLocked` (`L99–L112`) uses `[System.IO.File]::SetAccessControl` cleanly avoiding `Set-Acl` `SeSecurityPrivilege` errors on repeat writes; `New-AclLockedDirectory` (`cls05b2#L307–L325`) disables inheritance and grants `FullControl` strictly to `[System.Security.Principal.WindowsIdentity]::GetCurrent().User`; `Assert-PathAclLockedToCurrentUser` (`cls05b2#L267–L305`) detects non-owner SIDs (`IND-03` verified). |
| **4** | **Archive SQL allowlist** | **DEFECT FOUND (`DEF-NEW-HIGH-02`)** | Allowlist state machine (`L560–L670`) accurately handles multi-line statements, `""`/`''` escapes, PG `17` headers, and `\restrict`/`\unrestrict`, rejecting `--` trailing comments, `/* */`, `$$`/`$tag$`, non-`restrict` psql meta-commands, stacked queries, and arbitrary DDL/DML (`12/12` adversarial rejections in `IND-04`). However, missing `[AllowEmptyString()]` at `L557` crashes parameter binding on any realistic blank line `''` from `pg_restore -split "\r?\n"` (`L1330–L1331`, `DEF-NEW-HIGH-02`). |
| **5** | **Plaintext cleanup & failure isolation** | **DEFECT FOUND (`DEF-NEW-HIGH-01`)** | Stage B2 `L1271` pre-creation of `$plainStageTmp` breaks `cls05b1 -DecryptOnly` (`L1274` vs `cls05b1#L475–L477`, `IND-05`). By contrast, `try/catch/finally` error isolation, `Clear-DrillTempFile` per-file loops (tested with locked sibling files in `IND-06`), `Remove-OwnedDrillResources`, and `$primaryError` + `$cleanupErrors` combining (`L1196–L1211`, `L1374–L1390`, `L1758–L1762`) are solid. |
| **6** | **Docker lifecycle, labels & collision detection** | **PASS** *(minor fast-fail note `DEF-NEW-INFO-01`)* | `Test-Cls05b4DockerCollisionFree` (`L518–L553`) inspects containers, volumes, and networks matching `^(?:lex_cls05b2_drill\|lex_cls05b4_)` or `lex.drill.owner IN ('cls05b2', 'cls05b4')` while ignoring unrelated stacks; `Invoke-OwnedEphemeralDockerHelper`, `New-OwnedDocker*`, and `Remove-OwnedDrillResources` enforce ownership verification before removal. |
| **7** | **Evidence manifest & tamper/secret checks** | **PASS WITH MINOR GAP (`DEF-NEW-LOW-02`)** | `Write-EvidencePackageManifest` (`L678–L809`) preserves PS `5.1` array shape even for `1` file (`L786`, `IND-07`), enforces `post44_default_acl_evidence_verified = $false` (`L776`, `L825`), blocks sensitive extensions/names (`L726`), scans content and serialized JSON (`L727`, `L790`), and writes both `evidence_manifest.json` and `EVIDENCE_SHA256SUMS.txt`. `Test-EvidencePackageIntegrity` catches size/hash tampering on manifested files but misses post-seal unmanifested files (`DEF-NEW-LOW-02`). |
| **8** | **Default ACL SQL coverage & Stage D assertions** | **PASS WITH MINOR GAP (`DEF-NEW-LOW-01`)** | `Query A2` (`L926–L998`) covers global (`0`), `public`, `private`, and all non-system schemas, cleanly separates `NULL_DEFAULT` (`-1`), `EMPTY_ACL` (`0`), and `NON_EMPTY`, includes `grantee_oid` and deterministic `ORDER BY ... is_grantable NULLS FIRST`. `D1` (`L1789–L1810`) blocks `PUBLIC`, `anon`, `authenticated`, `service_role`, unapproved creators, and `is_grantable` on global/`private`; `D3` (`L1825–L1864`) covers `relacl`, `attacl`, `proacl`, and `pg_namespace.nspacl` (`IND-08`). `02b` uses a narrower `9`-schema list (`DEF-NEW-LOW-01`). |
| **9** | **Authorization gates & fail-closed gate lock** | **PASS** | All `6` gates (`GATE-AUTH-A`..`E` at `L34–L41`) are separate; Stage C+D explicitly prompts `Read-Host` for `AUTHORIZE_STAGE_D` (`L1702–L1705`) before Stage D; zero code alters `$Post44DefaultAclEvidenceVerified = $false` in [cls05b2_isolated_restore_drill_plan.md#L2573](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2573) (`IND-08` verified). |

---

## 5. Independent Offline Synthetic Validation Results (`IND-01`–`IND-08`)

Executed read-only against the current plan and scripts using Windows PowerShell `5.1.26100.10248` (`Set-StrictMode -Version Latest`, scratch test harness `independent_verify_cls05b4_5.ps1` outside `C:\Projects\LocalExchange`):

| Check ID | Scope Tested | Outcome | Observed Result |
|---|---|---|---|
| **IND-01** | `cls05b2` pure helper boundary AST check & `cls05b4_2` all `7` PS blocks AST + `RedirectionAst` | **PASS** | `blocks=7; top_level_nondef_stmts=0; controller_isolated=true` |
| **IND-02** | Direct JSON extraction, escaping, negative rejections + **reproduction of `DEF-NEW-HIGH-03`** (`{"rows":[...]}` Stage A2 failure) | **PASS** *(Confirmed `DEF-NEW-HIGH-03`)* | `CONFIRMED_DEFECT_DEF-NEW-HIGH-03: direct_json=PASS + cli_rows_envelope_fails_L332 + neg_cases=5 PASS` |
| **IND-03** | Windows NTFS ACL lock (`New-AclLockedDirectory`, `Write-EvidenceUtf8File` repeat overwrite, injected non-owner `S-1-1-0` detection) | **PASS** | `overwrite_and_rogue_sid_verified` |
| **IND-04** | Decoded SQL allowlist grammar (`3` positive + `12` adversarial negatives) + **reproduction of `DEF-NEW-HIGH-02`** (blank-line parameter-binding crash) | **PASS** *(Confirmed `DEF-NEW-HIGH-02`)* | `CONFIRMED_DEFECT_DEF-NEW-HIGH-02: blank_line_crashes_L557; positive_no_empty=3; negative=12 PASS` |
| **IND-05** | **Cross-script reproduction of `DEF-NEW-HIGH-01`** (AST-extracted `cls05b1` `Invoke-VerifyManifestAndDecryptDirectory` vs Stage B2 `L1271` pre-creation) | **PASS** *(Confirmed `DEF-NEW-HIGH-01`)* | `CONFIRMED_DEFECT: Stage B2 L1271 New-AclLockedDirectory breaks cls05b1 -DecryptOnly L475-477` |
| **IND-06** | Cleanup isolation with locked sibling file (`FileShare.None`) & non-masking error propagation | **PASS** | `locked_sibling_and_error_isolation_verified` |
| **IND-07** | Single-file `evidence_manifest.json` PS `5.1` array shape, integrity verify + **confirmation of `DEF-NEW-LOW-02` unmanifested file gap** | **PASS** *(Confirmed `DEF-NEW-LOW-02`)* | `1_file_array_preserved_and_verified; CONFIRMED_DEF-NEW-LOW-02_unmanifested_file_ignored` |
| **IND-08** | SQL coverage (`Query A2` vs `02b` drift, Stage D `D1`/`D3`) & `$Post44DefaultAclEvidenceVerified = $false` lock check | **PASS** | `sql_coverage_and_gate_locked` |

**Harness Summary:** `TOTAL=8 PASS=8 FAIL=0` (meaning all `8` offline verification probes passed, with `IND-02`, `IND-04`, `IND-05`, and `IND-07` explicitly reproducing and confirming `DEF-NEW-HIGH-03`, `DEF-NEW-HIGH-02`, `DEF-NEW-HIGH-01`, and `DEF-NEW-LOW-02`).

---

## 6. File Integrity Hashes & Read-Only Git Status

### SHA-256 Hashes Verified (`5.1.26100.10248`)

| File | Bytes | SHA-256 Hash |
|---|---:|---|
| [cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md) | `128,530` | `B06CA0EF7909EF2E34A98E2E71CFD1ADAD92A3929195FF6DC461C380C7103E41` |
| [cls05b4_4_targeted_plan_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_4_targeted_plan_remediation_report.md) | `20,236` | `6DEE207E8639036C4C1D70E297B8FF02D08F226706B17CA4849DBBE6A693C2F3` |
| [cls05b4_3_independent_collection_plan_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_3_independent_collection_plan_review.md) | `25,099` | `9A148894201DF8CA92A442A5BA77391E5D534F3A331E536BE7A6E71544382B15` |
| [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) | `196,097` | `F91D7F0EAC0897CD67137793E387ED2AD3FFD0AAF853E8EB24DE9897AF7A70D6` |
| [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1) | `52,501` | `6CE5BCFA5DB675445656FFAC75F2AE7C7E0798434CD3D8470CE44E51B0B439CF` |
| [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) | `43,828` | `9D60036B1260FD9D376A9457861BBFC496E2F9EFAF581C849EAEECF225536FE` |

### Read-Only Git Status (`git -C 'C:\Projects\LocalExchange' status --short --untracked-files=all`)
Observed prior to writing this review artifact (`HEAD` = `98e7b43a7a789e769518ad2cc9f96d971b970c2c`, zero repository edits made during `CLS-05B.4.5`):
```text
 M docs/stage5/cls05b2_isolated_restore_drill_plan.md
 M docs/stage5/cls05b2_static_validation_tests.ps1
?? docs/stage5/cls05b3_7_independent_final_static_audit.md
?? docs/stage5/cls05b3_8_targeted_defect_remediation_report.md
?? docs/stage5/cls05b3_9_independent_remediation_review.md
?? docs/stage5/cls05b4_1_default_acl_evidence_readiness_review.md
?? docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md
?? docs/stage5/cls05b4_3_independent_collection_plan_review.md
?? docs/stage5/cls05b4_4_targeted_plan_remediation_report.md
```
*(After creating this review deliverable, `?? docs/stage5/cls05b4_5_independent_remediation_review.md` also appears untracked in `docs/stage5/`.)*

---

## 7. Explicit Runtime Limitations & Final Verdict

- **Unverified Runtime Behavior (`NOT EXECUTED`):**
  1. Live `npx --offline supabase --workdir ... --agent yes db query --remote --read-only` wire format against project `odfnltinkpjwsafvjbon`.
  2. Encrypted backup checksum verification (`T15` / `sha256sum -c`) and interactive `-DecryptOnly` against `C:\LocalExchangeBackups`.
  3. Real `postgres:17.12.0.002` `pg_restore` `17.12` header/DDL output, `02_acl_reset.sql` clean-slate transition, `pg_default_acl` post-restore parity (`C1`–`C5`), and Stage D `9.5`/`9.8`/`9.9`/`D1`–`D3` execution.
- **Required Next Gate Action:** Do **not** authorize `GATE-AUTH-A` or any later stage. Complete a targeted follow-up remediation on [cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md) resolving **`DEF-NEW-HIGH-01`**, **`DEF-NEW-HIGH-02`**, and **`DEF-NEW-HIGH-03`** (plus recommended `DEF-NEW-LOW-01` and `DEF-NEW-LOW-02`), then submit for independent re-review.

**Final Verdict:** **`NOT READY — DEFECTS FOUND`**
