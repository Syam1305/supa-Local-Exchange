<#
.SYNOPSIS
LocalExchange CLS-05B.1 - Secure Interactive Post-#44 Cloud Backup & Encryption Script.

.DESCRIPTION
Captures a single consistent PostgreSQL 17.12 custom-format backup (`pg_dump -Fc`),
non-password role definitions (`pg_dumpall --roles-only --no-role-passwords`), and
non-PII Cloud baseline metadata (`migrations`, `cron.job`, `pg_publication_tables`)
from Supabase Cloud (`odfnltinkpjwsafvjbon`), encrypts all backup payloads with
authenticated Encrypt-then-MAC (PBKDF2-HMAC-SHA256 600,000 iterations + AES-256-CBC
+ HMAC-SHA256), verifies full round-trip decryption, manifest/SHA-256 parity, and
`pg_restore --list`, writes UTF-8 without BOM metadata, and securely wipes all
temporary plaintext artifacts.

Supports `-DecryptOnly` for offline operator recovery verification without touching Cloud.

.NOTES
- Run interactively in a local Windows PowerShell 5.1+ console ONLY.
- Never pass passwords or passphrases via CLI arguments, env vars, or logs.
- Never executes DDL/DML on Supabase Cloud; refuses to overwrite existing backups.
- Note: `pg_restore --list` validates custom archive structure/TOC only, not full
  data-block decompression or full isolated database replay.
#>

[CmdletBinding()]
param(
    [switch]$DecryptOnly,
    [string]$TargetDir = 'C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227',
    [string]$DecryptOutputDir = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProjectRef     = 'odfnltinkpjwsafvjbon'
$DbHost         = 'aws-1-ap-south-1.pooler.supabase.com'
$DbPort         = '5432'
$DbName         = 'postgres'
$DbUser         = 'postgres.odfnltinkpjwsafvjbon'
$PgImage        = 'public.ecr.aws/supabase/postgres:17.12.0.002'
$BackupRoot     = 'C:\LocalExchangeBackups'
$ExpectedMigMax    = '20261226180000'
$ExpectedMigCnt    = 44
$ExpectedPubTblCnt = 29
$KdfIterations     = 600000
$MagicHeader    = [System.Text.Encoding]::ASCII.GetBytes('LEXENCv1')
$Utf8NoBom      = New-Object System.Text.UTF8Encoding($false)

function ConvertFrom-SecureStringToUtf8Bytes {
    param([Parameter(Mandatory)][System.Security.SecureString]$Secret)
    $bstr = [IntPtr]::Zero
    $chars = New-Object char[] $Secret.Length
    try {
        $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secret)
        for ($i = 0; $i -lt $Secret.Length; $i++) {
            $chars[$i] = [char][uint16][System.Runtime.InteropServices.Marshal]::ReadInt16($bstr, $i * 2)
        }
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($chars)
        return ,$bytes
    }
    finally {
        [Array]::Clear($chars, 0, $chars.Length)
        if ($bstr -ne [IntPtr]::Zero) {
            [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
            $bstr = [IntPtr]::Zero
        }
    }
}

function Write-PgPassFileLocked {
    param(
        [Parameter(Mandatory)][string]$PgPassPath,
        [Parameter(Mandatory)][string]$HostName,
        [Parameter(Mandatory)][string]$Port,
        [Parameter(Mandatory)][string]$DatabaseName,
        [Parameter(Mandatory)][string]$UserName,
        [Parameter(Mandatory)][System.Security.SecureString]$SecretPassword
    )
    $pwdBytes = $null
    $fs = $null
    try {
        [System.IO.File]::WriteAllBytes($PgPassPath, (New-Object byte[] 0))
        Set-PathLockedToCurrentUser -TargetPath $PgPassPath

        $prefixBytes = $Utf8NoBom.GetBytes("${HostName}:${Port}:${DatabaseName}:${UserName}:")
        $pwdBytes = ConvertFrom-SecureStringToUtf8Bytes -Secret $SecretPassword
        $newline = [byte]0x0A
        $backslash = [byte]0x5C
        $colon = [byte]0x3A

        $fs = [System.IO.File]::Open($PgPassPath, [System.IO.FileMode]::Truncate, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $fs.Write($prefixBytes, 0, $prefixBytes.Length)
        foreach ($b in $pwdBytes) {
            if ($b -eq $backslash -or $b -eq $colon) {
                $fs.WriteByte($backslash)
            }
            $fs.WriteByte($b)
        }
        $fs.WriteByte($newline)
        $fs.Flush()
    }
    finally {
        if ($fs) { $fs.Dispose() }
        if ($pwdBytes) { [Array]::Clear($pwdBytes, 0, $pwdBytes.Length) }
    }
}

function Set-PathLockedToCurrentUser {
    param([Parameter(Mandatory)][string]$TargetPath)
    $currentSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    $item = Get-Item -LiteralPath $TargetPath
    if ($item.PSIsContainer) {
        $dirRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
            $currentSid,
            [System.Security.AccessControl.FileSystemRights]::FullControl,
            ([System.Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [System.Security.AccessControl.InheritanceFlags]::ObjectInherit),
            [System.Security.AccessControl.PropagationFlags]::None,
            [System.Security.AccessControl.AccessControlType]::Allow
        )
        $acl = New-Object System.Security.AccessControl.DirectorySecurity
        $acl.SetAccessRuleProtection($true, $false)
        $acl.SetAccessRule($dirRule)
        Set-Acl -LiteralPath $TargetPath -AclObject $acl
    }
    else {
        $fileRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
            $currentSid,
            [System.Security.AccessControl.FileSystemRights]::FullControl,
            [System.Security.AccessControl.AccessControlType]::Allow
        )
        $acl = New-Object System.Security.AccessControl.FileSecurity
        $acl.SetAccessRuleProtection($true, $false)
        $acl.SetAccessRule($fileRule)
        Set-Acl -LiteralPath $TargetPath -AclObject $acl
    }
}

function New-LockedDirectory {
    param([Parameter(Mandatory)][string]$DirectoryPath)
    [System.IO.Directory]::CreateDirectory($DirectoryPath) | Out-Null
    Set-PathLockedToCurrentUser -TargetPath $DirectoryPath
    return $DirectoryPath
}

function New-LockedTempWorkspace {
    param([string]$Prefix = 'lex_cls05b1_')
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) ($Prefix + [guid]::NewGuid().ToString('N'))
    return (New-LockedDirectory -DirectoryPath $dir)
}

function Remove-FileSecurely {
    param([string]$PathToWipe)
    if ([string]::IsNullOrWhiteSpace($PathToWipe) -or -not (Test-Path -LiteralPath $PathToWipe)) {
        return
    }
    try {
        $attrs = [System.IO.File]::GetAttributes($PathToWipe)
        if (($attrs -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
            [System.IO.File]::SetAttributes($PathToWipe, ($attrs -band (-bnot [System.IO.FileAttributes]::ReadOnly)))
        }
        $len = (Get-Item -LiteralPath $PathToWipe).Length
        if ($len -gt 0) {
            $chunkSize = 65536
            $zeros = New-Object byte[] $chunkSize
            $fs = [System.IO.File]::Open($PathToWipe, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
            try {
                $remaining = $len
                while ($remaining -gt 0) {
                    $toWrite = [int][Math]::Min($remaining, $chunkSize)
                    $fs.Write($zeros, 0, $toWrite)
                    $remaining -= $toWrite
                }
                $fs.Flush()
            }
            finally {
                $fs.Dispose()
            }
        }
    }
    catch {}
    Remove-Item -LiteralPath $PathToWipe -Force -ErrorAction SilentlyContinue
}

function Read-ExactBytes {
    param(
        [Parameter(Mandatory)][System.IO.Stream]$Stream,
        [Parameter(Mandatory)][int]$Count
    )
    $buf = New-Object byte[] $Count
    $offset = 0
    while ($offset -lt $Count) {
        $n = $Stream.Read($buf, $offset, $Count - $offset)
        if ($n -le 0) {
            throw [System.IO.EndOfStreamException]::new("Unexpected EOF reading $Count bytes (got $offset).")
        }
        $offset += $n
    }
    return ,$buf
}

function Invoke-AuthenticatedEncrypt {
    param(
        [Parameter(Mandatory)][string]$PlaintextPath,
        [Parameter(Mandatory)][string]$EncryptedPath,
        [Parameter(Mandatory)][byte[]]$PassphraseBytes,
        [int]$Iterations = $KdfIterations
    )
    if (-not (Test-Path -LiteralPath $PlaintextPath -PathType Leaf)) {
        throw "Source plaintext artifact not found: $PlaintextPath"
    }
    if (Test-Path -LiteralPath $EncryptedPath) {
        throw "Refusing to overwrite existing encrypted file: $EncryptedPath"
    }

    $inFs = $null
    $outFs = $null
    $authFs = $null
    $appendFs = $null
    $cs = $null
    $enc = $null
    $aes = $null
    $hmac = $null
    $kdf = $null
    $keyMaterial = $null
    $encKey = New-Object byte[] 32
    $macKey = New-Object byte[] 32
    $createdEnc = $false

    try {
        # Validate and open source BEFORE creating output file (REV-HIGH-01)
        $inFs = [System.IO.File]::OpenRead($PlaintextPath)

        $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
        $salt = New-Object byte[] 32
        $iv   = New-Object byte[] 16
        try {
            $rng.GetBytes($salt)
            $rng.GetBytes($iv)
        }
        finally {
            $rng.Dispose()
        }

        $iterBytes = [BitConverter]::GetBytes([uint32]$Iterations)
        if ([BitConverter]::IsLittleEndian) { [Array]::Reverse($iterBytes) }

        $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes(
            $PassphraseBytes,
            $salt,
            $Iterations,
            [System.Security.Cryptography.HashAlgorithmName]::SHA256
        )
        $keyMaterial = $kdf.GetBytes(64)
        [Array]::Copy($keyMaterial, 0, $encKey, 0, 32)
        [Array]::Copy($keyMaterial, 32, $macKey, 0, 32)

        $aes = [System.Security.Cryptography.Aes]::Create()
        $aes.Mode = [System.Security.Cryptography.CipherMode]::CBC
        $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
        $aes.KeySize = 256
        $aes.BlockSize = 128
        $aes.Key = $encKey
        $aes.IV = $iv

        $outFs = [System.IO.File]::Open($EncryptedPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $createdEnc = $true
        $outFs.Write($MagicHeader, 0, $MagicHeader.Length)
        $outFs.Write($iterBytes, 0, $iterBytes.Length)
        $outFs.Write($salt, 0, $salt.Length)
        $outFs.Write($iv, 0, $iv.Length)

        # leaveOpen = $true keeps $outFs open until Flush() + Dispose() complete cleanly (REV-CRIT-01)
        $enc = $aes.CreateEncryptor()
        $cs = New-Object System.Security.Cryptography.CryptoStream($outFs, $enc, [System.Security.Cryptography.CryptoStreamMode]::Write, $true)
        $buf = New-Object byte[] 65536
        while (($read = $inFs.Read($buf, 0, $buf.Length)) -gt 0) {
            $cs.Write($buf, 0, $read)
        }
        $cs.FlushFinalBlock()
        $cs.Dispose(); $cs = $null
        $enc.Dispose(); $enc = $null
        $inFs.Dispose(); $inFs = $null
        $outFs.Flush()
        $outFs.Dispose(); $outFs = $null

        # Compute Encrypt-then-MAC HMAC-SHA256 over [magic || iterations || salt || iv || ciphertext], append 32-byte tag
        $hmac = New-Object System.Security.Cryptography.HMACSHA256(, $macKey)
        $authFs = [System.IO.File]::OpenRead($EncryptedPath)
        $tag = $hmac.ComputeHash($authFs)
        $authFs.Dispose(); $authFs = $null

        $appendFs = [System.IO.File]::Open($EncryptedPath, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $appendFs.Write($tag, 0, $tag.Length)
        $appendFs.Flush()
        $appendFs.Dispose(); $appendFs = $null
    }
    catch {
        if ($cs) { try { $cs.Dispose() } catch {}; $cs = $null }
        if ($enc) { try { $enc.Dispose() } catch {}; $enc = $null }
        if ($inFs) { try { $inFs.Dispose() } catch {}; $inFs = $null }
        if ($outFs) { try { $outFs.Dispose() } catch {}; $outFs = $null }
        if ($authFs) { try { $authFs.Dispose() } catch {}; $authFs = $null }
        if ($appendFs) { try { $appendFs.Dispose() } catch {}; $appendFs = $null }
        if ($createdEnc -and (Test-Path -LiteralPath $EncryptedPath)) {
            Remove-FileSecurely -PathToWipe $EncryptedPath
        }
        throw
    }
    finally {
        if ($cs) { try { $cs.Dispose() } catch {} }
        if ($enc) { try { $enc.Dispose() } catch {} }
        if ($inFs) { try { $inFs.Dispose() } catch {} }
        if ($outFs) { try { $outFs.Dispose() } catch {} }
        if ($authFs) { try { $authFs.Dispose() } catch {} }
        if ($appendFs) { try { $appendFs.Dispose() } catch {} }
        if ($aes) { $aes.Dispose() }
        if ($hmac) { $hmac.Dispose() }
        if ($kdf) { $kdf.Dispose() }
        if ($keyMaterial) { [Array]::Clear($keyMaterial, 0, $keyMaterial.Length) }
        [Array]::Clear($encKey, 0, $encKey.Length)
        [Array]::Clear($macKey, 0, $macKey.Length)
    }
}

function Invoke-AuthenticatedDecrypt {
    param(
        [Parameter(Mandatory)][string]$EncryptedPath,
        [Parameter(Mandatory)][string]$OutputPlaintextPath,
        [Parameter(Mandatory)][byte[]]$PassphraseBytes
    )
    if (-not (Test-Path -LiteralPath $EncryptedPath -PathType Leaf)) {
        throw "Encrypted artifact not found: $EncryptedPath"
    }
    if (Test-Path -LiteralPath $OutputPlaintextPath) {
        throw "Refusing to overwrite existing decrypted output path: $OutputPlaintextPath"
    }

    $fi = Get-Item -LiteralPath $EncryptedPath
    # Minimum size = 8(magic) + 4(iter) + 32(salt) + 16(iv) + 16(min PKCS7 block) + 32(HMAC) = 108 bytes
    if ($fi.Length -lt 108) {
        throw "Encrypted file too short or corrupt: $EncryptedPath"
    }
    $payloadAndHeaderLen = $fi.Length - 32
    $cipherLen = $payloadAndHeaderLen - 60
    if ($cipherLen -lt 16 -or (($cipherLen % 16) -ne 0)) {
        throw "Encrypted ciphertext is not AES-CBC 16-byte block aligned: $EncryptedPath"
    }

    $inFs = $null
    $outFs = $null
    $cs = $null
    $dec = $null
    $kdf = $null
    $keyMaterial = $null
    $encKey = New-Object byte[] 32
    $macKey = New-Object byte[] 32
    $hmac = $null
    $aes = $null
    $createdOut = $false

    try {
        $inFs = [System.IO.File]::OpenRead($EncryptedPath)
        $magic = Read-ExactBytes -Stream $inFs -Count 8
        for ($i = 0; $i -lt 8; $i++) {
            if ($magic[$i] -ne $MagicHeader[$i]) {
                throw "Invalid backup encryption header magic in: $EncryptedPath"
            }
        }
        $iterBytes = Read-ExactBytes -Stream $inFs -Count 4
        if ([BitConverter]::IsLittleEndian) { [Array]::Reverse($iterBytes) }
        $iters = [BitConverter]::ToUInt32($iterBytes, 0)
        if ($iters -lt 100000 -or $iters -gt 10000000) {
            throw "Unsupported KDF iteration count ($iters) in: $EncryptedPath"
        }

        $salt = Read-ExactBytes -Stream $inFs -Count 32
        $iv   = Read-ExactBytes -Stream $inFs -Count 16

        $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes(
            $PassphraseBytes,
            $salt,
            [int]$iters,
            [System.Security.Cryptography.HashAlgorithmName]::SHA256
        )
        $keyMaterial = $kdf.GetBytes(64)
        [Array]::Copy($keyMaterial, 0, $encKey, 0, 32)
        [Array]::Copy($keyMaterial, 32, $macKey, 0, 32)

        # Authenticate header + ciphertext BEFORE creating output or decrypting
        $inFs.Position = $payloadAndHeaderLen
        $storedTag = Read-ExactBytes -Stream $inFs -Count 32

        $inFs.Position = 0
        $hmac = New-Object System.Security.Cryptography.HMACSHA256(, $macKey)
        $buf = New-Object byte[] 65536
        $rem = $payloadAndHeaderLen
        while ($rem -gt 0) {
            $toRead = [int][Math]::Min($rem, $buf.Length)
            $r = $inFs.Read($buf, 0, $toRead)
            if ($r -le 0) { throw 'Unexpected EOF during HMAC verification.' }
            [void]$hmac.TransformBlock($buf, 0, $r, $buf, 0)
            $rem -= $r
        }
        [void]$hmac.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        $computedTag = $hmac.Hash

        $diff = 0
        for ($i = 0; $i -lt 32; $i++) {
            $diff = $diff -bor ($computedTag[$i] -bxor $storedTag[$i])
        }
        if ($diff -ne 0) {
            throw "AUTHENTICATION_FAILED: Incorrect passphrase or corrupted/tampered backup file ($EncryptedPath)."
        }

        # Authenticated OK -> decrypt ciphertext stream (offset 60 .. payloadAndHeaderLen)
        $aes = [System.Security.Cryptography.Aes]::Create()
        $aes.Mode = [System.Security.Cryptography.CipherMode]::CBC
        $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
        $aes.KeySize = 256
        $aes.BlockSize = 128
        $aes.Key = $encKey
        $aes.IV = $iv

        $inFs.Position = 60
        $cipherRem = $cipherLen
        $outFs = [System.IO.File]::Open($OutputPlaintextPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $createdOut = $true
        $dec = $aes.CreateDecryptor()
        $cs = New-Object System.Security.Cryptography.CryptoStream($outFs, $dec, [System.Security.Cryptography.CryptoStreamMode]::Write, $true)
        while ($cipherRem -gt 0) {
            $toRead = [int][Math]::Min($cipherRem, $buf.Length)
            $r = $inFs.Read($buf, 0, $toRead)
            if ($r -le 0) { throw 'Unexpected EOF during decryption.' }
            $cs.Write($buf, 0, $r)
            $cipherRem -= $r
        }
        $cs.FlushFinalBlock()
        $cs.Dispose(); $cs = $null
        $dec.Dispose(); $dec = $null
        $outFs.Flush()
        $outFs.Dispose(); $outFs = $null
    }
    catch {
        if ($cs) { try { $cs.Dispose() } catch {}; $cs = $null }
        if ($dec) { try { $dec.Dispose() } catch {}; $dec = $null }
        if ($outFs) { try { $outFs.Dispose() } catch {}; $outFs = $null }
        if ($createdOut -and (Test-Path -LiteralPath $OutputPlaintextPath)) {
            Remove-FileSecurely -PathToWipe $OutputPlaintextPath
        }
        throw
    }
    finally {
        if ($cs) { try { $cs.Dispose() } catch {} }
        if ($dec) { try { $dec.Dispose() } catch {} }
        if ($inFs) { try { $inFs.Dispose() } catch {} }
        if ($outFs) { try { $outFs.Dispose() } catch {} }
        if ($aes) { $aes.Dispose() }
        if ($hmac) { $hmac.Dispose() }
        if ($kdf) { $kdf.Dispose() }
        if ($keyMaterial) { [Array]::Clear($keyMaterial, 0, $keyMaterial.Length) }
        [Array]::Clear($encKey, 0, $encKey.Length)
        [Array]::Clear($macKey, 0, $macKey.Length)
    }
}

function Invoke-VerifyManifestAndDecryptDirectory {
    param(
        [Parameter(Mandatory)][string]$EncryptedDir,
        [Parameter(Mandatory)][string]$OutputDir,
        [Parameter(Mandatory)][byte[]]$PassphraseBytes
    )
    if (-not (Test-Path -LiteralPath $EncryptedDir -PathType Container)) {
        throw "Encrypted backup directory not found: $EncryptedDir"
    }
    if (Test-Path -LiteralPath $OutputDir) {
        throw "Refusing to overwrite existing decrypt output directory: $OutputDir"
    }

    $manifestPath = Join-Path $EncryptedDir 'backup_manifest.json'
    $sumsPath     = Join-Path $EncryptedDir 'SHA256SUMS.txt'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "Missing backup_manifest.json in: $EncryptedDir"
    }
    if (-not (Test-Path -LiteralPath $sumsPath -PathType Leaf)) {
        throw "Missing SHA256SUMS.txt in: $EncryptedDir"
    }

    $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($null -eq $manifest.encrypted_artifacts -or $manifest.encrypted_artifacts.Count -eq 0) {
        throw "Manifest contains zero encrypted_artifacts entries."
    }

    # Parse SHA256SUMS.txt lines (`<64-hex>  <filename>`)
    $sumsMap = @{}
    $sumLines = Get-Content -LiteralPath $sumsPath -Encoding UTF8 | Where-Object { $_.Trim() -ne '' }
    foreach ($line in $sumLines) {
        if ($line -match '^([0-9A-Fa-f]{64})\s{2}(.+)$') {
            $sumsMap[$Matches[2].Trim()] = $Matches[1].ToUpperInvariant()
        }
        else {
            throw "Malformed line in SHA256SUMS.txt: $line"
        }
    }

    # Pre-verify every encrypted artifact against manifest + SHA256SUMS before writing any decrypted output
    foreach ($art in $manifest.encrypted_artifacts) {
        $encFilePath = Join-Path $EncryptedDir $art.name
        if (-not (Test-Path -LiteralPath $encFilePath -PathType Leaf)) {
            throw "Manifest artifact missing on disk: $encFilePath"
        }
        $actualBytes = (Get-Item -LiteralPath $encFilePath).Length
        if ($actualBytes -ne [int64]$art.bytes) {
            throw "Encrypted size mismatch for $($art.name): expected $($art.bytes), actual $actualBytes"
        }
        $actualSha = (Get-FileHash -LiteralPath $encFilePath -Algorithm SHA256).Hash.ToUpperInvariant()
        if ($actualSha -ne ([string]$art.sha256).ToUpperInvariant()) {
            throw "Encrypted SHA-256 mismatch vs manifest for $($art.name)"
        }
        if (-not $sumsMap.ContainsKey($art.name) -or $sumsMap[$art.name] -ne $actualSha) {
            throw "Encrypted SHA-256 mismatch vs SHA256SUMS.txt for $($art.name)"
        }
    }

    $createdOutDir = $false
    $writtenFiles = New-Object System.Collections.Generic.List[string]
    try {
        New-LockedDirectory -DirectoryPath $OutputDir | Out-Null
        $createdOutDir = $true

        foreach ($art in $manifest.encrypted_artifacts) {
            $encFilePath = Join-Path $EncryptedDir $art.name
            if (-not $art.name.EndsWith('.enc')) {
                throw "Unexpected non-.enc artifact name in manifest: $($art.name)"
            }
            $plainName = $art.name.Substring(0, $art.name.Length - 4)
            $outPath = Join-Path $OutputDir $plainName

            Invoke-AuthenticatedDecrypt -EncryptedPath $encFilePath -OutputPlaintextPath $outPath -PassphraseBytes $PassphraseBytes
            Set-PathLockedToCurrentUser -TargetPath $outPath
            $writtenFiles.Add($outPath)

            $decBytes = (Get-Item -LiteralPath $outPath).Length
            if ($decBytes -ne [int64]$art.plaintext_bytes) {
                throw "Decrypted size mismatch for ${plainName}: expected $($art.plaintext_bytes), actual $decBytes"
            }
            $decSha = (Get-FileHash -LiteralPath $outPath -Algorithm SHA256).Hash.ToUpperInvariant()
            if ($decSha -ne ([string]$art.plaintext_sha256).ToUpperInvariant()) {
                throw "Decrypted SHA-256 mismatch vs manifest plaintext_sha256 for $plainName"
            }
        }
    }
    catch {
        foreach ($wf in $writtenFiles) {
            Remove-FileSecurely -PathToWipe $wf
        }
        if ($createdOutDir -and (Test-Path -LiteralPath $OutputDir)) {
            Remove-Item -LiteralPath $OutputDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        throw
    }

    return $manifest
}

function Format-SanitizedDiagnosticText {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) {
        return '<empty>'
    }
    $clean = $Text.Trim()
    $clean = $clean -replace 'postgres(ql)?://[^\s''"]+', 'postgres://[REDACTED]'
    $clean = $clean -replace '(?i)(password|passwd|pwd|passphrase|secret|token)\s*[:=]\s*[^\s,;''"]+', '$1=[REDACTED]'
    $clean = $clean -replace '(?im)^[^\s:]+:\d+:[^:]+:[^:]+:.+$', '[REDACTED_PGPASS_LINE]'
    if ($clean.Length -gt 600) {
        return ($clean.Substring(0, 600) + '... [truncated]')
    }
    return $clean
}

function Invoke-DockerProcess {
    param([Parameter(Mandatory)][string]$DockerArgs)
    $dockerCmd = Get-Command docker -ErrorAction Stop
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $dockerCmd.Source
    $psi.Arguments = $DockerArgs
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $Utf8NoBom
    $psi.StandardErrorEncoding = $Utf8NoBom
    $psi.CreateNoWindow = $true

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    try {
        [void]$proc.Start()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $stdout = $proc.StandardOutput.ReadToEnd()
        $proc.WaitForExit()
        $stderr = $errTask.GetAwaiter().GetResult()
        return [pscustomobject]@{
            ExitCode = [int]$proc.ExitCode
            Stdout   = [string]$stdout
            Stderr   = [string]$stderr
        }
    }
    finally {
        $proc.Dispose()
    }
}

function Test-CloudBaselineResponse {
    param(
        [Parameter(Mandatory)][int]$ExitCode,
        [AllowNull()][string]$Stdout,
        [AllowNull()][string]$Stderr,
        [string]$ExpectedDb = 'postgres',
        [int]$ExpectedMigrations = 44,
        [string]$ExpectedLatestMigration = '20261226180000',
        [int]$ExpectedPublicTables = 29
    )
    $safeOut = Format-SanitizedDiagnosticText -Text $Stdout
    $safeErr = Format-SanitizedDiagnosticText -Text $Stderr

    if ($ExitCode -ne 0) {
        throw "CLOUD_BASELINE_FAILED: Docker/psql exited with code $ExitCode. stderr=[$safeErr] stdout=[$safeOut]"
    }
    if ([string]::IsNullOrWhiteSpace($Stdout)) {
        throw "CLOUD_BASELINE_EMPTY_OUTPUT: Docker/psql returned exit code 0 with empty stdout (e.g. broken query string or empty result). stderr=[$safeErr]"
    }

    $lines = @($Stdout -split "\r?\n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    $jsonCandidate = $null
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        if ($lines[$i].StartsWith('{')) {
            $jsonCandidate = $lines[$i]
            break
        }
    }
    if ($null -eq $jsonCandidate) {
        $trimmedAll = $Stdout.Trim()
        if ($trimmedAll.StartsWith('{')) {
            $jsonCandidate = $trimmedAll
        }
        else {
            throw "CLOUD_BASELINE_MISSING_JSON: Exit code 0 but stdout contained no JSON object. stderr=[$safeErr] stdout=[$safeOut]"
        }
    }

    $meta = $null
    try {
        $meta = $jsonCandidate | ConvertFrom-Json
    }
    catch {
        throw "CLOUD_BASELINE_MALFORMED_JSON: Failed to parse baseline JSON ($($_.Exception.Message)). stderr=[$safeErr] stdout=[$safeOut]"
    }

    if ($null -eq $meta -or -not ($meta -is [pscustomobject])) {
        throw "CLOUD_BASELINE_INVALID_STRUCTURE: Parsed baseline JSON is not an object. stderr=[$safeErr] stdout=[$safeOut]"
    }

    $requiredProps = @('db', 'server_version', 'migrations_total', 'migrations_max', 'public_tables', 'cron_jobs', 'realtime_publications')
    $propNames = @($meta.PSObject.Properties.Name)
    foreach ($req in $requiredProps) {
        if ($propNames -notcontains $req -or $null -eq $meta.$req) {
            throw "CLOUD_BASELINE_INVALID_STRUCTURE: Missing or null required baseline field '$req'. stderr=[$safeErr] stdout=[$safeOut]"
        }
    }

    if ([string]$meta.db -ne $ExpectedDb) {
        throw "CLOUD_BASELINE_STATE_MISMATCH: Expected db='$ExpectedDb', got '$($meta.db)'."
    }
    if (-not ([string]$meta.server_version -match '^17\.')) {
        throw "CLOUD_BASELINE_STATE_MISMATCH: Expected PostgreSQL 17.x, got '$($meta.server_version)'."
    }
    if ([int]$meta.migrations_total -ne $ExpectedMigrations) {
        throw "CLOUD_BASELINE_STATE_MISMATCH: Expected migrations_total=$ExpectedMigrations, got '$($meta.migrations_total)'."
    }
    if ([string]$meta.migrations_max -ne $ExpectedLatestMigration) {
        throw "CLOUD_BASELINE_STATE_MISMATCH: Expected latest_migration='$ExpectedLatestMigration', got '$($meta.migrations_max)'."
    }
    if ([int]$meta.public_tables -ne $ExpectedPublicTables) {
        throw "CLOUD_BASELINE_STATE_MISMATCH: Expected public_tables=$ExpectedPublicTables, got '$($meta.public_tables)'."
    }

    return $meta
}

# =============================================================================
# Optional Offline Decrypt-Only Recovery Helper
# =============================================================================
if ($DecryptOnly) {
    if ([string]::IsNullOrWhiteSpace($DecryptOutputDir)) {
        throw "Specify -DecryptOutputDir <new_isolated_dir> when running -DecryptOnly."
    }
    $secPass = $null
    $passBytes = $null
    try {
        $secPass = Read-Host -Prompt "Enter backup decryption passphrase" -AsSecureString
        $passBytes = ConvertFrom-SecureStringToUtf8Bytes -Secret $secPass
        $verifiedManifest = Invoke-VerifyManifestAndDecryptDirectory -EncryptedDir $TargetDir -OutputDir $DecryptOutputDir -PassphraseBytes $passBytes
        foreach ($art in $verifiedManifest.encrypted_artifacts) {
            $plainName = $art.name.Substring(0, $art.name.Length - 4)
            Write-Host "Verified & decrypted OK: $(Join-Path $DecryptOutputDir $plainName)"
        }
    }
    finally {
        if ($passBytes) { [Array]::Clear($passBytes, 0, $passBytes.Length) }
        if ($secPass) { $secPass.Dispose() }
    }
    exit 0
}

# =============================================================================
# Main Interactive Cloud Backup Flow (Post-CLS-04 #44)
# =============================================================================
Write-Host "=== LocalExchange CLS-05B.1 Post-#44 Cloud Backup ($ProjectRef) ==="

if (-not (Test-Path -LiteralPath $BackupRoot -PathType Container)) {
    throw "Backup root directory missing: $BackupRoot"
}
if (Test-Path -LiteralPath $TargetDir) {
    throw "Refusing to overwrite existing target directory: $TargetDir"
}

$drive = Get-PSDrive -Name ($TargetDir.Substring(0, 1))
if ($drive.Free -lt 1GB) {
    throw "Insufficient free disk space on $($drive.Name): ($([math]::Round($drive.Free / 1GB, 2)) GB free; require >= 1.00 GB)."
}

$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
docker info *> $null
$dockerOk = ($LASTEXITCODE -eq 0)
$ErrorActionPreference = $prevEap
if (-not $dockerOk) {
    throw "Docker Engine is not available. Start Docker Desktop before running this backup."
}

$workTmp = $null
$gateDir = $null
$pgpassFile = $null
$plainDumpPath = $null
$plainRolesPath = $null
$verifyDir = $null
$createdTargetDir = $false
$encPassBytes = $null
$secDbPwd = $null
$secEnc1 = $null
$secEnc2 = $null

try {
    $secDbPwd = Read-Host -Prompt "Enter Cloud Postgres password for $DbUser" -AsSecureString
    if ($null -eq $secDbPwd -or $secDbPwd.Length -eq 0) {
        throw "Empty database password entered. Aborting."
    }

    $secEnc1 = Read-Host -Prompt "Enter backup encryption passphrase (min 16 chars)" -AsSecureString
    $secEnc2 = Read-Host -Prompt "Confirm backup encryption passphrase" -AsSecureString
    if ($null -eq $secEnc1 -or $secEnc1.Length -lt 16) {
        throw "Encryption passphrase must be at least 16 characters."
    }

    $p1 = ConvertFrom-SecureStringToUtf8Bytes -Secret $secEnc1
    $p2 = ConvertFrom-SecureStringToUtf8Bytes -Secret $secEnc2
    try {
        $match = ($p1.Length -eq $p2.Length)
        if ($match) {
            for ($i = 0; $i -lt $p1.Length; $i++) {
                if ($p1[$i] -ne $p2[$i]) { $match = $false }
            }
        }
        if (-not $match) {
            throw "Encryption passphrases do not match. Aborting."
        }
        $encPassBytes = $p1
        $p1 = $null
    }
    finally {
        if ($p1) { [Array]::Clear($p1, 0, $p1.Length) }
        if ($p2) { [Array]::Clear($p2, 0, $p2.Length) }
    }

    # Prepare ACL-locked temporary workspace
    $workTmp = New-LockedTempWorkspace -Prefix 'lex_cls05b1_'
    $pgpassDir = Join-Path $workTmp 'auth'
    $gateDir   = Join-Path $workTmp 'gate'
    $plainDir  = Join-Path $workTmp 'plain'
    $verifyDir = Join-Path $workTmp 'verify'
    New-LockedDirectory -DirectoryPath $pgpassDir | Out-Null
    New-LockedDirectory -DirectoryPath $gateDir   | Out-Null
    New-LockedDirectory -DirectoryPath $plainDir  | Out-Null

    $pgpassFile = Join-Path $pgpassDir 'pgpass.conf'
    Write-PgPassFileLocked -PgPassPath $pgpassFile -HostName $DbHost -Port $DbPort -DatabaseName $DbName -UserName $DbUser -SecretPassword $secDbPwd

    # Stage SQL & shell helpers inside ACL-locked mounted files to avoid Windows PowerShell 5.1 quote-splitting on docker arguments
    $baselineSqlPath = Join-Path $gateDir 'baseline.sql'
    $baselineSql = @"
SELECT pg_catalog.jsonb_build_object(
    'db', pg_catalog.current_database(),
    'server_version', pg_catalog.current_setting('server_version'),
    'migrations_total', (SELECT count(*) FROM supabase_migrations.schema_migrations),
    'migrations_max', (SELECT max(version) FROM supabase_migrations.schema_migrations),
    'public_tables', (SELECT count(*) FROM pg_tables WHERE schemaname = 'public'),
    'cron_jobs', COALESCE((SELECT jsonb_agg(jsonb_build_object('jobid', jobid, 'jobname', jobname, 'schedule', schedule, 'active', active) ORDER BY jobid) FROM cron.job), '[]'::jsonb),
    'realtime_publications', COALESCE((SELECT jsonb_agg(schemaname || '.' || tablename ORDER BY schemaname, tablename) FROM pg_publication_tables WHERE pubname = 'supabase_realtime'), '[]'::jsonb)
);
"@ -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($baselineSqlPath, ($baselineSql.TrimEnd() + "`n"), $Utf8NoBom)

    $runGateShPath = Join-Path $gateDir 'run_gate.sh'
    $runGateSh = @'
#!/bin/sh
set -eu
cp /pgpass_src/pgpass.conf /tmp/.pgpass
chmod 0600 /tmp/.pgpass
trap 'rm -f /tmp/.pgpass' EXIT
PGPASSFILE=/tmp/.pgpass PGSSLMODE=require psql -h "$1" -p "$2" -U "$3" -d "$4" -X -v ON_ERROR_STOP=1 -At -f /gate/baseline.sql
'@ -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($runGateShPath, ($runGateSh.TrimEnd() + "`n"), $Utf8NoBom)

    # 1. Read-only Cloud baseline + non-PII cron/publication metadata check before capture (REV-MED-03)
    Write-Host "Verifying live Cloud baseline ($ProjectRef)..."
    $gateRes = Invoke-DockerProcess -DockerArgs "run --rm -v `"${pgpassDir}:/pgpass_src:ro`" -v `"${gateDir}:/gate:ro`" --entrypoint sh $PgImage /gate/run_gate.sh $DbHost $DbPort $DbUser $DbName"
    if (-not [string]::IsNullOrWhiteSpace($gateRes.Stderr)) {
        Write-Host ("Baseline check stderr notice: " + (Format-SanitizedDiagnosticText -Text $gateRes.Stderr))
    }
    $gateMeta = Test-CloudBaselineResponse `
        -ExitCode $gateRes.ExitCode `
        -Stdout $gateRes.Stdout `
        -Stderr $gateRes.Stderr `
        -ExpectedDb $DbName `
        -ExpectedMigrations $ExpectedMigCnt `
        -ExpectedLatestMigration $ExpectedMigMax `
        -ExpectedPublicTables $ExpectedPubTblCnt
    $serverVersion    = [string]$gateMeta.server_version
    $publicTableCount = [int]$gateMeta.public_tables
    Write-Host "Baseline verified: db=$($gateMeta.db) | version=$serverVersion | migrations=$($gateMeta.migrations_total)/$ExpectedMigCnt | latest=$($gateMeta.migrations_max) | public_tables=$publicTableCount"

    # 2. Capture consistent pg_dump -Fc + roles.sql (no role passwords) into locked temp dir
    $dumpFileName   = 'localexchange_cloud_post_cls04_20261227.dump'
    $rolesFileName  = 'roles.sql'
    $plainDumpPath  = Join-Path $plainDir $dumpFileName
    $plainRolesPath = Join-Path $plainDir $rolesFileName

    $runCaptureShPath = Join-Path $gateDir 'run_capture.sh'
    $runCaptureSh = @'
#!/bin/sh
set -eu
cp /pgpass_src/pgpass.conf /tmp/.pgpass
chmod 0600 /tmp/.pgpass
trap 'rm -f /tmp/.pgpass' EXIT
PGPASSFILE=/tmp/.pgpass PGSSLMODE=require pg_dump -h "$1" -p "$2" -U "$3" -d "$4" -Fc --lock-wait-timeout=15000 -f "/out/$5"
PGPASSFILE=/tmp/.pgpass PGSSLMODE=require pg_dumpall -h "$1" -p "$2" -U "$3" -l "$4" --roles-only --no-role-passwords -f "/out/$6"
'@ -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($runCaptureShPath, ($runCaptureSh.TrimEnd() + "`n"), $Utf8NoBom)

    Write-Host "Capturing PostgreSQL 17.12 pg_dump -Fc -> ACL-locked temp staging..."
    $captureRes = Invoke-DockerProcess -DockerArgs "run --rm -v `"${plainDir}:/out`" -v `"${pgpassDir}:/pgpass_src:ro`" -v `"${gateDir}:/gate:ro`" --entrypoint sh $PgImage /gate/run_capture.sh $DbHost $DbPort $DbUser $DbName $dumpFileName $rolesFileName"
    if ($captureRes.ExitCode -ne 0) {
        $capErr = Format-SanitizedDiagnosticText -Text $captureRes.Stderr
        $capOut = Format-SanitizedDiagnosticText -Text $captureRes.Stdout
        throw "pg_dump / pg_dumpall failed with exit code $($captureRes.ExitCode). stderr=[$capErr] stdout=[$capOut]"
    }
    if (-not [string]::IsNullOrWhiteSpace($captureRes.Stderr)) {
        Write-Host ("Capture stderr notice: " + (Format-SanitizedDiagnosticText -Text $captureRes.Stderr))
    }

    if ((Get-Item -LiteralPath $plainDumpPath).Length -le 0 -or (Get-Item -LiteralPath $plainRolesPath).Length -le 0) {
        throw "Captured dump or roles artifact is empty."
    }

    $plainDumpSha  = (Get-FileHash -LiteralPath $plainDumpPath -Algorithm SHA256).Hash.ToUpperInvariant()
    $plainRolesSha = (Get-FileHash -LiteralPath $plainRolesPath -Algorithm SHA256).Hash.ToUpperInvariant()
    $captureUtc    = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')

    # 3. Create final target directory and encrypt BEFORE permanent storage
    [System.IO.Directory]::CreateDirectory($TargetDir) | Out-Null
    $createdTargetDir = $true

    $encDumpPath  = Join-Path $TargetDir "$dumpFileName.enc"
    $encRolesPath = Join-Path $TargetDir "$rolesFileName.enc"

    Write-Host "Encrypting backup artifacts (PBKDF2-HMAC-SHA256 600k + AES-256-CBC + HMAC-SHA256)..."
    Invoke-AuthenticatedEncrypt -PlaintextPath $plainDumpPath  -EncryptedPath $encDumpPath  -PassphraseBytes $encPassBytes
    Invoke-AuthenticatedEncrypt -PlaintextPath $plainRolesPath -EncryptedPath $encRolesPath -PassphraseBytes $encPassBytes

    $encDumpInfo  = Get-Item -LiteralPath $encDumpPath
    $encRolesInfo = Get-Item -LiteralPath $encRolesPath
    $encDumpSha   = (Get-FileHash -LiteralPath $encDumpPath -Algorithm SHA256).Hash.ToUpperInvariant()
    $encRolesSha  = (Get-FileHash -LiteralPath $encRolesPath -Algorithm SHA256).Hash.ToUpperInvariant()

    # 4. Write UTF-8 (no BOM) manifest + LF SHA256SUMS.txt BEFORE independent directory verification (REV-LOW-01, REV-MED-02)
    $manifest = [ordered]@{
        project_ref               = $ProjectRef
        database_version          = $serverVersion
        pg_dump_image             = $PgImage
        capture_timestamp_utc     = $captureUtc
        migration_count           = [int]$gateMeta.migrations_total
        latest_migration          = [string]$gateMeta.migrations_max
        public_tables_count       = $publicTableCount
        cron_jobs                 = @($gateMeta.cron_jobs)
        realtime_publications     = @($gateMeta.realtime_publications)
        encryption_method         = 'LEXENCv1 (PBKDF2-HMAC-SHA256 600000 iter + AES-256-CBC + Encrypt-then-MAC HMAC-SHA256)'
        verification_scope        = 'Authenticated decryption + SHA-256 parity + pg_restore --list TOC validation (full isolated pg_restore drill separate)'
        decryption_verified       = $false
        pg_restore_list_exit_code = $null
        pg_restore_toc_entries    = $null
        encrypted_artifacts       = @(
            [ordered]@{
                name             = $encDumpInfo.Name
                bytes            = $encDumpInfo.Length
                sha256           = $encDumpSha
                plaintext_bytes  = (Get-Item -LiteralPath $plainDumpPath).Length
                plaintext_sha256 = $plainDumpSha
            },
            [ordered]@{
                name             = $encRolesInfo.Name
                bytes            = $encRolesInfo.Length
                sha256           = $encRolesSha
                plaintext_bytes  = (Get-Item -LiteralPath $plainRolesPath).Length
                plaintext_sha256 = $plainRolesSha
            }
        )
    }

    $manifestPath = Join-Path $TargetDir 'backup_manifest.json'
    [System.IO.File]::WriteAllText($manifestPath, (($manifest | ConvertTo-Json -Depth 6) + "`n"), $Utf8NoBom)

    $sumsPath = Join-Path $TargetDir 'SHA256SUMS.txt'
    $sumsText = "$encDumpSha  $($encDumpInfo.Name)`n$encRolesSha  $($encRolesInfo.Name)`n"
    [System.IO.File]::WriteAllText($sumsPath, $sumsText, $Utf8NoBom)

    # 5. Independent manifest/checksum verification + authenticated decryption + pg_restore --list (REV-MED-02)
    Write-Host "Verifying manifest, SHA-256 checksums, authenticated decryption, and pg_restore --list..."
    [void](Invoke-VerifyManifestAndDecryptDirectory -EncryptedDir $TargetDir -OutputDir $verifyDir -PassphraseBytes $encPassBytes)

    $verifyDumpPath  = Join-Path $verifyDir $dumpFileName
    $verifyRolesPath = Join-Path $verifyDir $rolesFileName

    $tocRes = Invoke-DockerProcess -DockerArgs "run --rm -v `"${verifyDir}:/verify:ro`" --entrypoint pg_restore $PgImage --list /verify/$dumpFileName"
    if ($tocRes.ExitCode -ne 0) {
        $tocErr = Format-SanitizedDiagnosticText -Text $tocRes.Stderr
        throw "pg_restore --list verification failed (exit $($tocRes.ExitCode)). stderr=[$tocErr]"
    }
    $tocLines = @($tocRes.Stdout -split "\r?\n")
    $tocCount = ($tocLines | Where-Object { $_ -notmatch '^;' -and $_.Trim() -ne '' }).Count
    if ($tocCount -le 0) {
        throw "pg_restore --list returned 0 TOC entries."
    }

    # Update manifest verification flags (UTF-8 without BOM)
    $manifest.decryption_verified = $true
    $manifest.pg_restore_list_exit_code = $tocRes.ExitCode
    $manifest.pg_restore_toc_entries = $tocCount
    [System.IO.File]::WriteAllText($manifestPath, (($manifest | ConvertTo-Json -Depth 6) + "`n"), $Utf8NoBom)

    Write-Host ""
    Write-Host "=== CLS-05B.1 ENCRYPTED BACKUP CAPTURE & VERIFICATION PASSED ==="
    Write-Host "Target Directory       : $TargetDir"
    Write-Host "Capture Timestamp UTC  : $captureUtc"
    Write-Host "Database Version       : $serverVersion"
    Write-Host "Migrations / Tables    : $($gateMeta.migrations_total)/$ExpectedMigCnt | $publicTableCount public tables"
    Write-Host "pg_restore --list TOC  : $tocCount entries (exit $($tocRes.ExitCode) - TOC structure verified; full restore drill separate)"
    Write-Host "Encrypted Dump SHA-256 : $encDumpSha ($($encDumpInfo.Length) bytes)"
    Write-Host "Encrypted Roles SHA256 : $encRolesSha ($($encRolesInfo.Length) bytes)"
    Write-Host "Manifest (UTF-8 noBOM) : $manifestPath"
}
catch {
    if ($createdTargetDir -and (Test-Path -LiteralPath $TargetDir)) {
        Write-Warning "Capture failed; wiping and removing incomplete target directory: $TargetDir"
        Get-ChildItem -LiteralPath $TargetDir -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            Remove-FileSecurely -PathToWipe $_.FullName
        }
        Remove-Item -LiteralPath $TargetDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    throw
}
finally {
    if ($encPassBytes) { [Array]::Clear($encPassBytes, 0, $encPassBytes.Length) }
    if ($secDbPwd) { $secDbPwd.Dispose() }
    if ($secEnc1) { $secEnc1.Dispose() }
    if ($secEnc2) { $secEnc2.Dispose() }
    Remove-FileSecurely -PathToWipe $pgpassFile
    Remove-FileSecurely -PathToWipe $plainDumpPath
    Remove-FileSecurely -PathToWipe $plainRolesPath
    if ($gateDir -and (Test-Path -LiteralPath $gateDir)) {
        Get-ChildItem -LiteralPath $gateDir -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            Remove-FileSecurely -PathToWipe $_.FullName
        }
    }
    if ($verifyDir -and (Test-Path -LiteralPath $verifyDir)) {
        Get-ChildItem -LiteralPath $verifyDir -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            Remove-FileSecurely -PathToWipe $_.FullName
        }
    }
    if ($workTmp -and (Test-Path -LiteralPath $workTmp)) {
        Remove-Item -LiteralPath $workTmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
