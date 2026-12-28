# CLS-05B.4.9 — Independent re-review of CLS-05B.4.8

**Verdict: NOT READY — DEFECTS FOUND**

T18 now accepts the legitimate extended SQL filename and historical review citations. It also retains the original stale-reference, restore-plan label, and blocked-readiness checks across the eight CLS-05B.1/2 files. One fail-closed gap remains. T18 reports success when the active evidence collection plan is missing or replaced by a directory. The documented Stage B1 entry point separately checks that plan, so this finding affects the standalone suite and its readiness signal.

This review does not authorize operational execution. The restore plan's `$Post44DefaultAclEvidenceVerified` assignment remains `$false` at line 2573.

## Findings

| Finding | Verdict | Evidence |
| --- | --- | --- |
| `NEW-DEF-HIGH-01` | **Original collision fixed. Fail-closed coverage incomplete.** | The current repository passes T18. Replaying the prior directory-wide scan finds 38 matching lines across seven files before this report was added, including nine valid references in the collection plan. The eight original implementation/readiness files reject all three stale tokens and fail individually when missing. The active collection plan rejects legacy references when present and silently passes when absent. [Static suite, lines 529–584](cls05b2_static_validation_tests.ps1#L529) |
| `NEW-DEF-INFO-01` | **Fixed.** | The prose specifies the ACL-locked `$plainStageRoot`, the non-existing `decrypted` child, and the child passed to `-DecryptOutputDir`. The old `lex_cls05b4_stageb_plain_` marker is absent. The Stage B2 code derives the same paths and rejects a pre-existing child before invoking the helper. [Collection plan, lines 1306–1308](cls05b4_2_default_acl_evidence_collection_plan.md#L1306), [1456–1486](cls05b4_2_default_acl_evidence_collection_plan.md#L1456) |
| `NEW-DEF-INFO-02` | **Fixed for the reported ACL and path cases.** | The B1 `finally` checks the root and children, refuses subdirectories, and records `STAGE_B1_EVID_ACL_EX` independently of any primary error. Synthetic NTFS tests rejected a child ACE belonging to a second SID and an unexpected subdirectory. The checksum and manifest readers rejected the tested ADS and non-local path forms with their structured errors before canonicalization. The manifest writer checks the canonical path from disk enumeration. [Collection plan, lines 694–714](cls05b4_2_default_acl_evidence_collection_plan.md#L694), [823–824](cls05b4_2_default_acl_evidence_collection_plan.md#L823), [894–907](cls05b4_2_default_acl_evidence_collection_plan.md#L894), [973–974](cls05b4_2_default_acl_evidence_collection_plan.md#L973), [1001–1002](cls05b4_2_default_acl_evidence_collection_plan.md#L1001), [1397–1415](cls05b4_2_default_acl_evidence_collection_plan.md#L1397) |
| `CLS05B4.9-01` | **Open. Standalone T18 skips a missing active collection plan.** | Lines 558–564 gate the scan on `Test-Path -PathType Leaf` with no error branch. Removal and directory substitution both let the extracted implementation return normally. The full synthetic suite also returned `TOTAL=26 PASS=26 FAIL=0`, exit 0, with the collection plan absent. B1's independent `MISSING_COLLECTION_PLAN` guard at line 1322 limits the impact at that entry point. Require the collection plan as a leaf for this evidence-collection validation context, retain its filename-specific exception, and add a missing-plan negative case. [Static suite, lines 558–564](cls05b2_static_validation_tests.ps1#L558), [collection plan, lines 1319–1322](cls05b4_2_default_acl_evidence_collection_plan.md#L1319) |
| `XSCRIPT-02` | **Replace the stale-prose expectation.** | CLS-05B.4.7 records this as a historical line/prose cross-check. CLS-05B.4.8 reports `TOTAL=11 PASS=10 FAIL=1` when the old detector expected the removed marker. The forward test should locate the isolation-rules bullet by content, require the ACL-locked parent and non-existing child passed to `-DecryptOutputDir`, and reject the old marker. The positive assertion passed independently. Citation line drift can be checked independently of the prose assertion. [CLS-05B.4.7, lines 122 and 166](cls05b4_7_independent_remediation_review.md#L122), [CLS-05B.4.8, lines 100–104](cls05b4_8_targeted_defect_remediation_report.md#L100) |

## T18 history and coverage

Read-only Git inspection of `98e7b43a7a789e769518ad2cc9f96d971b970c2c` found the prior T18 at lines 529–549. CLS-05B.4.7 reproduces the directory-wide portion at lines 87–105. The original `AUD-MED-07` reconciliation explains which current documents were meant to remain consistent. Earlier CLS-05A baseline and CLS-05B recovery design artifacts record earlier phases. The CLS-05B.3 and CLS-05B.4 reviews and remediation reports document historical findings. Excluding those historical sources preserves the `AUD-MED-07` implementation/readiness purpose. [CLS-05B.2, lines 33–37 and 60](cls05b2_defect_remediation_report.md#L33), [CLS-05B.4.7, lines 78–109](cls05b4_7_independent_remediation_review.md#L78)

- The original scan rejected `1F132422CC9F967B8FA3122EF0E65257C543B2671D7E3C4`, `02b_capture_defacl`, and `02c_`. T18 retains the original case-insensitive matching and all three patterns throughout the eight-file allowlist at lines 535–553. Each is listed in the hash inventory below.
- The original `$planLines` check rejected `02a/02_acl_reset/02b` and `CLS-05B.3.4 Hardened` in the restore plan. Lines 532 and 566–567 preserve both checks and accept arrays containing blank lines under PowerShell 5.1.
- The original JSON check required `NOT_READY`, `BLOCKED`, and `READY_FOR_INDEPENDENT_RE_REVIEW` in `overall_readiness_verdict`, plus `P4-01=READY_FOR_INDEPENDENT_RE_REVIEW` and `P4-02=BLOCKED`. Lines 569–580 preserve all five checks. Additional JSON schema assertions fall outside the historical implementation.
- The collection-plan branch preserves the stale hash and `02c_` checks and rejects the old hardened label. It matches the obsolete bare `02b_capture_defacl.sql` as a filename, so the approved `02b_capture_defacl_extended.sql` remains valid. Only the active collection plan receives this treatment. Historical review prose can cite either filename, the hash, and the old label without affecting T18.
- Inspection of the current static suite, the reported change lines, and all seven PowerShell fences found no further regression attributable to CLS-05B.4.8 in the reviewed behavior. The plan is untracked and the prior collection-plan bytes were unavailable for an exact Git diff. The historical Git baseline predates other pending static-suite changes, including role-parser cases and T26, so Git's entire working-tree diff cannot be attributed to CLS-05B.4.8.

## Windows PowerShell 5.1 evidence

PowerShell returned `5.1.26100.10248`. The static suite and all seven collection-plan PowerShell fences parsed with zero errors. The previous scan matched `9 + 4 + 2 + 5 + 2 + 8 + 8 = 38` lines in `cls05b4_2` through `cls05b4_8`, respectively. The first collection-plan hit was line 1614. The direct current-repository T18 function call passed.

The five cases below used an independent harness that extracted the function AST and supplied scratch files. The full child-process suite also ran the built-in T18 self-tests at lines 586–645.

| Case | Independent input | Observed |
| --- | --- | --- |
| 1 | Clean core files and collection plan containing the extended filename, with historical reports and an extra review file containing all stale token classes | PASS |
| 2 | Delete each core file in turn | 8/8 threw `Missing required Stage 5 implementation/readiness file for T18 scan` |
| 3 | Inject each old token separately into every core file | 24/24 threw `Found stale Stage 5 reference(s)` with the affected file and line |
| 4 | Inject legacy `.sql`, `02c_`, the old hash, or the old hardened label into the collection plan | 4/4 threw `Found stale Stage 5 reference(s) in collection plan` |
| 5 | Supply each of the two old restore-plan labels alongside blank lines | 2/2 threw `Plan still contains stale 02a/02b or CLS-05B.3.4 label.` |

All five JSON value mutations and malformed JSON were rejected. The complete synthetic package passed `Test-EvidencePackageIntegrity`. All nine checksum path probes raised `VERIFY_UNSAFE_SHASUM_PATH` and all three manifest path probes raised `VERIFY_PATH_OUTSIDE_EVIDENCE_DIR`. The exact probe values are in the reproduction script.

### Stage B1 static-suite integration

The documented context resolves `powershell.exe` and selects `docs\stage5\cls05b2_static_validation_tests.ps1`. Stage B1 passes that script to the restore plan's real `Invoke-NativeChecked` with `-NoProfile -ExecutionPolicy Bypass -File`. The runner keeps stdout and stderr separate and returns the exit code. The call site rejects a nonzero exit, a missing `[PASS] T15`, or any `[FAIL]` line. The static suite exits 1 when a test fails, so a genuine T18 failure reaches Stage B1 before the later verification step. [Collection plan, lines 176 and 210–212](cls05b4_2_default_acl_evidence_collection_plan.md#L176), [1367–1378](cls05b4_2_default_acl_evidence_collection_plan.md#L1367), [restore plan, lines 403–436](cls05b2_isolated_restore_drill_plan.md#L403), [static suite, lines 891–895](cls05b2_static_validation_tests.ps1#L891)

`VAL48-SYN-B1` is documented at CLS-05B.4.8 line 96. The named `validate_cls05b4_8.ps1`, `verify_cls05b4_7.ps1`, and `verify_cls05b4_7_extra.ps1` scratch scripts were unavailable in the workspace and searched temporary locations. The historical 26/26 result consequently remains reported evidence. Its precise mocks and fixture wiring could not be audited. This review reproduced what matters for the static-suite boundary with the actual native runner, real child PowerShell, real T15 and T18 bodies, real synthetic SHA-256 comparisons, and two fail-closed controls. The suite's built-in Docker doubles ran as authored. The Stage B1 controller and its external checks were never executed. [CLS-05B.4.8, lines 89–104](cls05b4_8_targeted_defect_remediation_report.md#L89)

| Native child input | T15 | T18 | Exact summary | Exit / B1 suite predicate |
| --- | --- | --- | --- | --- |
| Clean synthetic fixtures | PASS | PASS | `SUMMARY: TOTAL=26 PASS=26 FAIL=0` | `0 / True` |
| One fixture changed after expected SHA-256 was recorded | FAIL | PASS | `SUMMARY: TOTAL=26 PASS=25 FAIL=1` | `1 / False` |
| Obsolete `02b_capture_defacl.sql` injected into active plan | PASS | FAIL | `SUMMARY: TOTAL=26 PASS=25 FAIL=1` | `1 / False` |
| Active collection plan deleted | PASS | PASS | `SUMMARY: TOTAL=26 PASS=26 FAIL=0` | `0 / True` |
| Clean synthetic inputs restored | PASS | PASS | `SUMMARY: TOTAL=26 PASS=26 FAIL=0` | `0 / True` |

The T15 mismatch emitted `0-element return unwrapped from [string[]] or live backup hash mismatch detected!`. The stale active-plan case emitted `Found stale Stage 5 reference(s) in collection plan: cls05b4_2_default_acl_evidence_collection_plan.md:1`. The native child reported `stderrLength=0` for these runs. The missing-plan row measures the suite predicate only. B1 checks collection-plan presence earlier.

### Validation scope and execution record

The retained results are static checks and offline synthetic runs. They do not establish live backup integrity, decryption behavior, database/TOC contents, container execution, Cloud state, or end-to-end operational readiness. No Stage A–E controller, Docker, database client, decrypt command, Supabase command, or Cloud operation ran. No Git mutation occurred. Existing workspace modifications were preserved.

**Discarded first attempt.** The first native probe redirected the static suite's top-level path assignments, but the dot-sourced restore-plan helper prefix reassigned `$BackupDir` and `$PrevBkDir` from lines 228–229. T15 therefore attempted filesystem checks against the restricted production paths. It returned its generic failure, which does not reveal whether any check progressed past existence probing to a hash read. No artifact contents or digests were returned by that attempt. This violated the path restriction and its results were discarded. The retained harness rewrites the scratch helper prefix as well as the scratch suite, rejects forbidden paths in runnable helper text, and asserts the effective scratch-root paths after dot-sourcing before starting a child. [Static suite, lines 36–68 and 485–495](cls05b2_static_validation_tests.ps1#L36), [restore plan, lines 228–230 and 438–472](cls05b2_isolated_restore_drill_plan.md#L228)

## Exact input hashes

SHA-256 of workspace bytes. All paths are relative to `docs/stage5`. The eight core files are marked `Core`.

| File | Bytes | SHA-256 | Role |
| --- | ---: | --- | --- |
| `cls05b2_static_validation_tests.ps1` | 58934 | `F8F9EBA14159BDF7DAED550577C24D7BBDD5CAA83A869633FCB6821BE7261A6C` | Review input |
| `cls05b4_2_default_acl_evidence_collection_plan.md` | 142052 | `1B44723125B676A8BDAD46489BD8D679903FD3A2E37ADF8CACEFBFC296D132C8` | Review input / active collection plan |
| `cls05b4_8_targeted_defect_remediation_report.md` | 19675 | `D5B4E30874DECA12C2767D67453A7F7C0AA2550C4629D9C93EA96856280A2FEC` | Review input |
| `cls05b4_7_independent_remediation_review.md` | 29927 | `0FC5454B322CF30F21851F3C3F928B33EB5292D1877183E5E027BE72BC7EE9C7` | Review input |
| `cls05b1_capture_post44_backup.ps1` | 43828 | `9D60036B1260FD9D376A9457861BBFC496E2F9EFAF581C849EAEECF225536FE0` | Core |
| `cls05b1_backup_script_review.md` | 8625 | `F4CFAB2867540A92151B129EB3E573E7BA6DA70D15BC0F48A386700DD8E316EF` | Core |
| `cls05b1_security_remediation_report.md` | 13075 | `5E414F208B9C89FB15262FCFDA77767F02F5F8BF98F05D0EED4F952DA150B4E6` | Core |
| `cls05b2_1_decrypt_only_security_review.md` | 21705 | `348B63FAF4BD06BC204D152525900D393984D34C6F7668A142DD4F84F2D8C884` | Core |
| `cls05b2_defect_remediation_report.md` | 43116 | `94643230FD7A65274A0C9AED70C620BB7A03058BA2E2C498495E1F2ED50D1E86` | Core |
| `cls05b2_independent_backup_verification.md` | 12417 | `D2170006CF0B91BB19FF2263B2D1788128B3A5B397518C1DD5B1D17796325B7C` | Core |
| `cls05b2_isolated_restore_drill_plan.md` | 196097 | `F91D7F0EAC0897CD67137793E387ED2AD3FFD0AAF853E8EB24DE9897AF7A70D6` | Core |
| `cls05b2_restore_readiness_report.json` | 9734 | `48A74E1C6B77BB47B3DA8CE7B21161C1AAA31DF9D31ACAC5CCEDB8E9054C502E` | Core |

## Reproduction

From `C:\Projects\LocalExchange`, save the script below to `$env:TEMP\lex_review49_harness.ps1` and run `powershell.exe -NoProfile -ExecutionPolicy Bypass -File <saved-path>`. It creates and prints a unique temporary fixture root. The script's SHA-256 as executed was `C02677E04D345DA1F15E3EF08FCA3CEEB48D902D795028F5997D0FB96C519D94`. The retained transcript is `%TEMP%\lex_review49_output.txt`. With this review present, the historical broad scan also matches its discussion of the legacy tokens. That additional historical hit has no effect on the scoped tests.

<details>
<summary>Independent PowerShell reproduction script</summary>

````powershell
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$src = Join-Path (Get-Location) 'docs\stage5'
$root = Join-Path $env:TEMP ('lex_review49_' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $root
$syn = Join-Path $root 'docs\stage5'
$null = New-Item -ItemType Directory -Path $syn
$static = 'cls05b2_static_validation_tests.ps1'
$restore = 'cls05b2_isolated_restore_drill_plan.md'
$collection = 'cls05b4_2_default_acl_evidence_collection_plan.md'
$json = 'cls05b2_restore_readiness_report.json'
$backupScript='cls05b1_capture_post44_backup.ps1'
$core = @($backupScript,'cls05b1_backup_script_review.md','cls05b1_security_remediation_report.md','cls05b2_1_decrypt_only_security_review.md','cls05b2_defect_remediation_report.md','cls05b2_independent_backup_verification.md',$restore,$json)
$encoding=New-Object Text.UTF8Encoding($false)
function Read-Text($path) { [IO.File]::ReadAllText($path,[Text.Encoding]::UTF8) }
function Write-Text($path,$value) { [IO.File]::WriteAllText($path,$value,$encoding) }
function Parse-Text($body) {
    $t=$null; $e=$null
    $a=[Management.Automation.Language.Parser]::ParseInput($body,[ref]$t,[ref]$e)
    if ($e.Count) { throw ($e -join ' | ') }
    $a
}
function Function-Code($ast,$name) {
    $f=$ast.Find({param($x) $x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $name},$false)
    if (!$f) { throw "Missing function $name" }
    $f.Extent.Text
}
function Check($id,$body,$expected='') {
    $message=''
    try { & $body } catch { $message=$_.Exception.Message }
    if ($expected -eq '') { $ok=$message -eq '' } else { $ok=$message -like "*$expected*" }
    if ($ok) { "PASS $id $message" } else { "OBSERVED $id expected=[$expected] actual=[$message]" }
}
$suite = Read-Text (Join-Path $src $static)
$plan = Read-Text (Join-Path $src $restore)
$c = Read-Text (Join-Path $src $collection)
$sa = Parse-Text $suite
$fences = [regex]::Matches($c,'(?ms)^\s*```powershell[ \t]*\r?\n(.*?)^[ \t]*```[ \t]*\r?$')
foreach($f in $fences){ $null=Parse-Text $f.Groups[1].Value }
"PS=$($PSVersionTable.PSVersion) AST_SUITE=clean FENCES=$($fences.Count) ROOT=$root"
. ([scriptblock]::Create((Function-Code $sa 'Test-Stage5DocAndJsonConsistency')))
$hist = '1F132422CC9F967B8FA3122EF0E65257C543B2671D7E3C4|02b_capture_defacl|02c_'
@(Get-ChildItem -LiteralPath $src -File | Where-Object Name -ne $static | Select-String -Pattern $hist) | Group-Object Filename | ForEach-Object { 'OLD_SCAN {0} {1} first={2}' -f $_.Name,$_.Count,$_.Group[0].LineNumber }
Check REAL-T18 { Test-Stage5DocAndJsonConsistency $src ([IO.File]::ReadAllLines((Join-Path $src $restore))) (Join-Path $src $json) }
foreach($file in ($core + $collection)) { Copy-Item -LiteralPath (Join-Path $src $file) -Destination $syn }
$jPath=Join-Path $syn $json
$cPath=Join-Path $syn $collection
$stale=$hist.Split('|')
foreach($source in (Get-ChildItem -LiteralPath $src -Filter 'cls05b4_*.md')) {
    if ($source.Name -ne $collection) { Copy-Item -LiteralPath $source.FullName -Destination $syn }
}
Write-Text (Join-Path $syn 'unrelated_review.md') (($stale -join ' ') + ' CLS-05B.3.4 Hardened')
function Probe($lines=@('clean','','line')) { Test-Stage5DocAndJsonConsistency $syn $lines $jPath }
Check CASE1-review-citations-and-extended-file { Probe }
foreach($file in $core) {
    $path=Join-Path $syn $file
    $original=Read-Text $path
    Remove-Item -LiteralPath $path
    Check "CASE2-missing-$file" { Probe } 'Missing required Stage 5 implementation/readiness file'
    foreach($token in $stale) {
        Write-Text $path $token
        Check "CASE3-$file-$token" { Probe } 'Found stale Stage 5 reference'
    }
    Write-Text $path $original
}
foreach($token in @($stale[0],'02b_capture_defacl.sql',$stale[2],'CLS-05B.3.4 Hardened')){
    Write-Text $cPath $token
    Check "CASE4-collection-$token" { Probe } 'in collection plan'
}
Remove-Item -LiteralPath $cPath
Check EXTRA-missing-collection-plan { Probe } 'Missing required'
$null=New-Item -ItemType Directory -Path $cPath
Check EXTRA-collection-plan-directory { Probe } 'Missing required'
Remove-Item -LiteralPath $cPath
Write-Text $cPath $c
foreach($label in @('CLS-05B.3.4 Hardened','02a/02_acl_reset/02b')){
    Check "CASE5-$label" { Probe @('', $label) } 'Plan still contains stale'
}
$jOriginal=Read-Text $jPath
foreach($key in @('status','default_acl_acceptance_gate','plan_remediation_review_status','P4-01','P4-02')){
    $j=$jOriginal | ConvertFrom-Json
    if($key -like 'P4-*'){ ($j.phase_checks | Where-Object id -eq $key).status='BAD' }
    else { $j.overall_readiness_verdict.$key='BAD' }
    Write-Text $jPath ($j | ConvertTo-Json -Depth 30)
    $exp=if($key -like 'P4-*'){'phase_checks status invalid'}else{'verdict flags do not reflect'}
    Check "JSON-$key" { Probe } $exp
}
Write-Text $jPath '{'
Check JSON-malformed { Probe } 'Invalid'
Write-Text $jPath $jOriginal
if($c.Contains('lex_cls05b4_stageb_plain_') -or $c -notmatch '(?m)^\s*-\s+.*\$plainStageRoot = %TEMP%\\lex_cls05b4_stageb_root_<stamp>\\.*New-AclLockedDirectory.*Assert-PathAclLockedToCurrentUser.*non-existing child.*Join-Path \$plainStageRoot ''decrypted''.*-DecryptOutputDir \$plainStageTmp') { throw 'B2 prose regression' }
'PASS B2-positive-prose'
# Select the same fence as the actual static script (first opener after index 150).
$pl=$plan -split '\r?\n'
$start=151
while($pl[$start] -notmatch '^\s*```powershell\s*$'){ $start++ }
$end=$start+1
while($pl[$end] -notmatch '^\$drillStartUtc\s*='){ $end++ }
$helper = $pl[($start+1)..($end-1)] -join [Environment]::NewLine
$null=Parse-Text $helper
$launcherAst = Parse-Text $helper
foreach($definition in @('Format-Win32CommandLineArgument','Invoke-NativeChecked','New-AclLockedDirectory','Assert-PathAclLockedToCurrentUser')) {
    . ([scriptblock]::Create((Function-Code $launcherAst $definition)))
}
$Utf8NoBom=$encoding
$shared=[regex]::Match($c,'(?ms)^# === CLS05B4_SHARED_HELPERS_BEGIN ===\r?\n(.*?)\r?\n^# === CLS05B4_SHARED_HELPERS_END ===').Groups[1].Value
. ([scriptblock]::Create($shared))
$evid=Join-Path $root 'evidence'
$null=New-AclLockedDirectory -DirPath $evid
$child=Join-Path $evid 'state.log'
Write-EvidenceUtf8File -FilePath $child -Content 'synthetic state'
Check ACL-clean { Assert-DirectoryTreeAclLocked $evid -DisallowSubdirectories }
$acl=[IO.File]::GetAccessControl($child, [Security.AccessControl.AccessControlSections]::Access)
$sid=New-Object Security.Principal.SecurityIdentifier('S-1-5-32-545')
$rule=New-Object Security.AccessControl.FileSystemAccessRule($sid,'Read','Allow')
$acl.AddAccessRule($rule)
[IO.File]::SetAccessControl($child,$acl)
Check ACL-extra-SID { Assert-DirectoryTreeAclLocked $evid -DisallowSubdirectories } 'ACL_VERIFICATION_FAILED: Non-owner SID'
Set-EvidenceFileAclLocked -FilePath $child
$sub=Join-Path $evid 'unexpected'
$null=New-Item -Path $sub -ItemType Directory
Check ACL-subdir { Assert-DirectoryTreeAclLocked $evid -DisallowSubdirectories } 'ACL_TREE_UNEXPECTED_SUBDIR'
Remove-Item -LiteralPath $sub
$mp=Join-Path $evid 'evidence_manifest.json'
$sp=Join-Path $evid 'EVIDENCE_SHA256SUMS.txt'
$manifest=@{post44_default_acl_evidence_verified=$false;collection_metadata=@{defacl_diag_dir_leaf=$null;total_files=1};files=@(@{name='state.log';scope='evidence_root';full_path=$child;bytes=(Get-Item -LiteralPath $child).Length;sha256=(Get-FileHash -LiteralPath $child).Hash})}
$hash=(Get-FileHash -LiteralPath $child).Hash
foreach($bad in @('C:\x:ads','C:\x::$DATA','//evil/share/x','\\evil\share\x','\\?\C:\x','C:\x\..\x','rel.txt','C:rel.txt','C:\')){
    Write-EvidenceUtf8File -FilePath $mp -Content ($manifest | ConvertTo-Json -Depth 8)
    Write-EvidenceUtf8File -FilePath $sp -Content "$hash  $bad"
    Check "SUM-$bad" { Test-EvidencePackageIntegrity -EvidenceDir $evid } 'VERIFY_UNSAFE_SHASUM_PATH'
}
Write-EvidenceUtf8File -FilePath $sp -Content "$hash  $child"
foreach($bad in @('C:\x:ads','//evil/share/x','C:rel.txt')){
    $manifest.files[0].full_path=$bad
    Write-EvidenceUtf8File -FilePath $mp -Content ($manifest | ConvertTo-Json -Depth 8)
    Check "MANIFEST-$bad" { Test-EvidencePackageIntegrity -EvidenceDir $evid } 'VERIFY_PATH_OUTSIDE_EVIDENCE_DIR'
}
$manifest.files[0].full_path=$child
Write-EvidenceUtf8File -FilePath $mp -Content ($manifest | ConvertTo-Json -Depth 8)
$manifestDigest=(Get-FileHash -LiteralPath $mp).Hash
Write-EvidenceUtf8File -FilePath $sp -Content ("$hash  $child" + [Environment]::NewLine + "$manifestDigest  $mp")
Check VERIFY-clean { $null=Test-EvidencePackageIntegrity -EvidenceDir $evid }
$testDest=Join-Path $root 'supabase\tests'
$null=New-Item -ItemType Directory -Path $testDest
Copy-Item -Path 'supabase\tests\*.sql' -Destination $testDest
$post=Join-Path $root 'post'
$prev=Join-Path $root 'prev'
$null=New-Item -ItemType Directory -Path $post,$prev
$hashHelper=Function-Code (Parse-Text $helper) 'Assert-BackupHashesIntact'
$fixtureHashes=[regex]::Matches($hashHelper,"(?m)^\s*'([^']+)'\s*=\s*'([0-9A-F]{64})'")
if ($fixtureHashes.Count -ne 8) { throw 'Expected eight fixture hash entries' }
for($i=0;$i -lt $fixtureHashes.Count;$i++){
    $m=$fixtureHashes[$i]
    $parent=if($i -lt 4){$post}else{$prev}
    $artifact=Join-Path $parent $m.Groups[1].Value
    Write-Text $artifact "synthetic fixture $i"
    $plan=$plan.Replace($m.Groups[2].Value,(Get-FileHash -LiteralPath $artifact).Hash)
}
$plan = $plan.Replace('C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227',$post).Replace('C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350',$prev).Replace('C:\Projects\LocalExchange',$root)
$fixturePrefix=$plan -split '(?m)^\$drillStartUtc\s*='
$copiedHelpers = ($fixturePrefix[0] -split '\r?\n')[($start+1)..($end-1)] -join [Environment]::NewLine
if ($copiedHelpers -match '(?i)LocalExchangeBackups|C:\\Projects\\LocalExchange') { throw 'Forbidden path in runnable helpers' }
$effective = & {
    . ([scriptblock]::Create($copiedHelpers))
    @($RepoRoot,$BackupDir,$PrevBkDir)
}
if (($effective -join '|') -cne (@($root,$post,$prev) -join '|')) { throw 'Unexpected effective fixture paths' }
'PASS effective fixture paths resolve under scratch root after helper load'
Write-Text (Join-Path $syn $restore) $plan
$suiteLines=$suite -split '\r?\n'
foreach($edit in @(@(8,'RepoRoot',$root),@(14,'BackupDir',$post),@(15,'PrevBkDir',$prev))){
    $idx=$edit[0]-1
    if($suiteLines[$idx] -notmatch ('^\$'+$edit[1]+'\s+=')){throw 'Unexpected fixture source assignment'}
    $suiteLines[$idx]='$'+$edit[1]+" = '"+$edit[2].Replace("'","''")+"'"
}
$childSuite=$suiteLines -join [Environment]::NewLine
if($childSuite -match 'C:\\LocalExchangeBackups'){throw 'Forbidden path in runnable suite'}
$scriptDst=Join-Path $syn $static
Write-Text $scriptDst $childSuite
$ctx=[pscustomobject]@{PsExe=(Get-Command powershell.exe).Source;StaticTestPath=$scriptDst}
function Native-Probe($label) {
    $res = Invoke-NativeChecked -ExePath $ctx.PsExe -ArgList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ctx.StaticTestPath)
    $wouldPass=$res.ExitCode -eq 0 -and $res.Stdout -match '(?m)^\[PASS\]\s+T15\b' -and $res.Stdout -notmatch '(?m)^\[FAIL\]'
    "NATIVE $label exit=$($res.ExitCode) b1SuiteGate=$wouldPass stderrLength=$($res.Stderr.Length)"
    $res.Stdout -split '\r?\n' | Where-Object { $_ -match 'T15|T18|^SUMMARY|^\[FAIL\]' }
    if($res.Stderr){ $res.Stderr }
}
Native-Probe clean
$first=Join-Path $post $fixtureHashes[0].Groups[1].Value
Write-Text $first 'tampered synthetic artifact'
Native-Probe tampered-fixture
Write-Text $first 'synthetic fixture 0'
Write-Text $cPath '02b_capture_defacl.sql'
Native-Probe stale-active-collection-plan
Write-Text $cPath $c
Remove-Item -LiteralPath $cPath
Native-Probe missing-active-collection-plan
Write-Text $cPath $c
Native-Probe restored
````

</details>
