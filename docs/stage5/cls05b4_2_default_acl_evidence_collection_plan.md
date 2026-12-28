# LocalExchange — CLS-05B.4.2: Default ACL Evidence Collection Execution Plan

- **Plan ID:** `CLS-05B.4.2` *(Remediated via `CLS-05B.4.4` & `CLS-05B.4.6`)*
- **Plan Date (Local / UTC):** `2026-12-27T21:38:00+05:30` / `2026-12-27T16:08:00Z` *(Remediation Revision: `2026-12-27T22:30:00+05:30`)*
- **Repository:** `C:\Projects\LocalExchange` (`main` @ `98e7b43a7a789e769518ad2cc9f96d971b970c2c`)
- **Basis Documents:**
  - [cls05b4_1_default_acl_evidence_readiness_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_1_default_acl_evidence_readiness_review.md)
  - [cls05b4_3_independent_collection_plan_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_3_independent_collection_plan_review.md) *(Remediation of `PLN42-HIGH-01`, `PLN42-MED-01`, `PLN42-LOW-01`)*
  - [cls05b4_5_independent_remediation_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_5_independent_remediation_review.md) *(Remediation of `DEF-NEW-HIGH-01..03`, `DEF-NEW-LOW-01..02`, and `DEF-NEW-INFO-01`)*
- **Target Plan Under Evaluation:** [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) (`$Post44DefaultAclEvidenceVerified = $false` at `L2573`)
- **Status:** **`REMEDIATED (CLS-05B.4.6) — AWAITING INDEPENDENT RE-REVIEW & SEPARATE AUTHORIZATION`**

> **Strict Non-Execution Notice:** This document is an offline planning artifact only. Zero stages below have been executed. During creation of this plan, zero backups in `C:\LocalExchangeBackups` were accessed or decrypted, zero Docker or PostgreSQL commands ran, zero Supabase Cloud queries ran, `$Post44DefaultAclEvidenceVerified` was left untouched (`$false`), no source files were modified, and zero Git mutations occurred. Each operational stage below requires **separate explicit authorization** before execution.

---

## 1. Objective, Preconditions & Authorization Checkpoints

### Objective
Safely collect, preserve, and hash-verify the non-secret post-`#44` Cloud, archive, and isolated PostgreSQL `17.12.0.002` catalog evidence required for an independent reviewer to evaluate `$Post44DefaultAclEvidenceVerified` against acceptance criteria `AC-01`–`AC-07` from [cls05b4_1_default_acl_evidence_readiness_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b4_1_default_acl_evidence_readiness_review.md#L126-L137).

**Critical Two-Phase Rule:** Throughout Stages A–D collection, `$Post44DefaultAclEvidenceVerified` in [cls05b2_isolated_restore_drill_plan.md#L2573](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2573) **must remain `$false`**. Even when Stage C/D run cleanly, the drill controller intentionally ends Step 3 with `DEFAULT_ACL_ACCEPTANCE_BLOCKED` after preserving all non-secret `defacl_*.log` outputs outside `$drillTmp`. Only **after** independent review passes all evidence may a separate authorized edit set `$Post44DefaultAclEvidenceVerified = $true`.

### Global Preconditions & Dependencies
1. **Host Shell & Tooling:** Windows PowerShell `5.1` (`Set-StrictMode -Version Latest`, zero PS7+ syntax), Docker Desktop running, local cached image `public.ecr.aws/supabase/postgres:17.12.0.002` (`docker image inspect`, `--pull=never`), and Supabase CLI (`v3.6.0`, linked `odfnltinkpjwsafvjbon`) for Stage A.
2. **Host Free Disk Space Gate:** Require `(Get-PSDrive C).Free -ge 2GB` immediately before execution.
3. **Zero Pre-Existing Drill Collisions:** Zero existing `lex_cls05b2_drill*` or `lex_cls05b4_*` containers, volumes, or networks, and zero Docker objects carrying `lex.drill.owner IN ('cls05b2', 'cls05b4')` (enforced via `Test-Cls05b4DockerCollisionFree` in addition to `Test-DrillCollisionFree`); unrelated stacks (`supabase_*_local_exchange`, `lex_stg_p3_*`) remain untouched and uninspected for deletion.
4. **Immutable Backups:** Both `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227` (`4/4` files) and `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350` (`4/4` files) mounted `:ro` only and never modified.
5. **ACL-Locked Staging & Evidence Roots:**
   - **Evidence Output Root (Non-Secret):** `%TEMP%\lex_cls05b4_evidence_<runStamp>\` created via `New-AclLockedDirectory` (NTFS inheritance disabled, current user SID `FullControl` only, verified via `Assert-PathAclLockedToCurrentUser`, BOM-free UTF-8). Retained after collection for independent review + SHA-256 verification.
   - **Secret / Plaintext Workspace (Stage B/C):** Separate ACL-locked `$plainStageRoot\decrypted` (`%TEMP%\lex_cls05b4_stageb_root_<runStamp>\decrypted`, with parent `$plainStageRoot` ACL-locked before `-DecryptOnly` creates non-existing `decrypted`) and Stage C+D `$drillTmp = %TEMP%\lex_cls05b2_drill_<runStamp>\` (never store plaintext `.dump`, `roles.sql`, passphrases, or `pgpass` inside the evidence root or repository).

### Mandatory Per-Stage Authorization Checkpoints

| Checkpoint ID | Stage Covered | Operational Boundary Authorized | Prerequisite |
|---|---|---|---|
| **`GATE-AUTH-A`** | **Stage A** | Read-only SQL queries against linked Supabase Cloud `odfnltinkpjwsafvjbon` (`--read-only`). | Explicit owner sign-off for Cloud read-only query. |
| **`GATE-AUTH-B1`** | **Stage B (Hash Gate)** | Read-only execution of `T15` (`Assert-BackupHashesIntact`) + `--network none` `sha256sum -c` on `C:\LocalExchangeBackups`. | Explicit owner sign-off to read backup hashes. |
| **`GATE-AUTH-B2`** | **Stage B (Decrypt & TOC/DDL Extract)** | Interactive `-DecryptOnly` with owner passphrase + `pg_restore --list` + decoded `DEFAULT ACL` DDL extraction + plaintext wipe. | `GATE-AUTH-B1` PASS + owner interactive passphrase entry. |
| **`GATE-AUTH-C`** | **Stage C** | Isolated Docker (`--internal` net, `--pull=never`) boot of `postgres:17.12.0.002`, DB prep, `02_acl_reset.sql`, `-Fc` `pg_restore`, and 5 lifecycle checkpoints. | Stage A & Stage B evidence collected + collision-free Docker host. |
| **`GATE-AUTH-D`** | **Stage D** | Execution of `03_assert_invariants.sql` (`9.5`, `9.8`, `9.9`) + extended global/`private` `pg_default_acl` checks + `04_row_sig.sql` parity inside isolated Stage C container prior to teardown. | Stage C C1–C5 checkpoints captured without `pg_restore` errors/warnings. |
| **`GATE-AUTH-E`** | **Post-Collection Gate Decision** | Separate controlled plan edit updating `$Post44DefaultAclEvidenceVerified` (only after independent evidence review passes `AC-01`–`AC-07`). | Independent reviewer sign-off on hashed Stages A–D evidence package. |

### 1.4 Shared Collection Bootstrap & Validation Helpers *(Pure Helper Module — Zero Execution Until Authorized Stage)*

All stage blocks below share one fail-closed PowerShell `5.1` helper module (loaded automatically from this section alongside the pure helper prefix of [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) up to `$drillStartUtc`). Running or dot-sourcing these helper definitions touches zero backups, containers, or Cloud endpoints.

```powershell
# === CLS05B4_SHARED_HELPERS_BEGIN ===
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-MarkdownCodeBlockAfterHeading {
    param(
        [Parameter(Mandatory)][string]$MarkdownPath,
        [Parameter(Mandatory)][string]$HeadingPattern,
        [ValidateSet('sql', 'powershell')][string]$Language = 'sql'
    )
    $lines = [System.IO.File]::ReadAllLines($MarkdownPath, [System.Text.Encoding]::UTF8)
    $inHeading = $false
    $inFence = $false
    $buf = New-Object System.Collections.Generic.List[string]
    $openFenceRegex = '^\s*```' + [regex]::Escape($Language) + '\s*$'
    for ($i = 0; $i -lt $lines.Length; $i++) {
        $line = $lines[$i]
        if (-not $inHeading) {
            if ($line -match $HeadingPattern) {
                $inHeading = $true
            }
            continue
        }
        if (-not $inFence) {
            if ($line -match $openFenceRegex) {
                $inFence = $true
            }
            continue
        }
        if ($line -match '^\s*```\s*$') {
            return (($buf -join "`n").TrimEnd() + "`n")
        }
        [void]$buf.Add($line)
    }
    throw "MARKDOWN_BLOCK_NOT_FOUND: Heading=[$HeadingPattern] Language=[$Language] Path=[$MarkdownPath]"
}

function Get-Cls05b2EmbeddedHereString {
    param(
        [Parameter(Mandatory)][string]$RestorePlanPath,
        [Parameter(Mandatory)][string]$VarName
    )
    $text = [System.IO.File]::ReadAllText($RestorePlanPath, [System.Text.Encoding]::UTF8)
    $pat = '(?ms)^[ \t]*\$' + [regex]::Escape($VarName) + "\s*=\s*@'\r?\n(.*?)\r?\n'@"
    $m = [regex]::Match($text, $pat)
    if (-not $m.Success) {
        throw "CLS05B2_SQL_EXTRACT_FAILED: Variable '`$$VarName' not found in $RestorePlanPath"
    }
    return ((($m.Groups[1].Value -replace "`r`n", "`n").TrimEnd()) + "`n")
}

function Set-EvidenceFileAclLocked {
    param([Parameter(Mandatory)][string]$FilePath)
    $sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    $fAcl = New-Object System.Security.AccessControl.FileSecurity
    $fAcl.SetAccessRuleProtection($true, $false)
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
        $sid,
        [System.Security.AccessControl.FileSystemRights]::FullControl,
        [System.Security.AccessControl.AccessControlType]::Allow
    )
    $fAcl.SetAccessRule($rule)
    [System.IO.File]::SetAccessControl($FilePath, $fAcl)
    Assert-PathAclLockedToCurrentUser -PathToCheck $FilePath
}

function Write-EvidenceUtf8File {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [AllowEmptyString()][Parameter(Mandatory)][string]$Content
    )
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($FilePath, $Content, $enc)
    Set-EvidenceFileAclLocked -FilePath $FilePath
}

function Write-EvidenceUtf8Lines {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [AllowEmptyString()][AllowEmptyCollection()][Parameter(Mandatory)][string[]]$Lines
    )
    $joined = if ($Lines.Count -eq 0) { '' } else { (($Lines -join "`n") + "`n") }
    Write-EvidenceUtf8File -FilePath $FilePath -Content $joined
}

function Initialize-StageEvidenceContext {
    param(
        [AllowEmptyString()][string]$EvidenceDir = '',
        [AllowEmptyString()][string]$RunStamp = '',
        [string]$RepoRoot = 'C:\Projects\LocalExchange',
        [string]$BackupDir = 'C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227',
        [string]$PrevBkDir = 'C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350',
        [string]$PgImage = 'public.ecr.aws/supabase/postgres:17.12.0.002',
        [switch]$SkipDockerCheck,
        [switch]$SkipBackupPathCheck
    )
    if ([string]::IsNullOrWhiteSpace($RepoRoot) -or -not (Test-Path -LiteralPath $RepoRoot -PathType Container)) {
        throw "INVALID_REPO_ROOT: Repository directory does not exist: $RepoRoot"
    }
    if ([string]::IsNullOrWhiteSpace($env:TEMP) -or -not (Test-Path -LiteralPath $env:TEMP -PathType Container)) {
        throw "INVALID_TEMP_ROOT: Environment TEMP directory missing or invalid: $($env:TEMP)"
    }
    $rootDriveLetter = [System.IO.Path]::GetPathRoot($env:TEMP).Substring(0, 1)
    $driveInfo = Get-PSDrive -Name $rootDriveLetter -ErrorAction Stop
    if ($driveInfo.Free -lt 2GB) {
        throw "INSUFFICIENT_DISK_SPACE: Drive ${rootDriveLetter}: has $([math]::Round($driveInfo.Free / 1GB, 2)) GB free; require >= 2.00 GB."
    }

    $effectiveStamp = if ([string]::IsNullOrWhiteSpace($RunStamp)) {
        (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ') + '_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    } else {
        $RunStamp.Trim()
    }

    $evidPath = $EvidenceDir
    if ([string]::IsNullOrWhiteSpace($evidPath)) {
        $evidPath = Join-Path $env:TEMP ("lex_cls05b4_evidence_" + $effectiveStamp)
        [void](New-AclLockedDirectory -DirPath $evidPath)
    } elseif (Test-Path -LiteralPath $evidPath) {
        if (-not (Test-Path -LiteralPath $evidPath -PathType Container)) {
            throw "INVALID_EVIDENCE_DIR: Path exists and is not a directory: $evidPath"
        }
        Assert-PathAclLockedToCurrentUser -PathToCheck $evidPath -ExpectDirectory
    } else {
        [void](New-AclLockedDirectory -DirPath $evidPath)
    }

    $psExe = (Get-Command powershell.exe -ErrorAction Stop).Source
    $dockerExe = $null
    $dockerRunner = $null
    if (-not $SkipDockerCheck) {
        $dockerExe = (Get-Command docker -ErrorAction Stop).Source
        $capturedDockerExe = $dockerExe
        $dockerRunner = {
            param([string[]]$DockerArgs)
            Invoke-NativeChecked -ExePath $capturedDockerExe -ArgList $DockerArgs
        }.GetNewClosure()
        $imgCheck = & $dockerRunner @('image', 'inspect', $PgImage)
        if ($imgCheck.ExitCode -ne 0) {
            throw "REQUIRED_CACHED_IMAGE_MISSING ($PgImage): $(Format-SafeErrorExcerpt $imgCheck.Stderr)"
        }
    }

    if (-not $SkipBackupPathCheck) {
        if (-not (Test-Path -LiteralPath $BackupDir -PathType Container)) {
            throw "BACKUP_DIR_MISSING: $BackupDir"
        }
        if (-not (Test-Path -LiteralPath $PrevBkDir -PathType Container)) {
            throw "PREV_BACKUP_DIR_MISSING: $PrevBkDir"
        }
    }

    return [pscustomobject]@{
        RunStamp       = $effectiveStamp
        EvidDir        = $evidPath
        RepoRoot       = $RepoRoot
        BackupDir      = $BackupDir
        PrevBkDir      = $PrevBkDir
        PgImage        = $PgImage
        RestorePlan    = (Join-Path $RepoRoot 'docs\stage5\cls05b2_isolated_restore_drill_plan.md')
        CollectionPlan = (Join-Path $RepoRoot 'docs\stage5\cls05b4_2_default_acl_evidence_collection_plan.md')
        StaticTestPath = (Join-Path $RepoRoot 'docs\stage5\cls05b2_static_validation_tests.ps1')
        B1CapturePath  = (Join-Path $RepoRoot 'docs\stage5\cls05b1_capture_post44_backup.ps1')
        PsExe          = $psExe
        DockerExe      = $dockerExe
        DockerRunner   = $dockerRunner
        Utf8NoBom      = (New-Object System.Text.UTF8Encoding($false))
    }
}

function Find-BalancedJsonSlice {
    param([Parameter(Mandatory)][string]$Text)
    $candidates = New-Object System.Collections.Generic.List[string]
    $chars = $Text.ToCharArray()
    $idx = 0
    while ($idx -lt $chars.Length) {
        $ch = $chars[$idx]
        if ($ch -eq '{' -or $ch -eq '[') {
            $openCh = $ch
            $closeCh = if ($ch -eq '{') { '}' } else { ']' }
            $depth = 0
            $inStr = $false
            $esc = $false
            $endIdx = -1
            for ($j = $idx; $j -lt $chars.Length; $j++) {
                $c = $chars[$j]
                if ($inStr) {
                    if ($esc) { $esc = $false }
                    elseif ($c -eq '\') { $esc = $true }
                    elseif ($c -eq '"') { $inStr = $false }
                    continue
                }
                if ($c -eq '"') { $inStr = $true; continue }
                if ($c -eq $openCh) { $depth++ }
                elseif ($c -eq $closeCh) {
                    $depth--
                    if ($depth -eq 0) { $endIdx = $j; break }
                }
            }
            if ($endIdx -gt $idx) {
                $slice = $Text.Substring($idx, ($endIdx - $idx + 1))
                try {
                    [void]($slice | ConvertFrom-Json -ErrorAction Stop)
                    [void]$candidates.Add($slice)
                    $idx = $endIdx + 1
                    continue
                } catch {
                    # Ignore non-JSON bracketed text (e.g. [info] notices) and continue scanning
                }
            }
        }
        $idx++
    }
    if ($candidates.Count -eq 0) { return $null }
    if ($candidates.Count -gt 1) {
        throw "AMBIGUOUS_JSON_CANDIDATES: Found $($candidates.Count) independent JSON payloads in CLI stdout."
    }
    return $candidates[0]
}

function ConvertFrom-CliJsonPayload {
    param(
        [AllowEmptyString()][string]$Stdout,
        [AllowEmptyString()][string]$Stderr = '',
        [string]$ExpectedWrapperKey = '',
        [string[]]$RequiredProperties = @(),
        [string]$ErrorPrefix = 'STAGE_JSON'
    )
    if ([string]::IsNullOrWhiteSpace($Stdout)) {
        throw "${ErrorPrefix}_EMPTY_OUTPUT: Command returned exit 0 with empty stdout. stderr=[$(Format-SafeErrorExcerpt $Stderr)]"
    }

    $trimmed = $Stdout.Trim()
    $jsonSlice = $null
    if ($trimmed.StartsWith('{') -or $trimmed.StartsWith('[')) {
        try {
            [void]($trimmed | ConvertFrom-Json -ErrorAction Stop)
            $jsonSlice = $trimmed
        } catch {
            $jsonSlice = $null
        }
    }
    if ($null -eq $jsonSlice) {
        if ($trimmed -match '(?m)^(?:ERROR|FATAL):') {
            throw "${ErrorPrefix}_SQL_ERROR_IN_STDOUT: SQL error text emitted without valid JSON payload. stdout=[$(Format-SafeErrorExcerpt $Stdout)]"
        }
        try {
            $jsonSlice = Find-BalancedJsonSlice -Text $Stdout
        } catch {
            throw "${ErrorPrefix}_INVALID_STDOUT: $($_.Exception.Message)"
        }
    }
    if ([string]::IsNullOrWhiteSpace($jsonSlice)) {
        throw "${ErrorPrefix}_MISSING_JSON: Exit code 0 but stdout contained no parseable JSON payload. stderr=[$(Format-SafeErrorExcerpt $Stderr)] stdout=[$(Format-SafeErrorExcerpt $Stdout)]"
    }

    $parsed = $null
    $isArraySlice = $jsonSlice.TrimStart().StartsWith('[')
    try {
        $rawParsed = $jsonSlice | ConvertFrom-Json -ErrorAction Stop
        if ($isArraySlice) {
            if ($null -eq $rawParsed) {
                throw "${ErrorPrefix}_INVALID_ARRAY_LENGTH: Empty JSON array []."
            } elseif ($rawParsed -is [System.Array]) {
                if ($rawParsed.Length -ne 1) {
                    throw "${ErrorPrefix}_INVALID_ARRAY_LENGTH: Expected single-row JSON array, got count=$($rawParsed.Length)."
                }
                $parsed = $rawParsed[0]
            } else {
                $parsed = $rawParsed
            }
        } else {
            $parsed = $rawParsed
        }
    } catch {
        if ($_.Exception.Message -match "^${ErrorPrefix}_") { throw }
        throw "${ErrorPrefix}_MALFORMED_JSON: $($_.Exception.Message)"
    }

    if ($null -eq $parsed -or -not ($parsed -is [pscustomobject])) {
        throw "${ErrorPrefix}_INVALID_STRUCTURE: Parsed JSON is not an object."
    }

    $propNames = @($parsed.PSObject.Properties.Name)
    $hasDirectRequired = ($RequiredProperties.Count -gt 0)
    foreach ($req in $RequiredProperties) {
        if ($propNames -notcontains $req) { $hasDirectRequired = $false; break }
    }
    $hasOuterWrapperKey = (-not [string]::IsNullOrWhiteSpace($ExpectedWrapperKey)) -and ($propNames -contains $ExpectedWrapperKey)

    if (($propNames -contains 'rows') -and -not $hasDirectRequired -and -not $hasOuterWrapperKey) {
        if ($null -eq $parsed.rows -or $parsed.rows -is [string] -or -not ($parsed.rows -is [System.Collections.IEnumerable])) {
            throw "${ErrorPrefix}_INVALID_ROWS_COUNT: Envelope 'rows' property is not a JSON array."
        }
        $rowsArr = @($parsed.rows)
        if ($rowsArr.Count -ne 1) {
            throw "${ErrorPrefix}_INVALID_ROWS_COUNT: Expected single row in 'rows' envelope, got $($rowsArr.Count)."
        }
        $parsed = $rowsArr[0]
        if ($null -eq $parsed -or -not ($parsed -is [pscustomobject])) {
            throw "${ErrorPrefix}_INVALID_ROW_OBJECT: Unwrapped row element is not an object."
        }
        $propNames = @($parsed.PSObject.Properties.Name)
    }

    $payload = $parsed
    $alreadyHasAllRequired = ($RequiredProperties.Count -gt 0)
    foreach ($req in $RequiredProperties) {
        if ($propNames -notcontains $req) { $alreadyHasAllRequired = $false; break }
    }
    if (-not $alreadyHasAllRequired -and -not [string]::IsNullOrWhiteSpace($ExpectedWrapperKey) -and ($propNames -contains $ExpectedWrapperKey)) {
        $inner = $parsed.$ExpectedWrapperKey
        if ($inner -is [string]) {
            try {
                $inner = $inner | ConvertFrom-Json -ErrorAction Stop
            } catch {
                throw "${ErrorPrefix}_MALFORMED_NESTED_JSON: Failed parsing wrapped '$ExpectedWrapperKey' JSON string: $($_.Exception.Message)"
            }
        }
        $payload = $inner
    }

    if ($null -eq $payload -or -not ($payload -is [pscustomobject])) {
        throw "${ErrorPrefix}_INVALID_PAYLOAD_OBJECT: Unwrapped evidence payload is not a JSON object."
    }
    $finalProps = @($payload.PSObject.Properties.Name)
    foreach ($req in $RequiredProperties) {
        if ($finalProps -notcontains $req) {
            throw "${ErrorPrefix}_SCHEMA_MISSING_FIELD: Required property '$req' is missing from parsed JSON payload."
        }
    }

    return [pscustomobject]@{
        Payload       = $payload
        CanonicalJson = (($payload | ConvertTo-Json -Depth 20).TrimEnd() + "`n")
    }
}

function Test-CloudA1BaselineSchema {
    param([Parameter(Mandatory)][pscustomobject]$Obj)
    $req = @(
        'db_name', 'server_version', 'server_version_num', 'capture_utc',
        'migrations_total', 'migrations_distinct', 'migrations_min', 'migrations_max',
        'has_m41_20261226132352', 'has_m44_20261226180000', 'migrations_31_to_44',
        'public_tables_count', 'secdef_public_private_count', 'realtime_tables', 'managed_roles'
    )
    $props = @($Obj.PSObject.Properties.Name)
    foreach ($k in $req) {
        if ($props -notcontains $k -or $null -eq $Obj.$k) {
            throw "STAGE_A1_SCHEMA_ERROR: Missing or null field '$k'."
        }
    }
    if ([string]::IsNullOrWhiteSpace([string]$Obj.db_name) -or [string]::IsNullOrWhiteSpace([string]$Obj.server_version)) {
        throw 'STAGE_A1_SCHEMA_ERROR: Empty db_name or server_version.'
    }
    if (([string]$Obj.capture_utc) -notmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$') {
        throw "STAGE_A1_SCHEMA_ERROR: Invalid capture_utc format: $($Obj.capture_utc)"
    }
    if (-not ($Obj.has_m41_20261226132352 -is [bool]) -or -not ($Obj.has_m44_20261226180000 -is [bool])) {
        throw 'STAGE_A1_SCHEMA_ERROR: Expected boolean migration marker flags.'
    }
    foreach ($arrField in @('migrations_31_to_44', 'realtime_tables', 'managed_roles')) {
        $val = $Obj.$arrField
        if ($val -is [string] -or -not ($val -is [System.Collections.IEnumerable])) {
            throw "STAGE_A1_SCHEMA_ERROR: Field '$arrField' must be a JSON array."
        }
    }
}

function Test-DefAclSnapshotSchema {
    param(
        [Parameter(Mandatory)][pscustomobject]$Obj,
        [ValidateSet('StageA', 'StageC')][string]$Mode = 'StageA'
    )
    $reqTop = if ($Mode -eq 'StageA') {
        @('capture_utc', 'total_expanded_rows', 'public_rows', 'private_rows', 'global_db_wide_rows', 'rows')
    } else {
        @('db_name', 'server_version_num', 'capture_utc', 'row_count', 'rows')
    }
    $props = @($Obj.PSObject.Properties.Name)
    foreach ($k in $reqTop) {
        if ($props -notcontains $k -or $null -eq $Obj.$k) {
            throw "DEFACL_SCHEMA_ERROR ($Mode): Missing or null top-level field '$k'."
        }
    }
    if ($Obj.rows -is [string] -or -not ($Obj.rows -is [System.Collections.IEnumerable])) {
        throw "DEFACL_SCHEMA_ERROR ($Mode): Field 'rows' must be a JSON array."
    }
    $rows = @($Obj.rows)
    $expCount = if ($Mode -eq 'StageA') { [int]$Obj.total_expanded_rows } else { [int]$Obj.row_count }
    if ($rows.Count -ne $expCount) {
        throw "DEFACL_SCHEMA_ERROR ($Mode): Expected row count $expCount, got $($rows.Count)."
    }

    $reqRowFields = @(
        'namespace_oid', 'schema_name', 'scope_bucket', 'creator_role', 'objtype',
        'acl_state', 'acl_cardinality', 'grantee_oid', 'grantee_role',
        'privilege_type', 'is_grantable', 'raw_defaclacl_text'
    )
    if ($Mode -eq 'StageA') { $reqRowFields += 'db_name' }
    foreach ($r in $rows) {
        if ($null -eq $r -or -not ($r -is [pscustomobject])) {
            throw "DEFACL_SCHEMA_ERROR ($Mode): Row element is not an object."
        }
        $rProps = @($r.PSObject.Properties.Name)
        foreach ($rk in $reqRowFields) {
            if ($rProps -notcontains $rk) {
                throw "DEFACL_SCHEMA_ERROR ($Mode): Missing row field '$rk'."
            }
        }
        if ([string]$r.acl_state -notin @('NULL_DEFAULT', 'EMPTY_ACL', 'NON_EMPTY')) {
            throw "DEFACL_SCHEMA_ERROR ($Mode): Unexpected acl_state '$($r.acl_state)'."
        }
        if ([string]$r.acl_state -eq 'NON_EMPTY') {
            if ($null -eq $r.grantee_oid -or -not ($r.is_grantable -is [bool]) -or [int]$r.acl_cardinality -le 0) {
                throw "DEFACL_SCHEMA_ERROR ($Mode): NON_EMPTY row has invalid grantee_oid/is_grantable/cardinality."
            }
        } else {
            if ($null -ne $r.grantee_oid -or $null -ne $r.is_grantable) {
                throw "DEFACL_SCHEMA_ERROR ($Mode): $($r.acl_state) row unexpectedly populated grantee_oid or is_grantable."
            }
        }
    }
}

function Invoke-SupabaseReadOnlyJsonQuery {
    param(
        [Parameter(Mandatory)][string]$PsExe,
        [Parameter(Mandatory)][string]$RepoRoot,
        [Parameter(Mandatory)][string]$SqlFilePath,
        [Parameter(Mandatory)][string]$StdOutJsonPath,
        [Parameter(Mandatory)][string]$StdErrLogPath,
        [Parameter(Mandatory)][string]$ExpectedWrapperKey,
        [Parameter(Mandatory)][string[]]$RequiredProperties,
        [Parameter(Mandatory)][ValidateSet('A1', 'A2')][string]$SchemaKind
    )
    if (-not (Test-Path -LiteralPath $SqlFilePath -PathType Leaf)) {
        throw "STAGE_A_SQL_FILE_MISSING: $SqlFilePath"
    }
    $npxCmd = (Get-Command npx.cmd -ErrorAction SilentlyContinue)
    $npxTarget = if ($npxCmd) { $npxCmd.Source } else { (Get-Command npx -ErrorAction Stop).Source }

    $qNpx  = "'" + $npxTarget.Replace("'", "''") + "'"
    $qRepo = "'" + $RepoRoot.Replace("'", "''") + "'"
    $qSql  = "'" + $SqlFilePath.Replace("'", "''") + "'"
    $childScript = @"
Set-StrictMode -Version Latest
`$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding(`$false)
& $qNpx '--offline' 'supabase' '--workdir' $qRepo '--agent' 'yes' 'db' 'query' '--remote' '--read-only' '-f' $qSql
exit `$LASTEXITCODE
"@
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($childScript))
    $res = Invoke-NativeChecked -ExePath $PsExe -ArgList @('-NoProfile', '-NonInteractive', '-EncodedCommand', $encoded)

    $errText = if ([string]::IsNullOrWhiteSpace($res.Stderr)) { "<none>`n" } else { ((Format-SafeErrorExcerpt -Text $res.Stderr -MaxLength 4000) + "`n") }
    Write-EvidenceUtf8File -FilePath $StdErrLogPath -Content $errText

    if ($res.ExitCode -ne 0) {
        throw "STAGE_${SchemaKind}_CLOUD_QUERY_FAILED (exit $($res.ExitCode)): $(Format-SafeErrorExcerpt $res.Stderr)"
    }

    $parsed = ConvertFrom-CliJsonPayload `
        -Stdout $res.Stdout `
        -Stderr $res.Stderr `
        -ExpectedWrapperKey $ExpectedWrapperKey `
        -RequiredProperties $RequiredProperties `
        -ErrorPrefix "STAGE_${SchemaKind}"

    if ($SchemaKind -eq 'A1') {
        Test-CloudA1BaselineSchema -Obj $parsed.Payload
    } else {
        Test-DefAclSnapshotSchema -Obj $parsed.Payload -Mode 'StageA'
    }

    Write-EvidenceUtf8File -FilePath $StdOutJsonPath -Content $parsed.CanonicalJson
    return $parsed.Payload
}

function Test-Cls05b4DockerCollisionFree {
    param(
        [Parameter(Mandatory)][scriptblock]$InvokeDocker,
        [string[]]$ExtraNames = @()
    )
    $ctrRes = & $InvokeDocker @('ps', '-a', '--format', '{{.Names}}|{{.Label "lex.drill.owner"}}')
    $volRes = & $InvokeDocker @('volume', 'ls', '--format', '{{.Name}}|{{.Label "lex.drill.owner"}}')
    $netRes = & $InvokeDocker @('network', 'ls', '--format', '{{.Name}}|{{.Label "lex.drill.owner"}}')
    if ($ctrRes.ExitCode -ne 0 -or $volRes.ExitCode -ne 0 -or $netRes.ExitCode -ne 0) {
        throw "DOCKER_COLLISION_PREFLIGHT_FAILED ($(Format-SafeErrorExcerpt $ctrRes.Stderr) $(Format-SafeErrorExcerpt $volRes.Stderr) $(Format-SafeErrorExcerpt $netRes.Stderr))."
    }

    $hits = [ordered]@{ ctr = @(); vol = @(); net = @() }
    foreach ($entry in @(
        @{ key = 'ctr'; raw = $ctrRes.Stdout },
        @{ key = 'vol'; raw = $volRes.Stdout },
        @{ key = 'net'; raw = $netRes.Stdout }
    )) {
        $found = New-Object System.Collections.Generic.List[string]
        foreach ($ln in @($entry.raw -split "\r?\n")) {
            $t = $ln.Trim()
            if ($t -eq '') { continue }
            $parts = $t -split '\|', 2
            $rName = $parts[0].Trim()
            $rOwner = if ($parts.Length -eq 2) { $parts[1].Trim() } else { '' }
            if ($rName -match '^(?:lex_cls05b2_drill|lex_cls05b4_)' -or $rOwner -in @('cls05b2', 'cls05b4') -or ($ExtraNames -contains $rName)) {
                [void]$found.Add($rName)
            }
        }
        $hits[$entry.key] = [string[]]$found.ToArray()
    }

    if ($hits.ctr.Count -gt 0 -or $hits.vol.Count -gt 0 -or $hits.net.Count -gt 0) {
        throw "COLLISION_DETECTED: Pre-existing CLS-05B.2/B.4 Docker resources found (ctr=[$($hits.ctr -join ',')] vol=[$($hits.vol -join ',')] net=[$($hits.net -join ',')]). Clean manually first; pre-existing resources will NOT be deleted."
    }
}

function Test-DecodedDefaultAclSqlAllowlist {
    param(
        [AllowEmptyString()][AllowEmptyCollection()][Parameter(Mandatory)][string[]]$SqlLines,
        [int]$ExpectedTocEntryCount = 0
    )
    $rawJoined = ($SqlLines -join "`n")
    if ($rawJoined -match '[\x00-\x08\x0B\x0C\x0E-\x1F]') {
        throw 'STAGE_B2_SAFETY_ABORT: Control character detected in decoded DEFAULT ACL SQL.'
    }
    if ($rawJoined -match '\$\$|\$[A-Za-z_][A-Za-z0-9_]*\$') {
        throw 'STAGE_B2_SAFETY_ABORT: Dollar-quoted literal detected in decoded DEFAULT ACL SQL.'
    }
    if ($rawJoined -match '/\*|\*/') {
        throw 'STAGE_B2_SAFETY_ABORT: Block comment tokens (/* or */) are forbidden in decoded DEFAULT ACL SQL.'
    }

    $headerAllowPatterns = @(
        '^SET\s+statement_timeout\s*=\s*0\s*;$',
        '^SET\s+lock_timeout\s*=\s*0\s*;$',
        '^SET\s+idle_in_transaction_session_timeout\s*=\s*0\s*;$',
        '^SET\s+transaction_timeout\s*=\s*0\s*;$',
        '^SET\s+client_encoding\s*=\s*''UTF8''\s*;$',
        '^SET\s+standard_conforming_strings\s*=\s*on\s*;$',
        '^SELECT\s+pg_catalog\.set_config\(\s*''search_path''\s*,\s*''''\s*,\s*false\s*\)\s*;$',
        '^SET\s+check_function_bodies\s*=\s*false\s*;$',
        '^SET\s+xmloption\s*=\s*content\s*;$',
        '^SET\s+client_min_messages\s*=\s*warning\s*;$',
        '^SET\s+row_security\s*=\s*off\s*;$'
    )
    $pgIdentPat = '(?:"(?:[^"]|"")+"|[A-Za-z_][A-Za-z0-9_\$]{0,62})'
    $privListPat = '(?:ALL(?:\s+PRIVILEGES)?|(?:SELECT|INSERT|UPDATE|DELETE|TRUNCATE|REFERENCES|TRIGGER|MAINTAIN|USAGE|EXECUTE|CREATE)(?:\s*,\s*(?:SELECT|INSERT|UPDATE|DELETE|TRUNCATE|REFERENCES|TRIGGER|MAINTAIN|USAGE|EXECUTE|CREATE))*)'
    $objKindPat = '(?:TABLES|SEQUENCES|FUNCTIONS|ROUTINES|TYPES|SCHEMAS)'
    $defAclAllowRegex = '(?i)^ALTER\s+DEFAULT\s+PRIVILEGES\s+(?:FOR\s+(?:ROLE|USER)\s+' + $pgIdentPat + '(?:\s*,\s*' + $pgIdentPat + ')*\s+)?(?:IN\s+SCHEMA\s+' + $pgIdentPat + '(?:\s*,\s*' + $pgIdentPat + ')*\s+)?(?:GRANT\s+' + $privListPat + '\s+ON\s+' + $objKindPat + '\s+TO\s+(?:PUBLIC|' + $pgIdentPat + ')(?:\s*,\s*(?:PUBLIC|' + $pgIdentPat + '))*(?:\s+WITH\s+GRANT\s+OPTION)?|REVOKE\s+(?:GRANT\s+OPTION\s+FOR\s+)?' + $privListPat + '\s+ON\s+' + $objKindPat + '\s+FROM\s+(?:PUBLIC|' + $pgIdentPat + ')(?:\s*,\s*(?:PUBLIC|' + $pgIdentPat + '))*(?:\s+(?:CASCADE|RESTRICT))?)\s*;$'

    $headerCount = 0
    $acceptedDefAcl = New-Object System.Collections.Generic.List[string]
    $stmtBuf = New-Object System.Text.StringBuilder
    $inSingle = $false
    $inDouble = $false

    for ($li = 0; $li -lt $SqlLines.Count; $li++) {
        $rawLine = $SqlLines[$li]
        $trimmedLine = $rawLine.Trim()

        if (-not $inSingle -and -not $inDouble) {
            if ($trimmedLine -eq '' -or $trimmedLine.StartsWith('--')) {
                continue
            }
            if ($trimmedLine.StartsWith('\')) {
                if ($stmtBuf.Length -gt 0) {
                    throw "STAGE_B2_SAFETY_ABORT: Meta-command interleaved inside open SQL statement at line $($li + 1)."
                }
                if ($trimmedLine -notmatch '^\\(?:restrict|unrestrict)\s+[A-Za-z0-9_-]{16,128}$') {
                    throw "STAGE_B2_SAFETY_ABORT: Forbidden psql meta-command rejected at line $($li + 1)."
                }
                continue
            }
        }

        if ($stmtBuf.Length -gt 0) { [void]$stmtBuf.Append("`n") }
        $chars = $rawLine.ToCharArray()
        for ($ci = 0; $ci -lt $chars.Length; $ci++) {
            $ch = $chars[$ci]
            [void]$stmtBuf.Append($ch)
            if ($inSingle) {
                if ($ch -eq "'") {
                    if (($ci + 1) -lt $chars.Length -and $chars[$ci + 1] -eq "'") {
                        $ci++
                        [void]$stmtBuf.Append($chars[$ci])
                    } else {
                        $inSingle = $false
                    }
                }
                continue
            }
            if ($inDouble) {
                if ($ch -eq '"') {
                    if (($ci + 1) -lt $chars.Length -and $chars[$ci + 1] -eq '"') {
                        $ci++
                        [void]$stmtBuf.Append($chars[$ci])
                    } else {
                        $inDouble = $false
                    }
                }
                continue
            }
            if ($ch -eq "'") { $inSingle = $true; continue }
            if ($ch -eq '"') { $inDouble = $true; continue }
            if ($ch -eq ';') {
                $stmt = $stmtBuf.ToString().Trim()
                $stmtBuf.Length = 0
                if ($stmt -match '^\s*\\' -or $stmt -match '(?i)^\s*--') {
                    throw "STAGE_B2_SAFETY_ABORT: Malformed statement prefix rejected at line $($li + 1)."
                }
                $isHeader = $false
                foreach ($hp in $headerAllowPatterns) {
                    if ($stmt -match $hp) { $isHeader = $true; break }
                }
                if ($isHeader) {
                    $headerCount++
                } elseif ($stmt -match $defAclAllowRegex) {
                    [void]$acceptedDefAcl.Add($stmt)
                } else {
                    throw "STAGE_B2_SAFETY_ABORT: Non-allowlisted SQL statement rejected in DEFAULT ACL decode: $(Format-SafeErrorExcerpt -Text $stmt -MaxLength 200)"
                }
            }
        }
    }

    if ($inSingle -or $inDouble -or $stmtBuf.ToString().Trim() -ne '') {
        throw 'STAGE_B2_SAFETY_ABORT: Unterminated SQL statement or quote detected in decoded DEFAULT ACL SQL.'
    }
    if ($ExpectedTocEntryCount -gt 0 -and $acceptedDefAcl.Count -lt 1) {
        throw "STAGE_B2_SAFETY_ABORT: Expected ALTER DEFAULT PRIVILEGES statements for $ExpectedTocEntryCount TOC entry/entries, found 0."
    }
    if ($headerCount -eq 0 -and $acceptedDefAcl.Count -eq 0) {
        throw 'STAGE_B2_SAFETY_ABORT: Empty or statement-less SQL payload rejected in decoded DEFAULT ACL check.'
    }

    return [pscustomobject]@{
        HeaderStatementCount     = $headerCount
        DefaultAclStatementCount = $acceptedDefAcl.Count
        AcceptedStatements       = [string[]]$acceptedDefAcl.ToArray()
    }
}

$script:Cls05b4ForbiddenEvidenceFileRegex    = '(?i)(?:\.dump$|\.enc$|^roles\.sql$|^roles_filtered.*\.sql$|pgpass|\.env|passphrase|secret|\.key$|\.pem$|\.p12$|\.jks$|stderr\.restricted)'
$script:Cls05b4ForbiddenEvidenceContentRegex = '(?im)(?:^\s*COPY\s+.+\s+FROM\s+stdin|^\s*CREATE\s+ROLE\s+|^\s*ALTER\s+ROLE\s+.*PASSWORD|(?:POSTGRES_PASSWORD|PGPASSWORD)\s*=|postgres(?:ql)?://[^/\s:@]+:[^@\s]+@|\bBearer\s+[A-Za-z0-9\-._~+/]{10,}|\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b)'

function Assert-DirectoryTreeAclLocked {
    param(
        [Parameter(Mandatory)][string]$DirPath,
        [switch]$DisallowSubdirectories
    )
    if ([string]::IsNullOrWhiteSpace($DirPath) -or -not (Test-Path -LiteralPath $DirPath -PathType Container)) {
        throw "ACL_TREE_DIR_MISSING: Expected directory does not exist: $DirPath"
    }
    Assert-PathAclLockedToCurrentUser -PathToCheck $DirPath -ExpectDirectory
    if ($DisallowSubdirectories) {
        $subdirs = @(Get-ChildItem -LiteralPath $DirPath -Directory -Force -ErrorAction Stop)
        if ($subdirs.Count -gt 0) {
            throw "ACL_TREE_UNEXPECTED_SUBDIR: Unexpected subdirectories in $DirPath : $($subdirs.Name -join ', ')"
        }
    }
    foreach ($child in @(Get-ChildItem -LiteralPath $DirPath -Recurse -Force -ErrorAction Stop)) {
        if ($child.PSIsContainer) {
            Assert-PathAclLockedToCurrentUser -PathToCheck $child.FullName -ExpectDirectory
        } else {
            Assert-PathAclLockedToCurrentUser -PathToCheck $child.FullName
        }
    }
}

function Assert-EvidenceArtifactSafe {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string]$ErrorPrefix = 'EVIDENCE'
    )
    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        throw "${ErrorPrefix}_ARTIFACT_MISSING: File not found: $FilePath"
    }
    $item = Get-Item -LiteralPath $FilePath -Force
    if ($item.Name -match $script:Cls05b4ForbiddenEvidenceFileRegex) {
        throw "${ErrorPrefix}_FORBIDDEN_ARTIFACT: Refusing to preserve or manifest sensitive file '$($item.Name)'."
    }
    Assert-PathAclLockedToCurrentUser -PathToCheck $item.FullName
    $contentText = [System.IO.File]::ReadAllText($item.FullName, [System.Text.Encoding]::UTF8)
    if ($contentText -match $script:Cls05b4ForbiddenEvidenceContentRegex) {
        throw "${ErrorPrefix}_SECRET_SCAN_FAILED: Potential secret or decrypted dump/role content detected inside '$($item.Name)'."
    }
    $sha = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash.ToUpperInvariant()
    return [pscustomobject]@{
        File   = $item
        Bytes  = [int64]$item.Length
        Sha256 = $sha
    }
}

function Test-DrillContainerRunning {
    param(
        [Parameter(Mandatory)][scriptblock]$DockerRunner,
        [Parameter(Mandatory)][string]$ContainerName
    )
    $ctrState = & $DockerRunner @('inspect', '-f', '{{.State.Running}}|{{.State.Status}}|{{.State.ExitCode}}', $ContainerName)
    if ($ctrState.ExitCode -ne 0) {
        throw "STAGE_C_PG_INSPECT_FAILED: Unable to inspect $ContainerName during startup: $(Format-SafeErrorExcerpt $ctrState.Stderr)"
    }
    $stateParts = @($ctrState.Stdout.Trim() -split '\|')
    $isRunning = ($stateParts.Count -ge 3) -and ($stateParts[0].Trim().ToLowerInvariant() -eq 'true')
    if (-not $isRunning) {
        $stLabel = if ($stateParts.Count -ge 2) { $stateParts[1].Trim() } else { 'unknown' }
        $exLabel = if ($stateParts.Count -ge 3) { $stateParts[2].Trim() } else { 'unknown' }
        throw "STAGE_C_PG_CONTAINER_EXITED: $ContainerName stopped prematurely during startup (status=$stLabel exit=$exLabel)."
    }
}

function Write-EvidencePackageManifest {
    param(
        [Parameter(Mandatory)][string]$EvidenceDir,
        [AllowEmptyString()][string]$DefAclDiagDir = '',
        [AllowEmptyString()][string]$RunStamp = '',
        [switch]$AllowMissingDiagDir
    )
    if ([string]::IsNullOrWhiteSpace($EvidenceDir) -or -not (Test-Path -LiteralPath $EvidenceDir -PathType Container)) {
        throw "MANIFEST_MISSING_EVIDENCE_DIR: Evidence directory missing: $EvidenceDir"
    }
    $resolvedEvidenceDir = [System.IO.Path]::GetFullPath($EvidenceDir).TrimEnd('\')
    Assert-PathAclLockedToCurrentUser -PathToCheck $resolvedEvidenceDir -ExpectDirectory

    $unexpectedEvidSubdirs = @(Get-ChildItem -LiteralPath $resolvedEvidenceDir -Directory -Force)
    if ($unexpectedEvidSubdirs.Count -gt 0) {
        throw "MANIFEST_UNEXPECTED_SUBDIR: Unexpected subdirectories in evidence root: $($unexpectedEvidSubdirs.Name -join ', ')"
    }

    $hasDiagDir = $false
    $resolvedDiagDir = ''
    if (-not [string]::IsNullOrWhiteSpace($DefAclDiagDir)) {
        if (-not (Test-Path -LiteralPath $DefAclDiagDir -PathType Container)) {
            if (-not $AllowMissingDiagDir) {
                throw "MANIFEST_MISSING_DIAG_DIR: Expected Default ACL diagnostic directory missing: $DefAclDiagDir"
            }
        } else {
            $resolvedDiagDir = [System.IO.Path]::GetFullPath($DefAclDiagDir).TrimEnd('\')
            if ($resolvedDiagDir -ieq $resolvedEvidenceDir) {
                throw "MANIFEST_INVALID_DIAG_DIR: DefAclDiagDir cannot equal EvidenceDir: $resolvedDiagDir"
            }
            Assert-PathAclLockedToCurrentUser -PathToCheck $resolvedDiagDir -ExpectDirectory
            $unexpectedDiagSubdirs = @(Get-ChildItem -LiteralPath $resolvedDiagDir -Directory -Force)
            if ($unexpectedDiagSubdirs.Count -gt 0) {
                throw "MANIFEST_UNEXPECTED_DIAG_SUBDIR: Unexpected subdirectories in diag root: $($unexpectedDiagSubdirs.Name -join ', ')"
            }
            $hasDiagDir = $true
        }
    } elseif (-not $AllowMissingDiagDir) {
        throw 'MANIFEST_MISSING_DIAG_DIR: DefAclDiagDir not supplied; set -AllowMissingDiagDir only for pre-Stage-C manifests.'
    }

    $targets = New-Object System.Collections.Generic.List[object]
    foreach ($f in @(Get-ChildItem -LiteralPath $resolvedEvidenceDir -File -Force | Where-Object { $_.Name -notin @('EVIDENCE_SHA256SUMS.txt', 'evidence_manifest.json') } | Sort-Object Name)) {
        [void]$targets.Add([pscustomobject]@{ File = $f; Scope = 'evidence_root' })
    }
    if ($hasDiagDir) {
        foreach ($f in @(Get-ChildItem -LiteralPath $resolvedDiagDir -File -Force | Sort-Object Name)) {
            [void]$targets.Add([pscustomobject]@{ File = $f; Scope = 'defacl_diag_dir' })
        }
    }
    if ($targets.Count -eq 0) {
        throw 'MANIFEST_EMPTY_EVIDENCE: Zero evidence files present to hash or catalog.'
    }

    $seenPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $manifestFiles = New-Object System.Collections.Generic.List[object]
    $sumLines = New-Object System.Collections.Generic.List[string]
    $stagesSeen = New-Object System.Collections.Generic.HashSet[string]
    [int64]$totalBytes = 0

    foreach ($t in $targets) {
        $f = $t.File
        $canonicalFull = [System.IO.Path]::GetFullPath($f.FullName)
        Assert-SafeEvidenceWin32Path -CandidatePath $canonicalFull -ErrorCode 'MANIFEST_UNSAFE_PATH' -ContextLabel 'evidence_manifest_writer'
        if (-not $seenPaths.Add($canonicalFull)) {
            throw "MANIFEST_DUPLICATE_PATH: Duplicate artifact path encountered: $canonicalFull"
        }
        $safeArt = Assert-EvidenceArtifactSafe -FilePath $canonicalFull -ErrorPrefix 'EVIDENCE'
        $sha = $safeArt.Sha256
        $stageHint = if ($f.Name -match '^cloud_a') { 'Stage A' }
                     elseif ($f.Name -match '^stage_b1') { 'Stage B1' }
                     elseif ($f.Name -match '^stage_b2') { 'Stage B2' }
                     elseif ($f.Name -match '^(?:stage_c|defacl_)') { 'Stage C' }
                     elseif ($f.Name -match '^stage_d') { 'Stage D' }
                     else { 'Auxiliary' }
        [void]$stagesSeen.Add($stageHint)
        $totalBytes += $safeArt.Bytes

        [void]$manifestFiles.Add([ordered]@{
            name           = $f.Name
            scope          = $t.Scope
            full_path      = $canonicalFull
            bytes          = $safeArt.Bytes
            sha256         = $sha
            last_write_utc = $f.LastWriteTimeUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')
            stage          = $stageHint
        })
        [void]$sumLines.Add("$sha  $canonicalFull")
    }

    $effectiveRunStamp = if ([string]::IsNullOrWhiteSpace($RunStamp)) { Split-Path -Leaf $resolvedEvidenceDir } else { $RunStamp.Trim() }
    $sortedStages = @($stagesSeen | Sort-Object)
    $manifestObj = [ordered]@{
        plan_id                              = 'CLS-05B.4.2'
        run_stamp                            = $effectiveRunStamp
        generated_utc                        = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        project_ref                          = 'odfnltinkpjwsafvjbon'
        target_pg_image                      = 'public.ecr.aws/supabase/postgres:17.12.0.002'
        post44_default_acl_evidence_verified = $false
        collection_metadata                  = [ordered]@{
            evidence_dir_leaf      = (Split-Path -Leaf $resolvedEvidenceDir)
            defacl_diag_dir_leaf   = if ($hasDiagDir) { Split-Path -Leaf $resolvedDiagDir } else { $null }
            stages_present         = @($sortedStages)
            total_files            = $manifestFiles.Count
            total_bytes            = $totalBytes
            contains_decrypted_sql = $false
            contains_secrets       = $false
        }
        files                                = @($manifestFiles.ToArray())
    }

    $manifestJson = ($manifestObj | ConvertTo-Json -Depth 10).TrimEnd() + "`n"
    if ($manifestJson -match '(?i)(?:ALTER\s+DEFAULT\s+PRIVILEGES|CREATE\s+ROLE|ALTER\s+ROLE|POSTGRES_PASSWORD|PGPASSWORD|BEGIN;|pgpass|passphrase|secret_key|bearer\s+[A-Za-z0-9]|eyJ[A-Za-z0-9_-]{8,}\.)') {
        throw 'MANIFEST_SAFETY_ABORT: Disallowed SQL/secret token detected in serialized evidence_manifest.json.'
    }

    $manifestPath = [System.IO.Path]::GetFullPath((Join-Path $resolvedEvidenceDir 'evidence_manifest.json'))
    Write-EvidenceUtf8File -FilePath $manifestPath -Content $manifestJson

    $manifestSha = (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash.ToUpperInvariant()
    [void]$sumLines.Add("$manifestSha  $manifestPath")

    $sumPath = [System.IO.Path]::GetFullPath((Join-Path $resolvedEvidenceDir 'EVIDENCE_SHA256SUMS.txt'))
    Write-EvidenceUtf8File -FilePath $sumPath -Content (($sumLines -join "`n") + "`n")

    return [pscustomobject]@{
        ManifestPath   = $manifestPath
        ShaSumsPath    = $sumPath
        FileCount      = $manifestFiles.Count
        ManifestSha256 = $manifestSha
    }
}

function Assert-SafeEvidenceWin32Path {
    param(
        [AllowEmptyString()][string]$CandidatePath,
        [Parameter(Mandatory)][string]$ErrorCode,
        [Parameter(Mandatory)][string]$ContextLabel
    )
    if ([string]::IsNullOrWhiteSpace($CandidatePath) -or
        $CandidatePath -match '(?:^|[\\/])\.\.(?:[\\/]|$)' -or
        $CandidatePath -match '^(?:\\\\|//)' -or
        $CandidatePath -notmatch '^[A-Za-z]:[\\/][^:]+$' -or
        -not [System.IO.Path]::IsPathRooted($CandidatePath)) {
        throw "${ErrorCode}: Unsafe, ADS/UNC, traversal, or non-rooted path in ${ContextLabel}: $CandidatePath"
    }
}

function Test-EvidencePackageIntegrity {
    param(
        [Parameter(Mandatory)][string]$EvidenceDir,
        [AllowEmptyString()][string]$DefAclDiagDir = ''
    )
    if ([string]::IsNullOrWhiteSpace($EvidenceDir) -or -not (Test-Path -LiteralPath $EvidenceDir -PathType Container)) {
        throw "VERIFY_MISSING_EVIDENCE_DIR: $EvidenceDir"
    }
    $resolvedEvidDir = [System.IO.Path]::GetFullPath($EvidenceDir).TrimEnd('\')
    Assert-DirectoryTreeAclLocked -DirPath $resolvedEvidDir -DisallowSubdirectories

    $manifestPath = [System.IO.Path]::GetFullPath((Join-Path $resolvedEvidDir 'evidence_manifest.json'))
    $sumPath      = [System.IO.Path]::GetFullPath((Join-Path $resolvedEvidDir 'EVIDENCE_SHA256SUMS.txt'))
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw "VERIFY_MISSING_MANIFEST: $manifestPath" }
    if (-not (Test-Path -LiteralPath $sumPath -PathType Leaf)) { throw "VERIFY_MISSING_SHA256SUMS: $sumPath" }
    Assert-PathAclLockedToCurrentUser -PathToCheck $manifestPath
    Assert-PathAclLockedToCurrentUser -PathToCheck $sumPath

    $manifest = [System.IO.File]::ReadAllText($manifestPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
    if ($manifest.post44_default_acl_evidence_verified -ne $false) {
        throw 'VERIFY_GATE_VIOLATION: evidence_manifest.json post44_default_acl_evidence_verified must remain false.'
    }
    if ($null -eq $manifest.collection_metadata) {
        throw 'VERIFY_INVALID_MANIFEST: Missing collection_metadata section.'
    }

    $diagLeaf = $manifest.collection_metadata.defacl_diag_dir_leaf
    $resolvedDiagDir = ''
    if (-not [string]::IsNullOrWhiteSpace([string]$diagLeaf)) {
        if ([string]$diagLeaf -notmatch '^[A-Za-z0-9._-]+$' -or [string]$diagLeaf -match '\.\.') {
            throw "VERIFY_INVALID_DIAG_LEAF: Unsafe defacl_diag_dir_leaf '$diagLeaf'."
        }
        $resolvedDiagDir = if (-not [string]::IsNullOrWhiteSpace($DefAclDiagDir)) {
            [System.IO.Path]::GetFullPath($DefAclDiagDir).TrimEnd('\')
        } else {
            $siblingDiag = [System.IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $resolvedEvidDir) ([string]$diagLeaf))).TrimEnd('\')
            if (Test-Path -LiteralPath $siblingDiag -PathType Container) {
                $siblingDiag
            } else {
                [System.IO.Path]::GetFullPath((Join-Path $env:TEMP ([string]$diagLeaf))).TrimEnd('\')
            }
        }
        if ((Split-Path -Leaf $resolvedDiagDir) -ine [string]$diagLeaf) {
            throw "VERIFY_DIAG_DIR_MISMATCH: Supplied DefAclDiagDir leaf does not match manifest '$diagLeaf'."
        }
        if ($resolvedDiagDir -ieq $resolvedEvidDir) {
            throw "VERIFY_DIAG_DIR_MISMATCH: DefAclDiagDir cannot equal EvidenceDir: $resolvedDiagDir"
        }
        if (-not (Test-Path -LiteralPath $resolvedDiagDir -PathType Container)) {
            throw "VERIFY_MISSING_DIAG_DIR: Expected Default ACL diagnostic directory missing: $resolvedDiagDir"
        }
        Assert-DirectoryTreeAclLocked -DirPath $resolvedDiagDir -DisallowSubdirectories
    } elseif (-not [string]::IsNullOrWhiteSpace($DefAclDiagDir)) {
        throw 'VERIFY_UNEXPECTED_DIAG_DIR: Manifest has null defacl_diag_dir_leaf, but DefAclDiagDir was supplied.'
    }

    $sumLines = @([System.IO.File]::ReadAllLines($sumPath, [System.Text.Encoding]::UTF8) | Where-Object { $_.Trim() -ne '' })
    $sumMap = New-Object 'System.Collections.Hashtable' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($sl in $sumLines) {
        if ($sl -notmatch '^([0-9A-F]{64})\s{2}(.+)$') {
            throw "VERIFY_MALFORMED_SHASUM_LINE: $sl"
        }
        $sumHash = $Matches[1]
        $rawSumPath = $Matches[2]
        Assert-SafeEvidenceWin32Path -CandidatePath $rawSumPath -ErrorCode 'VERIFY_UNSAFE_SHASUM_PATH' -ContextLabel 'EVIDENCE_SHA256SUMS.txt'
        $normSumPath = [System.IO.Path]::GetFullPath($rawSumPath)
        if ($sumMap.ContainsKey($normSumPath)) {
            throw "VERIFY_DUPLICATE_SHASUM_PATH: Duplicate path entry in EVIDENCE_SHA256SUMS.txt: $normSumPath"
        }
        $sumMap[$normSumPath] = $sumHash
    }

    $manifestEntries = @($manifest.files)
    if ($manifestEntries.Count -eq 0) {
        throw 'VERIFY_EMPTY_MANIFEST: evidence_manifest.json contains zero files.'
    }
    if ([int]$manifest.collection_metadata.total_files -ne $manifestEntries.Count) {
        throw "VERIFY_METADATA_COUNT_MISMATCH: total_files=$($manifest.collection_metadata.total_files) actual=$($manifestEntries.Count)"
    }

    $seenManifestPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $seenScopeNames    = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $expectedEvidFiles = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $expectedDiagFiles = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($mf in $manifestEntries) {
        $mfName  = [string]$mf.name
        $mfScope = [string]$mf.scope
        $mfFull  = [string]$mf.full_path
        if ([string]::IsNullOrWhiteSpace($mfName) -or $mfName -match '[\\/:]' -or $mfName -in @('.', '..', 'evidence_manifest.json', 'EVIDENCE_SHA256SUMS.txt')) {
            throw "VERIFY_INVALID_MANIFEST_NAME: Invalid manifest entry filename '$mfName'."
        }
        Assert-SafeEvidenceWin32Path -CandidatePath $mfFull -ErrorCode 'VERIFY_PATH_OUTSIDE_EVIDENCE_DIR' -ContextLabel 'evidence_manifest.json'
        $canonicalMf = [System.IO.Path]::GetFullPath($mfFull)
        if (-not $seenManifestPaths.Add($canonicalMf)) {
            throw "VERIFY_DUPLICATE_MANIFEST_PATH: Duplicate path in evidence_manifest.json: $canonicalMf"
        }
        if (-not $seenScopeNames.Add(($mfScope + '/' + $mfName))) {
            throw "VERIFY_DUPLICATE_MANIFEST_PATH: Duplicate scope/name entry '$mfScope/$mfName'."
        }

        if ($mfScope -eq 'evidence_root') {
            $expectedCanonical = [System.IO.Path]::GetFullPath((Join-Path $resolvedEvidDir $mfName))
            if ($canonicalMf -ine $expectedCanonical -or ([System.IO.Path]::GetDirectoryName($canonicalMf).TrimEnd('\')) -ine $resolvedEvidDir) {
                throw "VERIFY_PATH_OUTSIDE_EVIDENCE_DIR: Manifest entry '$canonicalMf' escapes EvidenceDir '$resolvedEvidDir'."
            }
            [void]$expectedEvidFiles.Add($canonicalMf)
        } elseif ($mfScope -eq 'defacl_diag_dir') {
            if ([string]::IsNullOrWhiteSpace($resolvedDiagDir)) {
                throw "VERIFY_INVALID_SCOPE: Manifest contains 'defacl_diag_dir' entry without collection_metadata.defacl_diag_dir_leaf."
            }
            $expectedCanonical = [System.IO.Path]::GetFullPath((Join-Path $resolvedDiagDir $mfName))
            if ($canonicalMf -ine $expectedCanonical -or ([System.IO.Path]::GetDirectoryName($canonicalMf).TrimEnd('\')) -ine $resolvedDiagDir) {
                throw "VERIFY_PATH_OUTSIDE_DIAG_DIR: Manifest entry '$canonicalMf' escapes DefAclDiagDir '$resolvedDiagDir'."
            }
            [void]$expectedDiagFiles.Add($canonicalMf)
        } else {
            throw "VERIFY_INVALID_SCOPE: Unsupported manifest file scope '$mfScope'."
        }

        $safeArt = Assert-EvidenceArtifactSafe -FilePath $canonicalMf -ErrorPrefix 'VERIFY'
        if ($safeArt.Bytes -ne [int64]$mf.bytes) {
            throw "VERIFY_SIZE_MISMATCH: $canonicalMf expected=$($mf.bytes) actual=$($safeArt.Bytes)"
        }
        if ($safeArt.Sha256 -ne ([string]$mf.sha256).ToUpperInvariant()) {
            throw "VERIFY_MANIFEST_HASH_MISMATCH: $canonicalMf"
        }
        if (-not $sumMap.ContainsKey($canonicalMf) -or $sumMap[$canonicalMf] -ne $safeArt.Sha256) {
            throw "VERIFY_SHASUM_MISMATCH: $canonicalMf"
        }
    }

    # Reject any post-seal unmanifested files in $EvidenceDir or $DefAclDiagDir
    foreach ($diskEvidFile in @(Get-ChildItem -LiteralPath $resolvedEvidDir -File -Force | Where-Object { $_.Name -notin @('evidence_manifest.json', 'EVIDENCE_SHA256SUMS.txt') })) {
        $canonDisk = [System.IO.Path]::GetFullPath($diskEvidFile.FullName)
        if (-not $expectedEvidFiles.Contains($canonDisk)) {
            throw "VERIFY_UNMANIFESTED_FILE: Unmanifested file detected in evidence directory after sealing: $canonDisk"
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($resolvedDiagDir)) {
        foreach ($diskDiagFile in @(Get-ChildItem -LiteralPath $resolvedDiagDir -File -Force)) {
            $canonDisk = [System.IO.Path]::GetFullPath($diskDiagFile.FullName)
            if (-not $expectedDiagFiles.Contains($canonDisk)) {
                throw "VERIFY_UNMANIFESTED_FILE: Unmanifested file detected in diagnostic directory after sealing: $canonDisk"
            }
        }
    }

    $liveManifestSha = (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash.ToUpperInvariant()
    if (-not $sumMap.ContainsKey($manifestPath) -or $sumMap[$manifestPath] -ne $liveManifestSha) {
        throw "VERIFY_MANIFEST_SELF_SHASUM_MISMATCH: $manifestPath"
    }
    if ($sumMap.Count -ne ($seenManifestPaths.Count + 1)) {
        throw "VERIFY_COUNT_MISMATCH: shasums=$($sumMap.Count) expected=$($seenManifestPaths.Count + 1)"
    }
    return [pscustomobject]@{ VerifiedFiles = $seenManifestPaths.Count; Status = 'EVIDENCE_INTEGRITY_VERIFIED' }
}
# === CLS05B4_SHARED_HELPERS_END ===
```

---

## 2. Stage A — Read-Only Cloud Evidence (`GATE-AUTH-A Required`)

### Operational Constraint Note (Supabase CLI Multi-Statement Behavior)
As established in [stage4_cls04_phase5_production_deployment_report.md#L65](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase5_production_deployment_report.md#L65), `npx --offline supabase --agent yes db query --remote --read-only -f <file>` emits only the **final** result set when a file holds multiple statements. Stage A therefore splits capture into **two single-statement read-only queries** returning structured JSON envelopes (`SELECT pg_catalog.jsonb_build_object(...)`) so zero result rows or empty-row sets are truncated.

### Query A1 — Database Identity & Post-`#44` Migration Baseline (`cloud_a1_identity_and_baseline.sql`)

```sql
SELECT pg_catalog.jsonb_build_object(
    'db_name', pg_catalog.current_database(),
    'server_version', pg_catalog.current_setting('server_version'),
    'server_version_num', pg_catalog.current_setting('server_version_num')::int,
    'capture_utc', to_char(pg_catalog.clock_timestamp() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'migrations_total', (SELECT count(*) FROM supabase_migrations.schema_migrations),
    'migrations_distinct', (SELECT count(DISTINCT version) FROM supabase_migrations.schema_migrations),
    'migrations_min', (SELECT min(version) FROM supabase_migrations.schema_migrations),
    'migrations_max', (SELECT max(version) FROM supabase_migrations.schema_migrations),
    'has_m41_20261226132352', EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations WHERE version = '20261226132352'),
    'has_m44_20261226180000', EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations WHERE version = '20261226180000'),
    'migrations_31_to_44', COALESCE(
        (SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('version', version, 'name', name) ORDER BY version)
         FROM supabase_migrations.schema_migrations WHERE version >= '20261220150000'),
        '[]'::jsonb
    ),
    'public_tables_count', (
        SELECT count(*) FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p')
    ),
    'secdef_public_private_count', (
        SELECT count(*) FROM pg_catalog.pg_proc p
        JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname IN ('public', 'private') AND p.prosecdef
    ),
    'realtime_tables', COALESCE(
        (SELECT pg_catalog.jsonb_agg(schemaname || '.' || tablename ORDER BY schemaname, tablename)
         FROM pg_catalog.pg_publication_tables WHERE pubname = 'supabase_realtime'),
        '[]'::jsonb
    ),
    'managed_roles', COALESCE(
        (SELECT pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'rolname', rolname,
                'rolsuper', rolsuper,
                'rolinherit', rolinherit,
                'rolcreaterole', rolcreaterole,
                'rolcreatedb', rolcreatedb,
                'rolcanlogin', rolcanlogin,
                'rolbypassrls', rolbypassrls,
                'rolreplication', rolreplication
            ) ORDER BY rolname
         ) FROM pg_catalog.pg_roles
         WHERE rolname IN ('postgres', 'supabase_admin', 'supabase_realtime_admin', 'authenticator', 'anon', 'authenticated', 'service_role', 'rdsadmin')),
        '[]'::jsonb
    )
) AS cloud_a1_identity_baseline;
```

### Query A2 — Exhaustive Cloud `pg_catalog.pg_default_acl` Capture (`cloud_a2_pg_default_acl.sql`)

Covers **`public`**, **`private`**, and **`<GLOBAL_DB_WIDE>` (`defaclnamespace = 0`)** plus any non-system schema, preserving `NULL_DEFAULT`, `EMPTY_ACL`, and `NON_EMPTY` distinctions and all required columns (`creator_role`, `schema_name`, `objtype`, `grantee_role`, `privilege_type`, `is_grantable`):

```sql
WITH defacl_rows AS (
    SELECT
        pg_catalog.current_database() AS db_name,
        d.defaclnamespace::oid::bigint AS namespace_oid,
        CASE
            WHEN d.defaclnamespace = 0 THEN '<GLOBAL_DB_WIDE>'
            ELSE COALESCE(n.nspname::text, 'OID_' || d.defaclnamespace::oid::text)
        END AS schema_name,
        CASE
            WHEN d.defaclnamespace = 0 THEN 'GLOBAL_DB_WIDE'
            WHEN n.nspname = 'public' THEN 'PRIMARY_PUBLIC'
            WHEN n.nspname = 'private' THEN 'PRIVATE_SCHEMA'
            ELSE 'OTHER_SCHEMA'
        END AS scope_bucket,
        COALESCE(cr.rolname::text, 'OID_' || d.defaclrole::oid::text) AS creator_role,
        d.defaclobjtype::text AS objtype,
        CASE
            WHEN d.defaclacl IS NULL THEN 'NULL_DEFAULT'
            WHEN pg_catalog.cardinality(d.defaclacl) = 0 THEN 'EMPTY_ACL'
            ELSE 'NON_EMPTY'
        END AS acl_state,
        COALESCE(pg_catalog.cardinality(d.defaclacl), -1) AS acl_cardinality,
        acl.grantee::bigint AS grantee_oid,
        CASE
            WHEN acl.grantee IS NULL THEN '<NO_ACL_ENTRY>'
            WHEN acl.grantee = 0 THEN 'PUBLIC(OID_0)'
            ELSE COALESCE(gr.rolname::text, 'OID_' || acl.grantee::text)
        END AS grantee_role,
        COALESCE(acl.privilege_type::text, '<NONE>') AS privilege_type,
        acl.is_grantable AS is_grantable,
        COALESCE(d.defaclacl::text, '<NULL>') AS raw_defaclacl_text
    FROM pg_catalog.pg_default_acl d
    LEFT JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace
    LEFT JOIN pg_catalog.pg_roles cr ON cr.oid = d.defaclrole
    LEFT JOIN LATERAL pg_catalog.aclexplode(d.defaclacl) AS acl ON true
    LEFT JOIN pg_catalog.pg_roles gr ON gr.oid = acl.grantee
    WHERE d.defaclnamespace = 0
       OR COALESCE(n.nspname::text, '') NOT IN ('pg_catalog', 'information_schema')
)
SELECT pg_catalog.jsonb_build_object(
    'capture_utc', to_char(pg_catalog.clock_timestamp() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'total_expanded_rows', count(*),
    'public_rows', count(*) FILTER (WHERE schema_name = 'public'),
    'private_rows', count(*) FILTER (WHERE schema_name = 'private'),
    'global_db_wide_rows', count(*) FILTER (WHERE namespace_oid = 0),
    'rows', COALESCE(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'db_name', db_name,
                'namespace_oid', namespace_oid,
                'schema_name', schema_name,
                'scope_bucket', scope_bucket,
                'creator_role', creator_role,
                'objtype', objtype,
                'acl_state', acl_state,
                'acl_cardinality', acl_cardinality,
                'grantee_oid', grantee_oid,
                'grantee_role', grantee_role,
                'privilege_type', privilege_type,
                'is_grantable', is_grantable,
                'raw_defaclacl_text', raw_defaclacl_text
            ) ORDER BY namespace_oid, schema_name, creator_role, objtype, grantee_oid NULLS FIRST, grantee_role, privilege_type, is_grantable NULLS FIRST
        ),
        '[]'::jsonb
    )
) AS cloud_a2_pg_default_acl
FROM defacl_rows;
```

### Exact Stage A Execution Commands *(Run ONLY After `GATE-AUTH-A`)*

```powershell
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot           = 'C:\Projects\LocalExchange'
$RestorePlanPath    = Join-Path $RepoRoot 'docs\stage5\cls05b2_isolated_restore_drill_plan.md'
$CollectionPlanPath = Join-Path $RepoRoot 'docs\stage5\cls05b4_2_default_acl_evidence_collection_plan.md'
if (-not (Test-Path -LiteralPath $RestorePlanPath -PathType Leaf))    { throw "MISSING_RESTORE_PLAN: $RestorePlanPath" }
if (-not (Test-Path -LiteralPath $CollectionPlanPath -PathType Leaf)) { throw "MISSING_COLLECTION_PLAN: $CollectionPlanPath" }

if (-not (Get-Command Write-LockedUtf8Lines -ErrorAction SilentlyContinue)) {
    $rLines = [System.IO.File]::ReadAllLines($RestorePlanPath, [System.Text.Encoding]::UTF8)
    $rS = -1; $rE = -1
    for ($ri = 0; $ri -lt $rLines.Length; $ri++) {
        if ($rLines[$ri] -match '^\s*```powershell\s*$' -and $rS -lt 0 -and $ri -gt 150) { $rS = $ri + 1; continue }
        if ($rS -gt 0 -and $rLines[$ri] -match '^\s*```\s*$' -and $ri -gt $rS) { $rE = $ri - 1; break }
    }
    $rExt = @($rLines[$rS..$rE])
    $rCut = -1
    for ($ri = 0; $ri -lt $rExt.Length; $ri++) { if ($rExt[$ri] -match '^\$drillStartUtc\s*=') { $rCut = $ri; break } }
    if ($rS -lt 0 -or $rE -le $rS -or $rCut -le 0) { throw "FAILED_TO_EXTRACT_CLS05B2_HELPERS: $RestorePlanPath" }
    . ([scriptblock]::Create(($rExt[0..($rCut - 1)] -join "`n")))
}
if (-not (Get-Command Initialize-StageEvidenceContext -ErrorAction SilentlyContinue)) {
    $cText = [System.IO.File]::ReadAllText($CollectionPlanPath, [System.Text.Encoding]::UTF8)
    $cMatch = [regex]::Match($cText, '(?ms)^# === CLS05B4_SHARED_HELPERS_BEGIN ===\r?\n(.*?)\r?\n^# === CLS05B4_SHARED_HELPERS_END ===')
    if (-not $cMatch.Success) { throw "FAILED_TO_EXTRACT_CLS05B4_HELPERS: $CollectionPlanPath" }
    . ([scriptblock]::Create($cMatch.Groups[1].Value))
}

$existingEvidDir = if (Test-Path Variable:evidDir) { [string]$evidDir } else { '' }
$existingStamp   = if (Test-Path Variable:stamp)   { [string]$stamp }   else { '' }
$ctx     = Initialize-StageEvidenceContext -EvidenceDir $existingEvidDir -RunStamp $existingStamp -RepoRoot $RepoRoot -SkipDockerCheck -SkipBackupPathCheck
$evidDir = $ctx.EvidDir
$stamp   = $ctx.RunStamp

# Materialize single-statement Query A1 and Query A2 SQL files under ACL-locked $evidDir (kept cleanly isolated from repo)
$a1SqlText = Get-MarkdownCodeBlockAfterHeading -MarkdownPath $CollectionPlanPath -HeadingPattern '^### Query A1' -Language 'sql'
$a2SqlText = Get-MarkdownCodeBlockAfterHeading -MarkdownPath $CollectionPlanPath -HeadingPattern '^### Query A2' -Language 'sql'

$a1Sql    = Join-Path $evidDir 'cloud_a1_identity_and_baseline.sql'
$a2Sql    = Join-Path $evidDir 'cloud_a2_pg_default_acl.sql'
$a1Out    = Join-Path $evidDir 'cloud_a1_identity_baseline.json'
$a2Out    = Join-Path $evidDir 'cloud_a2_pg_default_acl.json'
$a1ErrLog = Join-Path $evidDir 'stage_a1_stderr.log'
$a2ErrLog = Join-Path $evidDir 'stage_a2_stderr.log'

Write-EvidenceUtf8File -FilePath $a1Sql -Content $a1SqlText
Write-EvidenceUtf8File -FilePath $a2Sql -Content $a2SqlText

# Execute strictly read-only against linked project odfnltinkpjwsafvjbon with separated stdout/stderr/exit code + schema check
$a1Obj = Invoke-SupabaseReadOnlyJsonQuery `
    -PsExe $ctx.PsExe `
    -RepoRoot $ctx.RepoRoot `
    -SqlFilePath $a1Sql `
    -StdOutJsonPath $a1Out `
    -StdErrLogPath $a1ErrLog `
    -ExpectedWrapperKey 'cloud_a1_identity_baseline' `
    -RequiredProperties @('db_name', 'server_version_num', 'migrations_total', 'migrations_distinct', 'migrations_min', 'migrations_max', 'has_m41_20261226132352', 'has_m44_20261226180000', 'public_tables_count', 'secdef_public_private_count', 'realtime_tables') `
    -SchemaKind 'A1'

if ([string]$a1Obj.db_name -ne 'postgres' -or [int]$a1Obj.server_version_num -ne 170012) {
    throw "STAGE_A1_IDENTITY_MISMATCH: db=$($a1Obj.db_name) ver=$($a1Obj.server_version_num)"
}
if ([int]$a1Obj.migrations_total -ne 44 -or [int]$a1Obj.migrations_distinct -ne 44 -or
    [string]$a1Obj.migrations_min -ne '202611270001' -or [string]$a1Obj.migrations_max -ne '20261226180000' -or
    -not $a1Obj.has_m41_20261226132352 -or -not $a1Obj.has_m44_20261226180000) {
    throw "STAGE_A1_MIGRATION_MISMATCH: total=$($a1Obj.migrations_total) distinct=$($a1Obj.migrations_distinct) min=$($a1Obj.migrations_min) max=$($a1Obj.migrations_max)"
}
$rtList = @($a1Obj.realtime_tables)
if ([int]$a1Obj.public_tables_count -ne 29 -or [int]$a1Obj.secdef_public_private_count -ne 97 -or
    $rtList.Count -ne 1 -or [string]$rtList[0] -ne 'public.conversations') {
    throw "STAGE_A1_OBJECT_BASELINE_MISMATCH: tables=$($a1Obj.public_tables_count) secdef=$($a1Obj.secdef_public_private_count) rt=[$($rtList -join ',')]"
}

$a2Obj = Invoke-SupabaseReadOnlyJsonQuery `
    -PsExe $ctx.PsExe `
    -RepoRoot $ctx.RepoRoot `
    -SqlFilePath $a2Sql `
    -StdOutJsonPath $a2Out `
    -StdErrLogPath $a2ErrLog `
    -ExpectedWrapperKey 'cloud_a2_pg_default_acl' `
    -RequiredProperties @('capture_utc', 'total_expanded_rows', 'public_rows', 'private_rows', 'global_db_wide_rows', 'rows') `
    -SchemaKind 'A2'

Write-Host ("STAGE_A_PASS: evidDir={0} migrations={1} a2_rows={2} (public={3} private={4} global={5})" -f $evidDir, $a1Obj.migrations_total, $a2Obj.total_expanded_rows, $a2Obj.public_rows, $a2Obj.private_rows, $a2Obj.global_db_wide_rows)
```

*(Note: `cloud_a1_identity_and_baseline.sql` and `cloud_a2_pg_default_acl.sql` inside `$evidDir` contain strictly read-only metadata `SELECT` queries—zero secrets—or may be removed cleanly before running Section 6 manifest if only `.json`/`.log` outputs are retained, though neither triggers the Section 6 `.dump`/`.enc`/`roles.sql` secret filter.)*

### Stage A Output Files & Acceptance Criteria
- **Outputs (`$evidDir`):** `cloud_a1_identity_and_baseline.sql`, `cloud_a2_pg_default_acl.sql`, `cloud_a1_identity_baseline.json`, `cloud_a2_pg_default_acl.json`, `stage_a1_stderr.log`, `stage_a2_stderr.log`.
- **Criteria:** `db_name = 'postgres'`, `server_version_num = 170012`, `migrations_total = 44`, `migrations_distinct = 44`, `migrations_min = '202611270001'`, `migrations_max = '20261226180000'`, `has_m41_20261226132352 = true`, `migrations_31_to_44` lists all 14 expected versions, `public_tables_count = 29`, `secdef_public_private_count = 97`, `realtime_tables = ["public.conversations"]`; both JSON outputs pass strict CLI stdout separation (`Invoke-NativeChecked`, zero `2>&1`) and `ConvertFrom-Json` schema validation; `cloud_a2_pg_default_acl.json` provides exact ground truth for `public`, `private`, and `global_db_wide_rows`.

---

## 3. Stage B — Backup Integrity & Archive Evidence (`GATE-AUTH-B1` & `GATE-AUTH-B2 Required`)

### Secret Handling & Plaintext Workspace Isolation Rules
- **Backup Directory Untouched:** Never decrypt into or write inside `C:\LocalExchangeBackups`. Always mount `$BackupDir` `:ro` into `--network none` containers (`--pull=never`).
- **Interactive Passphrase Only:** Passphrase entered strictly interactively via `-DecryptOnly`'s `Read-Host -AsSecureString`; never written to disk, chat, environment variables, or logs.
- **Two Separate Directories:**
  - `$plainStageRoot = %TEMP%\lex_cls05b4_stageb_root_<stamp>\` (created and ACL-locked via `New-AclLockedDirectory` + `Assert-PathAclLockedToCurrentUser` before decryption) containing non-existing child `$plainStageTmp = Join-Path $plainStageRoot 'decrypted'` passed to `cls05b1 -DecryptOnly -DecryptOutputDir $plainStageTmp` (`cls05b1`'s `New-LockedDirectory` creates & ACL-locks `$plainStageTmp` cleanly without triggering pre-existing-directory refusal; holds decrypted `.dump` & `roles.sql` + `defacl_toc.list` transiently; **never inspect or print `roles.sql` or `TABLE DATA` contents**; all files wiped via `Clear-DrillTempFile` and `$plainStageRoot` removed recursively in `finally`).
  - `$evidDir` (`%TEMP%\lex_cls05b4_evidence_<stamp>\`, ACL-locked, holds non-secret TOC extracts, decoded `DEFAULT ACL` DDL, and `T15` / `sha256sum` logs).

### Stage B1 — Backup Hash Verification via `T15` & Linux `sha256sum` (`GATE-AUTH-B1`)

Run `cls05b2_static_validation_tests.ps1` (verifying `T15` `Assert-BackupHashesIntact` across all `4/4` + `4/4` files in `C:\LocalExchangeBackups` and full `26/26` suite) plus a `--network none`, `--pull=never`, collision-checked, ownership-tracked Docker helper (`lex_cls05b4_stageb_sha_<stamp>`), separating stdout, redacted stderr, and exit-code checks cleanly with guaranteed `try/finally` cleanup:

```powershell
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot           = 'C:\Projects\LocalExchange'
$RestorePlanPath    = Join-Path $RepoRoot 'docs\stage5\cls05b2_isolated_restore_drill_plan.md'
$CollectionPlanPath = Join-Path $RepoRoot 'docs\stage5\cls05b4_2_default_acl_evidence_collection_plan.md'
if (-not (Test-Path -LiteralPath $RestorePlanPath -PathType Leaf))    { throw "MISSING_RESTORE_PLAN: $RestorePlanPath" }
if (-not (Test-Path -LiteralPath $CollectionPlanPath -PathType Leaf)) { throw "MISSING_COLLECTION_PLAN: $CollectionPlanPath" }

if (-not (Get-Command Write-LockedUtf8Lines -ErrorAction SilentlyContinue)) {
    $rLines = [System.IO.File]::ReadAllLines($RestorePlanPath, [System.Text.Encoding]::UTF8)
    $rS = -1; $rE = -1
    for ($ri = 0; $ri -lt $rLines.Length; $ri++) {
        if ($rLines[$ri] -match '^\s*```powershell\s*$' -and $rS -lt 0 -and $ri -gt 150) { $rS = $ri + 1; continue }
        if ($rS -gt 0 -and $rLines[$ri] -match '^\s*```\s*$' -and $ri -gt $rS) { $rE = $ri - 1; break }
    }
    $rExt = @($rLines[$rS..$rE])
    $rCut = -1
    for ($ri = 0; $ri -lt $rExt.Length; $ri++) { if ($rExt[$ri] -match '^\$drillStartUtc\s*=') { $rCut = $ri; break } }
    if ($rS -lt 0 -or $rE -le $rS -or $rCut -le 0) { throw "FAILED_TO_EXTRACT_CLS05B2_HELPERS: $RestorePlanPath" }
    . ([scriptblock]::Create(($rExt[0..($rCut - 1)] -join "`n")))
}
if (-not (Get-Command Initialize-StageEvidenceContext -ErrorAction SilentlyContinue)) {
    $cText = [System.IO.File]::ReadAllText($CollectionPlanPath, [System.Text.Encoding]::UTF8)
    $cMatch = [regex]::Match($cText, '(?ms)^# === CLS05B4_SHARED_HELPERS_BEGIN ===\r?\n(.*?)\r?\n^# === CLS05B4_SHARED_HELPERS_END ===')
    if (-not $cMatch.Success) { throw "FAILED_TO_EXTRACT_CLS05B4_HELPERS: $CollectionPlanPath" }
    . ([scriptblock]::Create($cMatch.Groups[1].Value))
}

$existingEvidDir = if (Test-Path Variable:evidDir) { [string]$evidDir } else { '' }
$existingStamp   = if (Test-Path Variable:stamp)   { [string]$stamp }   else { '' }
$ctx     = Initialize-StageEvidenceContext -EvidenceDir $existingEvidDir -RunStamp $existingStamp -RepoRoot $RepoRoot
$evidDir = $ctx.EvidDir
$stamp   = $ctx.RunStamp

$b1StdoutLog = Join-Path $evidDir 'stage_b1_static_suite_with_t15.log'
$b1StderrLog = Join-Path $evidDir 'stage_b1_static_suite_stderr.log'
$b1ShaLog    = Join-Path $evidDir 'stage_b1_linux_sha256sum.log'
$b1ShaErrLog = Join-Path $evidDir 'stage_b1_linux_sha256sum.stderr.log'

$ownedStageB1 = New-DrillResourceTracker `
    -RunId $stamp `
    -NetworkName ('lex_cls05b4_unused_b1_net_' + $stamp) `
    -VolumeName ('lex_cls05b4_unused_b1_vol_' + $stamp) `
    -ContainerName ('lex_cls05b4_unused_b1_ctr_' + $stamp) `
    -Owner 'cls05b4'
$b1CleanupErrors = New-Object System.Collections.Generic.List[string]
$b1PrimaryError  = $null

try {
    Test-Cls05b4DockerCollisionFree -InvokeDocker $ctx.DockerRunner

    # 1. Execute offline static suite with T15 enabled via separated stdout/stderr/exit code (zero stream merging)
    $t15Res = Invoke-NativeChecked -ExePath $ctx.PsExe -ArgList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ctx.StaticTestPath)
    Write-EvidenceUtf8File -FilePath $b1StdoutLog -Content $t15Res.Stdout
    $t15ErrSafe = if ([string]::IsNullOrWhiteSpace($t15Res.Stderr)) { "<none>`n" } else { ((Format-SafeErrorExcerpt -Text $t15Res.Stderr -MaxLength 4000) + "`n") }
    Write-EvidenceUtf8File -FilePath $b1StderrLog -Content $t15ErrSafe

    if ($t15Res.ExitCode -ne 0) {
        throw "STAGE_B1_TESTS_OR_T15_FAILED (exit $($t15Res.ExitCode)): $(Format-SafeErrorExcerpt $t15Res.Stderr)"
    }
    if ($t15Res.Stdout -notmatch '(?m)^\[PASS\]\s+T15\b' -or $t15Res.Stdout -match '(?m)^\[FAIL\]') {
        throw 'STAGE_B1_T15_NOT_VERIFIED: Static suite did not report PASS for T15 or emitted FAIL.'
    }

    # 2. Execute independent --network none Linux sha256sum verification on C:\LocalExchangeBackups (:ro)
    $shaRes = Invoke-OwnedEphemeralDockerHelper `
        -Tracker $ownedStageB1 `
        -HelperName ('lex_cls05b4_stageb_sha_' + $stamp) `
        -CreateBodyArgs @('-v', "$($ctx.BackupDir):/bk:ro", '-w', '/bk', '--entrypoint', 'sha256sum', $ctx.PgImage, '-c', 'SHA256SUMS.txt') `
        -InvokeDocker $ctx.DockerRunner
    Write-EvidenceUtf8File -FilePath $b1ShaLog    -Content $shaRes.Stdout
    $shaErrSafe = if ([string]::IsNullOrWhiteSpace($shaRes.Stderr)) { "<none>`n" } else { ((Format-SafeErrorExcerpt -Text $shaRes.Stderr -MaxLength 4000) + "`n") }
    Write-EvidenceUtf8File -FilePath $b1ShaErrLog -Content $shaErrSafe

    if ($shaRes.ExitCode -ne 0) {
        throw "STAGE_B1_LINUX_SHA256SUM_FAILED (exit $($shaRes.ExitCode)): $(Format-SafeErrorExcerpt $shaRes.Stderr)"
    }
}
catch {
    $b1PrimaryError = $_
}
finally {
    try {
        Remove-OwnedDrillResources -Tracker $ownedStageB1 -CleanupErrors $b1CleanupErrors -InvokeDocker $ctx.DockerRunner
    } catch {
        $b1CleanupErrors.Add("STAGE_B1_CLEANUP_EX: $($_.Exception.Message)")
    }
    try {
        Assert-DirectoryTreeAclLocked -DirPath $evidDir -DisallowSubdirectories
    } catch {
        $b1CleanupErrors.Add("STAGE_B1_EVID_ACL_EX: $($_.Exception.Message)")
    }
}

if ($null -ne $b1PrimaryError -and $b1CleanupErrors.Count -gt 0) {
    throw ("STAGE_B1_AND_CLEANUP_FAILED | OriginalError=[$($b1PrimaryError.Exception.Message)] | CleanupErrors=[$($b1CleanupErrors -join ' ; ')]")
}
if ($null -ne $b1PrimaryError) { throw $b1PrimaryError }
if ($b1CleanupErrors.Count -gt 0) { throw ("STAGE_B1_CLEANUP_FAILED: " + ($b1CleanupErrors -join ' | ')) }
Write-Host "STAGE_B1_PASS: T15 static suite + Linux sha256sum verified; evidDir=$evidDir"
```

### Stage B2 — Operator Decryption, Preserved `pg_restore --list` & Decoded `DEFAULT ACL` SQL (`GATE-AUTH-B2`)

```powershell
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot           = 'C:\Projects\LocalExchange'
$RestorePlanPath    = Join-Path $RepoRoot 'docs\stage5\cls05b2_isolated_restore_drill_plan.md'
$CollectionPlanPath = Join-Path $RepoRoot 'docs\stage5\cls05b4_2_default_acl_evidence_collection_plan.md'
if (-not (Test-Path -LiteralPath $RestorePlanPath -PathType Leaf))    { throw "MISSING_RESTORE_PLAN: $RestorePlanPath" }
if (-not (Test-Path -LiteralPath $CollectionPlanPath -PathType Leaf)) { throw "MISSING_COLLECTION_PLAN: $CollectionPlanPath" }

if (-not (Get-Command Write-LockedUtf8Lines -ErrorAction SilentlyContinue)) {
    $rLines = [System.IO.File]::ReadAllLines($RestorePlanPath, [System.Text.Encoding]::UTF8)
    $rS = -1; $rE = -1
    for ($ri = 0; $ri -lt $rLines.Length; $ri++) {
        if ($rLines[$ri] -match '^\s*```powershell\s*$' -and $rS -lt 0 -and $ri -gt 150) { $rS = $ri + 1; continue }
        if ($rS -gt 0 -and $rLines[$ri] -match '^\s*```\s*$' -and $ri -gt $rS) { $rE = $ri - 1; break }
    }
    $rExt = @($rLines[$rS..$rE])
    $rCut = -1
    for ($ri = 0; $ri -lt $rExt.Length; $ri++) { if ($rExt[$ri] -match '^\$drillStartUtc\s*=') { $rCut = $ri; break } }
    if ($rS -lt 0 -or $rE -le $rS -or $rCut -le 0) { throw "FAILED_TO_EXTRACT_CLS05B2_HELPERS: $RestorePlanPath" }
    . ([scriptblock]::Create(($rExt[0..($rCut - 1)] -join "`n")))
}
if (-not (Get-Command Initialize-StageEvidenceContext -ErrorAction SilentlyContinue)) {
    $cText = [System.IO.File]::ReadAllText($CollectionPlanPath, [System.Text.Encoding]::UTF8)
    $cMatch = [regex]::Match($cText, '(?ms)^# === CLS05B4_SHARED_HELPERS_BEGIN ===\r?\n(.*?)\r?\n^# === CLS05B4_SHARED_HELPERS_END ===')
    if (-not $cMatch.Success) { throw "FAILED_TO_EXTRACT_CLS05B4_HELPERS: $CollectionPlanPath" }
    . ([scriptblock]::Create($cMatch.Groups[1].Value))
}

$existingEvidDir = if (Test-Path Variable:evidDir) { [string]$evidDir } else { '' }
$existingStamp   = if (Test-Path Variable:stamp)   { [string]$stamp }   else { '' }
$ctx     = Initialize-StageEvidenceContext -EvidenceDir $existingEvidDir -RunStamp $existingStamp -RepoRoot $RepoRoot
$evidDir = $ctx.EvidDir
$stamp   = $ctx.RunStamp

$plainStageRoot  = Join-Path $env:TEMP ("lex_cls05b4_stageb_root_" + $stamp)
$plainStageTmp   = Join-Path $plainStageRoot 'decrypted'
$ownedStageB     = New-DrillResourceTracker `
    -RunId $stamp `
    -NetworkName ('lex_cls05b4_unused_b2_net_' + $stamp) `
    -VolumeName ('lex_cls05b4_unused_b2_vol_' + $stamp) `
    -ContainerName ('lex_cls05b4_unused_b2_ctr_' + $stamp) `
    -Owner 'cls05b4'
$b2CleanupErrors = New-Object System.Collections.Generic.List[string]
$b2PrimaryError  = $null

try {
    $preHashes = Assert-BackupHashesIntact -PostDir $ctx.BackupDir -PrevDir $ctx.PrevBkDir
    if ($preHashes.Count -gt 0) {
        throw ("STAGE_B2_PREHASH_FAILED: " + ($preHashes -join ' | '))
    }
    Test-Cls05b4DockerCollisionFree -InvokeDocker $ctx.DockerRunner
    if ((Test-Path -LiteralPath $plainStageRoot) -or (Test-Path -LiteralPath $plainStageTmp)) {
        throw "STAGE_B2_PREEXISTING_TEMP_PATH: Staging temp workspace already exists ($plainStageRoot)."
    }

    # Secure ACL-locked parent workspace inside try so cleanup ALWAYS runs, keeping child $plainStageTmp non-existent for cls05b1 -DecryptOnly
    [void](New-AclLockedDirectory -DirPath $plainStageRoot)
    Assert-PathAclLockedToCurrentUser -PathToCheck $plainStageRoot -ExpectDirectory
    if (Test-Path -LiteralPath $plainStageTmp) {
        throw "STAGE_B2_PREEXISTING_DECRYPT_DIR: Refusing pre-existing decrypt output directory: $plainStageTmp"
    }

    # 1. Interactive -DecryptOnly into non-existent $plainStageTmp inside secured $plainStageRoot (cls05b1 creates & ACL-locks $plainStageTmp; zero passphrase env/args)
    & $ctx.PsExe -NoProfile -ExecutionPolicy Bypass -File $ctx.B1CapturePath -DecryptOnly -DecryptOutputDir $plainStageTmp
    if ($LASTEXITCODE -ne 0) { throw "STAGE_B2_DECRYPT_FAILED (exit $LASTEXITCODE)" }

    foreach ($item in @(Get-ChildItem -LiteralPath $plainStageTmp -Recurse -Force)) {
        if (-not $item.PSIsContainer) { Set-EvidenceFileAclLocked -FilePath $item.FullName }
    }
    Assert-DirectoryTreeAclLocked -DirPath $plainStageRoot
    Assert-DirectoryTreeAclLocked -DirPath $plainStageTmp -DisallowSubdirectories

    # 2. Extract non-secret TOC via --network none ownership-tracked helper -> verify 15 headers + 1892 entries
    $tocRes = Invoke-OwnedEphemeralDockerHelper `
        -Tracker $ownedStageB `
        -HelperName ('lex_cls05b4_stageb_toc_' + $stamp) `
        -CreateBodyArgs @(
            '-v', "${plainStageTmp}:/bk:ro", '--entrypoint', 'pg_restore',
            $ctx.PgImage, '--list', '/bk/localexchange_cloud_post_cls04_20261227.dump'
        ) -InvokeDocker $ctx.DockerRunner
    $tocErrSafe = if ([string]::IsNullOrWhiteSpace($tocRes.Stderr)) { "<none>`n" } else { ((Format-SafeErrorExcerpt -Text $tocRes.Stderr -MaxLength 4000) + "`n") }
    Write-EvidenceUtf8File -FilePath (Join-Path $evidDir 'stage_b2_toc_stderr.log') -Content $tocErrSafe
    if ($tocRes.ExitCode -ne 0) { throw "STAGE_B2_TOC_FAILED (exit $($tocRes.ExitCode)): $(Format-SafeErrorExcerpt $tocRes.Stderr)" }

    $tocLines = @($tocRes.Stdout -split "\r?\n")
    $hdrCnt = @($tocLines | Where-Object { $_ -match '^;' }).Count
    $entCnt = @($tocLines | Where-Object { $_ -notmatch '^;' -and $_.Trim() -ne '' }).Count
    if ($hdrCnt -ne 15 -or $entCnt -ne 1892) {
        throw "STAGE_B2_TOC_COUNT_MISMATCH: headers=$hdrCnt entries=$entCnt"
    }

    $nonDataToc = @($tocLines | Where-Object { $_ -notmatch '^\d+;\s+\d+\s+\d+\s+TABLE DATA\b' })
    Write-EvidenceUtf8Lines -FilePath (Join-Path $evidDir 'stage_b2_toc_non_data_entries.txt') -Lines $nonDataToc

    $defAclTocLines = @($tocLines | Where-Object { $_ -match '^\d+;\s+\d+\s+\d+\s+DEFAULT ACL\b' })
    Write-EvidenceUtf8Lines -FilePath (Join-Path $evidDir 'stage_b2_toc_default_acl_entries.txt') -Lines $defAclTocLines

    $post30Markers = @($tocLines | Where-Object {
        $_ -match '^;|SCHEMA - private|account_deletion_requests|account_deletion_reauth_challenges|account_deletion_worker_leases|FUNCTION private |PUBLICATION TABLE supabase_realtime|schema_migrations'
    })
    Write-EvidenceUtf8Lines -FilePath (Join-Path $evidDir 'stage_b2_toc_post44_markers.txt') -Lines $post30Markers

    # 3. Decode ONLY DEFAULT ACL TOC entries & enforce strict ALTER DEFAULT PRIVILEGES SQL allowlist
    $defAclListPath = Join-Path $plainStageTmp 'defacl_toc.list'
    Write-EvidenceUtf8Lines -FilePath $defAclListPath -Lines $defAclTocLines

    if ($defAclTocLines.Count -gt 0) {
        $decAclRes = Invoke-OwnedEphemeralDockerHelper `
            -Tracker $ownedStageB `
            -HelperName ('lex_cls05b4_stageb_defacl_ddl_' + $stamp) `
            -CreateBodyArgs @(
                '-v', "${plainStageTmp}:/bk:ro", '--entrypoint', 'pg_restore',
                $ctx.PgImage, '--use-list=/bk/defacl_toc.list', '--file=-',
                '/bk/localexchange_cloud_post_cls04_20261227.dump'
            ) -InvokeDocker $ctx.DockerRunner
        $decErrSafe = if ([string]::IsNullOrWhiteSpace($decAclRes.Stderr)) { "<none>`n" } else { ((Format-SafeErrorExcerpt -Text $decAclRes.Stderr -MaxLength 4000) + "`n") }
        Write-EvidenceUtf8File -FilePath (Join-Path $evidDir 'stage_b2_defacl_ddl_stderr.log') -Content $decErrSafe
        if ($decAclRes.ExitCode -ne 0) { throw "STAGE_B2_DECODE_DEFACL_FAILED (exit $($decAclRes.ExitCode)): $(Format-SafeErrorExcerpt $decAclRes.Stderr)" }

        $decodedSqlLines = @($decAclRes.Stdout -split "\r?\n")
        $allowCheck = Test-DecodedDefaultAclSqlAllowlist -SqlLines $decodedSqlLines -ExpectedTocEntryCount $defAclTocLines.Count
        Write-EvidenceUtf8Lines -FilePath (Join-Path $evidDir 'stage_b2_archive_decoded_default_acl.sql') -Lines $decodedSqlLines
        Write-Host ("STAGE_B2_DDL_ALLOWLIST_OK: headers={0} defacl_statements={1}" -f $allowCheck.HeaderStatementCount, $allowCheck.DefaultAclStatementCount)
    } else {
        Write-EvidenceUtf8Lines -FilePath (Join-Path $evidDir 'stage_b2_archive_decoded_default_acl.sql') -Lines @('-- ZERO DEFAULT ACL TOC ENTRIES IN ARCHIVE')
    }
}
catch {
    $b2PrimaryError = $_
}
finally {
    try {
        Remove-OwnedDrillResources -Tracker $ownedStageB -CleanupErrors $b2CleanupErrors -InvokeDocker $ctx.DockerRunner
    } catch {
        $b2CleanupErrors.Add("STAGE_B2_DOCKER_CLEANUP_EX: $($_.Exception.Message)")
    }
    if (Test-Path -LiteralPath $plainStageRoot) {
        $plainFiles = @()
        try {
            $plainFiles = @(Get-ChildItem -LiteralPath $plainStageRoot -Recurse -File -Force -ErrorAction Stop)
        } catch {
            $b2CleanupErrors.Add("STAGE_B2_ENUM_PLAIN_EX ($plainStageRoot): $($_.Exception.Message)")
        }
        foreach ($pf in $plainFiles) {
            try {
                Clear-DrillTempFile -PathToWipe $pf.FullName
            } catch {
                $b2CleanupErrors.Add("STAGE_B2_WIPE_FILE_EX ($($pf.FullName)): $($_.Exception.Message)")
            }
        }
        try {
            Remove-Item -LiteralPath $plainStageRoot -Recurse -Force -ErrorAction Stop
        } catch {
            $b2CleanupErrors.Add("STAGE_B2_RM_PLAIN_DIR_EX ($plainStageRoot): $($_.Exception.Message)")
        }
        if ((Test-Path -LiteralPath $plainStageTmp) -or (Test-Path -LiteralPath $plainStageRoot)) {
            $b2CleanupErrors.Add("STAGE_B2_PLAIN_DIR_RESIDUAL: $plainStageRoot still exists after cleanup.")
        }
    }
    try {
        foreach ($bf in (Assert-BackupHashesIntact -PostDir $ctx.BackupDir -PrevDir $ctx.PrevBkDir)) {
            $b2CleanupErrors.Add($bf)
        }
    } catch {
        $b2CleanupErrors.Add("STAGE_B2_POSTHASH_EX: $($_.Exception.Message)")
    }
    try {
        Assert-DirectoryTreeAclLocked -DirPath $evidDir -DisallowSubdirectories
    } catch {
        $b2CleanupErrors.Add("STAGE_B2_EVID_ACL_EX: $($_.Exception.Message)")
    }
}

if ($null -ne $b2PrimaryError -and $b2CleanupErrors.Count -gt 0) {
    throw ("STAGE_B2_AND_CLEANUP_FAILED | OriginalError=[$($b2PrimaryError.Exception.Message)] | CleanupErrors=[$($b2CleanupErrors -join ' ; ')]")
}
if ($null -ne $b2PrimaryError) { throw $b2PrimaryError }
if ($b2CleanupErrors.Count -gt 0) { throw ("STAGE_B2_CLEANUP_FAILED: " + ($b2CleanupErrors -join ' | ')) }
Write-Host "STAGE_B2_PASS: Non-secret TOC & allowlist-validated DEFAULT ACL DDL saved; plaintext wiped ($plainStageRoot absent); evidDir=$evidDir"
```

### Stage B Output Files, Cleanup & Archive-vs-Cloud Comparison Criteria
- **Outputs (`$evidDir`):** `stage_b1_static_suite_with_t15.log`, `stage_b1_static_suite_stderr.log`, `stage_b1_linux_sha256sum.log`, `stage_b1_linux_sha256sum.stderr.log`, `stage_b2_toc_non_data_entries.txt`, `stage_b2_toc_default_acl_entries.txt`, `stage_b2_toc_post44_markers.txt`, `stage_b2_toc_stderr.log`, `stage_b2_archive_decoded_default_acl.sql`, `stage_b2_defacl_ddl_stderr.log`.
- **Comparison Criterion (Archive vs Cloud Stage A):** Every `ALTER DEFAULT PRIVILEGES` statement in `stage_b2_archive_decoded_default_acl.sql` must pass `Test-DecodedDefaultAclSqlAllowlist` and reconcile 1:1 with `cloud_a2_pg_default_acl.json` (accounting explicitly for PostgreSQL `pg_dump` `acldefault()` omission/inclusion behavior on `(postgres, 'f')` / `PUBLIC`). `stage_b2_toc_post44_markers.txt` must show `account_deletion_*` tables (`#37–#39`), `private` schema & `private.*` functions, and `PUBLICATION TABLE supabase_realtime public conversations`.
- **Guaranteed Cleanup (`finally`):** Every file under `$plainStageRoot` / `$plainStageTmp` (including `.dump`, `roles.sql`, `defacl_toc.list`) is wiped via `Clear-DrillTempFile` (`ReadOnly` clear + zero-fill + `Remove-Item`), `$plainStageRoot` & `$plainStageTmp` confirmed absent, helper containers (`lex_cls05b4_stageb_*`) removed/absent-checked via `Remove-OwnedDrillResources`, `$evidDir` tree ACLs validated, and `Assert-BackupHashesIntact` re-confirmed `0` failures without masking `$b2PrimaryError`.

---

## 4. Stage C — Isolated PostgreSQL `17.12` Lifecycle (`GATE-AUTH-C Required`)

Execute strictly inside an ephemeral `--internal` Docker network (`lex_cls05b2_drill_net`), dedicated volume (`lex_cls05b2_drill_pgvol`), and container (`lex_cls05b2_drill_pg17` using cached `--pull=never` `public.ecr.aws/supabase/postgres:17.12.0.002` with `-c cron.database_name=lex_cls05b2_restore_db`), keeping `$Post44DefaultAclEvidenceVerified = $false`.

### Extended Non-Mutating Capture SQL (`02b_capture_defacl_extended.sql`)
Execute **alongside** (without replacing or modifying) the existing plan's `02a_capture_defacl.sql` (`L1671–L1698`) at every Stage C checkpoint so both the plan's `defacl_*.log` outputs and exhaustive `public` / `private` / `<GLOBAL_DB_WIDE>` (`defaclnamespace = 0`) / all other non-system schema JSON snapshots (`OTHER_SCHEMA`, including `graphql` and `graphql_public`)—preserving `grantee_oid`, `scope_bucket`, and `is_grantable` tiebreak ordering consistent with `Query A2`—are captured cleanly:

```sql
WITH defacl_ext_rows AS (
    SELECT
        pg_catalog.current_database() AS db_name,
        pg_catalog.current_setting('server_version_num')::int AS server_version_num,
        d.defaclnamespace::oid::bigint AS namespace_oid,
        CASE
            WHEN d.defaclnamespace = 0 THEN '<GLOBAL_DB_WIDE>'
            ELSE COALESCE(n.nspname::text, 'OID_' || d.defaclnamespace::oid::text)
        END AS schema_name,
        CASE
            WHEN d.defaclnamespace = 0 THEN 'GLOBAL_DB_WIDE'
            WHEN n.nspname = 'public' THEN 'PRIMARY_PUBLIC'
            WHEN n.nspname = 'private' THEN 'PRIVATE_SCHEMA'
            ELSE 'OTHER_SCHEMA'
        END AS scope_bucket,
        COALESCE(cr.rolname::text, 'OID_' || d.defaclrole::oid::text) AS creator_role,
        d.defaclobjtype::text AS objtype,
        CASE
            WHEN d.defaclacl IS NULL THEN 'NULL_DEFAULT'
            WHEN pg_catalog.cardinality(d.defaclacl) = 0 THEN 'EMPTY_ACL'
            ELSE 'NON_EMPTY'
        END AS acl_state,
        COALESCE(pg_catalog.cardinality(d.defaclacl), -1) AS acl_cardinality,
        acl.grantee::bigint AS grantee_oid,
        CASE
            WHEN acl.grantee IS NULL THEN '<NO_ACL_ENTRY>'
            WHEN acl.grantee = 0 THEN 'PUBLIC(OID_0)'
            ELSE COALESCE(gr.rolname::text, 'OID_' || acl.grantee::text)
        END AS grantee_role,
        COALESCE(acl.privilege_type::text, '<NONE>') AS privilege_type,
        acl.is_grantable AS is_grantable,
        COALESCE(d.defaclacl::text, '<NULL>') AS raw_defaclacl_text
    FROM pg_catalog.pg_default_acl d
    LEFT JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace
    LEFT JOIN pg_catalog.pg_roles cr ON cr.oid = d.defaclrole
    LEFT JOIN LATERAL pg_catalog.aclexplode(d.defaclacl) AS acl ON true
    LEFT JOIN pg_catalog.pg_roles gr ON gr.oid = acl.grantee
    WHERE d.defaclnamespace = 0
       OR COALESCE(n.nspname::text, '') NOT IN ('pg_catalog', 'information_schema')
)
SELECT pg_catalog.jsonb_build_object(
    'db_name', pg_catalog.current_database(),
    'server_version_num', pg_catalog.current_setting('server_version_num')::int,
    'capture_utc', to_char(pg_catalog.clock_timestamp() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'row_count', count(*),
    'rows', COALESCE(
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'namespace_oid', namespace_oid,
                'schema_name', schema_name,
                'scope_bucket', scope_bucket,
                'creator_role', creator_role,
                'objtype', objtype,
                'acl_state', acl_state,
                'acl_cardinality', acl_cardinality,
                'grantee_oid', grantee_oid,
                'grantee_role', grantee_role,
                'privilege_type', privilege_type,
                'is_grantable', is_grantable,
                'raw_defaclacl_text', raw_defaclacl_text
            ) ORDER BY namespace_oid, schema_name, creator_role, objtype, grantee_oid NULLS FIRST, grantee_role, privilege_type, is_grantable NULLS FIRST
        ),
        '[]'::jsonb
    )
) AS defacl_extended_snapshot
FROM defacl_ext_rows;
```

### Stage C Checkpoints (`C1`–`C5`)

| Checkpoint | Timing & Target DB | Commands Executed (`ON_ERROR_STOP=1` via `/drill/exec_tool.sh` on `localhost:5432`) | Expected Evidence Files | Checkpoint Acceptance Criteria |
|---|---|---|---|---|
| **C1: PostgreSQL Initialization** | Immediately after container isolation verify (`PublishAllPorts == false`, `PortBindings == {}`, `Internal == true`), TCP `pg_isready` + `psql` `pg_is_in_recovery()` readiness, `00_check_ver.sql` (`170012`), and `00a_check_superusers.sql` on **`postgres`** DB. | Run `/drill/02a_capture_defacl.sql` and `/drill/02b_capture_defacl_extended.sql` against `-d postgres`. | - `$defAclDiagDir\defacl_postgres_initdb.log`<br>- `$evidDir\stage_c1_postgres_initdb_ext.json`<br>- `$evidDir\stage_c1_superusers_ver.log` | `170012` verified; `postgres` and `supabase_admin` both hold `rolsuper = true`; container `initdb` `pg_default_acl` baseline captured without dropping `{}`/`NULL`. |
| **C2: Template & Pre-Reset State** | Immediately after `01_createdb.sql` (`CREATE DATABASE lex_cls05b2_restore_db TEMPLATE template0` & `lex_cls05b2_test_db TEMPLATE template0`) + `roles_filtered.sql` / `roles_filtered_test.sql`, **strictly before** `02_acl_reset.sql`. | Run `/drill/02a_capture_defacl.sql` (on `$DrillDb`) and `/drill/02b_capture_defacl_extended.sql` (on `$DrillDb` and `$TestDb`). | - `$defAclDiagDir\defacl_template0_pre_reset.log`<br>- `$evidDir\stage_c2_restoredb_pre_reset_ext.json`<br>- `$evidDir\stage_c2_testdb_pre_reset_ext.json` | Establishes whether `TEMPLATE template0` carries `0` rows or any container-inherited `pg_default_acl` entries; proves `roles_filtered.sql` / `roles_filtered_test.sql` created no unexpected default ACL entries and executed with `0` errors. |
| **C3: Post-ACL-Reset State** | Immediately after running all `6` `ALTER DEFAULT PRIVILEGES ... REVOKE ALL` statements (`02_acl_reset.sql` `L1661–L1668`) on **`$DrillDb`** and **`$TestDb`**, **before** `pg_restore`. | Execute `/drill/02_acl_reset.sql` on `$DrillDb` & `$TestDb`, then run `/drill/02a_capture_defacl.sql` (`$DrillDb`) & `/drill/02b_capture_defacl_extended.sql` (`$DrillDb` & `$TestDb`). | - `$defAclDiagDir\defacl_post_reset.log`<br>- `$evidDir\stage_c3_restoredb_post_reset_ext.json`<br>- `$evidDir\stage_c3_testdb_post_reset_ext.json` | `0` entries for `PUBLIC (OID 0)`, `anon`, `authenticated`, or `service_role` on `'r'`, `'S'`, or `'f'` in `public`, `private`, or `<GLOBAL_DB_WIDE>` for `postgres` or `supabase_admin`; `EMPTY_ACL` `{}` rows explicitly observable (`acl_cardinality = 0`); `supabase_admin` `'f'` holds at most `{}` or `{supabase_admin=X/supabase_admin}`. |
| **C4: Post-Restore State (`$DrillDb`)** | Immediately after `pg_restore -h localhost -p 5432 -U supabase_admin -d lex_cls05b2_restore_db --no-tablespaces --exit-on-error -v ...` exits `0` with `0` `(ERROR\|FATAL\|WARNING):` lines. | Run `/drill/02a_capture_defacl.sql` and `/drill/02b_capture_defacl_extended.sql` against `-d lex_cls05b2_restore_db`. | - `$defAclDiagDir\defacl_post_restore.log`<br>- `$evidDir\stage_c4_restoredb_post_restore_ext.json`<br>- `$evidDir\stage_c4_pg_restore_status.log` *(counts & exit code only; no raw stderr PII)* | Matches reconciled Stage A/B post-`#44` Cloud baseline; `0` `PUBLIC (OID 0)` rows in `public` (and `private`/`<GLOBAL_DB_WIDE>`); creators limited to `('postgres','supabase_admin')`; `0` `is_grantable = true`; zero `initdb` residual privileges. |
| **C5: Clean Twin Test Database (`$TestDb`)** | Immediately after `pg_restore --no-tablespaces --exit-on-error -v ...` completes cleanly on **`lex_cls05b2_test_db`** (`cron.database_name` pinned to `$DrillDb`). | Run `/drill/02b_capture_defacl_extended.sql` and baseline `/drill/04_row_sig.sql` against `-d lex_cls05b2_test_db`. | - `$evidDir\stage_c5_testdb_post_restore_ext.json`<br>- `$evidDir\stage_c5_testdb_row_sig_baseline.log` | `$TestDb` `pg_default_acl` snapshot equals `$DrillDb` Checkpoint C4; `0` `pg_cron` ticks (`CRON_BG\|0:0\|`); `04_row_sig.sql` `[CATALOG]` hash incorporates `pg_default_acl` for both `public` and `private` deterministically. |

### Exact Stage C & Stage D Orchestrator Wrapper (`GATE-AUTH-C` & Interactive `GATE-AUTH-D` Fail-Closed Gate)

Run ONLY after `GATE-AUTH-C` authorization. This wrapper never edits [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md), keeps `$Post44DefaultAclEvidenceVerified = $false`, enforces `Test-Cls05b4DockerCollisionFree` before creating Docker resources, captures `C1`–`C5` (including schema-validated `02b_capture_defacl_extended.sql` JSON snapshots), pauses at explicit **`GATE-AUTH-D`** interactive confirmation (`AUTHORIZE_STAGE_D`) before running Stage D assertions inside the running container, and unconditionally removes owned Docker objects + wipes `$drillTmp` plaintext inside `finally`:

```powershell
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot           = 'C:\Projects\LocalExchange'
$RestorePlanPath    = Join-Path $RepoRoot 'docs\stage5\cls05b2_isolated_restore_drill_plan.md'
$CollectionPlanPath = Join-Path $RepoRoot 'docs\stage5\cls05b4_2_default_acl_evidence_collection_plan.md'
if (-not (Test-Path -LiteralPath $RestorePlanPath -PathType Leaf))    { throw "MISSING_RESTORE_PLAN: $RestorePlanPath" }
if (-not (Test-Path -LiteralPath $CollectionPlanPath -PathType Leaf)) { throw "MISSING_COLLECTION_PLAN: $CollectionPlanPath" }

if (-not (Get-Command Write-LockedUtf8Lines -ErrorAction SilentlyContinue)) {
    $rLines = [System.IO.File]::ReadAllLines($RestorePlanPath, [System.Text.Encoding]::UTF8)
    $rS = -1; $rE = -1
    for ($ri = 0; $ri -lt $rLines.Length; $ri++) {
        if ($rLines[$ri] -match '^\s*```powershell\s*$' -and $rS -lt 0 -and $ri -gt 150) { $rS = $ri + 1; continue }
        if ($rS -gt 0 -and $rLines[$ri] -match '^\s*```\s*$' -and $ri -gt $rS) { $rE = $ri - 1; break }
    }
    $rExt = @($rLines[$rS..$rE])
    $rCut = -1
    for ($ri = 0; $ri -lt $rExt.Length; $ri++) { if ($rExt[$ri] -match '^\$drillStartUtc\s*=') { $rCut = $ri; break } }
    if ($rS -lt 0 -or $rE -le $rS -or $rCut -le 0) { throw "FAILED_TO_EXTRACT_CLS05B2_HELPERS: $RestorePlanPath" }
    . ([scriptblock]::Create(($rExt[0..($rCut - 1)] -join "`n")))
}
if (-not (Get-Command Initialize-StageEvidenceContext -ErrorAction SilentlyContinue)) {
    $cText = [System.IO.File]::ReadAllText($CollectionPlanPath, [System.Text.Encoding]::UTF8)
    $cMatch = [regex]::Match($cText, '(?ms)^# === CLS05B4_SHARED_HELPERS_BEGIN ===\r?\n(.*?)\r?\n^# === CLS05B4_SHARED_HELPERS_END ===')
    if (-not $cMatch.Success) { throw "FAILED_TO_EXTRACT_CLS05B4_HELPERS: $CollectionPlanPath" }
    . ([scriptblock]::Create($cMatch.Groups[1].Value))
}

$existingEvidDir = if (Test-Path Variable:evidDir) { [string]$evidDir } else { '' }
$existingStamp   = if (Test-Path Variable:stamp)   { [string]$stamp }   else { '' }
$ctx           = Initialize-StageEvidenceContext -EvidenceDir $existingEvidDir -RunStamp $existingStamp -RepoRoot $RepoRoot
$evidDir       = $ctx.EvidDir
$stamp         = $ctx.RunStamp
$drillTmp      = Join-Path $env:TEMP ('lex_cls05b2_drill_' + $stamp)
$defAclDiagDir = Join-Path $env:TEMP ('lex_cls05b2_defacl_evidence_' + $stamp)
$ownedStageCD  = New-DrillResourceTracker -RunId $stamp -NetworkName $DrillNet -VolumeName $DrillVol -ContainerName $DrillCtr -Owner 'cls05b2'
$cdCleanupErrs = New-Object System.Collections.Generic.List[string]
$cdPrimaryErr  = $null
$ephemeralPgPw = $null
$preservedErr  = $null

$invokeExtSnapshot = {
    param([string]$TargetDb, [string]$OutJsonName)
    $qRes = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @(
        'exec', $DrillCtr, 'sh', '/drill/exec_tool.sh',
        'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $TargetDb,
        '-X', '-At', '-v', 'ON_ERROR_STOP=1', '-f', '/drill/02b_capture_defacl_extended.sql'
    )
    if ($qRes.ExitCode -ne 0) {
        throw "STAGE_C_02B_FAILED ($TargetDb, exit $($qRes.ExitCode)): $(Format-SafeErrorExcerpt $qRes.Stderr)"
    }
    $parsedExt = ConvertFrom-CliJsonPayload `
        -Stdout $qRes.Stdout `
        -Stderr $qRes.Stderr `
        -ExpectedWrapperKey 'defacl_extended_snapshot' `
        -RequiredProperties @('db_name', 'server_version_num', 'capture_utc', 'row_count', 'rows') `
        -ErrorPrefix 'STAGE_C_02B'
    Test-DefAclSnapshotSchema -Obj $parsedExt.Payload -Mode 'StageC'
    Write-EvidenceUtf8File -FilePath (Join-Path $evidDir $OutJsonName) -Content $parsedExt.CanonicalJson
    return $parsedExt.Payload
}

try {
    $preFails = Assert-BackupHashesIntact -PostDir $ctx.BackupDir -PrevDir $ctx.PrevBkDir
    if ($preFails.Count -gt 0) { throw ("STAGE_C_PREHASH_FAILED: " + ($preFails -join ' | ')) }
    Test-DrillCollisionFree -Tracker $ownedStageCD -InvokeDocker $ctx.DockerRunner
    Test-Cls05b4DockerCollisionFree -InvokeDocker $ctx.DockerRunner

    # Pre-verify offline SHA256SUMS.txt + interactive -DecryptOnly + per-file ACL locking
    $shaRes = Invoke-OwnedEphemeralDockerHelper -Tracker $ownedStageCD -HelperName $DrillHelperSha -CreateBodyArgs @(
        '-v', "$($ctx.BackupDir):/bk:ro", '-w', '/bk', '--entrypoint', 'sha256sum', $ctx.PgImage, '-c', 'SHA256SUMS.txt'
    ) -InvokeDocker $ctx.DockerRunner
    if ($shaRes.ExitCode -ne 0) { throw "STAGE_C_SHA256SUM_FAILED: $(Format-SafeErrorExcerpt $shaRes.Stderr)" }

    & $ctx.PsExe -NoProfile -ExecutionPolicy Bypass -File $ctx.B1CapturePath -DecryptOnly -DecryptOutputDir $drillTmp
    if ($LASTEXITCODE -ne 0) { throw "STAGE_C_DECRYPT_FAILED (exit $LASTEXITCODE)" }
    Assert-PathAclLockedToCurrentUser -PathToCheck $drillTmp -ExpectDirectory
    foreach ($tmpItem in @(Get-ChildItem -LiteralPath $drillTmp -Force -Recurse)) {
        if ($tmpItem.PSIsContainer) { Assert-PathAclLockedToCurrentUser -PathToCheck $tmpItem.FullName -ExpectDirectory }
        else { Set-EvidenceFileAclLocked -FilePath $tmpItem.FullName }
    }

    $tocRes = Invoke-OwnedEphemeralDockerHelper -Tracker $ownedStageCD -HelperName $DrillHelperToc -CreateBodyArgs @(
        '-v', "${drillTmp}:/drill:ro", '--entrypoint', 'pg_restore', $ctx.PgImage, '--list', '/drill/localexchange_cloud_post_cls04_20261227.dump'
    ) -InvokeDocker $ctx.DockerRunner
    if ($tocRes.ExitCode -ne 0) { throw "STAGE_C_TOC_FAILED: $(Format-SafeErrorExcerpt $tocRes.Stderr)" }

    # Derive roles_filtered.sql + roles_filtered_test.sql cleanly
    $rawRoleLines = [System.IO.File]::ReadAllLines((Join-Path $drillTmp 'roles.sql'), [System.Text.Encoding]::UTF8)
    $parsedRoles     = ConvertTo-FilteredRoleScript -RawLines $rawRoleLines -TargetDatabase $DrillDb
    $parsedRolesTest = ConvertTo-FilteredRoleScript -RawLines $rawRoleLines -TargetDatabase $TestDb
    Write-EvidenceUtf8Lines -FilePath (Join-Path $drillTmp 'roles_filtered.sql')      -Lines $parsedRoles.SqlLines
    Write-EvidenceUtf8Lines -FilePath (Join-Path $drillTmp 'roles_filtered_test.sql') -Lines $parsedRolesTest.SqlLines

    # Stage ACL-locked ephemeral credentials, exec_tool.sh, cls05b2 SQL assets, and cls05b4 extended SQL
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $pwBytes = New-Object byte[] 24
    try { $rng.GetBytes($pwBytes) } finally { $rng.Dispose() }
    $ephemeralPgPw = ([Convert]::ToBase64String($pwBytes) -replace '[+/=]', 'x')
    [Array]::Clear($pwBytes, 0, $pwBytes.Length)
    $envFile = Join-Path $drillTmp 'pg_drill.env'
    Write-EvidenceUtf8File -FilePath $envFile -Content ("POSTGRES_PASSWORD=$ephemeralPgPw`n")
    Write-EvidenceUtf8File -FilePath (Join-Path $drillTmp 'pgpass.conf') -Content ("*:5432:*:supabase_admin:$ephemeralPgPw`n")
    Write-EvidenceUtf8File -FilePath (Join-Path $drillTmp 'exec_tool.sh') -Content (Get-Cls05b2EmbeddedHereString -RestorePlanPath $ctx.RestorePlan -VarName 'execToolSh')

    foreach ($asset in @(
        @{ file = '00_check_ver.sql';        var = 'verSql' },
        @{ file = '00a_check_superusers.sql'; var = 'superuserPreflightSql' },
        @{ file = '02_acl_reset.sql';        var = 'aclResetSql' },
        @{ file = '02a_capture_defacl.sql';  var = 'defAclCaptureSql' },
        @{ file = '03_assert_invariants.sql'; var = 'assertSql' },
        @{ file = '04_row_sig.sql';          var = 'sigSql' }
    )) {
        Write-EvidenceUtf8File -FilePath (Join-Path $drillTmp $asset.file) -Content (Get-Cls05b2EmbeddedHereString -RestorePlanPath $ctx.RestorePlan -VarName $asset.var)
    }
    Write-EvidenceUtf8File -FilePath (Join-Path $drillTmp '01_createdb.sql') -Content ("CREATE DATABASE $DrillDb TEMPLATE template0 ENCODING 'UTF8';`nCREATE DATABASE $TestDb TEMPLATE template0 ENCODING 'UTF8';`n")
    Write-EvidenceUtf8File -FilePath (Join-Path $drillTmp '02b_capture_defacl_extended.sql') -Content (Get-MarkdownCodeBlockAfterHeading -MarkdownPath $ctx.CollectionPlan -HeadingPattern '^### Extended Non-Mutating Capture SQL' -Language 'sql')
    Write-EvidenceUtf8File -FilePath (Join-Path $drillTmp 'stage_d_ext_defacl_and_grantable_audit.sql') -Content (Get-MarkdownCodeBlockAfterHeading -MarkdownPath $ctx.CollectionPlan -HeadingPattern '^2\.\s+\*\*Stage D Companion\b.*stage_d_ext_defacl_and_grantable_audit\.sql' -Language 'sql')

    # Boot isolated --internal network, dedicated volume, and PostgreSQL 17.12 container
    New-OwnedDockerNetwork -Tracker $ownedStageCD -InvokeDocker $ctx.DockerRunner
    New-OwnedDockerVolume  -Tracker $ownedStageCD -InvokeDocker $ctx.DockerRunner
    New-OwnedDockerContainer -Tracker $ownedStageCD -RunArgs @(
        'run', '--pull=never', '-d', '--name', $DrillCtr,
        '--label', "lex.drill.owner=$($ownedStageCD.Owner)", '--label', "lex.drill.run_id=$stamp",
        '--network', $DrillNet, '--env-file', $envFile,
        '-v', "${DrillVol}:/var/lib/postgresql/data",
        '-v', "${drillTmp}:/drill:ro",
        '-v', "$($ctx.RepoRoot)\docs\stage4:/stage4:ro",
        $ctx.PgImage, 'postgres', '-D', '/etc/postgresql', '-c', 'listen_addresses=*', '-c', "cron.database_name=$DrillDb"
    ) -InvokeDocker $ctx.DockerRunner

    $ready = $false; $readySw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($readySw.Elapsed.TotalSeconds -lt 45) {
        Test-DrillContainerRunning -DockerRunner $ctx.DockerRunner -ContainerName $DrillCtr
        $rdy = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @('exec', $DrillCtr, 'pg_isready', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', 'postgres', '-t', '2')
        if ($rdy.ExitCode -eq 0) {
            $probe = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', 'postgres', '-X', '-At', '-v', 'ON_ERROR_STOP=1', '-c', 'SELECT CASE WHEN pg_catalog.pg_is_in_recovery() THEN 0 ELSE 1 END;')
            if ($probe.ExitCode -eq 0 -and $probe.Stdout.Trim() -eq '1') { $ready = $true; break }
        }
        Start-Sleep -Seconds 1
    }
    $readySw.Stop()
    if (-not $ready) { throw "STAGE_C_PG_READINESS_TIMEOUT: $DrillCtr not ready within 45s." }
    [void](New-AclLockedDirectory -DirPath $defAclDiagDir)

    # Checkpoint C1: PG 17.12 initdb & managed superuser preflight
    $verRes = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', 'postgres', '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/drill/00_check_ver.sql')
    $supRes = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', 'postgres', '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/drill/00a_check_superusers.sql')
    Write-EvidenceUtf8Lines -FilePath (Join-Path $evidDir 'stage_c1_superusers_ver.log') -Lines @("ver_exit=$($verRes.ExitCode)", "superuser_exit=$($supRes.ExitCode)")
    if ($verRes.ExitCode -ne 0 -or $supRes.ExitCode -ne 0) { throw "STAGE_C1_PREFLIGHT_FAILED: ver=$($verRes.ExitCode) sup=$($supRes.ExitCode)" }

    $c1Def = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', 'postgres', '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/drill/02a_capture_defacl.sql') -StdOutLog (Join-Path $defAclDiagDir 'defacl_postgres_initdb.log')
    if ($c1Def.ExitCode -ne 0) { throw "STAGE_C1_DEFACL_FAILED: $(Format-SafeErrorExcerpt $c1Def.Stderr)" }
    [void](& $invokeExtSnapshot 'postgres' 'stage_c1_postgres_initdb_ext.json')

    # Checkpoint C2: Create DBs + filtered roles -> capture pre-reset state
    foreach ($prepStep in @(
        @{ db = 'postgres'; f = '/drill/01_createdb.sql' },
        @{ db = $DrillDb;   f = '/drill/roles_filtered.sql' },
        @{ db = $TestDb;    f = '/drill/roles_filtered_test.sql' }
    )) {
        $ps = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $prepStep.db, '-X', '-v', 'ON_ERROR_STOP=1', '-f', $prepStep.f)
        if ($ps.ExitCode -ne 0) { throw "STAGE_C2_PREP_FAILED ($($prepStep.f)): $(Format-SafeErrorExcerpt $ps.Stderr)" }
    }
    $c2Def = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $DrillDb, '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/drill/02a_capture_defacl.sql') -StdOutLog (Join-Path $defAclDiagDir 'defacl_template0_pre_reset.log')
    if ($c2Def.ExitCode -ne 0) { throw "STAGE_C2_DEFACL_FAILED: $(Format-SafeErrorExcerpt $c2Def.Stderr)" }
    [void](& $invokeExtSnapshot $DrillDb 'stage_c2_restoredb_pre_reset_ext.json')
    [void](& $invokeExtSnapshot $TestDb  'stage_c2_testdb_pre_reset_ext.json')

    # Checkpoint C3: Execute 02_acl_reset.sql on both DBs -> capture post-reset clean slate
    foreach ($rDb in @($DrillDb, $TestDb)) {
        $rr = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $rDb, '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/drill/02_acl_reset.sql')
        if ($rr.ExitCode -ne 0) { throw "STAGE_C3_ACL_RESET_FAILED ($rDb): $(Format-SafeErrorExcerpt $rr.Stderr)" }
    }
    $c3Def = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $DrillDb, '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/drill/02a_capture_defacl.sql') -StdOutLog (Join-Path $defAclDiagDir 'defacl_post_reset.log')
    if ($c3Def.ExitCode -ne 0) { throw "STAGE_C3_DEFACL_FAILED: $(Format-SafeErrorExcerpt $c3Def.Stderr)" }
    [void](& $invokeExtSnapshot $DrillDb 'stage_c3_restoredb_post_reset_ext.json')
    [void](& $invokeExtSnapshot $TestDb  'stage_c3_testdb_post_reset_ext.json')

    # Checkpoint C4: Restore $DrillDb (--exit-on-error) -> capture post-restore defacl (zero PII stderr in $evidDir)
    $restErrLog = Join-Path $drillTmp 'pg_restore.stderr.log'
    $restRes = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'pg_restore', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $DrillDb, '--no-tablespaces', '--exit-on-error', '-v', '/drill/localexchange_cloud_post_cls04_20261227.dump') -StdOutLog (Join-Path $drillTmp 'pg_restore.stdout.log') -StdErrLog $restErrLog
    $badRest = @(Select-String -LiteralPath $restErrLog -Pattern '(?i)(ERROR|FATAL|WARNING):')
    Write-EvidenceUtf8Lines -FilePath (Join-Path $evidDir 'stage_c4_pg_restore_status.log') -Lines @("target_db=$DrillDb", "exit_code=$($restRes.ExitCode)", "error_fatal_warning_count=$($badRest.Count)")
    if ($restRes.ExitCode -ne 0 -or $badRest.Count -gt 0) {
        $preservedErr = Save-RestrictedRestoreFailureLog -SourceErrLog $restErrLog -RunStamp $stamp
        throw "STAGE_C4_RESTORE_FAILED (exit $($restRes.ExitCode), matches=$($badRest.Count)): $preservedErr"
    }
    $c4Def = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $DrillDb, '-X', '-v', 'ON_ERROR_STOP=1', '-f', '/drill/02a_capture_defacl.sql') -StdOutLog (Join-Path $defAclDiagDir 'defacl_post_restore.log')
    if ($c4Def.ExitCode -ne 0) { throw "STAGE_C4_DEFACL_FAILED: $(Format-SafeErrorExcerpt $c4Def.Stderr)" }
    $c4Ext = & $invokeExtSnapshot $DrillDb 'stage_c4_restoredb_post_restore_ext.json'

    # Checkpoint C5: Restore $TestDb (--exit-on-error) -> verify ext snapshot parity + 04_row_sig baseline
    $testErrLog = Join-Path $drillTmp 'pg_restore_test.stderr.log'
    $testRes = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'pg_restore', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $TestDb, '--no-tablespaces', '--exit-on-error', '-v', '/drill/localexchange_cloud_post_cls04_20261227.dump') -StdOutLog (Join-Path $drillTmp 'pg_restore_test.stdout.log') -StdErrLog $testErrLog
    $badTest = @(Select-String -LiteralPath $testErrLog -Pattern '(?i)(ERROR|FATAL|WARNING):')
    if ($testRes.ExitCode -ne 0 -or $badTest.Count -gt 0) {
        $preservedErr = Save-RestrictedRestoreFailureLog -SourceErrLog $testErrLog -RunStamp ($stamp + '_testdb')
        throw "STAGE_C5_RESTORE_FAILED (exit $($testRes.ExitCode), matches=$($badTest.Count)): $preservedErr"
    }
    $c5Ext = & $invokeExtSnapshot $TestDb 'stage_c5_testdb_post_restore_ext.json'
    if ((ConvertTo-Json -InputObject @($c4Ext.rows) -Depth 10 -Compress) -ne (ConvertTo-Json -InputObject @($c5Ext.rows) -Depth 10 -Compress)) {
        throw "STAGE_C5_DEFACL_PARITY_MISMATCH: $TestDb post-restore pg_default_acl diverges from $DrillDb."
    }
    $c5Sig = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $TestDb, '-X', '-At', '-v', 'ON_ERROR_STOP=1', '-f', '/drill/04_row_sig.sql') -StdOutLog (Join-Path $evidDir 'stage_c5_testdb_row_sig_baseline.log')
    if ($c5Sig.ExitCode -ne 0 -or $c5Sig.Stdout -notmatch '(?m)^CRON_BG\|0:0\|') {
        throw "STAGE_C5_ROW_SIG_FAILED (exit $($c5Sig.ExitCode))"
    }

    # Explicit GATE-AUTH-D checkpoint BEFORE running Stage D assertions inside running container
    Write-Host "STAGE_C_COMPLETE: C1-C5 captured in evidDir=$evidDir and defAclDiagDir=$defAclDiagDir"
    $gateD = Read-Host 'Confirm separate GATE-AUTH-D authorization to execute Stage D assertions [type AUTHORIZE_STAGE_D to proceed; anything else tears down Stage C cleanly]'
    if ($gateD -cne 'AUTHORIZE_STAGE_D') {
        throw 'GATE_AUTH_D_NOT_AUTHORIZED: Halted cleanly before Stage D; proceeding to fail-closed teardown.'
    }

    # Stage D: Execute phase4b, 03_assert_invariants.sql, and stage_d_ext_defacl_and_grantable_audit.sql (separate stdout & stderr)
    foreach ($dStep in @(
        @{ db = $DrillDb; f = '/stage4/stage4_cls04_phase4b_post_deployment_validation.sql'; out = 'stage_d_phase4b_validation_restoredb.log'; err = 'stage_d_phase4b_validation_restoredb.stderr.log' },
        @{ db = $DrillDb; f = '/drill/03_assert_invariants.sql';                             out = 'stage_d_invariants_restoredb.log';        err = 'stage_d_invariants_restoredb.stderr.log' },
        @{ db = $TestDb;  f = '/drill/03_assert_invariants.sql';                             out = 'stage_d_invariants_testdb.log';           err = 'stage_d_invariants_testdb.stderr.log' },
        @{ db = $DrillDb; f = '/drill/stage_d_ext_defacl_and_grantable_audit.sql';           out = 'stage_d_ext_defacl_audit_restoredb.log';  err = 'stage_d_ext_defacl_audit_restoredb.stderr.log' },
        @{ db = $TestDb;  f = '/drill/stage_d_ext_defacl_and_grantable_audit.sql';           out = 'stage_d_ext_defacl_audit_testdb.log';     err = 'stage_d_ext_defacl_audit_testdb.stderr.log' }
    )) {
        $dRes = Invoke-NativeChecked -ExePath $ctx.DockerExe -ArgList @('exec', $DrillCtr, 'sh', '/drill/exec_tool.sh', 'psql', '-h', 'localhost', '-p', '5432', '-U', 'supabase_admin', '-d', $dStep.db, '-X', '-v', 'ON_ERROR_STOP=1', '-f', $dStep.f)
        Write-EvidenceUtf8File -FilePath (Join-Path $evidDir $dStep.out) -Content $dRes.Stdout
        $dErrSafe = if ([string]::IsNullOrWhiteSpace($dRes.Stderr)) { "<none>`n" } else { ((Format-SafeErrorExcerpt -Text $dRes.Stderr -MaxLength 4000) + "`n") }
        Write-EvidenceUtf8File -FilePath (Join-Path $evidDir $dStep.err) -Content $dErrSafe
        if ($dRes.ExitCode -ne 0) {
            throw "STAGE_D_ASSERTION_FAILED ($($dStep.f) on $($dStep.db), exit $($dRes.ExitCode)): $(Format-SafeErrorExcerpt $dRes.Stderr)"
        }
    }
    Write-Host "STAGE_CD_PASS: Checkpoints C1-C5 & Stage D assertions passed; Post44DefaultAclEvidenceVerified remains `$false pending Section 6 & ACC-01..ACC-10 review."
}
catch {
    $cdPrimaryErr = $_
}
finally {
    $ephemeralPgPw = $null
    try {
        Remove-OwnedDrillResources -Tracker $ownedStageCD -CleanupErrors $cdCleanupErrs -InvokeDocker $ctx.DockerRunner
    } catch {
        $cdCleanupErrs.Add("STAGE_CD_DOCKER_CLEANUP_EX: $($_.Exception.Message)")
    }
    if (Test-Path -LiteralPath $drillTmp) {
        $filesToWipe = @()
        try { $filesToWipe = @(Get-ChildItem -LiteralPath $drillTmp -Recurse -File -Force -ErrorAction Stop) }
        catch { $cdCleanupErrs.Add("STAGE_CD_ENUM_TMP_EX: $($_.Exception.Message)") }
        foreach ($tf in $filesToWipe) {
            try { Clear-DrillTempFile -PathToWipe $tf.FullName }
            catch { $cdCleanupErrs.Add("STAGE_CD_WIPE_EX ($($tf.FullName)): $($_.Exception.Message)") }
        }
        try { Remove-Item -LiteralPath $drillTmp -Recurse -Force -ErrorAction Stop }
        catch { $cdCleanupErrs.Add("STAGE_CD_RM_TMP_EX: $($_.Exception.Message)") }
        if (Test-Path -LiteralPath $drillTmp) { $cdCleanupErrs.Add("STAGE_CD_TMP_RESIDUAL: $drillTmp") }
    }
    foreach ($keepDir in @($evidDir, $defAclDiagDir)) {
        if ($keepDir -and (Test-Path -LiteralPath $keepDir)) {
            try { Assert-DirectoryTreeAclLocked -DirPath $keepDir -DisallowSubdirectories }
            catch { $cdCleanupErrs.Add("STAGE_CD_KEEP_ACL_EX ($keepDir): $($_.Exception.Message)") }
        }
    }
    try {
        foreach ($bf in (Assert-BackupHashesIntact -PostDir $ctx.BackupDir -PrevDir $ctx.PrevBkDir)) { $cdCleanupErrs.Add($bf) }
    } catch { $cdCleanupErrs.Add("STAGE_CD_POSTHASH_EX: $($_.Exception.Message)") }
}

if ($null -ne $cdPrimaryErr -and $cdCleanupErrs.Count -gt 0) {
    throw ("STAGE_CD_AND_CLEANUP_FAILED | OriginalError=[$($cdPrimaryErr.Exception.Message)] | CleanupErrors=[$($cdCleanupErrs -join ' ; ')]")
}
if ($null -ne $cdPrimaryErr) { throw $cdPrimaryErr }
if ($cdCleanupErrs.Count -gt 0) { throw ("STAGE_CD_CLEANUP_FAILED: " + ($cdCleanupErrs -join ' | ')) }
```

---

## 5. Stage D — Post-Restore Assertions (`GATE-AUTH-D Required`)

Executed via the fail-closed `GATE-AUTH-D` step inside the Stage C/D orchestrator above (`ON_ERROR_STOP=1`) against both `$DrillDb` (`lex_cls05b2_restore_db`) and `$TestDb` (`lex_cls05b2_test_db`), capturing separated non-secret stdout/stderr pass/fail evidence in `$evidDir`:

1. **Plan Built-In `03_assert_invariants.sql` Execution (`L1765–L2389`) & `stage4_cls04_phase4b_post_deployment_validation.sql`:**
   - **Section `9.5` (`L1890–L1937`):** Verify all `97/97` `SECURITY DEFINER` functions in `public` + `private` have pinned `search_path` (no `pg_temp`), `p.proacl IS NOT NULL`, `0` `aclexplode(p.proacl)` `PUBLIC` (`grantee = 0`) `EXECUTE`, `0` `anon` `EXECUTE`, and `0` `authenticated` `EXECUTE` on `private.*`; verify `0` `PUBLIC (OID 0)` / `anon` / `authenticated` `USAGE` on schema `private`; verify all non-extension `public` functions have `proacl IS NOT NULL`, `0` `PUBLIC (OID 0)`, and `0` `anon` except `health_ping()`.
   - **Section `9.8` (`L1965–L2036`):** Fail-closed verification on `public` `pg_default_acl`:
     - `0` `PUBLIC (OID 0)` grantee entries across `COALESCE(d.defaclacl, ARRAY[]::aclitem[])`.
     - `0` `defaclrole` creators outside `('postgres', 'supabase_admin')`.
     - `supabase_admin` strictly limited to `'f'` (`FUNCTIONS`), grantee `supabase_admin`, `EXECUTE`, `is_grantable = false` (or `{}` / absent).
     - `FULL OUTER JOIN` comparison against the `48`-privilege `postgres` matrix (`'r'`x8 privs, `'S'`x3 privs, `'f'`x1 priv across `postgres, anon, authenticated, service_role`, `is_grantable = false`): `0` missing, `0` extra, `0` grantable discrepancies.
     - *(Reconciliation Rule: If Stage A + Stage B proved a legitimate post-`#44` delta from `#30`, e.g., `PUBLIC` on `(postgres, 'f')` intentionally retained on Cloud or absent/present `supabase_admin` row, halt before acceptance, verify whether `02_acl_reset.sql` should preserve or harden it, update `9.8` in an audited plan revision, and re-run.)*
   - **Section `9.9` (`L2038–L2197`):** Independent per-privilege verification confirming `pg_default_acl` reset prevented leaked object ACLs:
     - Sequences (`public`, `relkind = 'S'`): `0` `USAGE`, `SELECT`, or `UPDATE` grants to `PUBLIC (OID 0)`, `anon`, or `authenticated`.
     - All `29/29` `public` tables & columns: `0` `PUBLIC (OID 0)` privileges (`aclexplode(c.relacl)` + `aclexplode(a.attacl)` across all `8` table privs & `4` column privs); `0` `anon` table privs; all `8` privs (`SELECT, INSERT, UPDATE, DELETE, TRUNCATE, MAINTAIN, REFERENCES, TRIGGER`) held by `postgres` & `service_role`; `authenticated` holds `0` `INSERT/TRUNCATE/MAINTAIN/REFERENCES/TRIGGER`, `DELETE` solely on `device_tokens`, column-only `UPDATE` solely on `conversation_participants(last_read_at, is_muted)` & `notification_events(read_at)` with `0` whole-table `UPDATE` in `relacl`, and `0` `SELECT` on the `6` locked tables (`idempotency_keys`, `messages`, `user_blocks`, `account_deletion_*`).
     - Explicit `audit_logs`, `dispute_assignment_history`, `user_reports`, and `submit_user_report(uuid,text,text,uuid,uuid,jsonb)` (`PUBLIC OID 0`/`anon`/`authenticated` = `false`, `service_role` = `true`).
2. **Stage D Companion Global & `private`-Schema `pg_default_acl` + Object/Schema Grant-Option Guard (`stage_d_ext_defacl_and_grantable_audit.sql`):**
   Staged automatically into `/drill/stage_d_ext_defacl_and_grantable_audit.sql` and executed on both `$DrillDb` and `$TestDb` via `psql -v ON_ERROR_STOP=1`:

```sql
DO $$
BEGIN
    -- D1. Strict allowlist in global (defaclnamespace = 0) & private-schema pg_default_acl:
    -- Reject PUBLIC (OID 0), unresolved grantees, non-owner roles (including anon, authenticated,
    -- service_role, authenticator, supabase_realtime_admin), unapproved creators, and is_grantable = true.
    IF EXISTS (
        SELECT 1
        FROM pg_catalog.pg_default_acl d
        LEFT JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace
        LEFT JOIN pg_catalog.pg_roles cr ON cr.oid = d.defaclrole
        CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(d.defaclacl, ARRAY[]::aclitem[])) AS acl
        LEFT JOIN pg_catalog.pg_roles gr ON gr.oid = acl.grantee
        WHERE (d.defaclnamespace = 0 OR n.nspname = 'private')
          AND (
              acl.grantee = 0
              OR gr.rolname IS NULL
              OR cr.rolname IS NULL
              OR cr.rolname NOT IN ('postgres', 'supabase_admin')
              OR acl.grantee IS DISTINCT FROM d.defaclrole
              OR acl.is_grantable
          )
    ) THEN
        RAISE EXCEPTION 'FAIL_STAGE_D_GLOBAL_OR_PRIVATE_DEFACL: Unexpected grantee (including PUBLIC/anon/authenticated/service_role), unapproved creator, or grantable default ACL in global/private scope';
    END IF;

    -- D2. Reject ANY global (defaclnamespace = 0) or private-schema default ACL created by non-superuser/unapproved role (including NULL/EMPTY rows)
    IF EXISTS (
        SELECT 1
        FROM pg_catalog.pg_default_acl d
        LEFT JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace
        LEFT JOIN pg_catalog.pg_roles cr ON cr.oid = d.defaclrole
        WHERE (d.defaclnamespace = 0 OR n.nspname = 'private')
          AND COALESCE(cr.rolname, '') NOT IN ('postgres', 'supabase_admin')
    ) THEN
        RAISE EXCEPTION 'FAIL_STAGE_D_GLOBAL_OR_PRIVATE_CREATOR: Unexpected creator role on global/private pg_default_acl';
    END IF;

    -- D3. Confirm ZERO GRANT OPTION (is_grantable = true) leaks to PUBLIC/anon/authenticated on public/private tables, columns, functions, & schemas (pg_namespace.nspacl)
    IF EXISTS (
        SELECT 1
        FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(c.relacl, ARRAY[]::aclitem[])) AS acl
        LEFT JOIN pg_catalog.pg_roles gr ON gr.oid = acl.grantee
        WHERE n.nspname IN ('public', 'private')
          AND (acl.grantee = 0 OR COALESCE(gr.rolname, '') IN ('anon', 'authenticated'))
          AND acl.is_grantable
    ) OR EXISTS (
        SELECT 1
        FROM pg_catalog.pg_attribute a
        JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(a.attacl, ARRAY[]::aclitem[])) AS acl
        LEFT JOIN pg_catalog.pg_roles gr ON gr.oid = acl.grantee
        WHERE n.nspname IN ('public', 'private')
          AND a.attnum > 0 AND NOT a.attisdropped
          AND (acl.grantee = 0 OR COALESCE(gr.rolname, '') IN ('anon', 'authenticated'))
          AND acl.is_grantable
    ) OR EXISTS (
        SELECT 1
        FROM pg_catalog.pg_proc p
        JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
        CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(p.proacl, ARRAY[]::aclitem[])) AS acl
        LEFT JOIN pg_catalog.pg_roles gr ON gr.oid = acl.grantee
        WHERE n.nspname IN ('public', 'private')
          AND (acl.grantee = 0 OR COALESCE(gr.rolname, '') IN ('anon', 'authenticated'))
          AND acl.is_grantable
    ) OR EXISTS (
        SELECT 1
        FROM pg_catalog.pg_namespace ns
        CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(ns.nspacl, ARRAY[]::aclitem[])) AS acl
        LEFT JOIN pg_catalog.pg_roles gr ON gr.oid = acl.grantee
        WHERE ns.nspname IN ('public', 'private')
          AND (acl.grantee = 0 OR COALESCE(gr.rolname, '') IN ('anon', 'authenticated'))
          AND acl.is_grantable
    ) THEN
        RAISE EXCEPTION 'FAIL_STAGE_D_GRANTABLE_CLIENT_PRIV: Unexpected WITH GRANT OPTION for PUBLIC/anon/authenticated on relation, column, function, or schema';
    END IF;
END;
$$;
```

- **Expected Stage D Output Files (`$evidDir`):** `stage_d_phase4b_validation_restoredb.log` (+ `.stderr.log`), `stage_d_invariants_restoredb.log` (+ `.stderr.log`), `stage_d_invariants_testdb.log` (+ `.stderr.log`), `stage_d_ext_defacl_audit_restoredb.log` (+ `.stderr.log`), `stage_d_ext_defacl_audit_testdb.log` (+ `.stderr.log`) — all passing `exit 0` with `0` exceptions; [cls05b2_isolated_restore_drill_plan.md#L2573](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2573) keeps `$Post44DefaultAclEvidenceVerified = $false` untouched.

---

## 6. Evidence Integrity & SHA-256 Procedure

Once Stages A–D collection completes and `$plainStageRoot` / `$plainStageTmp` / `$drillTmp` are wiped clean:

1. **Normalize Encoding & Lock NTFS ACLs Across All Retained Non-Secret Evidence (`$evidDir` and `$defAclDiagDir`):**
   - Assert every retained directory and file passes `Assert-PathAclLockedToCurrentUser` (non-inherited current user SID only).
   - Verify `0` `.dump`, `.enc`, `roles.sql`, `roles_filtered*.sql`, `pgpass.conf`, `.env`, secret/PII patterns, or `COPY` / `CREATE ROLE` / password literals exist in either retained directory before writing `evidence_manifest.json` (which stores strictly file names, scopes, byte sizes, SHA-256 digests, timestamps, and non-secret collection metadata—never passwords, tokens, or SQL payloads).
2. **Generate Cryptographic Evidence Manifest (`evidence_manifest.json` + `EVIDENCE_SHA256SUMS.txt`):**
   ```powershell
   Set-StrictMode -Version Latest
   $ErrorActionPreference = 'Stop'

   $RepoRoot           = 'C:\Projects\LocalExchange'
   $RestorePlanPath    = Join-Path $RepoRoot 'docs\stage5\cls05b2_isolated_restore_drill_plan.md'
   $CollectionPlanPath = Join-Path $RepoRoot 'docs\stage5\cls05b4_2_default_acl_evidence_collection_plan.md'
   if (-not (Test-Path -LiteralPath $RestorePlanPath -PathType Leaf))    { throw "MISSING_RESTORE_PLAN: $RestorePlanPath" }
   if (-not (Test-Path -LiteralPath $CollectionPlanPath -PathType Leaf)) { throw "MISSING_COLLECTION_PLAN: $CollectionPlanPath" }

   if (-not (Get-Command Write-LockedUtf8Lines -ErrorAction SilentlyContinue)) {
       $rLines = [System.IO.File]::ReadAllLines($RestorePlanPath, [System.Text.Encoding]::UTF8)
       $rS = -1; $rE = -1
       for ($ri = 0; $ri -lt $rLines.Length; $ri++) {
           if ($rLines[$ri] -match '^\s*```powershell\s*$' -and $rS -lt 0 -and $ri -gt 150) { $rS = $ri + 1; continue }
           if ($rS -gt 0 -and $rLines[$ri] -match '^\s*```\s*$' -and $ri -gt $rS) { $rE = $ri - 1; break }
       }
       $rExt = @($rLines[$rS..$rE])
       $rCut = -1
       for ($ri = 0; $ri -lt $rExt.Length; $ri++) { if ($rExt[$ri] -match '^\$drillStartUtc\s*=') { $rCut = $ri; break } }
       if ($rS -lt 0 -or $rE -le $rS -or $rCut -le 0) { throw "FAILED_TO_EXTRACT_CLS05B2_HELPERS: $RestorePlanPath" }
       . ([scriptblock]::Create(($rExt[0..($rCut - 1)] -join "`n")))
   }
   if (-not (Get-Command Write-EvidencePackageManifest -ErrorAction SilentlyContinue)) {
       $cText = [System.IO.File]::ReadAllText($CollectionPlanPath, [System.Text.Encoding]::UTF8)
       $cMatch = [regex]::Match($cText, '(?ms)^# === CLS05B4_SHARED_HELPERS_BEGIN ===\r?\n(.*?)\r?\n^# === CLS05B4_SHARED_HELPERS_END ===')
       if (-not $cMatch.Success) { throw "FAILED_TO_EXTRACT_CLS05B4_HELPERS: $CollectionPlanPath" }
       . ([scriptblock]::Create($cMatch.Groups[1].Value))
   }

   if (-not (Test-Path Variable:evidDir) -or [string]::IsNullOrWhiteSpace([string]$evidDir)) {
       throw 'MANIFEST_MISSING_EVIDDIR: Set $evidDir to the ACL-locked evidence directory before sealing the manifest.'
   }
   $diagArg = if (Test-Path Variable:defAclDiagDir) { [string]$defAclDiagDir } else { '' }
   $stampArg = if (Test-Path Variable:stamp) { [string]$stamp } else { (Split-Path -Leaf ([string]$evidDir)) }

   $manifestRes = Write-EvidencePackageManifest -EvidenceDir ([string]$evidDir) -DefAclDiagDir $diagArg -RunStamp $stampArg
   Write-Host ("EVIDENCE_SEALED_OK: files={0} manifest={1} shasums={2}" -f $manifestRes.FileCount, $manifestRes.ManifestPath, $manifestRes.ShaSumsPath)
   ```
   *(For pre-Stage-C partial evidence checkpoints prior to Stage C creating `$defAclDiagDir`, pass `-AllowMissingDiagDir` explicitly to `Write-EvidencePackageManifest`.)*
3. **Verify Before Independent Review (`Read-Only Re-Hash & Manifest Parity Check`):**
   ```powershell
   Set-StrictMode -Version Latest
   $ErrorActionPreference = 'Stop'

   $RepoRoot           = 'C:\Projects\LocalExchange'
   $RestorePlanPath    = Join-Path $RepoRoot 'docs\stage5\cls05b2_isolated_restore_drill_plan.md'
   $CollectionPlanPath = Join-Path $RepoRoot 'docs\stage5\cls05b4_2_default_acl_evidence_collection_plan.md'
   if (-not (Get-Command Write-LockedUtf8Lines -ErrorAction SilentlyContinue)) {
       $rLines = [System.IO.File]::ReadAllLines($RestorePlanPath, [System.Text.Encoding]::UTF8)
       $rS = -1; $rE = -1
       for ($ri = 0; $ri -lt $rLines.Length; $ri++) {
           if ($rLines[$ri] -match '^\s*```powershell\s*$' -and $rS -lt 0 -and $ri -gt 150) { $rS = $ri + 1; continue }
           if ($rS -gt 0 -and $rLines[$ri] -match '^\s*```\s*$' -and $ri -gt $rS) { $rE = $ri - 1; break }
       }
       $rExt = @($rLines[$rS..$rE])
       $rCut = -1
       for ($ri = 0; $ri -lt $rExt.Length; $ri++) { if ($rExt[$ri] -match '^\$drillStartUtc\s*=') { $rCut = $ri; break } }
       if ($rS -lt 0 -or $rE -le $rS -or $rCut -le 0) { throw "FAILED_TO_EXTRACT_CLS05B2_HELPERS: $RestorePlanPath" }
       . ([scriptblock]::Create(($rExt[0..($rCut - 1)] -join "`n")))
   }
   if (-not (Get-Command Test-EvidencePackageIntegrity -ErrorAction SilentlyContinue)) {
       $cText = [System.IO.File]::ReadAllText($CollectionPlanPath, [System.Text.Encoding]::UTF8)
       $cMatch = [regex]::Match($cText, '(?ms)^# === CLS05B4_SHARED_HELPERS_BEGIN ===\r?\n(.*?)\r?\n^# === CLS05B4_SHARED_HELPERS_END ===')
       if (-not $cMatch.Success) { throw "FAILED_TO_EXTRACT_CLS05B4_HELPERS: $CollectionPlanPath" }
       . ([scriptblock]::Create($cMatch.Groups[1].Value))
   }
   if (-not (Test-Path Variable:evidDir) -or [string]::IsNullOrWhiteSpace([string]$evidDir)) {
       throw 'VERIFY_MISSING_EVIDDIR: Set $evidDir before running Test-EvidencePackageIntegrity.'
   }
   $diagVerifyArg = if (Test-Path Variable:defAclDiagDir) { [string]$defAclDiagDir } else { '' }

   $vRes = Test-EvidencePackageIntegrity -EvidenceDir ([string]$evidDir) -DefAclDiagDir $diagVerifyArg
   $postBkFails = Assert-BackupHashesIntact -PostDir 'C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227' -PrevDir 'C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350'
   if ($postBkFails.Count -gt 0) { throw ("VERIFY_BACKUP_HASH_FAILED: " + ($postBkFails -join ' | ')) }
   Write-Host ("{0}: verified_files={1} backup_hashes=INTACT" -f $vRes.Status, $vRes.VerifiedFiles)
   ```
   Keep the sealed `$evidDir` and `$defAclDiagDir` paths (with their hashes) for independent review, then remove manually once `CLS-05B.4.5+` sign-off is archived (`Remove-Item -LiteralPath ... -Recurse -Force`).

---

## 7. Failure & Rollback Handling

1. **Stage A Failure (Cloud CLI / Auth / Baseline Mismatch):** Abort immediately (`EXIT != 0`); make **zero** write retries or fallback queries; preserve partial logs for diagnostic context under `$evidDir` ACL lock; Stage B/C/D remain blocked.
2. **Stage B Failure (Hash Mismatch / Wrong Passphrase / Count Drift / Unexpected Archive SQL):**
   - Stop immediately before Stage C; do **not** proceed with unverified or corrupted archive.
   - `finally` wipes every plaintext file inside `$plainStageRoot` / `$plainStageTmp` via `Clear-DrillTempFile`, verifies helper container absence via `Remove-OwnedDrillResources` (refusing removal on `UnresolvedPartial`, emitting `MANUAL_CLEANUP_REQUIRED`), checks `$evidDir` ACLs, and re-runs `Assert-BackupHashesIntact`.
3. **Stage C / Stage D Failure (Container Exit, `02_acl_reset.sql` Error, `pg_restore` Error/Warning, or `03_assert_invariants.sql` Exception):**
   - Never run `docker system/image/volume prune` and never mutate `cron.job`, `supabase_realtime`, or target DB catalogs to force a pass.
   - Capture `$primaryError`; if `pg_restore` fails/warns, persist ACL-locked restricted stderr via `Save-RestrictedRestoreFailureLog` outside `$drillTmp` (`%TEMP%\lex_cls05b2_restore_failure_<stamp>\`).
   - Run `finally` reverse-order cleanup (`Helpers -> Container -> Volume -> Network`) with pre-delete dual-label ownership check (`lex.drill.owner=cls05b2`, `lex.drill.run_id=<runStamp>`) + post-delete absence verify (`UnresolvedPartial` flagged, never blindly deleted).
   - Wipe `$drillTmp` completely via isolated per-file `Clear-DrillTempFile` loops, preserve `$defAclDiagDir` and `$evidDir` ACL-locked logs cleanly so root-cause analysis survives failure, re-verify `Assert-BackupHashesIntact`, and rethrow combined `$primaryError` + `$cleanupErrors` without masking.

---

## 8. Independent Evidence Acceptance Checklist

*(Complete **only** after authorized Stages A–D execution delivers hashed `$evidDir` + `$defAclDiagDir` packages.)*

| Accept ID | Requirement Evaluated | Verified By Artifact(s) | Pass Criterion | Status Prior to Execution |
|---|---|---|---|---|
| **ACC-01** | `GATE-AUTH-A..D` Authorizations Logged | Operator execution transcript / approvals | Separate explicit approvals confirmed prior to each operational stage. | `PENDING` |
| **ACC-02** | Encrypted Backup Integrity Unbroken (`T15`) | `stage_b1_static_suite_with_t15.log`, `stage_b1_linux_sha256sum.log` | `T15` + `26/26` PASS; `sha256sum -c` exit `0`; post-cleanup `Assert-BackupHashesIntact` = `0` errors. | `PENDING` |
| **ACC-03** | Cloud Post-`#44` Identity & Migration Parity | `cloud_a1_identity_baseline.json` | `44/44` migrations (`max=20261226180000`, `#41` `20261226132352` present), `29` tables, `97` SecDef, `["public.conversations"]`. | `PENDING` |
| **ACC-04** | Post-`#44` Archive Authenticity & TOC Markers | `stage_b2_toc_non_data_entries.txt`, `stage_b2_toc_post44_markers.txt`, `stage_c4_restoredb_*` | `15` `;` headers + `1,892` TOC entries; `#31–#44` objects & `private.*` present; restored DB passes `44/44` ledger check. | `PENDING` |
| **ACC-05** | Archive `DEFAULT ACL` vs Cloud `pg_default_acl` Parity | `cloud_a2_pg_default_acl.json`, `stage_b2_archive_decoded_default_acl.sql` | 1:1 reconciliation across `public`, `private`, `<GLOBAL_DB_WIDE>`; explicit disposition of any `(postgres, 'f')` `PUBLIC` nuance. | `PENDING` |
| **ACC-06** | PG `17.12` Init & Pre-Reset Checkpoints (`C1`–`C2`) | `defacl_postgres_initdb.log`, `stage_c1_*`, `defacl_template0_pre_reset.log`, `stage_c2_*` | `170012` + superuser preflight verified; `initdb` vs `template0` baseline recorded cleanly (`{}`/`NULL` preserved). | `PENDING` |
| **ACC-07** | Post-Reset Clean Slate (`C3`) | `defacl_post_reset.log`, `stage_c3_*` | `0` `PUBLIC (OID 0)`, `anon`, `authenticated`, `service_role` entries remain across `r`, `S`, `f` (`EMPTY_ACL` `{}` visible). | `PENDING` |
| **ACC-08** | Post-Restore `pg_default_acl` Parity (`C4`–`C5`) | `defacl_post_restore.log`, `stage_c4_*`, `stage_c5_*` | Both `$DrillDb` & `$TestDb` match reconciled Cloud matrix; `0` `PUBLIC OID 0`, `0` unapproved creators, `0` grantable, `0` global/`private` leaks (including `service_role`). | `PENDING` |
| **ACC-09** | Live `9.5`, `9.8`, `9.9` & Stage D Invariants | `stage_d_*` logs (`$DrillDb` + `$TestDb`) | All assertions pass cleanly (`ON_ERROR_STOP=1`, exit `0`, including `D1`–`D3` `pg_namespace.nspacl` grant-option guard); `$Post44DefaultAclEvidenceVerified` stays `$false` until `GATE-AUTH-E`. | `PENDING` |
| **ACC-10** | Evidence Integrity, Zero Secret Leak & Clean Teardown | `evidence_manifest.json`, `EVIDENCE_SHA256SUMS.txt`, ACL checks, `docker ps/volume/network` | `Test-EvidencePackageIntegrity` confirms 1:1 file/byte/SHA-256 parity (zero unmanifested, duplicate, or out-of-root paths); `$plainStageRoot`, `$plainStageTmp` & `$drillTmp` absent; `0` leftover `lex_cls05b*` Docker objects; zero plaintext PII/secrets/decrypted SQL in manifest or retained files. | `PENDING` |

*(Only after `ACC-01` through `ACC-10` all pass independent verification may `GATE-AUTH-E` authorize updating `$Post44DefaultAclEvidenceVerified` in [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md).)*

---

## 9. Final Verdict

**`EXECUTION PLAN REMEDIATED (CLS-05B.4.6) — AWAITING INDEPENDENT RE-REVIEW & SEPARATE AUTHORIZATION`**
