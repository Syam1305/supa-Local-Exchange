# LocalExchange — CLS-05B.3.7: Independent Final Static Audit

- **Audit ID:** `CLS-05B.3.7`
- **Audit Date (Local / UTC):** `2026-12-27T21:00:00+05:30` / `2026-12-27T15:30:00Z`
- **Repository:** `C:\Projects\LocalExchange`
- **Git Branch & Commit (`HEAD`):** `main` @ `98e7b43a7a789e769518ad2cc9f96d971b970c2c` *(both audited files tracked and clean in `HEAD`; zero working-tree modifications prior to creating this report)*
- **Primary Audited Files:**
  - [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) (`2,676` lines, `195,771` bytes, SHA256 `1A2930DB5601A7D7DA739551C1A68CC2C4DE1C3D10E699DCF0D030D240AAFF01`)
  - [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1) (`765` lines, `46,242` bytes, SHA256 `B283C22275A757795BF08C7757E5569F131CC8123B570F8C07D230DAA09CBC4D`)
- **Supporting Read-Only Inputs Inspected:**
  - [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) (`1,001` lines)
  - [cls05b2_restore_readiness_report.json](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_restore_readiness_report.json) (`126` lines)
  - [stage4_cls04_phase4b_post_deployment_validation.sql](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_post_deployment_validation.sql) (`241` lines)
  - `supabase/migrations/*.sql` (`44` files) & `supabase/tests/*.sql` (`28` files, including [verify_stage4_13_a_fixtures.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_fixtures.sql))
- **Safety Boundaries Enforced:** Strictly read-only static inspection. Zero restore drill execution, zero encrypted backup access/decryption (`T15` intentionally excluded during audit offline runs), zero Docker commands, zero `psql`/`pg_restore`/`pg_dump`/SQL execution, zero Supabase Cloud/CLI operations, zero Git mutations, and zero edits to any source file other than creating this report.
- **Final Verdict:** **`NOT READY — DEFECTS FOUND`**
  *(Note: In addition to static code/documentation defects identified below — notably `AUD37-MED-01` in `Resolve-SafeGucClause` — the plan's Default ACL acceptance gate also remains **`BLOCKED — MISSING EVIDENCE`** via `$Post44DefaultAclEvidenceVerified = $false` pending post-`#44` `DEFAULT ACL` and isolated PG `17.12` captures. Completing this audit does **not** authorize restore execution.)*

---

## 1. Executive Summary & Offline Verification Summary

Independent line-by-line inspection of [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) and [cls05b2_static_validation_tests.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1) confirms that the core CLS-05B.2 remediation controls—`ALTER ROLE ... IN DATABASE` ordering and allowlisting, `GRANTED BY` restriction strictly to `postgres` and `supabase_admin` before destination skips, `00a_check_superusers.sql` runtime preflight gating, PowerShell `5.1` syntax/StrictMode compliance, Docker ownership/isolation state machines, reverse-order teardown, secret handling, and `$TestDb`/`04_row_sig.sql` regression isolation—are well engineered.

However, fresh adversarial verification uncovered **1 `MEDIUM` defect** (`AUD37-MED-01`) and **3 `LOW` defects/gaps** (`AUD37-LOW-01` through `AUD37-LOW-03`), alongside **6 `INFO` observations** (including the pre-existing `BLOCKED` Default ACL evidence gate):

- **`AUD37-MED-01` (Empirically Reproduced Offline):** In `Resolve-SafeGucClause` ([cls05b2_isolated_restore_drill_plan.md#L1102](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1102)), `($items | Where-Object { $_ -eq '' })` unwraps a single empty-string match `''` into scalar `[string]''`, which PowerShell coerces to `$false`. Malformed single-quoted `search_path` values with one empty segment (`'public, '`, `', public'`, or `''`) bypass `REJECTED_UNSAFE_GUC_VALUE` and emit `SET "search_path" TO 'public, ';` (which fails PostgreSQL `ALTER ROLE ... SET search_path` under `ON_ERROR_STOP=1` at runtime).
- **`AUD37-LOW-01`..`03`:** Single-quoted `search_path` omits the `pg_toast` block enforced in the unquoted branch (`L1106` vs `L1163`); `CREATE ROLE`/non-`IN DATABASE` `ALTER ROLE` use case-insensitive `-contains` while `IN DATABASE`/`GRANT` use `-ccontains`; prose cites stale helper name `Test-SafeRoleOptionTokens` (`L90`) and omits `verify_stage4_phase4_2_account_deletion.sql` from the HTTP string-literal note (`L190`); and `cls05b2_static_validation_tests.ps1` lacks negative coverage for `'public, '`/`''`/`'public, pg_toast'`.
- **Missing Authoritative Runtime Evidence (`AUD37-INFO-08`):** No post-`#44` `DEFAULT ACL` TOC/catalog capture or live isolated PG `17.12` pre/post-reset `pg_default_acl` captures exist offline (`$Post44DefaultAclEvidenceVerified = $false`), and zero runtime restore/SQL steps have been executed.

### Offline Static Checks Executed During This Audit *(Zero Backup Access)*

| Check | Engine / Scope | Result |
|---|---|---|
| PowerShell `5.1` AST + ASCII + PS7-token check on `cls05b2` controller (`L220–L2650`) | PS `5.1.26100.10248` `Parser::ParseInput` | `0` AST errors, `12,644` tokens, `0` non-ASCII bytes, `0` PS7 tokens |
| PowerShell `5.1` AST + ASCII + PS7-token check on `cls05b2_static_validation_tests.ps1` | PS `5.1.26100.10248` `Parser::ParseInput` | `0` AST errors, `5,184` tokens, `0` non-ASCII bytes, `0` PS7 tokens |
| In-memory execution of `T01`–`T14`, `T16`–`T25` (`T15` excluded to avoid touching `C:\LocalExchangeBackups`) | PS `5.1.26100.10248` (`Set-StrictMode -Version Latest`) | `24/24 PASS`, `0 FAIL` |
| Targeted adversarial in-memory `Resolve-SafeGucClause` probe (`search_path` edge cases) | Extracted `ConvertTo-FilteredRoleScript` | Reproduced `AUD37-MED-01` (`'public, '`, `''` accepted) & `AUD37-LOW-01` (`'public, pg_toast'` accepted); `'public, pg_temp'` & `public, ;` rejected |
| Static scan of `supabase/migrations/*.sql` & `supabase/tests/*.sql` | File scan (`Select-String` / regex) | `44` migrations (`0` `ALTER DEFAULT PRIVILEGES`); `28` SQL tests (`1` read-only, `27` `BEGIN; ... ROLLBACK;`, `0` `COMMIT;`) |

---

## 2. Detailed Findings Across All 10 Audit Areas

### Summary Table

| Finding ID | Severity | Audit Area | Target Location | Summary |
|---|---|---|---|---|
| **AUD37-MED-01** | **MEDIUM** | 1. Role Parser | `cls05b2_isolated_restore_drill_plan.md:1099-1104` (`L1102`) | `Where-Object` scalar `''` unwrapping lets `'public, '` and `''` bypass single-quoted `search_path` validation |
| **AUD37-LOW-01** | **LOW** | 1. Role Parser | `cls05b2_isolated_restore_drill_plan.md:1106, 1163, 1321, 1366, 1386` | `pg_toast` blocked in unquoted `search_path` but omitted in single-quoted branch; `-contains` vs `-ccontains` asymmetry |
| **AUD37-INFO-01** | **INFO** | 1. Role Parser | `cls05b2_isolated_restore_drill_plan.md:963-1056, 1266-1456` | `Test-SingleSqlStatementSyntax`, `Test-SafeRoleAttributeTail`, and `ALTER ROLE ... IN DATABASE` ordering verified safe |
| **AUD37-INFO-02** | **INFO** | 2. `GRANTED BY` & Privileges | `cls05b2_isolated_restore_drill_plan.md:1180-1264, 1397-1448` | Grantors restricted to `postgres`/`supabase_admin` before destination skips; cosmetic `$LineNo` casing at `L1405` |
| **AUD37-INFO-03** | **INFO** | 3. Managed Superuser Preflight | `cls05b2_isolated_restore_drill_plan.md:62, 123, 1631-1653, 1701-1705` | `00a_check_superusers.sql` verified as documented runtime-only gate before `01_createdb.sql` and `roles_filtered.sql` |
| **AUD37-INFO-04** | **INFO** | 4. PowerShell 5.1 Compatibility | `cls05b2_isolated_restore_drill_plan.md:220-2650, 2669-2676`; `cls05b2_static_validation_tests.ps1:1-765` | `0` AST errors, `0` non-ASCII bytes, `0` PS7 operators, `StrictMode` & Win32 argv quoting verified |
| **AUD37-INFO-05** | **INFO** | 5. Docker Ownership & Recovery | `cls05b2_isolated_restore_drill_plan.md:532-938, 1485-1615` | `CreateOutputId` parity, dual labels, `UnresolvedPartial` refusal, `--internal`/`--network none`, and collision check verified |
| **AUD37-INFO-06** | **INFO** | 6. Cleanup & Absence Checks | `cls05b2_isolated_restore_drill_plan.md:743-844, 944-957, 2582-2649` | Reverse teardown order, pre-delete ownership check, post-delete absence verify, and isolated per-file wipe verified |
| **AUD37-INFO-07** | **INFO** | 7. Backup & Secret Handling | `cls05b2_isolated_restore_drill_plan.md:242-526, 1475-1563`; `cls05b1_capture_post44_backup.ps1` | SHA-256 pre/post gates, constant-time HMAC, single-SID ACL locking, `exec_tool.sh` trap, and log redaction verified |
| **AUD37-INFO-08** | **INFO** | 8. SQL Ordering & Default ACL | `cls05b2_isolated_restore_drill_plan.md:18-21, 124, 145-150, 1661-2384, 2573-2576` | Ordering & `03_assert_invariants.sql` sound; Default ACL gate remains **`BLOCKED`** offline (`$Post44DefaultAclEvidenceVerified = $false`) |
| **AUD37-LOW-02** | **LOW** | 9. Regression Isolation | `cls05b2_isolated_restore_drill_plan.md:190, 2392-2570`; `supabase/tests/*.sql` | `L190` omits noting `verify_stage4_phase4_2_account_deletion.sql:516` (`'http_503'` literal); `$TestDb`/`04_row_sig.sql` verified safe |
| **AUD37-LOW-03** | **LOW** | 10. Test Completeness & Consistency | `cls05b2_isolated_restore_drill_plan.md:4, 90, 122`; `cls05b2_static_validation_tests.ps1:485-496, 589-624` | Stale `Test-SafeRoleOptionTokens` (`L90`) and `HEAD` SHA (`L4`); missing tests for `'public, '`/`''`/`pg_toast`; `T21` lacks error-code assertions |

---

### Area 1 — Role Parser Correctness (`ALTER ROLE IN DATABASE` Included)

#### `AUD37-MED-01` — Single-Quoted `search_path` Empty-Segment Bypass via PowerShell Scalar Unwrapping
- **Severity:** `MEDIUM`
- **File & Lines:** [cls05b2_isolated_restore_drill_plan.md#L1099-L1104](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1099-L1104) (specifically `L1102`)
- **Relevant Code:**
  ```powershell
  if ($valExpr -match "^'((?:[^']|'')*)'$") {
      $innerSearch = $Matches[1].Replace("''", "'")
      $items = @($innerSearch -split ',' | ForEach-Object { $_.Trim() })
      if ($items.Count -eq 0 -or ($items | Where-Object { $_ -eq '' })) {
          throw "REJECTED_UNSAFE_GUC_VALUE: Malformed search_path string at line $LineNumber."
      }
  ```
- **Why Unsafe:** In PowerShell 5.1, when `($items | Where-Object { $_ -eq '' })` matches **exactly one** empty element (such as `''` -> `@('')`, `'public, '` -> `@('public', '')`, or `', public'` -> `@('', 'public')`), the pipeline unwraps the 1-element collection into scalar `[string]''`. In boolean context (`-or`), `[bool]''` evaluates to **`$false`**. Consequently, `'public, '` and `''` pass validation and emit `ALTER ROLE ... SET "search_path" TO 'public, ';` or `''`, whereas PostgreSQL `ALTER ROLE ... SET search_path` rejects `'public, '` as invalid list syntax and fails `psql -v ON_ERROR_STOP=1` during drill execution (unlike the unquoted branch at `L1152`, which uses `[string]::IsNullOrWhiteSpace($tok)` and rejects `public, ;`). Note that `'public, pg_temp'` is still blocked by `L1106`.
- **Reproducible Offline Validation Method:** Dot-source the helper-only prefix (`L220–L1456`) in PowerShell 5.1 and execute `ConvertTo-FilteredRoleScript -RawLines @("ALTER ROLE authenticator SET search_path TO 'public, ';", "ALTER ROLE authenticator SET search_path TO '';")`. Both statements were observed **accepted** during this audit rather than throwing `REJECTED_UNSAFE_GUC_VALUE`.
- **Recommended Correction:** Replace `($items | Where-Object { $_ -eq '' })` at `L1102` with `(@($items | Where-Object { $_ -eq '' }).Count -gt 0)` (or check `[string]::IsNullOrWhiteSpace($spItem)` inside the `foreach` loop).

#### `AUD37-LOW-01` — `pg_toast` Validation Asymmetry & Case-Sensitivity Inconsistency
- **Severity:** `LOW`
- **File & Lines:** [cls05b2_isolated_restore_drill_plan.md#L1106](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1106), [L1163](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1163), [L1321](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1321), [L1348](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1348), [L1366](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1366), [L1386](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1386), [L1417](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1417)
- **Relevant Code:**
  - `L1106` (single-quoted `search_path`): `if ($spItem -match '(?i)^"?pg_temp')`
  - `L1163` (unquoted/identifier `search_path`): `if (-not $id -or $id -match '(?i)^pg_(?:temp|toast)')`
  - `L1321`/`L1366`/`L1386` (`CREATE ROLE` & cluster-wide `ALTER ROLE`): `$excludedManagedRoles -contains $rn` (case-insensitive) vs `L1348`/`L1417` (`-ccontains`).
- **Why Minor / Asymmetric:** In-memory testing confirmed `ALTER ROLE authenticator SET search_path TO 'public, pg_toast';` is accepted by `L1106`, whereas unquoted `pg_toast` is rejected at `L1163`. Also, quoted mixed-case `"Postgres"` is skipped on `CREATE ROLE` (`L1321`) and cluster-wide `ALTER ROLE` (`L1366`/`L1386`), whereas `ALTER ROLE "Postgres" IN DATABASE postgres` rejects at `L1353` (neither causes privilege escalation because skipping emits no SQL).
- **Reproducible Offline Validation Method:** Run `ConvertTo-FilteredRoleScript -RawLines @("ALTER ROLE authenticator SET search_path TO 'public, pg_toast';")` in memory.
- **Recommended Correction:** Update `L1106` to `'(?i)^"?pg_(?:temp|toast)'` and standardize `$excludedManagedRoles` comparisons to `-ccontains` across `L1321`, `L1366`, and `L1386` (and `$safeGucRoles` at `L1372`).

#### `AUD37-INFO-01` — Lexical Scanner, Attribute Tail & `ALTER ROLE ... IN DATABASE` Logic Verified Safe
- **Severity:** `INFO`
- **File & Lines:** [cls05b2_isolated_restore_drill_plan.md#L475-L499](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L475-L499), [L963-L1056](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L963-L1056), [L1266-L1396](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1266-L1396)
- **Relevant Logic:**
  - `Test-SingleSqlStatementSyntax` (`L963–L1023`) rejects control bytes, inline `--`, block `/* */`, unclosed quotes, dollar-quoting (`$`), and multi-statement `;` while respecting SQL `''`/`""` escaping.
  - `Test-SafeRoleAttributeTail` (`L1025–L1056`) rejects `PASSWORD`/`ENCRYPTED PASSWORD`/`UNENCRYPTED PASSWORD` and unsupported clauses (`IN ROLE`, `RENAME`, etc.) symmetrically across `CREATE ROLE` and `ALTER ROLE`.
  - `ALTER ROLE ... IN DATABASE` (`L1333–L1360`) executes exact 7-step fail-closed validation: (1) parse `$rn`/`$dbn`; (2) reject null/`PUBLIC`/`pg_*`; (3) require `$dbn -cne 'postgres'`; (4) call `Resolve-SafeGucClause` **before** skip checks; (5) record `$excludedManagedRoles` (`postgres`, `supabase_admin`, `rdsadmin`) into `skipped_managed_roles` without emitting SQL; (6) enforce `$safeGucRoles -ccontains $rn`; (7) remap database to `$TargetDatabase` (validated non-empty/`<= 63`/no control bytes at `L1271–L1273`).
- **Why Safe:** Prevents non-`postgres` DB bypasses, disallowed GUCs on excluded roles, `pg_*` database GUCs, and unquoted hyphenated/multi-statement injection.
- **Reproducible Offline Validation Method:** Covered by `T05`, `T07`, `T08`, `T20`, `T21`, `T22` (`PASS` in PS 5.1).

---

### Area 2 — `GRANTED BY` Validation and Privilege Safety

#### `AUD37-INFO-02` — Grantor Validation Enforced Strictly Before Destination Skip Logic
- **Severity:** `INFO`
- **File & Lines:** [cls05b2_isolated_restore_drill_plan.md#L1180-L1264](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1180-L1264), [L1275](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1275), [L1397-L1448](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1397-L1448)
- **Relevant Code:**
  - `Resolve-SafeRoleGrantOptions` (`L1180–L1264`) uses `[string[]]$ApprovedGrantorRoles = @('postgres', 'supabase_admin')` and enforces `if (-not ($ApprovedGrantorRoles -ccontains $grantor)) { throw "REJECTED_GRANTED_BY_ROLE: ..." }` (`L1248–L1250`).
  - `ConvertTo-FilteredRoleScript` invokes `Resolve-SafeRoleGrantOptions` at `L1411–L1415` **prior to** checking `$dstRole -cin @('postgres', 'supabase_admin')` (`L1418`, `L1427`), and re-verifies `$approvedGrantorRoles -ccontains $parsedGrant.GrantedByRole` before emitting SQL (`L1440–L1442`).
- **Why Safe:** `rdsadmin` (quoted or unquoted), `PUBLIC`, `pg_*`, declared non-admin roles (`authenticator`, `service_role`, `r2`), mixed-case `"Postgres"`, and undeclared roles are rejected fail-closed on **both** emitted grants and grants targeting `postgres`/`supabase_admin` (never silently skipped). `WITH` option comma/duplicate/`ADMIN OPTION`/`INHERIT OPTION`/`SET OPTION` rules and `$leastPrivTargetRoles` (`anon`, `authenticated`, `supabase_realtime_admin`) restrictions remain intact. *(Cosmetic note: `L1405` uses `$LineNo` while surrounding lines use `$lineNo`; PowerShell variable names are case-insensitive so runtime behavior is unaffected.)*
- **Reproducible Offline Validation Method:** Covered by `T05`, `T06`, `T23`, `T24` (`PASS` in PS 5.1).

---

### Area 3 — Managed Superuser Preflight

#### `AUD37-INFO-03` — Documented Runtime Superuser Preflight Gate (`00a_check_superusers.sql`)
- **Severity:** `INFO`
- **File & Lines:** [cls05b2_isolated_restore_drill_plan.md#L23](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L23), [L62](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L62), [L123](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L123), [L1631-L1653](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1631-L1653), [L1701-L1706](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1701-L1706), [L2659](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2659)
- **Relevant Code:**
  ```sql
  FOREACH v_role IN ARRAY ARRAY['postgres', 'supabase_admin'] LOOP
      SELECT r.rolsuper INTO v_is_super FROM pg_catalog.pg_roles r WHERE r.rolname = v_role;
      IF NOT FOUND THEN
          RAISE EXCEPTION 'FAIL_PREFLIGHT_ROLE_MISSING: ...', v_role;
      END IF;
      IF v_is_super IS DISTINCT FROM true THEN
          RAISE EXCEPTION 'FAIL_PREFLIGHT_ROLE_NOT_SUPERUSER: ...', v_role, v_is_super;
      END IF;
  END LOOP;
  ```
- **Why Safe:** Staged into ACL-locked `$drillTmp\00a_check_superusers.sql` and executed on `postgres` immediately after `00_check_ver.sql` and strictly **before** `01_createdb.sql`, `roles_filtered.sql`, `roles_filtered_test.sql`, and `pg_restore` using `ON_ERROR_STOP=1`. Fails closed if either role is absent or lacks `rolsuper = true`. Documented explicitly as a runtime-only gate; not executed offline.
- **Reproducible Offline Validation Method:** Covered statically by `T25` (`PASS` in PS 5.1).

---

### Area 4 — PowerShell 5.1 Compatibility

#### `AUD37-INFO-04` — PS 5.1 AST, Encoding, StrictMode & Argv Quoting Verified Clean
- **Severity:** `INFO`
- **File & Lines:** [cls05b2_isolated_restore_drill_plan.md#L220-L2650](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L220-L2650), [L2669-L2676](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2669-L2676); [cls05b2_static_validation_tests.ps1#L1-L765](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1#L1-L765)
- **Relevant Logic:**
  - `Set-StrictMode -Version Latest` and `$ErrorActionPreference = 'Stop'` (`L221–L222`).
  - `Format-Win32CommandLineArgument` (`L360–L383`) + `Invoke-NativeChecked` (`L403–L436`) with UTF-8 no-BOM `$StandardOutputEncoding`/`$StandardErrorEncoding` and async stderr read before `WaitForExit()`.
  - Array unwrapping protected via `,([string[]]$failures.ToArray())` (`L472`), `@(...)` wrapping, and `[System.IO.Path]::GetDirectoryName(...)` in Section 8 (`L2675`). *(Cosmetic note: `L2627` uses `Split-Path '$preservedErrLog' -Parent` without `-LiteralPath`, which is valid in PS 5.1.)*
- **Why Safe:** Prevents PS 5.1 OEM encoding corruption, `Process.StandardOutput` pipe deadlocks, PS 7+ syntax errors, and `.Count` errors under StrictMode (aside from `AUD37-MED-01`'s `Where-Object` empty-string coercion).
- **Reproducible Offline Validation Method:** `Parser::ParseInput` on PS `5.1.26100.10248` (`0` errors, `0` non-ASCII bytes, `0` PS7 tokens) plus `T01`, `T02`, `T16`, `T19`, `T25` (`PASS`).

---

### Area 5 — Docker Ownership Verification and Partial-Creation Recovery

#### `AUD37-INFO-05` — Ownership Tracking, `CreateOutputId` Parity & Isolation Verified
- **Severity:** `INFO`
- **File & Lines:** [cls05b2_isolated_restore_drill_plan.md#L532-L938](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L532-L938), [L1485-L1615](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1485-L1615)
- **Relevant Logic:**
  - `Test-DrillCollisionFree` (`L550–L567`) aborts without touching pre-existing `lex_cls05b2_drill*` containers, volumes, or networks.
  - `New-OwnedDockerNetwork` (`L569–L619`), `New-OwnedDockerVolume` (`L621–L665`), `New-OwnedDockerContainer` (`L667–L741`), and `Invoke-OwnedEphemeralDockerHelper` (`L850–L942`) separate `CreationAttempted`, `CreationSucceeded`, `OwnershipVerified`, and `UnresolvedPartial`, verify exact `CreateOutputId` parity against `inspect` (`Id`/`Name`) plus dual labels (`lex.drill.owner=cls05b2`, `lex.drill.run_id=<runStamp>`), verify `--internal` / `--network none`, `State.Running == 'true'`, `PublishAllPorts == 'false'`, `PortBindings`, and delimited single-network attachment (`ctrNets.Count -eq 1`), and refuse deletion on `UnresolvedPartial`.
  - Bounded `45s` TCP readiness (`pg_isready -h localhost -p 5432` + `CONTAINER_EXITED_BEFORE_READY` + `psql` `pg_is_in_recovery()` check) prevents Unix-socket `initdb` false readiness (`L1581–L1615`).
- **Why Safe:** Prevents deleting unverified or colliding Docker objects and enforces strict offline network/port isolation. *(Minor observation: at `L932–L936`, throwing `HELPER_CLEANUP_FAILED` inside `Invoke-OwnedEphemeralDockerHelper`'s `finally` could mask an exception thrown inside its `try` if `docker.exe` itself failed to launch `start -a`.)*
- **Reproducible Offline Validation Method:** Covered via mocked Docker state machines in `T04`, `T12`, `T13`, `T14` (`PASS`); live Docker Desktop execution remains unverified at runtime.

---

### Area 6 — Cleanup Ordering and Independent Absence Verification

#### `AUD37-INFO-06` — Reverse Teardown, Post-Delete Absence & Error Isolation Verified
- **Severity:** `INFO`
- **File & Lines:** [cls05b2_isolated_restore_drill_plan.md#L743-L848](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L743-L848), [L944-L961](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L944-L961), [L2582-L2649](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2582-L2649)
- **Relevant Logic:**
  - `Remove-OwnedDrillResources` (`L944–L961`) deletes in exact reverse order: `Helpers` (reverse) -> `Container` -> `Volume` -> `Network`.
  - `Remove-SingleOwnedDockerResource` (`L743–L848`) refuses `UnresolvedPartial`/missing `VerifiedId`, re-checks live ID/name/owner/runId prior to `rm`, and inspects by both `VerifiedId` and `Name` afterward (`no such|not found` required to set `RemovedConfirmed = $true`).
  - `finally` (`L2582–L2639`) isolates Docker cleanup, each per-file `Clear-DrillTempFile` wipe, `Remove-Item $drillTmp`, `$defAclDiagDir` ACL check, and `Assert-BackupHashesIntact` in independent `try/catch` blocks, merging `$primaryError` + `$cleanupErrors` at `L2641–L2649`.
- **Why Safe:** Prevents single locked files or cleanup exceptions from skipping sibling wipes or masking `$primaryError`.
- **Reproducible Offline Validation Method:** Covered by `T09`, `T10`, `T12`, `T13`, `T19` (`PASS`).

---

### Area 7 — Backup Integrity and Plaintext-Secret Handling

#### `AUD37-INFO-07` — Integrity Gates, ACL Locking, Trap-Safe `pgpass` & Log Redaction Verified
- **Severity:** `INFO`
- **File & Lines:** [cls05b2_isolated_restore_drill_plan.md#L242-L358](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L242-L358), [L385-L529](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L385-L529), [L1475-L1563](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1475-L1563), [L2630](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2630); [cls05b1_capture_post44_backup.ps1#L108-L182](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1#L108-L182), [L325-L563](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1#L325-L563)
- **Relevant Logic:**
  - Pre-drill & `finally` SHA-256 verification across all `4 + 4` backup files (`Assert-BackupHashesIntact`), plus `--network none` Linux `sha256sum -c SHA256SUMS.txt`.
  - `cls05b1 -DecryptOnly` verifies constant-time `HMAC-SHA256`, manifest/checksum parity, and per-file `Set-PathLockedToCurrentUser`; `cls05b2` re-applies and asserts single-SID non-inherited NTFS ACLs across `$drillTmp` (`L1499–L1506`), `$defAclDiagDir`, and `$preservedErrLog` (`Save-RestrictedRestoreFailureLog` with explicit non-exhaustive redaction warning).
  - Ephemeral `24`-byte CSPRNG `$ephemeralPgPw`, `exec_tool.sh` `trap cleanup_pgpass EXIT INT TERM` (without `exec`), and zero printing of plaintext `roles.sql`/passphrases.
- **Why Safe:** Protects backups against mutation, restricts decrypted staging and failure logs to current SID, and limits `/tmp/.pgpass` lifetime inside the `--internal` container.
- **Reproducible Offline Validation Method:** Covered by `T09`, `T10`, `T11`, `T16` (`PASS`), plus `T15` (excluded during this read-only audit to avoid accessing `C:\LocalExchangeBackups`).

---

### Area 8 — SQL Restore Ordering and Default ACL Reset

#### `AUD37-INFO-08` — Restore Ordering & Invariants Sound; Default ACL Acceptance Gate Properly `BLOCKED`
- **Severity:** `INFO` *(Runtime Evidence Gate: `BLOCKED`)*
- **File & Lines:** [cls05b2_isolated_restore_drill_plan.md#L18-L21](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L18-L21), [L124](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L124), [L145-L150](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L145-L150), [L1661-L2389](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1661-L2389), [L2573-L2576](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2573-L2576)
- **Relevant Logic:**
  - Order: `00_check_ver.sql` -> `00a_check_superusers.sql` -> `01_createdb.sql` (`TEMPLATE template0` for `$DrillDb` and `$TestDb`) -> `roles_filtered.sql` / `roles_filtered_test.sql` -> `02a_capture_defacl.sql` -> `02_acl_reset.sql` (`6` `ALTER DEFAULT PRIVILEGES ... REVOKE ALL` statements) -> `pg_restore --no-tablespaces --exit-on-error` (preserving owners/ACLs) -> `02a_capture_defacl.sql` (`defacl_post_restore.log` into `$defAclDiagDir`) -> `stage4_cls04_phase4b_post_deployment_validation.sql` & `03_assert_invariants.sql` (`9.1–9.12`).
  - `02a_capture_defacl.sql` (`L1671–L1698`) uses `LEFT JOIN LATERAL pg_catalog.aclexplode(d.defaclacl) ON true` so `EMPTY_ACL` (`{}`) rows stay visible alongside `NULL_DEFAULT` and `NON_EMPTY`.
  - `03_assert_invariants.sql` checks `PUBLIC` via `aclexplode()` `grantee = 0` and `proacl IS NULL`, verifies all `97` `SECURITY DEFINER` functions, `29` tables, `20` triggers, `14` RPCs, `5` UTC RPCs, `7` `supabase_realtime_admin` flags, and provisional `48`-privilege `#30` `pg_default_acl` matrix, while `$Post44DefaultAclEvidenceVerified = $false` (`L2573–L2576`) throws `DEFAULT_ACL_ACCEPTANCE_BLOCKED` fail-closed.
- **Why Safe / Evidence Boundary:** Fail-closed blocking is preserved accurately because neither decoded post-`#44` `DEFAULT ACL` TOC entries nor live PG `17.12` before/after-reset/after-restore `pg_default_acl` captures exist offline (`44/44` `supabase/migrations/*.sql` confirmed `0` `ALTER DEFAULT PRIVILEGES` statements). Runtime proof cannot be claimed statically.
- **Reproducible Offline Validation Method:** Covered statically by `T03`, `T17` (`PASS`) and migration scan (`44` files, `0` `ALTER DEFAULT PRIVILEGES`).

---

### Area 9 — Regression-Test Isolation and Data-Preservation Evidence

#### `AUD37-LOW-02` — Plan Prose Omits Naming `verify_stage4_phase4_2_account_deletion.sql` in HTTP Note
- **Severity:** `LOW`
- **File & Lines:** [cls05b2_isolated_restore_drill_plan.md#L190](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L190), [L2392-L2570](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2392-L2570); `supabase/tests/verify_stage4_phase4_2_account_deletion.sql:516`
- **Relevant Logic:**
  - `L190` states: *"`verify_stage4_phase4_2_def03_def04.sql` only mentions HTTP in negative assertions verifying zero Vault/pg_net secret dispatch."*
  - Static scan of all `28` `supabase/tests/*.sql` files confirmed `verify_stage4_phase4_2_account_deletion.sql:516` also matches `http_` via literal error-code string `'http_503'` passed to `complete_account_deletion_auth_cleanup(...)` (no HTTP dispatch).
  - Twin-DB isolation (`$TestDb` vs `-c cron.database_name=$DrillDb`), `04_row_sig.sql` (`[CATALOG]`, `[SEQUENCES]` excluding `cron.runid_seq`, `>= 68` `[TBL]` row-level SHA-256 content digests, `[CRON_BG]` asserting `^CRON_BG\|0:0\|` on `$TestDb`), and `verify_stage4_13_a_fixtures.sql` `0..$rbIdx` slicing (`L698` `ROLLBACK;`, excluding empty-DB `L700–L726`) are verified accurate across all `28` suites (`1` read-only, `27` `BEGIN; ... ROLLBACK;`, `0` `COMMIT;`).
- **Why Minor:** Zero network/HTTP side effect occurs in `verify_stage4_phase4_2_account_deletion.sql`; only the explanatory prose note at `L190` is slightly incomplete.
- **Reproducible Offline Validation Method:** Static scan of `supabase/tests/*.sql` (`28` files) and `Select-String -Pattern 'http_|pg_net|ROLLBACK|COMMIT'`.
- **Recommended Correction:** Update `L190` to note `verify_stage4_phase4_2_account_deletion.sql` uses literal `'http_503'` only (zero outbound HTTP).

---

### Area 10 — Static Test Completeness and Consistency with the Plan

#### `AUD37-LOW-03` — Minor Doc-to-Code Drift, Unupdated Commit Metadata & Missing `search_path` Edge-Case Tests
- **Severity:** `LOW`
- **File & Lines:**
  - [cls05b2_isolated_restore_drill_plan.md#L4](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L4), [L90](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L90), [L122](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L122) vs [L1025](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1025), [L1600](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L1600)
  - [cls05b2_static_validation_tests.ps1#L485-L496](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1#L485-L496), [L589-L624](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_static_validation_tests.ps1#L589-L624)
- **Relevant Code / Logic:**
  1. `cls05b2_isolated_restore_drill_plan.md` `L90` cites `Test-SafeRoleOptionTokens`, whereas the actual Section 7 helper (`L1025`) is named `Test-SafeRoleAttributeTail`; `L122` writes `CASE WHEN NOT pg_catalog.pg_is_in_recovery() THEN 1 ELSE 0 END` while `L1600` writes `CASE WHEN pg_catalog.pg_is_in_recovery() THEN 0 ELSE 1 END` (logically equivalent, text differs).
  2. `cls05b2_isolated_restore_drill_plan.md` `L4` (and `cls05b2_restore_readiness_report.json:9`) cite prior commit `acb0310109c4c63c6af8692367476bc6fa196119`, whereas committed `HEAD` is now `98e7b43a7a789e769518ad2cc9f96d971b970c2c`.
  3. `cls05b2_static_validation_tests.ps1` (`T07`/`T08`/`T21`) has no negative tests for `'public, '`, `''`, or `'public, pg_toast'`, allowing `AUD37-MED-01` and `AUD37-LOW-01` to pass `25/25`; `T21` (`L617–L619`) asserts `$threw = $true` without verifying expected `REJECTED_*` error codes; and `T15` (`L485–L496`) requires local `C:\LocalExchangeBackups` artifacts on disk to pass.
- **Why Important:** Ensures static tests catch single-quoted `search_path` regressions and keeps plan prose/metadata synchronized with implementation.
- **Reproducible Offline Validation Method:** Inspect `L4`, `L90`, `L122`, `L1025`, `L1600` of the plan and `T07`/`T08`/`T15`/`T21` of `cls05b2_static_validation_tests.ps1`.
- **Recommended Correction:** Fix `L90` (`Test-SafeRoleAttributeTail`), add negative test vectors for `'public, '`, `''`, and `'public, pg_toast'` plus `REJECTED_*` prefix checks in `cls05b2_static_validation_tests.ps1`, and refresh stale metadata references when remediating `AUD37-MED-01`.

---

## 3. Conclusion

- Static audit verdict: **`NOT READY — DEFECTS FOUND`**
- Blocking conditions prior to independent sign-off:
  1. Remediate **`AUD37-MED-01`** in `Resolve-SafeGucClause` (`L1102`) and address **`AUD37-LOW-01..03`** (including adding negative single-quoted `search_path` test cases in `cls05b2_static_validation_tests.ps1`).
  2. Independently resolve the documented **`BLOCKED — MISSING EVIDENCE`** Default ACL gate (`$Post44DefaultAclEvidenceVerified = $false`, **`AUD37-INFO-08`**) and execute runtime verification only under separate explicit owner authorization.
