# ==============================================================================
# CLS-05B.2 Reproducible Static, Role-Parser, ACL, Cleanup & Mock Docker Tests
# Runtime safety: ZERO decryption, ZERO live DB/psql/pg_restore, ZERO Docker CLI
# ==============================================================================
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot  = 'C:\Projects\LocalExchange'
$PlanPath  = Join-Path $RepoRoot 'docs\stage5\cls05b2_isolated_restore_drill_plan.md'
$B1Path    = Join-Path $RepoRoot 'docs\stage5\cls05b1_capture_post44_backup.ps1'
$ReadJson  = Join-Path $RepoRoot 'docs\stage5\cls05b2_restore_readiness_report.json'
$Stage5Dir = Join-Path $RepoRoot 'docs\stage5'
$TestsDir  = Join-Path $RepoRoot 'supabase\tests'
$BackupDir = 'C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227'
$PrevBkDir = 'C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350'

$results = New-Object System.Collections.Generic.List[object]

function Add-TestResult {
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][scriptblock]$Body
    )
    try {
        & $Body
        $results.Add([pscustomobject]@{ Id = $Id; Name = $Name; Status = 'PASS'; Detail = '' })
        Write-Host ("[PASS] {0} :: {1}" -f $Id, $Name)
    } catch {
        $results.Add([pscustomobject]@{ Id = $Id; Name = $Name; Status = 'FAIL'; Detail = $_.Exception.Message })
        Write-Host ("[FAIL] {0} :: {1} => {2}" -f $Id, $Name, $_.Exception.Message)
    }
}

# Extract Section 7 PowerShell script and helper-only prefix cleanly before $drillStartUtc
$planLines = [System.IO.File]::ReadAllLines($PlanPath, [System.Text.Encoding]::UTF8)
$psStartIdx = -1
$psEndIdx = -1
for ($i = 0; $i -lt $planLines.Length; $i++) {
    if ($planLines[$i] -match '^\s*```powershell\s*$' -and $psStartIdx -lt 0 -and $i -gt 150) {
        $psStartIdx = $i + 1
        continue
    }
    if ($psStartIdx -gt 0 -and $planLines[$i] -match '^\s*```\s*$' -and $i -gt $psStartIdx) {
        $psEndIdx = $i - 1
        break
    }
}
if ($psStartIdx -lt 0 -or $psEndIdx -le $psStartIdx) {
    throw "Failed to extract Section 7 PowerShell script block from $PlanPath."
}
$extractedLines = $planLines[$psStartIdx..$psEndIdx]
$extractedScript = $extractedLines -join "`n"

$ctrlStartIdx = -1
for ($i = 0; $i -lt $extractedLines.Length; $i++) {
    if ($extractedLines[$i] -match '^\$drillStartUtc\s*=') {
        $ctrlStartIdx = $i
        break
    }
}
if ($ctrlStartIdx -le 0) {
    throw "Failed to locate `$drillStartUtc controller boundary in extracted script."
}
$helperOnlyScript = ($extractedLines[0..($ctrlStartIdx - 1)] -join "`n")

# Dot-source ONLY helper definitions into isolated script scope (never executes controller body)
$helperScriptBlock = [scriptblock]::Create($helperOnlyScript)
. $helperScriptBlock

# ==============================================================================
# 1. PowerShell 5.1 AST, PS7-Syntax Guard, StrictMode & Encoding Checks
# ==============================================================================
Add-TestResult -Id 'T01' -Name 'PS 5.1 AST parse on cls05b1 and extracted cls05b2 controller' {
    $b1Text = [System.IO.File]::ReadAllText($B1Path, [System.Text.Encoding]::UTF8)
    $t1 = $null; $e1 = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($b1Text, [ref]$t1, [ref]$e1)
    if ($e1.Count -ne 0) { throw "cls05b1 AST error count=$($e1.Count)" }

    $t2 = $null; $e2 = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($extractedScript, [ref]$t2, [ref]$e2)
    if ($e2.Count -ne 0) { throw "cls05b2 AST error count=$($e2.Count)" }

    $b1NonAscii = @([System.Text.Encoding]::UTF8.GetBytes($b1Text) | Where-Object { $_ -gt 127 }).Count
    $b2NonAscii = @([System.Text.Encoding]::UTF8.GetBytes($extractedScript) | Where-Object { $_ -gt 127 }).Count
    if ($b1NonAscii -ne 0 -or $b2NonAscii -ne 0) {
        throw "Non-ASCII bytes found in PS script(s): b1=$b1NonAscii b2=$b2NonAscii"
    }
}

Add-TestResult -Id 'T02' -Name 'Zero PowerShell 7-only operators and StrictMode active in cls05b2' {
    if ($extractedScript -notmatch '(?m)^Set-StrictMode\s+-Version\s+Latest\s*$') {
        throw 'Missing Set-StrictMode -Version Latest at top of controller.'
    }
    $tok = $null; $err = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($extractedScript, [ref]$tok, [ref]$err)
    if ($err.Count -ne 0) { throw "Parser errors present: $($err.Count)" }
    $badToks = @($tok | Where-Object { @('QuestionQuestion', 'QuestionQuestionEquals', 'AndAnd', 'OrOr') -contains $_.Kind.ToString() -or @('??', '??=', '&&', '||') -contains $_.Text })
    if ($badToks.Count -gt 0) {
        throw "Forbidden PS7 token(s) detected: $($badToks[0].Text) at line $($badToks[0].Extent.StartLineNumber)"
    }
    $ternAstType = ('System.Management.Automation.Language.TernaryExpressionAst' -as [type])
    if ($null -ne $ternAstType) {
        $tern = @($ast.FindAll({ param($n) $n -is $ternAstType }, $true))
        if ($tern.Count -gt 0) { throw 'Forbidden PS7 ternary expression detected.' }
    }
}

# ==============================================================================
# 2. AUD-HIGH-01, AUD-HIGH-02 & Critical Default ACL Gate Static Checks
# ==============================================================================
Add-TestResult -Id 'T03' -Name 'Mandatory Default ACL gate kept BLOCKED and evidence stored outside $drillTmp' {
    if ($extractedScript -notmatch '\$Post44DefaultAclEvidenceVerified\s*=\s*\$false') {
        throw '$Post44DefaultAclEvidenceVerified = $false gate missing.'
    }
    if ($extractedScript -notmatch 'throw\s+"DEFAULT_ACL_ACCEPTANCE_BLOCKED:') {
        throw 'DEFAULT_ACL_ACCEPTANCE_BLOCKED throw missing.'
    }
    if ($extractedScript -match 'see\s+\$drillTmp\\defacl_\*\.log') {
        throw 'Stale $drillTmp reference still present in DEFAULT_ACL_ACCEPTANCE_BLOCKED message.'
    }
    if ($extractedScript -notmatch '\$defAclDiagDir\s*=\s*New-AclLockedDirectory') {
        throw 'External $defAclDiagDir ACL-locked directory creation missing.'
    }
    foreach ($fn in @('defacl_postgres_initdb.log','defacl_template0_pre_reset.log','defacl_post_reset.log','defacl_post_restore.log')) {
        if ($extractedScript -notmatch [regex]::Escape($fn)) {
            throw "Missing capture step for $fn"
        }
    }
    if ($extractedScript -notmatch 'Join-Path\s+\$defAclDiagDir\s+\$stepFile\.log' -or $extractedScript -notmatch "Join-Path\s+\`$defAclDiagDir\s+'defacl_post_restore\.log'") {
        throw 'defacl logs are not routed into $defAclDiagDir.'
    }
}

Add-TestResult -Id 'T04' -Name 'PostgreSQL readiness uses localhost TCP, bounded timer, live psql probe & exited-container check' {
    if ($extractedScript -match "'pg_isready',\s*'-U'") {
        throw 'pg_isready without -h localhost still present.'
    }
    if ($extractedScript -notmatch "'pg_isready',\s*'-h',\s*'localhost',\s*'-p',\s*'5432'") {
        throw 'pg_isready explicit -h localhost -p 5432 check missing.'
    }
    if ($extractedScript -notmatch 'pg_catalog\.pg_is_in_recovery\(\)') {
        throw 'Live TCP psql readiness query probe missing.'
    }
    if ($extractedScript -notmatch 'CONTAINER_EXITED_BEFORE_READY' -or $extractedScript -notmatch 'PG_READINESS_TIMEOUT') {
        throw 'Bounded readiness failure diagnostics missing.'
    }
}

# ==============================================================================
# 3. AUD-HIGH-03, AUD-MED-03 & AUD-LOW-04 Role Parser Positive & Negative Tests
# ==============================================================================
Add-TestResult -Id 'T05' -Name 'Role parser preserves WITH INHERIT/SET FALSE, ADMIN FALSE, and GRANTED BY without widening' {
    $inLines = @(
        '-- pg_dumpall header',
        '\restrict token123',
        'SET default_transaction_read_only = off;',
        'SELECT pg_catalog.set_config(''search_path'', '''', false);',
        'CREATE ROLE custom_worker NOSUPERUSER NOCREATEDB;',
        'CREATE ROLE "role""one" WITH NOLOGIN;',
        'CREATE ROLE "role-two" WITH NOLOGIN;',
        'GRANT "role""one" TO "role-two" WITH INHERIT FALSE;',
        'GRANT custom_worker TO authenticator WITH SET FALSE;',
        'GRANT custom_worker TO service_role WITH ADMIN FALSE, INHERIT FALSE, SET TRUE GRANTED BY postgres;',
        'GRANT anon TO postgres WITH ADMIN OPTION GRANTED BY supabase_admin;'
    )
    $parsed = ConvertTo-FilteredRoleScript -RawLines $inLines -TargetDatabase 'lex_cls05b2_restore_db'
    $sql = $parsed.SqlLines -join "`n"
    if ($sql -notmatch [regex]::Escape('GRANT "role""one" TO "role-two" WITH INHERIT FALSE;')) {
        throw "INHERIT FALSE was stripped or corrupted: $sql"
    }
    if ($sql -notmatch [regex]::Escape('GRANT "custom_worker" TO "authenticator" WITH SET FALSE;')) {
        throw "SET FALSE was stripped or corrupted: $sql"
    }
    if ($sql -notmatch [regex]::Escape('GRANT "custom_worker" TO "service_role" WITH ADMIN FALSE, INHERIT FALSE, SET TRUE GRANTED BY "postgres";')) {
        throw "Combined ADMIN FALSE / INHERIT FALSE / SET TRUE / GRANTED BY not preserved: $sql"
    }
    if ($parsed.Summary.skipped_superuser_dest_grants -ne 1) {
        throw "Expected 1 skipped postgres grant, got $($parsed.Summary.skipped_superuser_dest_grants)"
    }
}

Add-TestResult -Id 'T06' -Name 'Role parser fails closed on ADMIN OPTION, malformed commas, bad GRANTED BY, and pre-skip bypasses' {
    $badGrantCases = @(
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO authenticator WITH INHERIT OPTION;'); Expect = 'REJECTED_UNSUPPORTED_GRANT_OPTIONS' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO authenticator WITH SET OPTION;'); Expect = 'REJECTED_UNSUPPORTED_GRANT_OPTIONS' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO authenticator WITH ADMIN OPTION;'); Expect = 'REJECTED_ADMIN_OPTION_GRANT' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO authenticator WITH ADMIN TRUE;'); Expect = 'REJECTED_ADMIN_OPTION_GRANT' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO authenticator WITH , INHERIT FALSE;'); Expect = 'REJECTED_UNSUPPORTED_GRANT_OPTIONS' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO authenticator WITH INHERIT FALSE ,;'); Expect = 'REJECTED_MALFORMED_GRANT_COMMA' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO authenticator WITH INHERIT FALSE ,, SET FALSE;'); Expect = 'REJECTED_UNSUPPORTED_GRANT_OPTIONS' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO authenticator WITH INHERIT FALSE SET FALSE;'); Expect = 'REJECTED_UNSUPPORTED_GRANT_OPTIONS' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO authenticator WITH INHERIT FALSE , GRANTED BY postgres;'); Expect = 'REJECTED_MALFORMED_GRANT_COMMA' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO authenticator WITH INHERIT FALSE, INHERIT TRUE;'); Expect = 'REJECTED_DUPLICATE_GRANT_OPTION' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO authenticator GRANTED BY bad-grantor;'); Expect = 'REJECTED_MALFORMED_GRANTED_BY' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO authenticator GRANTED BY PUBLIC;'); Expect = 'REJECTED_GRANTED_BY_ROLE' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO authenticator GRANTED BY rdsadmin;'); Expect = 'REJECTED_GRANTED_BY_ROLE' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO postgres WITH INHERIT OPTION;'); Expect = 'REJECTED_UNSUPPORTED_GRANT_OPTIONS' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO postgres WITH INHERIT FALSE,;'); Expect = 'REJECTED_MALFORMED_GRANT_COMMA' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO supabase_admin GRANTED BY bad-role;'); Expect = 'REJECTED_MALFORMED_GRANTED_BY' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO PUBLIC;'); Expect = 'REJECTED_PUBLIC_ROLE_MEMBERSHIP' }
    )
    foreach ($c in $badGrantCases) {
        $threwCode = ''
        try {
            [void](ConvertTo-FilteredRoleScript -RawLines $c.Lines)
        } catch {
            $threwCode = $_.Exception.Message
        }
        if ($threwCode -notmatch [regex]::Escape($c.Expect)) {
            throw "Malformed or unsafe GRANT did not fail with '$($c.Expect)' ($($c.Lines[-1])): got [$threwCode]"
        }
    }
}

Add-TestResult -Id 'T07' -Name 'Role parser rejects multi-statements, comments, unquoted hyphens, and asymmetric PASSWORD/GUC vectors' {
    $badSqlCases = @(
        @{ Sql = 'CREATE ROLE bad-hyphen;'; Expect = 'UNSUPPORTED_ROLES_SQL_STATEMENT' },
        @{ Sql = 'CREATE ROLE r1; DROP TABLE users;'; Expect = 'REJECTED_MULTI_STATEMENT' },
        @{ Sql = 'SET default_transaction_read_only = off; SELECT pg_sleep(1);'; Expect = 'REJECTED_MULTI_STATEMENT' },
        @{ Sql = 'CREATE ROLE r1; -- trailing inline comment'; Expect = 'REJECTED_INLINE_COMMENT' },
        @{ Sql = 'CREATE ROLE /* comment */ r1;'; Expect = 'REJECTED_BLOCK_COMMENT' },
        @{ Sql = 'CREATE ROLE $tag$r1$tag$;'; Expect = 'REJECTED_DOLLAR_QUOTING' },
        @{ Sql = "CREATE ROLE r1 PASSWORD 'secret';"; Expect = 'REJECTED_PASSWORD_LITERAL' },
        @{ Sql = "CREATE ROLE r1 WITH ENCRYPTED PASSWORD 'secret';"; Expect = 'REJECTED_PASSWORD_LITERAL' },
        @{ Sql = "ALTER ROLE authenticator PASSWORD 'secret';"; Expect = 'REJECTED_PASSWORD_LITERAL' },
        @{ Sql = "ALTER ROLE authenticator WITH UNENCRYPTED PASSWORD 'secret';"; Expect = 'REJECTED_PASSWORD_LITERAL' },
        @{ Sql = 'ALTER ROLE authenticator IN ROLE supabase_admin;'; Expect = 'REJECTED_UNSUPPORTED_ROLE_ATTRIBUTE' },
        @{ Sql = 'ALTER ROLE authenticator IN DATABASE postgres SET search_path TO pg_temp, public;'; Expect = 'REJECTED_UNSAFE_GUC_VALUE' },
        @{ Sql = "ALTER ROLE authenticator SET search_path TO 'pg_temp, public';"; Expect = 'REJECTED_UNSAFE_GUC_VALUE' },
        @{ Sql = 'ALTER ROLE authenticator IN DATABASE otherdb SET statement_timeout TO 0;'; Expect = 'REJECTED_ALTER_ROLE_IN_DATABASE' }
    )
    foreach ($c in $badSqlCases) {
        $threwCode = ''
        try {
            [void](ConvertTo-FilteredRoleScript -RawLines @($c.Sql))
        } catch {
            $threwCode = $_.Exception.Message
        }
        if ($threwCode -notmatch [regex]::Escape($c.Expect)) {
            throw "Unsafe statement did not fail with '$($c.Expect)' ($($c.Sql)): got [$threwCode]"
        }
    }
}

Add-TestResult -Id 'T08' -Name 'Role parser symmetric ALTER/IN DATABASE RESET ALL, negative integers & multi-schema search_path' {
    $okLines = @(
        'ALTER ROLE authenticator IN DATABASE postgres RESET ALL;',
        'ALTER ROLE authenticator RESET ALL;',
        'ALTER ROLE authenticator IN DATABASE postgres SET lock_timeout TO -1;',
        'ALTER ROLE authenticator SET statement_timeout TO -1;',
        'ALTER ROLE authenticator IN DATABASE postgres SET pgrst.db_use_legacy_gucs TO FALSE;',
        'ALTER ROLE authenticator SET search_path TO "$user", public, extensions;'
    )
    $res = ConvertTo-FilteredRoleScript -RawLines $okLines -TargetDatabase 'lex_cls05b2_test_db'
    $joined = $res.SqlLines -join "`n"
    if ($joined -notmatch 'ALTER ROLE "authenticator" IN DATABASE "lex_cls05b2_test_db" RESET ALL;') {
        throw "IN DATABASE RESET ALL missing: $joined"
    }
    if ($joined -notmatch 'ALTER ROLE "authenticator" IN DATABASE "lex_cls05b2_test_db" SET "lock_timeout" TO -1;') {
        throw "Negative integer GUC missing: $joined"
    }
    if ($joined -notmatch [regex]::Escape('ALTER ROLE "authenticator" SET "search_path" TO "$user", "public", "extensions";')) {
        throw "Multi-schema search_path normalization mismatch: $joined"
    }
}

# ==============================================================================
# 4. AUD-MED-01, AUD-HIGH-01, AUD-MED-02, AUD-LOW-03 Real NTFS ACL & Cleanup Tests
# ==============================================================================
Add-TestResult -Id 'T09' -Name 'NTFS ACL dir inheritance, per-file lock/verify, ReadOnly wipe & standalone failure log banner' {
    $tmpRoot = Join-Path $env:TEMP ('lex_static_test_acl_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $failDirCreated = $null
    try {
        [void](New-AclLockedDirectory -DirPath $tmpRoot)
        Assert-PathAclLockedToCurrentUser -PathToCheck $tmpRoot -ExpectDirectory

        $roFile = Join-Path $tmpRoot 'readonly_secret.txt'
        Write-LockedUtf8File -FilePath $roFile -Content 'topsecret123'
        $roItem = Get-Item -LiteralPath $roFile -Force
        $roItem.Attributes = ($roItem.Attributes -bor [System.IO.FileAttributes]::ReadOnly)
        Assert-PathAclLockedToCurrentUser -PathToCheck $roFile
        Clear-DrillTempFile -PathToWipe $roFile
        if (Test-Path -LiteralPath $roFile) { throw 'ReadOnly temp file was not wiped and deleted.' }

        $srcErr = Join-Path $tmpRoot 'mock_stderr.log'
        Write-LockedUtf8File -FilePath $srcErr -Content "FATAL: postgres://user:pass@host/db Bearer abc.def.ghi +919876543210`nCOPY public.t FROM stdin;`n"
        $failDirCreated = Save-RestrictedRestoreFailureLog -SourceErrLog $srcErr -RunStamp ('test_' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        Assert-PathAclLockedToCurrentUser -PathToCheck ([System.IO.Path]::GetDirectoryName($failDirCreated)) -ExpectDirectory
        Assert-PathAclLockedToCurrentUser -PathToCheck $failDirCreated
        $failTxt = [System.IO.File]::ReadAllText($failDirCreated, [System.Text.Encoding]::UTF8)
        if ($failTxt -match 'Clear-DrillTempFile') { throw 'Standalone banner still references script-local Clear-DrillTempFile.' }
        if ($failTxt -match 'pass@host|\+919876543210') { throw 'Failure log redaction missed credential/phone literal.' }
    }
    finally {
        if ($failDirCreated -and (Test-Path -LiteralPath ([System.IO.Path]::GetDirectoryName($failDirCreated)))) {
            Remove-Item -LiteralPath ([System.IO.Path]::GetDirectoryName($failDirCreated)) -Recurse -Force -ErrorAction SilentlyContinue
        }
        if (Test-Path -LiteralPath $tmpRoot) {
            Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Add-TestResult -Id 'T10' -Name 'Cleanup resilience: locked file does not block sibling wipes and Assert-PathAclLocked detects inherited ACE' {
    $tmpResDir = Join-Path $env:TEMP ('lex_static_test_resil_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $holdStream = $null
    try {
        [void](New-AclLockedDirectory -DirPath $tmpResDir)
        $f1 = Join-Path $tmpResDir 'a_unlocked.txt'
        $f2 = Join-Path $tmpResDir 'b_locked.txt'
        $f3 = Join-Path $tmpResDir 'c_unlocked.txt'
        Write-LockedUtf8File -FilePath $f1 -Content 'secret1'
        Write-LockedUtf8File -FilePath $f2 -Content 'secret2'
        Write-LockedUtf8File -FilePath $f3 -Content 'secret3'

        # Replicate per-file independent cleanup loop with a real open lock on f2
        $holdStream = [System.IO.File]::Open($f2, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $errs = New-Object System.Collections.Generic.List[string]
        foreach ($tf in @(Get-ChildItem -LiteralPath $tmpResDir -File -Force)) {
            try { Clear-DrillTempFile -PathToWipe $tf.FullName } catch { $errs.Add($_.Exception.Message) }
        }
        if ((Test-Path -LiteralPath $f1) -or (Test-Path -LiteralPath $f3)) {
            throw 'Sibling unlocked temp files were skipped after locked file error.'
        }
        if ($errs.Count -ne 1) {
            throw "Expected exactly 1 error from locked file, got $($errs.Count)"
        }

        # Negative ACL inheritance detection check
        $inhDir = Join-Path $tmpResDir 'inh_bad'
        [void][System.IO.Directory]::CreateDirectory($inhDir)
        $badAcl = Get-Acl -LiteralPath $inhDir
        $badAcl.SetAccessRuleProtection($false, $true)
        Set-Acl -LiteralPath $inhDir -AclObject $badAcl
        $aclThrew = $false
        try { Assert-PathAclLockedToCurrentUser -PathToCheck $inhDir -ExpectDirectory } catch { $aclThrew = $true }
        if (-not $aclThrew) { throw 'Assert-PathAclLockedToCurrentUser failed to reject unprotected ACL.' }
    }
    finally {
        if ($holdStream) { $holdStream.Dispose() }
        if (Test-Path -LiteralPath $tmpResDir) {
            Remove-Item -LiteralPath $tmpResDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Add-TestResult -Id 'T11' -Name 'cls05b1 ACL inheritance flags, per-file ACL locking, ReadOnly wipe, and UTF-8 process encoding present' {
    $b1Text = [System.IO.File]::ReadAllText($B1Path, [System.Text.Encoding]::UTF8)
    if ($b1Text -notmatch 'ContainerInherit.*ObjectInherit' -or $b1Text -notmatch 'Set-PathLockedToCurrentUser\s+-TargetPath\s+\$outPath') {
        throw 'cls05b1 missing ContainerInherit/ObjectInherit or per-file ACL lock.'
    }
    if ($b1Text -notmatch 'FileAttributes\]::ReadOnly' -or $b1Text -notmatch 'StandardOutputEncoding\s*=\s*\$Utf8NoBom') {
        throw 'cls05b1 missing ReadOnly attribute handling or UTF-8 process encoding.'
    }
}

# ==============================================================================
# 5. AUD-MED-04, AUD-MED-05 & AUD-LOW-05 Mocked Docker State Machine Tests
# ==============================================================================
Add-TestResult -Id 'T12' -Name 'Mock Docker rejects CreateOutputId mismatch (Net/Vol/Ctr) without deleting unverified resources' {
    $rmCalls = New-Object System.Collections.Generic.List[string]

    # Case A: Network CreateOutputId mismatch
    $trNet = New-DrillResourceTracker -RunId 'run1' -NetworkName 'lex_cls05b2_drill_net' -VolumeName 'lex_cls05b2_drill_pgvol' -ContainerName 'lex_cls05b2_drill_pg17'
    $mockNetMis = {
        param([string[]]$DockerArgs)
        $joined = $DockerArgs -join ' '
        if ($DockerArgs[0] -eq 'network' -and $DockerArgs[1] -eq 'create') { return [pscustomobject]@{ ExitCode = 0; Stdout = ('a' * 64); Stderr = '' } }
        if ($DockerArgs[0] -eq 'network' -and $DockerArgs[1] -eq 'inspect') { return [pscustomobject]@{ ExitCode = 0; Stdout = (('b' * 64) + '|lex_cls05b2_drill_net|true|cls05b2|run1'); Stderr = '' } }
        if ($joined -match '\brm\b') { $rmCalls.Add($joined) }
        return [pscustomobject]@{ ExitCode = 0; Stdout = ''; Stderr = '' }
    }
    $threwNet = $false
    try { New-OwnedDockerNetwork -Tracker $trNet -InvokeDocker $mockNetMis } catch { $threwNet = ($_.Exception.Message -match 'OWNERSHIP_VERIFICATION_FAILED') }
    if (-not $threwNet -or -not $trNet.Network.UnresolvedPartial) { throw 'Network ID mismatch did not set UnresolvedPartial.' }
    $cErrNet = New-Object System.Collections.Generic.List[string]
    Remove-OwnedDrillResources -Tracker $trNet -CleanupErrors $cErrNet -InvokeDocker $mockNetMis
    if ($rmCalls.Count -ne 0 -or ($cErrNet -join ' ') -notmatch 'UNRESOLVED_PARTIAL_RESOURCE \(MANUAL_CLEANUP_REQUIRED\)') {
        throw 'Cleanup deleted unverified Network or missed manual cleanup alert.'
    }

    # Case B: Volume CreateOutputId mismatch
    $trVol = New-DrillResourceTracker -RunId 'run1b' -NetworkName 'lex_cls05b2_drill_net' -VolumeName 'lex_cls05b2_drill_pgvol' -ContainerName 'lex_cls05b2_drill_pg17'
    $mockVolMis = {
        param([string[]]$DockerArgs)
        $joined = $DockerArgs -join ' '
        if ($DockerArgs[0] -eq 'volume' -and $DockerArgs[1] -eq 'create') { return [pscustomobject]@{ ExitCode = 0; Stdout = 'wrong_vol_output'; Stderr = '' } }
        if ($DockerArgs[0] -eq 'volume' -and $DockerArgs[1] -eq 'inspect') { return [pscustomobject]@{ ExitCode = 0; Stdout = 'lex_cls05b2_drill_pgvol|cls05b2|run1b'; Stderr = '' } }
        if ($joined -match '\brm\b') { $rmCalls.Add($joined) }
        return [pscustomobject]@{ ExitCode = 0; Stdout = ''; Stderr = '' }
    }
    $threwVol = $false
    try { New-OwnedDockerVolume -Tracker $trVol -InvokeDocker $mockVolMis } catch { $threwVol = ($_.Exception.Message -match 'OWNERSHIP_VERIFICATION_FAILED') }
    if (-not $threwVol -or -not $trVol.Volume.UnresolvedPartial) { throw 'Volume ID mismatch did not set UnresolvedPartial.' }

    # Case C: Container CreateOutputId mismatch
    $trCtr = New-DrillResourceTracker -RunId 'run1c' -NetworkName 'lex_cls05b2_drill_net' -VolumeName 'lex_cls05b2_drill_pgvol' -ContainerName 'lex_cls05b2_drill_pg17'
    $mockCtrMis = {
        param([string[]]$DockerArgs)
        $joined = $DockerArgs -join ' '
        if ($DockerArgs[0] -eq 'run') { return [pscustomobject]@{ ExitCode = 0; Stdout = ('1' * 64); Stderr = '' } }
        if ($DockerArgs[0] -eq 'container' -and $DockerArgs[1] -eq 'inspect') { return [pscustomobject]@{ ExitCode = 0; Stdout = (('2' * 64) + '|/lex_cls05b2_drill_pg17|cls05b2|run1c'); Stderr = '' } }
        if ($joined -match '\brm\b') { $rmCalls.Add($joined) }
        return [pscustomobject]@{ ExitCode = 0; Stdout = ''; Stderr = '' }
    }
    $threwCtr = $false
    try { New-OwnedDockerContainer -Tracker $trCtr -RunArgs @('run', '-d') -InvokeDocker $mockCtrMis } catch { $threwCtr = ($_.Exception.Message -match 'OWNERSHIP_VERIFICATION_FAILED') }
    if (-not $threwCtr -or -not $trCtr.Container.UnresolvedPartial) { throw 'Container ID mismatch did not set UnresolvedPartial.' }
    $cErrAll = New-Object System.Collections.Generic.List[string]
    Remove-OwnedDrillResources -Tracker $trVol -CleanupErrors $cErrAll -InvokeDocker $mockVolMis
    Remove-OwnedDrillResources -Tracker $trCtr -CleanupErrors $cErrAll -InvokeDocker $mockCtrMis
    if ($rmCalls.Count -ne 0 -or $cErrAll.Count -ne 2) { throw "Cleanup deleted mismatch Vol/Ctr or missed errors (rm=$($rmCalls.Count) err=$($cErrAll.Count))." }
}

Add-TestResult -Id 'T13' -Name 'Mock Docker helper enforces --network none, dual labels, create-ID parity & tracked cleanup' {
    $tr = New-DrillResourceTracker -RunId 'run2' -NetworkName 'lex_cls05b2_drill_net' -VolumeName 'lex_cls05b2_drill_pgvol' -ContainerName 'lex_cls05b2_drill_pg17'
    $createCmds = New-Object System.Collections.Generic.List[string]
    $rmSeen = New-Object System.Collections.Generic.List[string]
    $state = [ordered]@{ Exists = $false }
    $hid = 'c' * 64
    $mockHelperDocker = {
        param([string[]]$DockerArgs)
        $joined = $DockerArgs -join ' '
        if ($DockerArgs[0] -eq 'create') {
            $createCmds.Add($joined)
            $state.Exists = $true
            return [pscustomobject]@{ ExitCode = 0; Stdout = $hid; Stderr = '' }
        }
        if ($DockerArgs[0] -eq 'container' -and $DockerArgs[1] -eq 'inspect') {
            if (-not $state.Exists) { return [pscustomobject]@{ ExitCode = 1; Stdout = ''; Stderr = 'Error: No such container' } }
            if ($DockerArgs[3] -eq '{{.Id}}') { return [pscustomobject]@{ ExitCode = 0; Stdout = $hid; Stderr = '' } }
            if ($DockerArgs[3] -match 'HostConfig') { return [pscustomobject]@{ ExitCode = 0; Stdout = "$hid|/lex_cls05b2_drill_sha256|cls05b2|run2|none|false|{}|none,"; Stderr = '' } }
            return [pscustomobject]@{ ExitCode = 0; Stdout = "$hid|/lex_cls05b2_drill_sha256|cls05b2|run2"; Stderr = '' }
        }
        if ($DockerArgs[0] -eq 'start') {
            return [pscustomobject]@{ ExitCode = 0; Stdout = 'ok'; Stderr = '' }
        }
        if ($DockerArgs[0] -eq 'rm') {
            $state.Exists = $false
            $rmSeen.Add($joined)
            return [pscustomobject]@{ ExitCode = 0; Stdout = $hid; Stderr = '' }
        }
        throw "Unexpected mock docker call: $joined"
    }
    $res = Invoke-OwnedEphemeralDockerHelper -Tracker $tr -HelperName 'lex_cls05b2_drill_sha256' -CreateBodyArgs @('img', 'cmd') -InvokeDocker $mockHelperDocker
    if ($res.ExitCode -ne 0 -or -not ($tr.Helpers[0].RemovedConfirmed) -or $rmSeen.Count -ne 1) {
        throw 'Helper lifecycle failed or did not confirm removal.'
    }
    $createStr = $createCmds -join ' '
    if ($createStr -notmatch '--network none' -or $createStr -match '--rm\b') {
        throw "Helper must enforce --network none without anonymous --rm: $createStr"
    }
}

Add-TestResult -Id 'T14' -Name 'Mock Docker container rejects immediate exit (AUD-LOW-05), PublishAllPorts & multi-net attachment' {
    $cid = 'd' * 64
    $cases = @(
        @{ Line = 'false|exited|1|boom|false|{}|null|lex_cls05b2_drill_net,'; Expect = 'CONTAINER_NOT_RUNNING' },
        @{ Line = 'true|running|0||true|{}|{"5432/tcp":null}|lex_cls05b2_drill_net,'; Expect = 'Isolation assertion failed' },
        @{ Line = 'true|running|0||false|{}|{"5432/tcp":null}|lex_cls05b2_drill_net,bridge,'; Expect = 'Isolation assertion failed' }
    )
    foreach ($c in $cases) {
        $tr = New-DrillResourceTracker -RunId 'run3' -NetworkName 'lex_cls05b2_drill_net' -VolumeName 'lex_cls05b2_drill_pgvol' -ContainerName 'lex_cls05b2_drill_pg17'
        $mockCtr = {
            param([string[]]$DockerArgs)
            if ($DockerArgs[0] -eq 'run') { return [pscustomobject]@{ ExitCode = 0; Stdout = $cid; Stderr = '' } }
            if ($DockerArgs[0] -eq 'container' -and $DockerArgs[1] -eq 'inspect') {
                if ($DockerArgs[3] -match 'State\.Running') {
                    return [pscustomobject]@{ ExitCode = 0; Stdout = $c.Line; Stderr = '' }
                }
                return [pscustomobject]@{ ExitCode = 0; Stdout = "$cid|/lex_cls05b2_drill_pg17|cls05b2|run3"; Stderr = '' }
            }
            return [pscustomobject]@{ ExitCode = 0; Stdout = ''; Stderr = '' }
        }
        $threw = $false
        try { New-OwnedDockerContainer -Tracker $tr -RunArgs @('run', '-d') -InvokeDocker $mockCtr } catch { $threw = ($_.Exception.Message -match $c.Expect) }
        if (-not $threw) { throw "Container case ($($c.Line)) failed to throw '$($c.Expect)'." }
    }
}

# ==============================================================================
# 6. AUD-LOW-01, AUD-LOW-02, AUD-MED-06, AUD-LOW-06 & Doc Consistency Tests
# ==============================================================================
Add-TestResult -Id 'T15' -Name 'Assert-BackupHashesIntact returns non-unwrapped [string[]] under StrictMode and verifies real backups' {
    $okHashes = Assert-BackupHashesIntact -PostDir $BackupDir -PrevDir $PrevBkDir
    if ($null -eq $okHashes -or $okHashes.GetType().Name -ne 'String[]' -or $okHashes.Count -ne 0) {
        throw '0-element return unwrapped from [string[]] or live backup hash mismatch detected!'
    }
    $missingSingle = Join-Path $env:TEMP ('lex_nonexist_bk_' + [guid]::NewGuid().ToString('N').Substring(0, 6))
    # Construct 1-failure path via nonexistent PostDir vs real PrevDir -> at least 4 missing, test AST/type invariance
    $arr1 = Assert-BackupHashesIntact -PostDir $missingSingle -PrevDir $PrevBkDir
    if ($arr1.GetType().Name -ne 'String[]' -or $arr1.Count -ne 4) {
        throw "Unexpected failure array shape/count: $($arr1.Count)"
    }
}

Add-TestResult -Id 'T16' -Name 'Invoke-NativeChecked decodes non-ASCII UTF-8 accurately and ACL-locks output log' {
    $psExe = (Get-Command powershell -ErrorAction Stop).Source
    $tmpLog = Join-Path $env:TEMP ('lex_utf8_test_' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.log')
    $expectedToken = 'INR_' + [char]0x20B9 + '_cafe_' + [char]0x00E9
    try {
        $cmd = "[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new(`$false); Write-Output ('INR_' + [char]0x20B9 + '_cafe_' + [char]0x00E9)"
        $r = Invoke-NativeChecked -ExePath $psExe -ArgList @('-NoProfile', '-Command', $cmd) -StdOutLog $tmpLog
        if ($r.ExitCode -ne 0 -or $r.Stdout.Trim() -ne $expectedToken) {
            throw "UTF-8 decode mismatch: expected=[$expectedToken] got=[$($r.Stdout.Trim())]"
        }
        Assert-PathAclLockedToCurrentUser -PathToCheck $tmpLog
    }
    finally {
        if (Test-Path -LiteralPath $tmpLog) { Remove-Item -LiteralPath $tmpLog -Force -ErrorAction SilentlyContinue }
    }
}

Add-TestResult -Id 'T17' -Name 'SQL static checks: 02a EMPTY_ACL handling, pg_cron TestDb isolation & 04_row_sig dynamic scanner' {
    if ($extractedScript -notmatch "LEFT JOIN LATERAL pg_catalog\.aclexplode\(d\.defaclacl\)" -or $extractedScript -notmatch "EMPTY_ACL") {
        throw '02a_capture_defacl.sql missing LEFT JOIN LATERAL / EMPTY_ACL distinction.'
    }
    if ($extractedScript -notmatch "pg_temp\._lex_snapshot_sigs\(\)" -or $extractedScript -notmatch "attacl" -or $extractedScript -notmatch "pg_extension") {
        throw '04_row_sig.sql missing dynamic table scanner or expanded catalog metadata.'
    }
    if ($extractedScript -notmatch '\$TestDb\s*=\s*''lex_cls05b2_test_db''' -or $extractedScript -notmatch 'CRON_BG\\\|0:0\\\|') {
        throw 'pg_cron twin database ($TestDb) isolation checks missing.'
    }
    $sqlSuites = @(Get-ChildItem -LiteralPath $TestsDir -Filter '*.sql' -File)
    if ($sqlSuites.Count -ne 28) { throw "Expected 28 suites under supabase\tests, found $($sqlSuites.Count)." }
}

function Test-Stage5DocAndJsonConsistency {
    param(
        [Parameter(Mandatory)][string]$TargetStage5Dir,
        [AllowEmptyString()][AllowEmptyCollection()][Parameter(Mandatory)][string[]]$TargetPlanLines,
        [Parameter(Mandatory)][string]$TargetReadinessJsonPath
    )
    $intendedImplFiles = @(
        'cls05b1_capture_post44_backup.ps1',
        'cls05b1_backup_script_review.md',
        'cls05b1_security_remediation_report.md',
        'cls05b2_1_decrypt_only_security_review.md',
        'cls05b2_defect_remediation_report.md',
        'cls05b2_independent_backup_verification.md',
        'cls05b2_isolated_restore_drill_plan.md',
        'cls05b2_restore_readiness_report.json'
    )
    $scanFiles = New-Object System.Collections.Generic.List[System.IO.FileInfo]
    foreach ($fn in $intendedImplFiles) {
        $fp = Join-Path $TargetStage5Dir $fn
        if (-not (Test-Path -LiteralPath $fp -PathType Leaf)) {
            throw "Missing required Stage 5 implementation/readiness file for T18 scan: $fp"
        }
        [void]$scanFiles.Add((Get-Item -LiteralPath $fp))
    }
    $staleHits = @($scanFiles | Select-String -Pattern '1F132422CC9F967B8FA3122EF0E65257C543B2671D7E3C4|02b_capture_defacl|02c_')
    if ($staleHits.Count -gt 0) {
        throw "Found stale Stage 5 reference(s): $($staleHits[0].Filename):$($staleHits[0].LineNumber)"
    }

    $cls05b4Plan = Join-Path $TargetStage5Dir 'cls05b4_2_default_acl_evidence_collection_plan.md'
    if (Test-Path -LiteralPath $cls05b4Plan -PathType Leaf) {
        $b4Stale = @(Select-String -LiteralPath $cls05b4Plan -Pattern '1F132422CC9F967B8FA3122EF0E65257C543B2671D7E3C4|(?<![A-Za-z0-9_])02b_capture_defacl\.sql\b|02c_|CLS-05B\.3\.4 Hardened')
        if ($b4Stale.Count -gt 0) {
            throw "Found stale Stage 5 reference(s) in collection plan: $($b4Stale[0].Filename):$($b4Stale[0].LineNumber)"
        }
    }

    $planHdrHits = @($TargetPlanLines | Where-Object { $_ -match '02a/02_acl_reset/02b|CLS-05B\.3\.4 Hardened' })
    if ($planHdrHits.Count -gt 0) { throw 'Plan still contains stale 02a/02b or CLS-05B.3.4 label.' }

    if (-not (Test-Path -LiteralPath $TargetReadinessJsonPath -PathType Leaf)) {
        throw "Missing readiness report JSON: $TargetReadinessJsonPath"
    }
    $j = Get-Content -LiteralPath $TargetReadinessJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($j.overall_readiness_verdict.status -ne 'NOT_READY' -or $j.overall_readiness_verdict.default_acl_acceptance_gate -ne 'BLOCKED' -or $j.overall_readiness_verdict.plan_remediation_review_status -ne 'READY_FOR_INDEPENDENT_RE_REVIEW') {
        throw 'cls05b2_restore_readiness_report.json verdict flags do not reflect NOT_READY + BLOCKED + READY_FOR_INDEPENDENT_RE_REVIEW.'
    }
    $p41 = @($j.phase_checks | Where-Object { $_.id -eq 'P4-01' })[0]
    $p42 = @($j.phase_checks | Where-Object { $_.id -eq 'P4-02' })[0]
    if ($p41.status -ne 'READY_FOR_INDEPENDENT_RE_REVIEW' -or $p42.status -ne 'BLOCKED') {
        throw 'P4-01 or P4-02 phase_checks status invalid in readiness JSON.'
    }
}

Add-TestResult -Id 'T18' -Name 'Stage 5 docs & JSON consistency: zero stale hashes/filenames/readiness states' {
    Test-Stage5DocAndJsonConsistency -TargetStage5Dir $Stage5Dir -TargetPlanLines $planLines -TargetReadinessJsonPath $ReadJson

    # Synthetic regression self-tests for T18 scoping (intended files only; no false positives from review reports)
    $tmpT18 = Join-Path $env:TEMP ('lex_static_t18_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    try {
        [void][System.IO.Directory]::CreateDirectory($tmpT18)
        $synImpl = @(
            'cls05b1_capture_post44_backup.ps1',
            'cls05b1_backup_script_review.md',
            'cls05b1_security_remediation_report.md',
            'cls05b2_1_decrypt_only_security_review.md',
            'cls05b2_defect_remediation_report.md',
            'cls05b2_independent_backup_verification.md',
            'cls05b2_isolated_restore_drill_plan.md'
        )
        foreach ($sf in $synImpl) {
            [System.IO.File]::WriteAllText((Join-Path $tmpT18 $sf), "clean implementation text`n", $utf8NoBom)
        }
        $synJsonPath = Join-Path $tmpT18 'cls05b2_restore_readiness_report.json'
        $synJsonBody = '{"overall_readiness_verdict":{"status":"NOT_READY","default_acl_acceptance_gate":"BLOCKED","plan_remediation_review_status":"READY_FOR_INDEPENDENT_RE_REVIEW"},"phase_checks":[{"id":"P4-01","status":"READY_FOR_INDEPENDENT_RE_REVIEW"},{"id":"P4-02","status":"BLOCKED"}]}'
        [System.IO.File]::WriteAllText($synJsonPath, $synJsonBody, $utf8NoBom)
        $synPlanPath = Join-Path $tmpT18 'cls05b4_2_default_acl_evidence_collection_plan.md'
        [System.IO.File]::WriteAllText($synPlanPath, "02b_capture_defacl_extended.sql`n", $utf8NoBom)
        $synReportPath = Join-Path $tmpT18 'cls05b4_7_independent_remediation_review.md'
        $staleHashTok = '1F132422CC9F967B' + '8FA3122EF0E65257C543B2671D7E3C4'
        $staleSqlTok  = '02b_capture_' + 'defacl.sql'
        $staleCSqlTok = '02c_' + 'capture_defacl.sql'
        [System.IO.File]::WriteAllText($synReportPath, "Review note discussing $staleSqlTok $staleCSqlTok $staleHashTok`n", $utf8NoBom)

        # 1. Clean intended files + review report citing stale tokens -> must PASS
        Test-Stage5DocAndJsonConsistency -TargetStage5Dir $tmpT18 -TargetPlanLines @('clean plan') -TargetReadinessJsonPath $synJsonPath

        # 2. Missing intended file -> must FAIL
        $b1Syn = Join-Path $tmpT18 'cls05b1_capture_post44_backup.ps1'
        Remove-Item -LiteralPath $b1Syn -Force
        $threwMiss = $false
        try { Test-Stage5DocAndJsonConsistency -TargetStage5Dir $tmpT18 -TargetPlanLines @('clean') -TargetReadinessJsonPath $synJsonPath } catch { $threwMiss = ($_.Exception.Message -match 'Missing required Stage 5 implementation/readiness file') }
        [System.IO.File]::WriteAllText($b1Syn, "clean`n", $utf8NoBom)
        if (-not $threwMiss) { throw 'T18 failed to reject missing intended implementation file.' }

        # 3. Regression in intended implementation file -> must FAIL
        [System.IO.File]::WriteAllText($b1Syn, "stale $staleHashTok`n", $utf8NoBom)
        $threwImplReg = $false
        try { Test-Stage5DocAndJsonConsistency -TargetStage5Dir $tmpT18 -TargetPlanLines @('clean') -TargetReadinessJsonPath $synJsonPath } catch { $threwImplReg = ($_.Exception.Message -match 'Found stale Stage 5 reference') }
        [System.IO.File]::WriteAllText($b1Syn, "clean`n", $utf8NoBom)
        if (-not $threwImplReg) { throw 'T18 failed to detect regression in cls05b1 implementation file.' }

        # 4. Regression in cls05b4_2 collection plan (legacy 02b .sql or 02c_) -> must FAIL
        [System.IO.File]::WriteAllText($synPlanPath, "stale $staleSqlTok`n", $utf8NoBom)
        $threwB4Reg = $false
        try { Test-Stage5DocAndJsonConsistency -TargetStage5Dir $tmpT18 -TargetPlanLines @('clean') -TargetReadinessJsonPath $synJsonPath } catch { $threwB4Reg = ($_.Exception.Message -match 'Found stale Stage 5 reference.*collection plan') }
        [System.IO.File]::WriteAllText($synPlanPath, "02b_capture_defacl_extended.sql`n", $utf8NoBom)
        if (-not $threwB4Reg) { throw 'T18 failed to detect stale 02b SQL reference in collection plan.' }

        # 5. Regression in PlanLines -> must FAIL
        $threwPlan = $false
        try { Test-Stage5DocAndJsonConsistency -TargetStage5Dir $tmpT18 -TargetPlanLines @('CLS-05B.3.4 Hardened') -TargetReadinessJsonPath $synJsonPath } catch { $threwPlan = ($_.Exception.Message -match 'Plan still contains stale') }
        if (-not $threwPlan) { throw 'T18 failed to detect stale CLS-05B.3.4 plan header.' }
    } finally {
        if (Test-Path -LiteralPath $tmpT18) { Remove-Item -LiteralPath $tmpT18 -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Add-TestResult -Id 'T19' -Name 'Standalone cleanup snippet parses in PS 5.1 & has zero script-local dependencies' {
    $sec8Lines = $planLines[$psEndIdx..($planLines.Length - 1)] -join "`n"
    if ($sec8Lines -match 'Clear-DrillTempFile|Split-Path\s+-LiteralPath') {
        throw 'Section 8 still contains script-local Clear-DrillTempFile or broken Split-Path -LiteralPath.'
    }
    if ($extractedScript -notmatch '\$primaryError' -or $extractedScript -notmatch 'Remove-OwnedDrillResources' -or $extractedScript -notmatch 'catch\s*\{\s*[\s\S]*?Assert-BackupHashesIntact') {
        throw 'finally block missing wrapped Assert-BackupHashesIntact or Remove-OwnedDrillResources protection.'
    }
}

# ==============================================================================
# 7. CLS-05B.2 Role-Parser IN DATABASE, GRANTED BY & Preflight Remediation Tests
# ==============================================================================
Add-TestResult -Id 'T20' -Name 'Role parser skips valid postgres and supabase_admin IN DATABASE postgres GUCs into skipped_managed_roles without SQL' {
    $inLines = @(
        'ALTER ROLE postgres IN DATABASE postgres SET statement_timeout TO ''30s'';',
        'ALTER ROLE postgres IN DATABASE postgres SET search_path TO "$user", public, extensions;',
        'ALTER ROLE postgres IN DATABASE postgres RESET ALL;',
        'ALTER ROLE supabase_admin IN DATABASE postgres SET idle_in_transaction_session_timeout TO 0;',
        'ALTER ROLE supabase_admin IN DATABASE postgres RESET lock_timeout;',
        'ALTER ROLE rdsadmin IN DATABASE postgres SET statement_timeout TO ''60s'';'
    )
    $parsed = ConvertTo-FilteredRoleScript -RawLines $inLines -TargetDatabase 'lex_cls05b2_restore_db'
    $sql = $parsed.SqlLines -join "`n"
    if ($sql -match 'ALTER ROLE') {
        throw "Excluded managed role IN DATABASE statement unexpectedly emitted SQL: $sql"
    }
    foreach ($expectedSkip in @('postgres', 'supabase_admin', 'rdsadmin')) {
        if ($parsed.Summary.skipped_managed_roles -notcontains $expectedSkip) {
            throw "Expected '$expectedSkip' in skipped_managed_roles, got [$($parsed.Summary.skipped_managed_roles -join ',')]"
        }
    }
    if ($parsed.Summary.skipped_managed_roles.Count -ne 3) {
        throw "Expected exactly 3 deduplicated skipped_managed_roles, got $($parsed.Summary.skipped_managed_roles.Count)"
    }
    if ($parsed.Summary.applied_guc_roles.Count -ne 0) {
        throw "Expected 0 applied_guc_roles for excluded managed roles, got [$($parsed.Summary.applied_guc_roles -join ',')]"
    }
}

Add-TestResult -Id 'T21' -Name 'Role parser rejects pg_* roles, invalid GUCs, non-postgres DBs, and unapproved roles in ALTER ROLE IN DATABASE' {
    $rejectCases = @(
        @{ Sql = 'ALTER ROLE pg_read_all_data IN DATABASE postgres SET statement_timeout TO ''10s'';'; Expect = 'REJECTED_ALTER_ROLE_IN_DATABASE' },
        @{ Sql = 'ALTER ROLE pg_stat_scan_tables IN DATABASE postgres RESET ALL;'; Expect = 'REJECTED_ALTER_ROLE_IN_DATABASE' },
        @{ Sql = 'ALTER ROLE "pg_monitor" IN DATABASE postgres SET lock_timeout TO 0;'; Expect = 'REJECTED_ALTER_ROLE_IN_DATABASE' },
        @{ Sql = 'ALTER ROLE "PG_custom" IN DATABASE postgres SET lock_timeout TO 0;'; Expect = 'REJECTED_ALTER_ROLE_IN_DATABASE' },
        @{ Sql = 'ALTER ROLE postgres IN DATABASE postgres SET work_mem TO ''64MB'';'; Expect = 'REJECTED_UNSAFE_GUC' },
        @{ Sql = 'ALTER ROLE postgres IN DATABASE postgres SET search_path TO pg_temp, public;'; Expect = 'REJECTED_UNSAFE_GUC_VALUE' },
        @{ Sql = 'ALTER ROLE postgres IN DATABASE postgres RESET role;'; Expect = 'REJECTED_UNSAFE_GUC' },
        @{ Sql = 'ALTER ROLE supabase_admin IN DATABASE postgres SET log_statement TO ''all'';'; Expect = 'REJECTED_UNSAFE_GUC' },
        @{ Sql = 'ALTER ROLE supabase_admin IN DATABASE postgres SET search_path TO ''pg_temp, public'';'; Expect = 'REJECTED_UNSAFE_GUC_VALUE' },
        @{ Sql = 'ALTER ROLE rdsadmin IN DATABASE postgres SET work_mem TO ''16MB'';'; Expect = 'REJECTED_UNSAFE_GUC' },
        @{ Sql = 'ALTER ROLE postgres IN DATABASE template1 SET statement_timeout TO ''30s'';'; Expect = 'REJECTED_ALTER_ROLE_IN_DATABASE' },
        @{ Sql = 'ALTER ROLE supabase_admin IN DATABASE otherdb RESET ALL;'; Expect = 'REJECTED_ALTER_ROLE_IN_DATABASE' },
        @{ Sql = 'ALTER ROLE rdsadmin IN DATABASE rdsadmin SET lock_timeout TO 0;'; Expect = 'REJECTED_ALTER_ROLE_IN_DATABASE' },
        @{ Sql = 'ALTER ROLE postgres IN DATABASE "Postgres" SET statement_timeout TO ''30s'';'; Expect = 'REJECTED_ALTER_ROLE_IN_DATABASE' },
        @{ Sql = 'ALTER ROLE postgres IN DATABASE PUBLIC SET statement_timeout TO ''30s'';'; Expect = 'REJECTED_ALTER_ROLE_IN_DATABASE' },
        @{ Sql = 'ALTER ROLE PUBLIC IN DATABASE postgres SET statement_timeout TO ''10s'';'; Expect = 'REJECTED_ALTER_ROLE_IN_DATABASE' },
        @{ Sql = 'ALTER ROLE "" IN DATABASE postgres SET statement_timeout TO ''10s'';'; Expect = 'UNSUPPORTED_ROLES_SQL_STATEMENT' },
        @{ Sql = 'ALTER ROLE authenticator IN DATABASE "" SET statement_timeout TO ''10s'';'; Expect = 'REJECTED_UNSUPPORTED_ROLE_ATTRIBUTE' },
        @{ Sql = 'ALTER ROLE authenticator IN DATABASE otherdb SET statement_timeout TO ''10s'';'; Expect = 'REJECTED_ALTER_ROLE_IN_DATABASE' },
        @{ Sql = 'ALTER ROLE authenticator IN DATABASE postgres SET work_mem TO ''64MB'';'; Expect = 'REJECTED_UNSAFE_GUC' },
        @{ Sql = 'ALTER ROLE custom_app IN DATABASE postgres SET statement_timeout TO ''10s'';'; Expect = 'REJECTED_ALTER_ROLE_IN_DATABASE' }
    )
    foreach ($c in $rejectCases) {
        $threwCode = ''
        try {
            [void](ConvertTo-FilteredRoleScript -RawLines @('CREATE ROLE custom_app;', $c.Sql) -TargetDatabase 'lex_cls05b2_restore_db')
        } catch {
            $threwCode = $_.Exception.Message
        }
        if ($threwCode -notmatch [regex]::Escape($c.Expect)) {
            throw "ALTER ROLE IN DATABASE did not fail with '$($c.Expect)' ($($c.Sql)): got [$threwCode]"
        }
    }
}

Add-TestResult -Id 'T22' -Name 'Role parser correctly remaps allowlisted application roles IN DATABASE postgres to target database' {
    $inLines = @(
        'ALTER ROLE authenticator IN DATABASE postgres SET pgrst.db_schemas TO ''public, graphql_public'';',
        'ALTER ROLE anon IN DATABASE postgres SET statement_timeout TO ''3s'';',
        'ALTER ROLE authenticated IN DATABASE "postgres" SET statement_timeout TO ''8s'';',
        'ALTER ROLE service_role IN DATABASE postgres RESET ALL;',
        'ALTER ROLE supabase_auth_admin IN DATABASE postgres SET search_path TO auth, public;',
        'ALTER ROLE supabase_storage_admin IN DATABASE postgres SET lock_timeout TO -1;'
    )
    foreach ($targetDb in @('lex_cls05b2_restore_db', 'lex_cls05b2_test_db')) {
        $parsed = ConvertTo-FilteredRoleScript -RawLines $inLines -TargetDatabase $targetDb
        $sql = $parsed.SqlLines -join "`n"
        if ($sql -match 'IN DATABASE "postgres"') {
            throw "Unremapped IN DATABASE `"postgres`" remained in output for target $targetDb"
        }
        $expectedOutputs = @(
            "ALTER ROLE `"authenticator`" IN DATABASE `"$targetDb`" SET `"pgrst.db_schemas`" TO 'public, graphql_public';",
            "ALTER ROLE `"anon`" IN DATABASE `"$targetDb`" SET `"statement_timeout`" TO '3s';",
            "ALTER ROLE `"authenticated`" IN DATABASE `"$targetDb`" SET `"statement_timeout`" TO '8s';",
            "ALTER ROLE `"service_role`" IN DATABASE `"$targetDb`" RESET ALL;",
            "ALTER ROLE `"supabase_auth_admin`" IN DATABASE `"$targetDb`" SET `"search_path`" TO `"auth`", `"public`";",
            "ALTER ROLE `"supabase_storage_admin`" IN DATABASE `"$targetDb`" SET `"lock_timeout`" TO -1;"
        )
        foreach ($exp in $expectedOutputs) {
            if ($sql -notmatch [regex]::Escape($exp)) {
                throw "Missing expected remapped statement [$exp] in: $sql"
            }
        }
        if ($parsed.Summary.applied_guc_roles.Count -ne 6 -or $parsed.Summary.skipped_managed_roles.Count -ne 0) {
            throw "Unexpected summary counts for remapped app roles (applied=$($parsed.Summary.applied_guc_roles.Count), skipped=$($parsed.Summary.skipped_managed_roles.Count))"
        }
    }
}

Add-TestResult -Id 'T23' -Name 'Role parser rejects GRANTED BY rdsadmin on both normal and privileged-destination grants without silent skip' {
    $rdsGrantCases = @(
        @('CREATE ROLE r1;', 'GRANT r1 TO authenticator GRANTED BY rdsadmin;'),
        @('CREATE ROLE r1;', 'GRANT r1 TO service_role WITH INHERIT FALSE GRANTED BY rdsadmin;'),
        @('CREATE ROLE r1;', 'GRANT r1 TO postgres GRANTED BY rdsadmin;'),
        @('CREATE ROLE r1;', 'GRANT r1 TO supabase_admin WITH ADMIN OPTION GRANTED BY rdsadmin;'),
        @('GRANT anon TO postgres GRANTED BY rdsadmin;'),
        @('GRANT anon TO supabase_admin GRANTED BY "rdsadmin";')
    )
    foreach ($caseLines in $rdsGrantCases) {
        $threw = $false
        try {
            [void](ConvertTo-FilteredRoleScript -RawLines $caseLines -TargetDatabase 'lex_cls05b2_restore_db')
        } catch {
            $threw = ($_.Exception.Message -match 'REJECTED_GRANTED_BY_ROLE')
        }
        if (-not $threw) {
            throw "GRANTED BY rdsadmin was accepted or silently skipped: $($caseLines[-1])"
        }
    }
}

Add-TestResult -Id 'T24' -Name 'Role parser restricts GRANTED BY grantors to postgres and supabase_admin and preserves security restrictions' {
    $okLines = @(
        'CREATE ROLE app_member;',
        'GRANT app_member TO service_role GRANTED BY postgres;',
        'GRANT app_member TO authenticator WITH INHERIT FALSE, SET TRUE GRANTED BY supabase_admin;',
        'GRANT anon TO postgres WITH ADMIN OPTION GRANTED BY supabase_admin;'
    )
    $parsed = ConvertTo-FilteredRoleScript -RawLines $okLines -TargetDatabase 'lex_cls05b2_restore_db'
    $sql = $parsed.SqlLines -join "`n"
    if ($sql -notmatch [regex]::Escape('GRANT "app_member" TO "service_role" GRANTED BY "postgres";')) {
        throw "Approved grantor postgres not emitted cleanly: $sql"
    }
    if ($sql -notmatch [regex]::Escape('GRANT "app_member" TO "authenticator" WITH INHERIT FALSE, SET TRUE GRANTED BY "supabase_admin";')) {
        throw "Approved grantor supabase_admin with INHERIT FALSE, SET TRUE not emitted cleanly: $sql"
    }
    if ($parsed.Summary.skipped_superuser_dest_grants -ne 1) {
        throw "Expected 1 skipped postgres dest grant with valid grantor, got $($parsed.Summary.skipped_superuser_dest_grants)"
    }

    $badCases = @(
        @{ Lines = @('CREATE ROLE r1;', 'CREATE ROLE r2;', 'GRANT r1 TO service_role GRANTED BY r2;'); Expect = 'REJECTED_GRANTED_BY_ROLE' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO service_role GRANTED BY authenticator;'); Expect = 'REJECTED_GRANTED_BY_ROLE' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO service_role GRANTED BY service_role;'); Expect = 'REJECTED_GRANTED_BY_ROLE' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO service_role GRANTED BY supabase_auth_admin;'); Expect = 'REJECTED_GRANTED_BY_ROLE' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO service_role GRANTED BY PUBLIC;'); Expect = 'REJECTED_GRANTED_BY_ROLE' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO service_role GRANTED BY pg_read_all_data;'); Expect = 'REJECTED_GRANTED_BY_ROLE' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO service_role GRANTED BY "Postgres";'); Expect = 'REJECTED_GRANTED_BY_ROLE' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO postgres GRANTED BY authenticator;'); Expect = 'REJECTED_GRANTED_BY_ROLE' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO anon;'); Expect = 'REJECTED_LEAST_PRIVILEGE_ROLE_DESTINATION' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO authenticated;'); Expect = 'REJECTED_LEAST_PRIVILEGE_ROLE_DESTINATION' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO supabase_realtime_admin;'); Expect = 'REJECTED_LEAST_PRIVILEGE_ROLE_DESTINATION' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO service_role WITH ADMIN OPTION GRANTED BY postgres;'); Expect = 'REJECTED_ADMIN_OPTION_GRANT' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO service_role WITH ADMIN TRUE GRANTED BY supabase_admin;'); Expect = 'REJECTED_ADMIN_OPTION_GRANT' },
        @{ Lines = @('CREATE ROLE r1;', 'GRANT r1 TO service_role WITH INHERIT OPTION GRANTED BY postgres;'); Expect = 'REJECTED_UNSUPPORTED_GRANT_OPTIONS' },
        @{ Lines = @('GRANT postgres TO service_role;'); Expect = 'REJECTED_PRIVILEGED_ROLE_ESCALATION' },
        @{ Lines = @('GRANT supabase_admin TO authenticator;'); Expect = 'REJECTED_PRIVILEGED_ROLE_ESCALATION' },
        @{ Lines = @('GRANT rdsadmin TO authenticator;'); Expect = 'REJECTED_PRIVILEGED_ROLE_ESCALATION' }
    )
    foreach ($c in $badCases) {
        $threwCode = ''
        try {
            [void](ConvertTo-FilteredRoleScript -RawLines $c.Lines -TargetDatabase 'lex_cls05b2_restore_db')
        } catch {
            $threwCode = $_.Exception.Message
        }
        if ($threwCode -notmatch [regex]::Escape($c.Expect)) {
            throw "Disallowed grantor or privilege escalation did not fail with '$($c.Expect)' ($($c.Lines[-1])): got [$threwCode]"
        }
    }
}

Add-TestResult -Id 'T25' -Name 'Static plan includes documented runtime preflight gate verifying postgres and supabase_admin superusers' {
    $planText = $planLines -join "`n"
    if ($extractedScript -notmatch '00a_check_superusers\.sql') {
        throw 'Section 7 controller missing 00a_check_superusers.sql superuser preflight script.'
    }
    if ($extractedScript -notmatch "ARRAY\['postgres',\s*'supabase_admin'\]" -or $extractedScript -notmatch 'pg_catalog\.pg_roles' -or $extractedScript -notmatch 'r\.rolsuper') {
        throw '00a_check_superusers.sql missing pg_catalog.pg_roles rolsuper check for postgres and supabase_admin.'
    }
    if ($extractedScript -notmatch 'FAIL_PREFLIGHT_ROLE_MISSING' -or $extractedScript -notmatch 'FAIL_PREFLIGHT_ROLE_NOT_SUPERUSER') {
        throw '00a_check_superusers.sql missing explicit FAIL_PREFLIGHT_ROLE_MISSING / FAIL_PREFLIGHT_ROLE_NOT_SUPERUSER exceptions.'
    }
    $idxSup = $extractedScript.IndexOf('/drill/00a_check_superusers.sql')
    $idxDb  = $extractedScript.IndexOf('/drill/01_createdb.sql')
    $idxRol = $extractedScript.IndexOf('/drill/roles_filtered.sql')
    if ($idxSup -lt 0 -or $idxDb -lt 0 -or $idxRol -lt 0 -or $idxSup -ge $idxDb -or $idxSup -ge $idxRol) {
        throw '00a_check_superusers.sql must execute before 01_createdb.sql and roles_filtered.sql.'
    }
    if ($planText -notmatch 'Documented Runtime Gate Only') {
        throw 'Plan documentation missing explicit runtime-only preflight gate notation.'
    }
    $selfText = [System.IO.File]::ReadAllText($PSCommandPath, [System.Text.Encoding]::UTF8)
    $tSelf = $null; $eSelf = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($selfText, [ref]$tSelf, [ref]$eSelf)
    if ($eSelf.Count -ne 0) { throw "cls05b2_static_validation_tests.ps1 AST error count=$($eSelf.Count)" }
    $selfNonAscii = @([System.Text.Encoding]::UTF8.GetBytes($selfText) | Where-Object { $_ -gt 127 }).Count
    if ($selfNonAscii -ne 0) { throw "Non-ASCII bytes found in cls05b2_static_validation_tests.ps1: $selfNonAscii" }
}

Add-TestResult -Id 'T26' -Name 'Role parser rejects malformed single-quoted search_path, pg_toast, and mixed-case managed-role spoofing with expected codes' {
    $badSearchPathCases = @(
        @{ Sql = "ALTER ROLE authenticator SET search_path TO 'public, ';"; Expect = 'REJECTED_UNSAFE_GUC_VALUE' },
        @{ Sql = "ALTER ROLE authenticator IN DATABASE postgres SET search_path TO 'public, ';"; Expect = 'REJECTED_UNSAFE_GUC_VALUE' },
        @{ Sql = "ALTER ROLE authenticator SET search_path TO ', public';"; Expect = 'REJECTED_UNSAFE_GUC_VALUE' },
        @{ Sql = "ALTER ROLE authenticator SET search_path TO '';"; Expect = 'REJECTED_UNSAFE_GUC_VALUE' },
        @{ Sql = "ALTER ROLE authenticator IN DATABASE postgres SET search_path TO '';"; Expect = 'REJECTED_UNSAFE_GUC_VALUE' },
        @{ Sql = "ALTER ROLE authenticator SET search_path TO 'public, pg_toast';"; Expect = 'REJECTED_UNSAFE_GUC_VALUE' },
        @{ Sql = "ALTER ROLE authenticator IN DATABASE postgres SET search_path TO 'public, pg_toast';"; Expect = 'REJECTED_UNSAFE_GUC_VALUE' },
        @{ Sql = "ALTER ROLE authenticator SET search_path TO public, 'pg_toast';"; Expect = 'REJECTED_UNSAFE_GUC_VALUE' },
        @{ Sql = 'ALTER ROLE "Postgres" SET statement_timeout TO ''10s'';'; Expect = 'REJECTED_ROLE_GUC_TARGET' },
        @{ Sql = 'ALTER ROLE "Postgres" WITH NOLOGIN;'; Expect = 'REJECTED_UNDECLARED_ALTER_ROLE' }
    )
    foreach ($c in $badSearchPathCases) {
        $threwCode = ''
        try {
            [void](ConvertTo-FilteredRoleScript -RawLines @($c.Sql) -TargetDatabase 'lex_cls05b2_restore_db')
        } catch {
            $threwCode = $_.Exception.Message
        }
        if ($threwCode -notmatch [regex]::Escape($c.Expect)) {
            throw "Negative case did not fail with '$($c.Expect)' ($($c.Sql)): got [$threwCode]"
        }
    }

    $caseMixedCreate = ConvertTo-FilteredRoleScript -RawLines @('CREATE ROLE "Postgres" WITH NOLOGIN;') -TargetDatabase 'lex_cls05b2_restore_db'
    if ($caseMixedCreate.Summary.skipped_managed_roles -contains 'Postgres' -or $caseMixedCreate.Summary.declared_non_super_roles -notcontains 'Postgres') {
        throw 'Quoted mixed-case "Postgres" should not be treated as excluded managed role postgres.'
    }
}

$passed = @($results | Where-Object { $_.Status -eq 'PASS' }).Count
$failed = @($results | Where-Object { $_.Status -eq 'FAIL' }).Count
Write-Host ("SUMMARY: TOTAL={0} PASS={1} FAIL={2}" -f $results.Count, $passed, $failed)
if ($failed -ne 0) { exit 1 }
exit 0
