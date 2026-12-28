# LocalExchange — CLS-05B.4.7: Independent Re-Review of CLS-05B.4.6 Remediation

- **Review ID:** `CLS-05B.4.7`
- **Review Date (Local / UTC):** `2026-12-28T19:50:00+05:30` / `2026-12-28T14:20:00Z`
- **Authoritative Repository:** `C:\Projects\LocalExchange` (`main` @ `98e7b43a7a789e769518ad2cc9f96d971b970c2c`)
- **Primary Plan Reviewed:** [cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md)
- **Remediation Report Reviewed:** [cls05b4_6_targeted_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_6_targeted_defect_remediation_report.md)
- **Prior Independent Review:** [cls05b4_5_independent_remediation_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_5_independent_remediation_review.md)
- **Cross-Checked Dependencies:** [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1), [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md), [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1), [cls05b2_restore_readiness_report.json](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_restore_readiness_report.json), [stage4_cls04_phase4b_post_deployment_validation.sql](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_post_deployment_validation.sql)
- **Final Verdict:** **`NOT READY — DEFECTS FOUND`**

> **Strict Read-Only & Offline Safety Attestation:** This independent review performed strictly read-only source inspection and offline Windows PowerShell `5.1.26100.10248` AST and synthetic tests (executed via scratch harnesses outside `C:\Projects\LocalExchange`). Zero files in `C:\LocalExchangeBackups` were accessed or decrypted, zero Docker/PostgreSQL/`psql`/`pg_restore`/`pg_dump` commands ran, zero Supabase CLI or Cloud queries executed, zero operational stages (`Stage A`–`Stage E`) ran, `$Post44DefaultAclEvidenceVerified` in [cls05b2_isolated_restore_drill_plan.md#L2573](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2573) remains `$false`, zero Git mutations occurred, and zero existing project files were modified. A passing or failing review is **not** authorization to execute any operational stage.

---

## 1. Review Scope & Exact File Hashes

Verified directly in `C:\Projects\LocalExchange` under Windows PowerShell `5.1.26100.10248` (`Get-FileHash -Algorithm SHA256`) prior to creating this report:

| File | Bytes | SHA-256 Hash | Parity vs `CLS-05B.4.6` |
|---|---:|---|---|
| [docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md) | `141,155` | `63804E29CBB9BF56ED392A1E22F817623EB96A83A2ED0DF1E194F27AE28770D0` | Exact match ("After `CLS-05B.4.6`") |
| [docs/stage5/cls05b4_6_targeted_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_6_targeted_defect_remediation_report.md) | `21,530` | `A1C5C0BCFFFF171A0D018127027AED10C13572F55BD285E26BD98A2E4BD83C1A` | Observed directly (not self-tabulated in `CLS-05B.4.6`) |
| [docs/stage5/cls05b4_5_independent_remediation_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_5_independent_remediation_review.md) | `28,816` | `2EB1314411FF6A7051E7E2FA20D3B9E6D8C5266131F917FD820495389F65B5C9` | Exact match |
| [docs/stage5/cls05b4_4_targeted_plan_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_4_targeted_plan_remediation_report.md) | `20,236` | `6DEE207E8639036C4C1D70E297B8FF02D08F226706B17CA4849DBBE6A693C2F3` | Exact match |
| [docs/stage5/cls05b4_3_independent_collection_plan_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_3_independent_collection_plan_review.md) | `25,099` | `9A148894201DF8CA92A442A5BA77391E5D534F3A331E536BE7A6E71544382B15` | Exact match |
| [docs/stage5/cls05b4_1_default_acl_evidence_readiness_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_1_default_acl_evidence_readiness_review.md) | `31,582` | `C161457539E042397EAE72AD33C57D78C06110D0D7B5C49A33BFBF87B6624D90` | Baseline reference |
| [docs/stage5/cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) | `196,097` | `F91D7F0EAC0897CD67137793E387ED2AD3FFD0AAF853E8EB24DE9897AF7A70D6` | Exact match (unmodified) |
| [docs/stage5/cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1) | `52,501` | `6CE5BCFA5DB675445656FFAC75F2AE7C7E0798434CD3D8470CE44E51B0B439CF` | Exact match (unmodified) |
| [docs/stage5/cls05b2_restore_readiness_report.json](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_restore_readiness_report.json) | `9,734` | `48A74E1C6B77BB47B3DA8CE7B21161C1AAA31DF9D31ACAC5CCEDB8E9054C502E` | Cross-checked (`T18`) |
| [docs/stage5/cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) | `43,828` | `9D60036B1260FD9D376A9457861BBFC496E2F9EFAF581C849EAEECF225536FE` | Exact match (unmodified) |
| [docs/stage4/stage4_cls04_phase4b_post_deployment_validation.sql](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_post_deployment_validation.sql) | `12,051` | `CD108B40AA71B224A42E33C985CE280B1A0C5E4249BE748A7E25CF19FA99A80D` | Stage D read-only dependency |

*(Note: `C:\Users\nsyam\OneDrive\Desktop\supa Localexchange` was confirmed not to contain Stage 5 artifacts in `CLS-05B.4.7A` and was not used for this review.)*

---

## 2. Finding-by-Finding Independent Verification (`CLS-05B.4.5` Defects)

| Finding ID | Severity | Verification Result | Summary & Verified Line References |
|---|---|---|---|
| **`DEF-NEW-HIGH-01`** | `HIGH` | **PASS** *(code fixed; minor prose drift `NEW-DEF-INFO-01`)* | Secured `$plainStageRoot` + non-existent child `$plainStageTmp` works cleanly with unchanged `cls05b1` overwrite refusal (`cls05b1#L475–L477`); post-decrypt tree ACL checks & `finally` wipe verified on normal, `ReadOnly`, partial-decrypt, and wrong-passphrase paths ([cls05b4_2#L31](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L31), [`L1444–L1480`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1444-L1480), [`L1540–L1588`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1540-L1588)). |
| **`DEF-NEW-HIGH-02`** | `HIGH` | **PASS** | `[AllowEmptyString()][AllowEmptyCollection()]` binds blank/trailing-newline lines cleanly under PS `5.1`; quote-aware blank-line skip preserves multi-line quoted literals while rejecting `19/19` malicious/empty/separator-only/comment-only/restrict-only vectors (`L565–L689`, `L1529–L1530`). |
| **`DEF-NEW-HIGH-03`** | `HIGH` | **PASS** | `ConvertFrom-CliJsonPayload` correctly unwraps `{"rows":[...]}` for Query A2 (`L1268–L1276`), Query A1 (`L1244–L1252`), and Stage C `02b` (`L1741–L1747`) while supporting direct wrapped/flat objects, 0/1/2+ inner `pg_default_acl` rows, PS 5.1 1-element `[...]` arrays, notice preambles, and rejecting 0-row/multi-row envelopes, malformed JSON, and `ERROR:`/`FATAL:` (`L269–L385`). |
| **`DEF-NEW-LOW-01`** | `LOW` | **PASS** | `02b_capture_defacl_extended.sql` (`L1606–L1671`) matches `Query A2` (`L1122–L1188`) 1:1 on `d.defaclnamespace = 0 OR COALESCE(n.nspname::text, '') NOT IN ('pg_catalog', 'information_schema')`, `scope_bucket` mapping, and deterministic `ORDER BY`. |
| **`DEF-NEW-LOW-02`** | `LOW` | **PASS** *(minor `INFO` hardening note `NEW-DEF-INFO-02`)* | Anchored Stage D extractor (`L1807` -> `L1983`) extracts `L1987–L2066`; `Write-EvidencePackageManifest` (`L761–L891`) and `Test-EvidencePackageIntegrity` (`L893–L1053`) reject unmanifested files/subdirs, duplicate manifest/checksum paths, traversal, UNC, ADS, outside paths, and post-seal tampering, preserving PS `5.1` 1-file JSON array shape. |
| **`DEF-NEW-INFO-01`** | `INFO` | **PASS** *(minor Stage B1 `finally` note `NEW-DEF-INFO-02`)* | `Test-DrillContainerRunning` (`L743–L759`, `L1824`) fast-fails on container exit/inspect errors; `\restrict`/`\unrestrict` (`L617`) enforces `16..128` `[A-Za-z0-9_-]` bounds; `Assert-DirectoryTreeAclLocked` (`L694–L716`) enforces child file & subdir ACLs; cleanup failure isolation wipes unlocked siblings and preserves `$primaryError` + `$cleanupErrors`. |

### Detailed Verification Notes Per Area

1. **`DEF-NEW-HIGH-01` — B2 Decryption Directory & Cleanup (`PASS`):**
   - `cls05b1_capture_post44_backup.ps1` (`9D60036B...`) remains completely unmodified: `Invoke-VerifyManifestAndDecryptDirectory` (`L475–L477`) still throws `"Refusing to overwrite existing decrypt output directory: $OutputDir"` if `-DecryptOutputDir` pre-exists, creates `$OutputDir` via `New-LockedDirectory` (`L527`, `L138–L143`), verifies HMAC before creating plaintext (`Invoke-AuthenticatedDecrypt` `L389–L427`), and cleans partial `$writtenFiles` + `$OutputDir` on failure (`L552–L560`).
   - `cls05b4_2` (`L1444–L1445`, `L1461–L1480`) creates & ACL-locks `$plainStageRoot` (`%TEMP%\lex_cls05b4_stageb_root_<stamp>`) inside `try`, verifies `-not (Test-Path -LiteralPath $plainStageTmp)`, passes non-existent `$plainStageTmp` (`$plainStageRoot\decrypted`) to `cls05b1 -DecryptOnly`, re-locks child files (`Set-EvidenceFileAclLocked` `L1477`), verifies `Assert-DirectoryTreeAclLocked` across `$plainStageRoot` (`L1479`) and `$plainStageTmp -DisallowSubdirectories` (`L1480`), and cleans `$plainStageRoot` recursively in `finally` (`L1546–L1568`).
   - Stage C+D (`L1723`, `L1764–L1770`) does not pre-create `$drillTmp`, so it remains compatible with `cls05b1 -DecryptOnly`.

2. **`DEF-NEW-HIGH-02` — SQL Allowlist (`PASS`):**
   - `Test-DecodedDefaultAclSqlAllowlist` (`L565–L689`) binds `[AllowEmptyString()][AllowEmptyCollection()][Parameter(Mandatory)][string[]]$SqlLines` (`L567`), matching `L1529` (`@($decAclRes.Stdout -split "\r?\n")`).
   - `L609–L622` skips empty/whitespace/`--` lines and validates `\restrict` / `\unrestrict` only when `-not $inSingle -and -not $inDouble`. `L680–L682` throws `STAGE_B2_SAFETY_ABORT` whenever `$headerCount -eq 0 -and $acceptedDefAcl.Count -eq 0`, preventing empty arrays, `@('')`, scalar `''`, blank separators, comment-only lines, or `\restrict`-only lines from passing even at `-ExpectedTocEntryCount 0`.

3. **`DEF-NEW-HIGH-03` — CLI JSON Envelope (`PASS`):**
   - `ConvertFrom-CliJsonPayload` (`L332–L352`) computes `$hasDirectRequired` and `$hasOuterWrapperKey` before unwrapping `$parsed.rows`, and enforces non-null, non-string `IEnumerable` before `@($parsed.rows)` (`L340–L342`).
   - Under PS `5.1.26100.10248`, `[]`, `[{"a":1}]`, and `[{"a":1},{"b":2}]` yielded `System.Object[][0]`, `[1]`, `[2]` inside expression evaluation; `L309–L320` handles both `[System.Array]` and unwrapped scalar `[pscustomobject]` paths cleanly.

4. **`DEF-NEW-LOW-01` — Schema Coverage (`PASS`):**
   - Both `Query A2` (`L1158–L1159`) and `02b_capture_defacl_extended.sql` (`L1643–L1644`) use `WHERE d.defaclnamespace = 0 OR COALESCE(n.nspname::text, '') NOT IN ('pg_catalog', 'information_schema')` and identical `scope_bucket` (`GLOBAL_DB_WIDE`, `PRIMARY_PUBLIC`, `PRIVATE_SCHEMA`, `OTHER_SCHEMA`), `acl_state`, `grantee_oid`, and `ORDER BY` clauses.

5. **`DEF-NEW-LOW-02` — Evidence Manifest Integrity (`PASS`):**
   - `L1807` (`^2\.\s+\*\*Stage D Companion\b.*stage_d_ext_defacl_and_grantable_audit\.sql`) extracts exact lines `L1987–L2066` under heading `L1983`.
   - `Test-EvidencePackageIntegrity` (`L893–L1053`) verifies `$EvidenceDir` and `$DefAclDiagDir` tree ACLs without subdirectories, validates `collection_metadata.defacl_diag_dir_leaf`, rejects duplicate `EVIDENCE_SHA256SUMS.txt` paths (`L961–L963`), duplicate manifest paths / `scope/name` pairs (`L991–L996`), traversal/UNC/outside-root/bad-name entries (`L957–L959`, `L984–L1015`), and unmanifested disk files (`L1030–L1043`).

6. **`DEF-NEW-INFO-01` — Hardening (`PASS`):**
   - `Test-DrillContainerRunning` (`L743–L759`), `\restrict`/`\unrestrict` charset/length `16..128` (`L617`), `Assert-DirectoryTreeAclLocked` recursive child checks (`L694–L716`), and per-operation `try/catch` isolation inside `finally` (`L1540–L1587`, `L1928–L1962`) all behaved as designed in offline synthetic testing.

---

## 3. Newly Discovered Findings (`CLS-05B.4.7`)

### `NEW-DEF-HIGH-01` (`HIGH`) — Stage B1 Deterministically Aborts on `cls05b2_static_validation_tests.ps1` `T18` Scan (`02b_capture_defacl` Collision)
- **Exact File & Line References:**
  - [cls05b4_2_default_acl_evidence_collection_plan.md#L1356-L1366](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1356-L1366) (Stage B1 invokes `cls05b2_static_validation_tests.ps1` and aborts on non-zero exit code or any `[FAIL]` line)
  - [cls05b4_2_default_acl_evidence_collection_plan.md#L1602-L1603](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1602-L1603), [`L1678–L1682`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1678-L1682), [`L1736`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1736), [`L1806`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1806) (names the extended snapshot script `02b_capture_defacl_extended.sql`)
  - [cls05b4_2_default_acl_evidence_collection_plan.md#L2183](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L2183) (`ACC-02` requires `T15 + 26/26 PASS`)
  - Cross-script collision: [cls05b2_static_validation_tests.ps1#L529-L534](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1#L529-L534) (`T18`), [`L792-L796`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1#L792-L796) (`exit 1`)
- **Verbatim Defect Interaction:**
  ```powershell
  # cls05b2_static_validation_tests.ps1 (L529-L534):
  Add-TestResult -Id 'T18' -Name 'Stage 5 docs & JSON consistency: zero stale hashes/filenames/readiness states' {
      $scanFiles = @(Get-ChildItem -LiteralPath $Stage5Dir -File | Where-Object { $_.Name -ne 'cls05b2_static_validation_tests.ps1' })
      $staleHits = @($scanFiles | Select-String -Pattern '1F132422CC9F967B8FA3122EF0E65257C543B2671D7E3C4|02b_capture_defacl|02c_')
      if ($staleHits.Count -gt 0) {
          throw "Found stale Stage 5 reference(s): $($staleHits[0].Filename):$($staleHits[0].LineNumber)"
      }
  ```
  ```powershell
  # cls05b4_2 Stage B1 (L1356-L1366):
  $t15Res = Invoke-NativeChecked -ExePath $ctx.PsExe -ArgList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ctx.StaticTestPath)
  ...
  if ($t15Res.ExitCode -ne 0) {
      throw "STAGE_B1_TESTS_OR_T15_FAILED (exit $($t15Res.ExitCode)): $(Format-SafeErrorExcerpt $t15Res.Stderr)"
  }
  if ($t15Res.Stdout -notmatch '(?m)^\[PASS\]\s+T15\b' -or $t15Res.Stdout -match '(?m)^\[FAIL\]') {
      throw 'STAGE_B1_T15_NOT_VERIFIED: Static suite did not report PASS for T15 or emitted FAIL.'
  }
  ```
- **Why Broken / Reproduced Offline (`XSCRIPT-01`):** `T18` scans **all** files in `C:\Projects\LocalExchange\docs\stage5\` (`$Stage5Dir`) except `cls05b2_static_validation_tests.ps1` for the unanchored substring `02b_capture_defacl`. Reproducing `T18`'s exact `Select-String` scan offline (without accessing backups) detected **`22` matching lines across `5` files** in `docs/stage5/` (`cls05b4_2_default_acl_evidence_collection_plan.md` x9 starting at `L1602`, `cls05b4_3_independent_collection_plan_review.md` x4 at `L27`, `cls05b4_4_targeted_plan_remediation_report.md` x2 at `L40`, `cls05b4_5_independent_remediation_review.md` x5 at `L30`, and `cls05b4_6_targeted_defect_remediation_report.md` x2 at `L42`, plus citations in this review). Therefore, running Stage B1 (`L1356`) will deterministically fail `T18`, exit `1`, and abort Stage B1 (`STAGE_B1_TESTS_OR_T15_FAILED (exit 1)`).
- **Recommended Correction:**
  1. In a separate authorized update to [cls05b2_static_validation_tests.ps1#L530-L531](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1#L530-L531), replace `02b_capture_defacl` with the exact stale filename `\b02b_capture_defacl\.sql\b` (and/or scope `cls05b2`-specific stale-doc checks to `cls05b2*` files, since `cls05b4_*` historical review/remediation reports in `docs/stage5/` legitimately cite `02b_capture_defacl_extended.sql`), and consider renaming `cls05b4_2`'s extended snapshot SQL file (e.g., `02d_defacl_extended_snapshot.sql`) so no active filename shares a prefix with legacy `02b_capture_defacl.sql`.
  2. Re-verify `cls05b2_static_validation_tests.ps1` `26/26 PASS` (offline excluding `T15` or via authorized `GATE-AUTH-B1` run) before Stage B1 execution.

---

### `NEW-DEF-INFO-01` (`INFO`) — Stale Stage B2 Staging Directory Prose at `cls05b4_2#L1295`
- **Exact File & Line Reference:** [cls05b4_2_default_acl_evidence_collection_plan.md#L1295](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1295) vs [`L31`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L31), [`L1444–L1445`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1444-L1445), [`L1588`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1588), [`L2191`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L2191).
- **Details:** `L1295` prose still states `$plainStageTmp = %TEMP%\lex_cls05b4_stageb_plain_<stamp>\ (ACL-locked via New-AclLockedDirectory...)`, reflecting the pre-remediation `CLS-05B.4.4` path rather than `$plainStageRoot\decrypted` (`%TEMP%\lex_cls05b4_stageb_root_<stamp>\decrypted`). Non-blocking (Stage B2 code uses `$plainStageRoot\decrypted`), but should be updated for operator clarity.

---

### `NEW-DEF-INFO-02` (`INFO`) — Minor Hardening & Remediation-Report Accuracy Notes
1. **Stage B1 `finally` ACL check ([cls05b4_2#L1392](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1392)):** Checks `Assert-PathAclLockedToCurrentUser -PathToCheck $evidDir -ExpectDirectory` (directory-only) rather than `Assert-DirectoryTreeAclLocked -DirPath $evidDir -DisallowSubdirectories` used in Stage B2 (`L1577`) and Stage C+D (`L1949`). (Every Stage B1 file is locked on creation via `Write-EvidenceUtf8File` and re-verified in Section 6.)
2. **ADS & Forward-Slash UNC Guards in `Test-EvidencePackageIntegrity` ([cls05b4_2#L957, L987](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L957)):** Mid-path alternate data streams (`C:\...\file.json:ads` in `mf.full_path` or `EVIDENCE_SHA256SUMS.txt`) fail closed in PS `5.1` via .NET Framework `Path.GetFullPath` throwing `System.NotSupportedException: The given path's format is not supported` rather than a `VERIFY_*`-prefixed guard (`(?<!^[A-Za-z]):`), and `^\\\\` omits `^//` (though `GetFullPath` + canonical equality / `sumMap` count check still reject `//evil/share/...`).
3. **Markdown Indented `Set-StrictMode` ([cls05b4_2#L2082, L2123](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L2082)):** Blocks `#6` and `#7` have 3-space indentation inside Markdown numbered lists (`valid PS 5.1 AST`, 0 errors).
4. **`CLS-05B.4.6` Report Line-Number Drift ([cls05b4_6_targeted_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_6_targeted_defect_remediation_report.md)):** Multiple cited lines in `CLS-05B.4.6` lag actual `cls05b4_2` (`63804E29...`) lines by `4–5` lines (verified by `XSCRIPT-02`):
   - `cls05b4_6#L20`: `L1439–L1475`, `L1541–L1589`, `L2070`, `L2162`, `L2186` -> actual `L1444–L1480`, `L1540–L1588`, `L2075`, `L2167`, `L2191`
   - `cls05b4_6#L28`: `L1524–L1525` -> actual `L1529–L1530`
   - `cls05b4_6#L44`: `L1598`, `L1610–L1620` -> actual `L1603`, `L1615–L1625`
   - `cls05b4_6#L50–L51`: `L1802`, `L1978`, `L2146–L2148` -> actual `L1807`, `L1983`, `L2151–L2153`
   - `cls05b4_6#L62`: `L1818–L1826` -> actual `L1823–L1831`
   - `cls05b4_6#L64`: `L1942–L1947` -> actual `L1947–L1952`

---

## 4. Windows PowerShell `5.1` AST & Static Verification Results

Executed under Windows PowerShell `5.1.26100.10248` (`Set-StrictMode -Version Latest`) via `[System.Management.Automation.Language.Parser]::ParseInput(...)`:

| Target | Line Ranges / Scope | AST Errors | PS7+ Tokens (`??`, `??=`, `&&`, `\|\|`, Ternary, Chain) | `RedirectionAst` | Non-ASCII Bytes | Notes |
|---|---|---:|---:|---:|---:|---|
| [cls05b4_2](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md) `BLK#1` (`1.4` helpers) | `L49–L1054` | `0` | `0` | `0` | `0` | Only `Set-StrictMode`, `AssignmentStatementAst`, `FunctionDefinitionAst` |
| `cls05b4_2` `BLK#2` (Stage A) | `L1194–L1278` | `0` | `0` | `0` | `0` | `Set-StrictMode` active; 0 unresolved cmds |
| `cls05b4_2` `BLK#3` (Stage B1) | `L1303–L1403` | `0` | `0` | `0` | `0` | `Set-StrictMode` active; 0 unresolved cmds |
| `cls05b4_2` `BLK#4` (Stage B2) | `L1409–L1588` | `0` | `0` | `0` | `0` | `Set-StrictMode` active; 0 unresolved cmds |
| `cls05b4_2` `BLK#5` (Stage C+D) | `L1689–L1962` | `0` | `0` | `0` | `0` | `Set-StrictMode` active; 0 unresolved cmds |
| `cls05b4_2` `BLK#6` (Sec 6 Seal) | `L2082–L2118` | `0` | `0` | `0` | `0` | `Set-StrictMode` active (3-space indented) |
| `cls05b4_2` `BLK#7` (Sec 6 Verify) | `L2123–L2156` | `0` | `0` | `0` | `0` | `Set-StrictMode` active (3-space indented) |
| [cls05b2](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) helper prefix | `L220–L1457` (cut before `$drillStartUtc`) | `0` | `0` | `0` | `0` | `$Post44DefaultAclEvidenceVerified = $false` at `L2573` |
| [cls05b1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) | `L1–L1001` | `0` | `0` | `0` | `0` | Unmodified (`9D60036B...`) |

---

## 5. Independent Offline Synthetic Test Evidence (`11 / 11` Harness + Supplementary Probes)

Executed offline under Windows PowerShell `5.1.26100.10248` via temporary scratch harnesses outside `C:\Projects\LocalExchange` (`verify_cls05b4_7.ps1` and `verify_cls05b4_7_extra.ps1`):

| Check ID | Area Covered | Result | Observed Evidence |
|---|---|---|---|
| **AST-01** | PS `5.1` AST, StrictMode, PS7 tokens, `RedirectionAst`, non-ASCII, pure `BLK#1` isolation (`7/7` blocks) | **PASS** | `blocks=7; errs=0; ps7=0; redir=0; nonAscii=0` |
| **AST-02** | `cls05b2` prefix & `cls05b1` AST, `$Post44DefaultAclEvidenceVerified = $false` lock (`L2573`), `45` helper cmds resolved (`0` unresolved) | **PASS** | `cls05b2_prefix_errs=0; cls05b1_errs=0; gate_L2573_locked_false=true; unresolved_cmds=0` |
| **AST-03** | All `4` `Get-MarkdownCodeBlockAfterHeading` extractors (`Query A1`, `Query A2`, `02b`, `Stage D` heading `L1983`) | **PASS** | `all_4_markdown_sql_extractors_verified` |
| **HIGH01-01** | **`DEF-NEW-HIGH-01`:** Extracted real `cls05b1` decrypt AST (`Invoke-VerifyManifestAndDecryptDirectory` + `New-LockedDirectory`); confirmed pre-existing dir refusal, secured parent + non-existent child success + tree ACL checks, `ReadOnly` wipe, partial 2nd-artifact hash failure rollback, and wrong-passphrase HMAC abort + `finally` cleanup | **PASS** | `preexist_refused=true; secured_parent_nonexistent_child=PASS; readonly_cleanup=PASS; partial_decrypt_rollback=PASS; wrong_passphrase_rollback=PASS` |
| **HIGH02-01** | **`DEF-NEW-HIGH-02` + `INFO`:** `3` positive suites (blank lines, CRLF/LF trailing `\n` split, multiline quoted identifier across blank line, `_`/`-` `\restrict`) + `19` negative rejections (`@()`, `@('')`, whitespace-only, comment+blank, `\restrict`-only, headers-only w/ `TOC=1`, `GRANT`/`DROP`/`SELECT`/`\!`/`\connect`/`/* */`/`$$`/trailing `--`/unclosed quote/short `\restrict`) + supplementary scalar `''` rejection | **PASS** | `pos=3 PASS; neg=19/19 rejected with STAGE_B2_SAFETY_ABORT; SCALAR_EMPTY_STR_REJECTED=True` |
| **HIGH03-01** | **`DEF-NEW-HIGH-03`:** `9` positive formats (`{"rows":[{...}]}` with `0`/`1`/`2` inner rows, wrapped/flat direct JSON, PS `5.1` 1-element `[...]`, notice w/ `{` & `[info]`, `02b` snapshot) + raw PS `5.1` `ConvertFrom-Json` array observation (`Object[][0]`, `[1]`, `[2]`) + `15` negative rejections (`{"rows":[]}`, multi-row envelope, `rows:null/string/obj`, `[null]`, `[[...]]`, `[]`, `[{},{}]`, malformed JSON, `ERROR:`, `FATAL:`, trailing `ERROR:`, 2 JSONs, empty) + supplementary `A1` & `02b` 3-format checks | **PASS** | `pos=9 PASS; neg=15/15 PASS; A1_ALL_3_FORMATS=PASS; 02B_0_AND_1_ROW_ALL_3_FORMATS=PASS` |
| **LOW01-01** | **`DEF-NEW-LOW-01`:** Verified extracted `Query A2` and `02b` SQL share `NOT IN ('pg_catalog', 'information_schema')`, `0` narrow `IN (...)` allowlists, identical `scope_bucket`, and identical `ORDER BY` | **PASS** | `QueryA2_and_02b_schema_filter_buckets_orderby_identical` |
| **LOW02-01** | **`DEF-NEW-LOW-02`:** `2`-file & `1`-file (PS `5.1` array) round-trip seal/verify + `19` negative checks (`2` unmanifested files, `2` unexpected subdirs, duplicate manifest path, duplicate `.\` sum path, `7` manifest path attacks incl. `..\`, `\\evil`, `//evil`, `:ads`, outside root; `5` sum path attacks; `1` post-seal byte tamper) | **PASS** | `roundtrip_2_and_1_file_PASS; neg_unmanifested_2+subdirs_2+dups_2+paths_7+sums_5+tamper_1 PASS` |
| **INFO01-01** | **`DEF-NEW-INFO-01`:** Mock `DockerRunner` `Test-DrillContainerRunning` fast-fail (`true\|running\|0`, `false\|exited\|137`, inspect error), `\restrict` length bounds (`15`/`16`/`128`/`129`), `Assert-DirectoryTreeAclLocked` rogue `S-1-1-0` detection on child file and child subdir, and cleanup failure isolation (Docker failure + locked `FileShare.None` file still wipes siblings) | **PASS** | `fast_fail=PASS; restrict_16_128=PASS; tree_acl_child_file_and_dir=PASS; cleanup_isolation_errors=2` |
| **XSCRIPT-01** | **New Defect Probe (`T18`):** Reproduced `cls05b2_static_validation_tests.ps1` `T18` regex scan against `docs/stage5/*` (excluding `cls05b2_static_validation_tests.ps1`) + verified `cls05b2_restore_readiness_report.json` flags | **PASS** *(Confirmed `NEW-DEF-HIGH-01`)* | `T18_stale_hits=22 [cls05b4_2(9@L1602), cls05b4_3(4@L27), cls05b4_4(2@L40), cls05b4_5(5@L30), cls05b4_6(2@L42)]; readiness_json_ok=True` |
| **XSCRIPT-02** | Cross-checked exact line numbers in `cls05b4_2` vs `cls05b4_6` citations | **PASS** | Confirmed `L1295` stale prose + exact `L1444`, `L1807`, `L1983`, `L2153` offsets |

---

## 6. Explicit Static vs Runtime Verification Boundary

- **Verified by Static Inspection & Offline Synthetic Tests:**
  - Windows PowerShell `5.1.26100.10248` AST syntax, StrictMode, command resolution, and absence of PS7+ syntax / `RedirectionAst`.
  - All six remediations (`DEF-NEW-HIGH-01`..`03`, `DEF-NEW-LOW-01`..`02`, `DEF-NEW-INFO-01`) under synthetic archives, mock JSON/Docker payloads, and real Windows NTFS ACLs.
  - Cross-script discovery of **`NEW-DEF-HIGH-01`** (`T18` collision aborting Stage B1).
- **NOT Verified at Runtime (`NOT EXECUTED`):**
  1. Live `npx --offline supabase --workdir C:\Projects\LocalExchange --agent yes db query --remote --read-only` against Supabase Cloud (`odfnltinkpjwsafvjbon`).
  2. Live `T15` / `sha256sum -c` / `-DecryptOnly` against `C:\LocalExchangeBackups`.
  3. Live `postgres:17.12.0.002` `pg_restore` `17.12` header/DDL output, `02_acl_reset.sql` transition, `pg_default_acl` (`C1`–`C5`), and Stage D (`03_assert_invariants.sql`, `stage4_cls04_phase4b_post_deployment_validation.sql`, `stage_d_ext_defacl_and_grantable_audit.sql`).

---

## 7. Read-Only Git Status (`C:\Projects\LocalExchange`)

Observed immediately prior to writing this report (`HEAD` = `98e7b43a7a789e769518ad2cc9f96d971b970c2c`, zero Git mutations, `cls05b2` and `cls05b1` unchanged):
```text
## main...origin/main
 M docs/stage5/cls05b2_isolated_restore_drill_plan.md
 M docs/stage5/cls05b2_static_validation_tests.ps1
?? docs/stage5/cls05b3_7_independent_final_static_audit.md
?? docs/stage5/cls05b3_8_targeted_defect_remediation_report.md
?? docs/stage5/cls05b3_9_independent_remediation_review.md
?? docs/stage5/cls05b4_1_default_acl_evidence_readiness_review.md
?? docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md
?? docs/stage5/cls05b4_3_independent_collection_plan_review.md
?? docs/stage5/cls05b4_4_targeted_plan_remediation_report.md
?? docs/stage5/cls05b4_5_independent_remediation_review.md
?? docs/stage5/cls05b4_6_targeted_defect_remediation_report.md
```
*(After writing this deliverable, `?? docs/stage5/cls05b4_7_independent_remediation_review.md` also appears untracked in `docs/stage5/`.)*

---

## 8. Final Verdict

While `CLS-05B.4.6` successfully remediated all six findings from `CLS-05B.4.5` (`DEF-NEW-HIGH-01`..`03`, `DEF-NEW-LOW-01`..`02`, `DEF-NEW-INFO-01`), independent cross-script verification uncovered **`NEW-DEF-HIGH-01` (`HIGH`)**, which causes **Stage B1** to fail deterministically on `cls05b2_static_validation_tests.ps1` `T18` (`22` hits on `02b_capture_defacl` inside `docs/stage5/`). Do **not** authorize `GATE-AUTH-A` or any subsequent operational stage until `NEW-DEF-HIGH-01` is resolved and re-verified (`$Post44DefaultAclEvidenceVerified` remains `$false`).

**Final Verdict:** **`NOT READY — DEFECTS FOUND`**
