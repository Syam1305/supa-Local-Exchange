# LocalExchange — CLS-05B.4.4: Targeted Default ACL Collection Plan Remediation Report

- **Remediation ID:** `CLS-05B.4.4`
- **Date (Local / UTC):** `2026-12-27T21:58:00+05:30` / `2026-12-27T16:28:00Z`
- **Repository:** `C:\Projects\LocalExchange` (`main` @ `98e7b43a7a789e769518ad2cc9f96d971b970c2c`)
- **Basis Independent Review:** [cls05b4_3_independent_collection_plan_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_3_independent_collection_plan_review.md)
- **Remediated File:** [cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md)
- **Preserved Unmodified Target Plan:** [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) (`$Post44DefaultAclEvidenceVerified = $false` unchanged)
- **Final Verdict:** **`READY FOR INDEPENDENT RE-REVIEW`**

> **Strict Safety & Non-Execution Confirmation:** Strictly offline documentation editing and static PowerShell/SQL validation only. Zero backups in `C:\LocalExchangeBackups` were accessed or decrypted, zero Docker or PostgreSQL commands ran, zero Supabase CLI or Cloud queries ran, zero migrations or database changes ran, [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) was not modified, `$Post44DefaultAclEvidenceVerified` remains `$false`, and zero Git mutations occurred. This remediation does **not** authorize Stage A or any subsequent operational stage.

---

## 1. Finding-by-Finding Remediation Summary & Exact Line References

### 1.1 `PLN42-HIGH-01` (`HIGH`) — Execution Reliability, StrictMode & Stream Separation

| Defect Component | Remediation Implemented in `cls05b4_2_default_acl_evidence_collection_plan.md` | Exact Line References |
|---|---|---|
| **Shared helper module & standalone bootstrap** | Added **Section 1.4 Shared Collection Bootstrap & Validation Helpers** defining pure PS `5.1` helpers (`Get-MarkdownCodeBlockAfterHeading`, `Get-Cls05b2EmbeddedHereString`, `Set-EvidenceFileAclLocked`, `Write-EvidenceUtf8File`, `Write-EvidenceUtf8Lines`, `Initialize-StageEvidenceContext`, `Find-BalancedJsonSlice`, `ConvertFrom-CliJsonPayload`, `Test-CloudA1BaselineSchema`, `Test-DefAclSnapshotSchema`, `Invoke-SupabaseReadOnlyJsonQuery`, `Test-Cls05b4DockerCollisionFree`, `Test-DecodedDefaultAclSqlAllowlist`, `Write-EvidencePackageManifest`, `Test-EvidencePackageIntegrity`). Every standalone operational block (Stages A, B1, B2, C+D, Section 6 Seal & Verify) self-bootstraps the `cls05b2` pure helper prefix (`< $drillStartUtc`) and Section 1.4 helpers without running the `cls05b2` drill controller. | [`L43–L864`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L43-L864), [`L1002–L1030`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1002-L1030), [`L1111–L1139`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1111-L1139), [`L1217–L1245`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1217-L1245), [`L1489–L1518`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1489-L1518), [`L1881–L1910`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1881-L1910), [`L1922–L1947`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1922-L1947) |
| **Undefined variables & unvalidated paths** | Resolved `$ownedStageB`, `$dockerRunner`, `$evidDir`, `$stamp`, `$a1Sql`, and `$a2Sql`. Added `Initialize-StageEvidenceContext` validating `$RepoRoot`, `$env:TEMP`, `>= 2 GB` free disk space, creating/ACL-verifying `$evidDir` safely (`Test-Path Variable:evidDir` under `Set-StrictMode -Version Latest`), resolving `$PsExe`/`$DockerExe` and closure-bound `$DockerRunner` (`.GetNewClosure()`), and generating `$a1Sql`/`$a2Sql` on disk via `Get-MarkdownCodeBlockAfterHeading` + `Write-EvidenceUtf8File` before Stage A execution. | [`L133–L216`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L133-L216), [`L1032–L1050`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1032-L1050), [`L1141–L1159`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1141-L1159), [`L1247–L1261`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1247-L1261) |
| **PS `5.1` `2>&1` + `Stop` trap & stderr separation** | Removed all `2>&1` stream merges. Stage A delegates to `Invoke-SupabaseReadOnlyJsonQuery` via `powershell.exe -NoProfile -NonInteractive -EncodedCommand` (`$ErrorActionPreference = 'Continue'` inside child, UTF-8 console encoding) executed through `Invoke-NativeChecked`, writing redacted stderr cleanly to `stage_a1_stderr.log`/`stage_a2_stderr.log` while failing on `ExitCode -ne 0`. Stage B1 runs `cls05b2_static_validation_tests.ps1` and Linux `sha256sum` via `Invoke-NativeChecked` / `Invoke-OwnedEphemeralDockerHelper` with separate `.log` and `.stderr.log` files. | [`L464–L516`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L464-L516), [`L1053–L1086`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1053-L1086), [`L1164–L1189`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1164-L1189) |
| **CLI JSON parsing, unwrapping & schema validation** | Added `Find-BalancedJsonSlice` + `ConvertFrom-CliJsonPayload` (handles CLI preamble notices cleanly, rejects SQL `ERROR:`/`FATAL:`, rejects empty/multi/truncated JSON, unwraps PS `5.1` `[...]` arrays and `{ "rows": [...] }` / wrapper-column JSON payloads cleanly), plus `Test-CloudA1BaselineSchema` and `Test-DefAclSnapshotSchema` validating required fields/types/nullability **before** writing canonical UTF-8 BOM-free JSON evidence (`Write-EvidenceUtf8File`). | [`L218–L462`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L218-L462), [`L99–L131`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L99-L131) |
| **Idempotent Windows NTFS ACL writes** | Added `Set-EvidenceFileAclLocked` (`[System.IO.File]::SetAccessControl` + `Assert-PathAclLockedToCurrentUser`) so overwriting an existing ACL-locked evidence file in Windows PowerShell `5.1` never raises `SeSecurityPrivilege`. | [`L99–L131`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L99-L131) |

### 1.2 `PLN42-MED-01` (`MEDIUM`) — Plaintext Cleanup, Strict SQL Allowlist, Docker Collisions & `evidence_manifest.json`

| Defect Component | Remediation Implemented in `cls05b4_2_default_acl_evidence_collection_plan.md` | Exact Line References |
|---|---|---|
| **Executable `try/catch/finally` cleanup in Stage B1 & B2** | Wrapped both Stage B1 and Stage B2 in `try { ... } catch { ... } finally { ... }`: `finally` runs `Remove-OwnedDrillResources`, recursively clears every file inside `$plainStageTmp` via `Clear-DrillTempFile`, removes `$plainStageTmp`, checks `-not (Test-Path $plainStageTmp)`, re-verifies `Assert-BackupHashesIntact`, checks `$evidDir` ACLs, and preserves both primary errors and cleanup errors without masking. | [`L1161–L1211`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1161-L1211), [`L1263–L1389`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1263-L1389) |
| **Strict decoded `ALTER DEFAULT PRIVILEGES` allowlist** | Replaced narrow `(COPY\|INSERT)` regex with `Test-DecodedDefaultAclSqlAllowlist`: rejects control chars, block comments `/* */`, dollar-quoted `$$`/`$tag$`, non-`\restrict`/`\unrestrict` psql meta-commands, stacked multi-statements, and any SQL outside the explicit `pg_restore` header allowlist + strict `ALTER DEFAULT PRIVILEGES` DDL grammar. | [`L555–L676`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L555-L676), [`L1330–L1336`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1330-L1336) |
| **`lex_cls05b4_*` & owner-label collision checks** | Added `Test-Cls05b4DockerCollisionFree` checking all containers, volumes, and networks against `^(?:lex_cls05b2_drill\|lex_cls05b4_)` and `lex.drill.owner IN ('cls05b2', 'cls05b4')` while ignoring unrelated containers/volumes/networks; wired into Stage B1, Stage B2, and Stage C+D preflights plus Precondition #3. | [`L26`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L26), [`L518–L553`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L518-L553), [`L1162`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1162), [`L1268`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1268), [`L1557`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1557) |
| **`evidence_manifest.json` + verification & secret scan** | Implemented `Write-EvidencePackageManifest` and `Test-EvidencePackageIntegrity`: rejects secret filenames/extensions, scans evidence files in-memory to block leaked passwords/JWTs/URIs/`COPY`/`CREATE ROLE`, asserts serialized `evidence_manifest.json` contains strictly file metadata (`name`, `scope`, `full_path`, `bytes`, `sha256`, `last_write_utc`, `stage`) + `collection_metadata` + `post44_default_acl_evidence_verified = $false` (zero passwords, tokens, or SQL payloads), and hash-seals `evidence_manifest.json` + all evidence files in `EVIDENCE_SHA256SUMS.txt`. | [`L678–L862`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L678-L862), [`L1873–L1958`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1873-L1958), [`L1990`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1990) |

### 1.3 `PLN42-LOW-01` (`LOW`) — Evidence Completeness, Deterministic Ordering & Extended Stage C/D Coverage

| Defect Component | Remediation Implemented in `cls05b4_2_default_acl_evidence_collection_plan.md` | Exact Line References |
|---|---|---|
| **Stage C/D executable orchestrator wrapper** | Added turnkey **Exact Stage C & Stage D Orchestrator Wrapper** (`GATE-AUTH-C` -> `C1`–`C5` -> interactive `AUTHORIZE_STAGE_D` gate for `GATE-AUTH-D` -> `stage4_cls04_phase4b_post_deployment_validation.sql`, `03_assert_invariants.sql`, `stage_d_ext_defacl_and_grantable_audit.sql` on `$DrillDb` & `$TestDb` -> unconditional `finally` teardown & plaintext wipe), staging `02b_capture_defacl_extended.sql` and `stage_d_ext_defacl_and_grantable_audit.sql` automatically with `ON_ERROR_STOP=1` and separated stdout/stderr logs. | [`L1485–L1763`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1485-L1763) |
| **`grantee_oid` & `is_grantable` deterministic ordering** | Added `scope_bucket`, `grantee_oid`, and symmetric `ORDER BY namespace_oid, schema_name, creator_role, objtype, grantee_oid NULLS FIRST, grantee_role, privilege_type, is_grantable NULLS FIRST` to both `Query A2` and `02b_capture_defacl_extended.sql`. | [`L940–L993`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L940-L993), [`L1417–L1468`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1417-L1468) |
| **Strict global/`private` grantee & `service_role` check (`D1`)** | Hardened `D1` in `stage_d_ext_defacl_and_grantable_audit.sql` to reject any non-owner grantee in `defaclnamespace = 0` or `n.nspname = 'private'` (`acl.grantee = 0 OR gr.rolname IS NULL OR cr.rolname IS NULL OR cr.rolname NOT IN ('postgres', 'supabase_admin') OR acl.grantee IS DISTINCT FROM d.defaclrole OR acl.is_grantable`), explicitly rejecting `PUBLIC`, `anon`, `authenticated`, **`service_role`**, `authenticator`, and `supabase_realtime_admin`. | [`L1789–L1810`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1789-L1810), [`L1988`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1988) |
| **`pg_namespace.nspacl` `WITH GRANT OPTION` check (`D3`)** | Added a fourth `EXISTS` check on `pg_catalog.pg_namespace ns` (`ns.nspacl`) alongside `pg_class.relacl`, `pg_attribute.attacl`, and `pg_proc.proacl` in `D3` (`public`, `private`, `PUBLIC/anon/authenticated`, `acl.is_grantable`). | [`L1854–L1864`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1854-L1864), [`L1989`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md#L1989) |

---

## 2. Offline Static Validation Suite Results (`10 / 10 PASS`)

Executed via Windows PowerShell `5.1.26100.10248` (`Set-StrictMode -Version Latest`) against the final edited file [cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md) using strictly offline synthetic/mock inputs (zero backups, zero Docker CLI, zero Supabase CLI, zero PostgreSQL):

| Check ID | Validation Scope | Result | Verified Outcome |
|---|---|---|---|
| **AST-01** | PS `5.1` AST parse, zero PS7 tokens, zero `RedirectionAst`, zero non-ASCII, `StrictMode` + `Stop` across all `7` PS blocks | **PASS** | `7/7` PowerShell blocks (`BLK#1`–`BLK#7`): `0` syntax errors, `0` PS7+ operators, `0` stream redirections, `0` non-ASCII bytes. |
| **VAR-01** | Static AST variable-definition & command/helper-resolution scan across all `7` PS blocks | **PASS** | `0` undefined variables, `0` unresolved helper invocations across `cls05b2` prefix + Section 1.4 module + builtins. |
| **EXT-01** | Dynamic Markdown SQL extractor + `cls05b2` embedded asset extractor (`Get-Cls05b2EmbeddedHereString`) | **PASS** | All `4` plan SQL blocks (`Query A1`, `Query A2`, `02b`, `Stage D`) and all `7` `cls05b2` embedded assets extracted cleanly. |
| **SQL-01** | Static SQL keyword, column parity, `ORDER BY`, `D1`/`D3`, and `cls05b2` immutability checks | **PASS** | Zero DML/DDL in `A1`/`A2`/`02b`; symmetric `ORDER BY ... grantee_oid NULLS FIRST ... is_grantable NULLS FIRST`; `D1` owner-only/`service_role` guard + `D3` `pg_namespace.nspacl` verified; `$Post44DefaultAclEvidenceVerified = $false` intact. |
| **JSN-01** | CLI JSON parser & schema validators (`ConvertFrom-CliJsonPayload`, `Test-CloudA1BaselineSchema`, `Test-DefAclSnapshotSchema`) | **PASS** | Unwrapped CLI `[info]` notice + `{ "rows": [...] }` string/object and `[{...}]` PS `5.1` single-array envelopes; rejected empty stdout, text-only table output, SQL `ERROR:`, truncated JSON, multi-payload stdout, and missing required fields. |
| **ALW-01** | Decoded `DEFAULT ACL` SQL allowlist positive & `12` negative rejection cases | **PASS** | Accepted PG `17` header + `\restrict`/`\unrestrict` + multi-line `ALTER DEFAULT PRIVILEGES`; threw `STAGE_B2_SAFETY_ABORT` on `COPY`, `INSERT`, `CREATE`, `ALTER ROLE`, `GRANT ... ON TABLE`, stacked `; DROP TABLE`, `\!`, `\copy`, `/* */`, `$$`, unterminated SQL, and zero `ALTER DEFAULT PRIVILEGES` when TOC count > `0`. |
| **COL-01** | Mock Docker collision detection (`Test-Cls05b4DockerCollisionFree`) | **PASS** | Ignored unrelated stacks (`supabase_*`, `lex_stg_p3_*`) and threw `COLLISION_DETECTED` on `lex_cls05b4_*`, `lex_cls05b2_drill*`, and `cls05b4` owner labels. |
| **CLN-01** | Stage B2 `try/catch/finally` cleanup-path structural & synthetic simulation test | **PASS** | Confirmed both clean success path and mid-run failure with `ReadOnly` plaintext files wipe every file via `Clear-DrillTempFile`, remove the temp directory (`0` residuals), and preserve the original failure without masking. |
| **MNF-01** | `Write-EvidencePackageManifest` & `Test-EvidencePackageIntegrity` positive & negative checks | **PASS** | Verified manifest metadata, zero decrypted SQL/secrets inside `evidence_manifest.json`, idempotent overwrite on ACL-locked files (`Set-EvidenceFileAclLocked`), and rejection on tampered file hashes, leaked `POSTGRES_PASSWORD`, and forbidden `roles.sql` filename. |
| **STR-01** | `-EncodedCommand` separated `Stdout`/`Stderr`/`ExitCode` test + empty-file `Select-String` check | **PASS** | Confirmed non-fatal stderr notice did not trigger termination or enter JSON output (`ExitCode = 0`), while real non-zero exit code `2` + stderr preserved cleanly for caller abort. |

---

## 3. SHA-256 Hashes (Before & After) & Read-Only Git Status

### File Integrity Hashes

| File Path | State | Bytes | SHA-256 Hash |
|---|---|---:|---|
| [docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md) | **Before (`CLS-05B.4.3`)** | `44,501` | `EC812EF97BE3BF1EEF47EBFC53D852F7E47539B2CA68808614843E12F88014E0` |
| [docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md) | **After (`CLS-05B.4.4`)** | `128,530` | `B06CA0EF7909EF2E34A98E2E71CFD1ADAD92A3929195FF6DC461C380C7103E41` |
| [docs/stage5/cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) | **Unchanged** | `196,097` | `F91D7F0EAC0897CD67137793E387ED2AD3FFD0AAF853E8EB24DE9897AF7A70D6` |
| [docs/stage5/cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1) | **Unchanged** | `52,501` | `6CE5BCFA5DB675445656FFAC75F2AE7C7E0798434CD3D8470CE44E51B0B439CF` |
| [docs/stage5/cls05b4_3_independent_collection_plan_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_3_independent_collection_plan_review.md) | **Unchanged** | `25,099` | `9A148894201DF8CA92A442A5BA77391E5D534F3A331E536BE7A6E71544382B15` |

### Read-Only Git Status (`git -C 'C:\Projects\LocalExchange' status --short --untracked-files=all`)
Observed after completing edits and validation (prior to creating this report):
```text
 M docs/stage5/cls05b2_isolated_restore_drill_plan.md
 M docs/stage5/cls05b2_static_validation_tests.ps1
?? docs/stage5/cls05b3_7_independent_final_static_audit.md
?? docs/stage5/cls05b3_8_targeted_defect_remediation_report.md
?? docs/stage5/cls05b3_9_independent_remediation_review.md
?? docs/stage5/cls05b4_1_default_acl_evidence_readiness_review.md
?? docs/stage5/cls05b4_2_default_acl_evidence_collection_plan.md
?? docs/stage5/cls05b4_3_independent_collection_plan_review.md
```
*(After creating this report, `?? docs/stage5/cls05b4_4_targeted_plan_remediation_report.md` also appears as untracked in `docs/stage5/`.)*

---

## 4. Remaining Limitations & Blockers

1. **No Runtime Verification Claimed:** Every check in Section 2 is static or synthetic-mock offline validation only; real Supabase CLI `--agent yes db query` wire formatting against `odfnltinkpjwsafvjbon`, live `T15` execution against `C:\LocalExchangeBackups`, interactive `-DecryptOnly`, and real PostgreSQL `17.12.0.002` container replay remain **`NOT EXECUTED`**.
2. **Default ACL Blocker Preserved:** `$Post44DefaultAclEvidenceVerified` in [cls05b2_isolated_restore_drill_plan.md#L2573](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2573) remains **`$false`** (`DEFAULT_ACL_ACCEPTANCE_BLOCKED`) until independent re-review clears this remediation and separately authorized Stages A–D + `ACC-01`–`ACC-10` pass review.

---

## 5. Final Verdict

**`READY FOR INDEPENDENT RE-REVIEW`**
