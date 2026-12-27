# CLS-05B.2.1 — Decrypt-Only Implementation Security Review

**Project:** Supa LocalExchange  
**Review Date:** 2026-12-27  
**Review Scope:** Strictly read-only security audit of the `-DecryptOnly` execution path prior to independent offline backup verification  
**File Inspected:** [`cls05b1_capture_post44_backup.ps1`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) *(historical baseline at review time: `987` lines, `42,902` bytes; subsequently updated to `1,001` lines, `43,828` bytes, SHA-256 `9D60036B1260FD9D376A9457861BBFC496E2F9EFAF581C849EAEECF225536FE` to close `AUD-MED-01`, `AUD-MED-02`, `AUD-LOW-02`, and `DEC-LOW-03` — see [cls05b2_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_defect_remediation_report.md))*  
**Target Backup Directory:** `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227`  
**Target Encrypted Artifacts:**
1. `localexchange_cloud_post_cls04_20261227.dump.enc` (`2,044,060` bytes, SHA-256 `DA7A35074948ACA0772B1EBB96DDCBEB493198FD5D5D6B61EFA3616B8B60BC13`)
2. `roles.sql.enc` (`6,268` bytes, SHA-256 `B0D46359DA21B2A335C55557570AF8C02829DEE7528252DB5320F18CC529C981`)

---

## 1. Executive Summary

An independent, read-only code security review was performed on the `-DecryptOnly` mode of [`cls05b1_capture_post44_backup.ps1`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) (`L24-47`, `L49-68`, `L106-185`, `L295-548`, and `L675-697`) alongside the backup metadata in `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227\backup_manifest.json` (`2,476` bytes) and `SHA256SUMS.txt` (`195` bytes).

**All 14 security and reliability review requirements PASS.** When invoked with `-DecryptOnly` and a fresh `-DecryptOutputDir`, the script isolates execution from all Supabase Cloud, Docker, `psql`, `pg_dump`, and `pg_dumpall` code paths, enforces pre-decryption integrity verification across `backup_manifest.json` and `SHA256SUMS.txt`, prompts interactively with `Read-Host -AsSecureString`, verifies the `LEXENCv1` Encrypt-then-MAC `HMAC-SHA256` tag in constant time before creating any plaintext file or executing AES-256-CBC decryption, writes plaintext exclusively inside a newly created ACL-protected directory, verifies decrypted file sizes and SHA-256 digests against the manifest, securely zero-wipes partial artifacts and cryptographic buffers on failure or exit, and terminates via `exit 0` at `L697` before the main Cloud capture block (`L699-987`).

Three low-severity defense-in-depth observations (`DEC-LOW-01` through `DEC-LOW-03`) and one informational scope note (`DEC-INFO-01`) are documented. None represent exploitable blockers or require pre-execution code modification against the verified backup set.

**Final Verdict:** **`APPROVED FOR OPERATOR EXECUTION`**

---

## 2. Code Inventory & Reachability Map

### 2.1 Functions & Blocks Executed by `-DecryptOnly`

| Component | Line Range | Role in `-DecryptOnly` Flow |
|---|---|---|
| Parameter binding & constants | `L24-47` | Defines `[switch]$DecryptOnly`, `$TargetDir`, `$DecryptOutputDir`, `$KdfIterations = 600000`, `$MagicHeader = 'LEXENCv1'`, and `$Utf8NoBom`. |
| `-DecryptOnly` entry block | `L675-697` | Validates non-whitespace `$DecryptOutputDir`, collects `-AsSecureString` passphrase, invokes `Invoke-VerifyManifestAndDecryptDirectory`, clears sensitive buffers in `finally`, and exits (`exit 0` at `L697`). |
| `ConvertFrom-SecureStringToUtf8Bytes` | `L49-68` | Converts `SecureString` to UTF-8 `byte[]` via `SecureStringToBSTR` + `Marshal.ReadInt16` into mutable `char[]` without creating an immutable managed `String`; zeroes `$chars` and frees BSTR in `finally`. |
| `Invoke-VerifyManifestAndDecryptDirectory` | `L448-548` | Validates `$EncryptedDir`, refuses pre-existing `$OutputDir`, validates `backup_manifest.json` & `SHA256SUMS.txt` hashes before creating `$OutputDir`, creates locked `$OutputDir`, decrypts each manifest artifact, verifies plaintext length/SHA-256, and rolls back on failure. |
| `New-LockedDirectory` & `Set-PathLockedToCurrentUser` | `L106-133` | Creates `$OutputDir` and applies `DirectorySecurity` with `SetAccessRuleProtection($true, $false)` (disabling inheritance and purging inherited ACEs) plus a single `FullControl` `Allow` rule for the current Windows user SID. |
| `Invoke-AuthenticatedDecrypt` | `L295-446` | Validates input length (`>= 108` bytes), ciphertext alignment (`% 16 -eq 0`), `LEXENCv1` header, KDF iterations (`100000..10000000`), derives `encKey`/`macKey` via PBKDF2-HMAC-SHA256, verifies `HMAC-SHA256` in constant time prior to output file creation, decrypts `AES-256-CBC` (`PKCS7`), and performs cleanup. |
| `Read-ExactBytes` | `L171-185` | Reads exact header/tag byte counts from `FileStream`, throwing on premature EOF. |
| `Remove-FileSecurely` | `L141-169` | Overwrites partial plaintext files with zeroes before deletion on decryption or post-verification failure. |

### 2.2 Non-Shared Capture & Cloud Functions (Unreachable in `-DecryptOnly`)

The `-DecryptOnly` call graph contains **zero calls** to any Cloud, Docker, PostgreSQL client, or encryption-capture helper:

| Component | Line Range | Purpose | Reachable in `-DecryptOnly`? |
|---|---|---|---|
| `Write-PgPassFileLocked` | `L70-104` | Creates temporary `.pgpass` file for PostgreSQL client connections | **No** |
| `New-LockedTempWorkspace` | `L135-139` | Creates temporary capture workspace | **No** |
| `Invoke-AuthenticatedEncrypt` | `L187-293` | Encrypts raw dumps into `LEXENCv1` format | **No** |
| `Format-SanitizedDiagnosticText` | `L550-564` | Sanitizes Docker/PostgreSQL diagnostics | **No** |
| `Invoke-DockerProcess` | `L566-615` | Invokes external `docker` CLI processes | **No** |
| `Test-CloudBaselineResponse` | `L617-673` | Validates Supabase Cloud baseline JSON output | **No** |
| Main Cloud Backup Flow | `L699-987` | Connects to Supabase Cloud via Docker `psql` / `pg_dump` / `pg_dumpall`, encrypts output, and writes backup directory | **No** (`exit 0` at `L697` terminates execution prior to `L699`) |

---

## 3. Complete Execution Flow Trace

1. **Parameter Parsing (`L24-47`):** Script binds `[switch]$DecryptOnly`, `[string]$TargetDir` (defaulting to `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227`), and `[string]$DecryptOutputDir` (`''`). Constants `$KdfIterations = 600000`, `$MagicHeader = 'LEXENCv1'`, and `$Utf8NoBom` are initialized without touching disk, Docker, or network.
2. **Mode Branch & Argument Guard (`L675-681`):** Script enters `if ($DecryptOnly)` (`L678`) and immediately rejects empty or whitespace-only `$DecryptOutputDir` (`L679-681`).
3. **Interactive Passphrase Collection (`L682-687`):** Inside `try { ... } finally { ... }`:
   - `Read-Host -Prompt "Enter backup decryption passphrase" -AsSecureString` (`L686`) collects the masked passphrase locally.
   - `ConvertFrom-SecureStringToUtf8Bytes` (`L687`, `L49-68`) extracts UTF-8 bytes into `$passBytes` while scrubbing `$chars` and freeing the unmanaged BSTR in `finally`.
4. **Pre-Decryption Directory & Manifest Verification (`L688`, `L448-503`):**
   - `Invoke-VerifyManifestAndDecryptDirectory` checks that `$EncryptedDir` exists as a `Container` (`L454-456`) and refuses execution if `$OutputDir` already exists (`L457-459`).
   - Requires `backup_manifest.json` (`L461-463`) and `SHA256SUMS.txt` (`L464-466`) in `$EncryptedDir`.
   - Parses JSON (`L468`) and requires a non-empty `encrypted_artifacts` array (`L469-472`).
   - Parses `SHA256SUMS.txt` strictly matching `^([0-9A-Fa-f]{64})\s{2}(.+)$` (`L476-485`).
   - Loops over `encrypted_artifacts` (`L488-503`): verifies each `.enc` file exists, has exact byte length matching `encrypted_bytes`, matches `encrypted_sha256` (uppercase), and matches the digest recorded in `SHA256SUMS.txt`. **No output directory or plaintext file is created if any check fails.**
5. **ACL-Protected Output Directory Creation (`L508`, `L106-133`):**
   - Calls `New-LockedDirectory -DirectoryPath $OutputDir` (`L508`), setting protected NTFS permissions (`SetAccessRuleProtection($true, $false)`) granting `FullControl` solely to the current user SID (`[System.Security.Principal.WindowsIdentity]::GetCurrent().User`).
6. **Artifact Decryption & Plaintext Verification Loop (`L509-529`, `L295-446`):**
   - For each `$art` in `$manifest.encrypted_artifacts`:
     - Asserts `$art.name.EndsWith('.enc')` (`L513-515`) and strips `.enc` (`L516`) to form `$outPath = Join-Path $OutputDir $plainName` (`L517`).
     - Calls `Invoke-AuthenticatedDecrypt` (`L519`), which:
       - Validates input exists, output path does not exist, total size `>= 108` bytes, and ciphertext length `>= 16` and multiple of `16` (`L301-317`).
       - Reads `8`-byte `LEXENCv1` magic, `4`-byte big-endian iteration count (validated in `[100000, 10000000]`), `32`-byte salt, and `16`-byte IV via `Read-ExactBytes` (`L351-368`).
       - Derives `64` bytes via `Rfc2898DeriveBytes(..., SHA256)` (`$encKey` `0..31`, `$macKey` `32..63`) (`L370-376`).
       - Seeks to `$payloadAndHeaderLen`, reads the `32`-byte `$storedTag`, computes `HMACSHA256` over bytes `0 .. payloadAndHeaderLen - 1`, and compares all `32` bytes using constant-time XOR accumulation (`L378-401`). Throws `AUTHENTICATION_FAILED` **before** creating `$OutputPlaintextPath` (`L399-401`).
       - Opens `$OutputPlaintextPath` with `FileMode.CreateNew` (`L405`) and decrypts `AES-256-CBC` (`PKCS7`) (`L407-420`).
       - On exception, deletes partial output via `Remove-FileSecurely`; in `finally`, clears `$keyMaterial`, `$encKey`, `$macKey` and disposes all streams and crypto objects (`L422-445`).
     - Records `$writtenFiles.Add($outPath)` (`L520`).
     - Verifies decrypted file byte length equals `$art.plaintext_bytes` (`L523-525`) and SHA-256 equals `$art.plaintext_sha256` (`L527-529`).
7. **Rollback & Finalization (`L531-547`, `L689-697`):**
   - If any exception occurs inside the decryption loop (`L531-539`), every file in `$writtenFiles` is wiped via `Remove-FileSecurely` and the newly created `$OutputDir` is removed recursively before rethrowing.
   - In the top-level `finally` (`L692-695`), `$passBytes` is cleared (`[Array]::Clear`) and `$secPass` is disposed.
   - `exit 0` (`L697`) terminates the script cleanly, never reaching `L699-987`.

---

## 4. Review Requirements Evaluation (14 / 14)

| # | Requirement | Status | Evidence & Line Numbers |
|---|---|---|---|
| 1 | `-DecryptOnly` decrypts only the two existing encrypted backup artifacts | **PASS** | `Invoke-VerifyManifestAndDecryptDirectory` (`L468-529`) iterates strictly over `$manifest.encrypted_artifacts`. In `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227\backup_manifest.json`, `encrypted_artifacts` contains exclusively `localexchange_cloud_post_cls04_20261227.dump.enc` and `roles.sql.enc` (also confirmed by `SHA256SUMS.txt`), and each artifact's filename, byte size, and SHA-256 are cross-checked before decryption (`L488-503`). See `DEC-INFO-01`. |
| 2 | It does not connect to Supabase Cloud | **PASS** | The `-DecryptOnly` branch (`L675-697`) and its transitive callees (`L49-68`, `L106-185`, `L295-548`) perform only local `System.IO`, `.NET` cryptography, and ACL operations. `exit 0` at `L697` prevents entering `L699-987`. Zero network, Supabase, or Docker calls exist in the `-DecryptOnly` path. |
| 3 | It does not execute `pg_dump`, `pg_dumpall`, migrations, or database writes | **PASS** | `Invoke-DockerProcess` (`L566-615`) and the main capture block (`L699-987`) invoking `psql`, `pg_dump`, and `pg_dumpall` are unreachable when `-DecryptOnly` is passed due to `exit 0` (`L697`). No DB client or migration tool is referenced anywhere in `L448-548` or `L295-446`. |
| 4 | It never modifies, deletes, renames, or overwrites original backup artifacts | **PASS** | `$EncryptedDir` files (`backup_manifest.json`, `SHA256SUMS.txt`, and `*.enc`) are opened strictly read-only (`Get-Content`, `Get-FileHash`, `FileMode.Open` + `FileAccess.Read` at `L342`). Output paths are required to reside in a brand-new directory (`Test-Path $OutputDir` throws at `L457-459`), `FileMode.CreateNew` is enforced (`L405`), and rollback deletion (`L533-538`) acts strictly on `$writtenFiles` and `$OutputDir`, never `$EncryptedDir`. |
| 5 | HMAC authentication is verified before any plaintext is produced | **PASS** | In `Invoke-AuthenticatedDecrypt` (`L378-405`), `HMACSHA256` computes the tag over header + ciphertext bytes `0 .. $payloadAndHeaderLen - 1` (`L381-391`), compares all `32` bytes via constant-time XOR loop (`L393-398`), and throws `AUTHENTICATION_FAILED` (`L399-401`) **before** `$OutputPlaintextPath` is opened (`L405`) or `Aes.Create()` (`L407`) is instantiated. |
| 6 | Decryption uses the existing `LEXENCv1` format correctly | **PASS** | `L45` defines `$MagicHeader = 'LEXENCv1'`. `Invoke-AuthenticatedDecrypt` (`L351-420`) parses the exact `LEXENCv1` header (`8B` magic, `4B` big-endian iterations, `32B` salt, `16B` IV = `60B` header), derives `64B` via `Rfc2898DeriveBytes(..., SHA256)` (`encKey` = `0..31`, `macKey` = `32..63`), checks trailing `32B` Encrypt-then-MAC `HMAC-SHA256`, and decrypts `AES-256-CBC` (`PKCS7`) matching `Invoke-AuthenticatedEncrypt` (`L187-293`). |
| 7 | Plaintext is written only to the explicitly supplied `DecryptOutputDir` | **PASS** | `L679-681` requires non-whitespace `-DecryptOutputDir`. `L457-459` refuses pre-existing directories. `L517` constructs `$outPath = Join-Path $OutputDir $plainName` and passes it directly as `-OutputPlaintextPath` (`L519`). No other path receives plaintext bytes. (See `DEC-LOW-01` for manifest filename sanitization.) |
| 8 | The output directory and files receive restrictive NTFS ACLs | **PASS** | `L508` creates `$OutputDir` via `New-LockedDirectory` (`L123-133`) -> `Set-PathLockedToCurrentUser` (`L106-121`), which disables ACL inheritance (`SetAccessRuleProtection($true, $false)`), removes inherited ACEs, and grants `FullControl` exclusively to the current user's SID. Plaintext files created inside `$OutputDir` (`L405`) inherit this protected single-SID ACE under NTFS defaults. See `DEC-LOW-03` for per-file explicit ACL defense-in-depth. |
| 9 | The encryption passphrase is collected using `Read-Host -AsSecureString` | **PASS** | `L686`: `$secPass = Read-Host -Prompt "Enter backup decryption passphrase" -AsSecureString`, converted via `ConvertFrom-SecureStringToUtf8Bytes` (`L49-68`) without converting into a managed plaintext `String`. |
| 10 | The passphrase is never exposed in logs, command arguments, or reports | **PASS** | `-DecryptOnly` accepts no passphrase parameter (`L24-29`). Passphrase bytes stay strictly in `$passBytes` inside memory, are never printed via `Write-Host` / `Write-Output` / exceptions, and are not passed to any child process. |
| 11 | Wrong passphrases and corrupted encrypted files are handled safely | **PASS** | Corrupted sizes (`< 108` bytes or non-multiple-of-16 ciphertext) fail at `L309-317`; invalid magic/iterations fail at `L353-363`; wrong passphrase or tampered header/ciphertext/tag fails constant-time MAC check at `L393-401` with `AUTHENTICATION_FAILED` prior to output creation; pre-decryption manifest/SHA256SUMS mismatches fail at `L488-503`; post-decryption length/SHA-256 mismatches fail at `L523-529` and trigger full secure wipe + rollback (`L531-539`). |
| 12 | Temporary credentials, cryptographic buffers, and intermediate files are cleaned up on all failure paths | **PASS** | `ConvertFrom-SecureStringToUtf8Bytes` clears `$chars` and frees BSTR in `finally` (`L63-66`). `Invoke-AuthenticatedDecrypt` wipes partial `$OutputPlaintextPath` via `Remove-FileSecurely` in `catch` (`L422-426`) and clears `$keyMaterial`, `$encKey`, `$macKey` plus disposes crypto/stream objects in `finally` (`L428-444`). `Invoke-VerifyManifestAndDecryptDirectory` wipes all `$writtenFiles` and deletes `$OutputDir` in `catch` (`L531-539`). Top-level `finally` clears `$passBytes` and disposes `$secPass` (`L692-695`). |
| 13 | The implementation cannot accidentally enter the normal backup capture workflow when `-DecryptOnly` is specified | **PASS** | `L678-697` executes `if ($DecryptOnly) { ... exit 0 }`. Both success (reaching `L697`) and failure (uncaught exception inside `L682-691` propagates out after `finally` at `L692-695`) prevent execution from ever reaching `L699`. |
| 14 | It does not weaken the existing `AES-256-CBC`, `PBKDF2-HMAC-SHA256`, or `HMAC-SHA256` security controls | **PASS** | `Invoke-AuthenticatedEncrypt` (`L187-293`), `AES-256-CBC` (`KeySize = 256`, `BlockSize = 128`, `PKCS7`), `PBKDF2-HMAC-SHA256` (`$KdfIterations = 600000`, enforced bounds `[100000, 10000000]`), `32B` salt, `16B` IV, Encrypt-then-MAC `HMAC-SHA256` with independent `32B` keys, and constant-time MAC verification remain completely intact. |

---

## 5. File Creation, Deletion, and Overwrite Safety Analysis

- **Reads from `$EncryptedDir`:** Exclusively read-only (`Get-Content`, `Get-FileHash`, `FileStream(..., Open, Read, Read)`).
- **Refusal to overwrite existing output directory (`L457-459`):** Immediately throws if `$OutputDir` already exists before creating any file or folder.
- **Refusal to overwrite existing output files (`L305-307`, `L405`):** Checks `Test-Path $OutputPlaintextPath` before decryption and opens output stream with `[System.IO.FileMode]::CreateNew`.
- **Safe failure deletion scope (`L422-426`, `L531-539`):**
  - Partial file cleanup in `Invoke-AuthenticatedDecrypt` acts only on `$OutputPlaintextPath` (strictly inside `$OutputDir`).
  - Directory-level rollback cleanup in `Invoke-VerifyManifestAndDecryptDirectory` wipes only files tracked in `$writtenFiles` and deletes `$OutputDir` only when `$createdOutputDir` was set to `$true` in the current invocation (`L537`).
  - `$EncryptedDir` (`C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227`) is **never** passed to `Remove-Item`, `Remove-FileSecurely`, `FileMode.Create`, or `Set-Acl`.

---

## 6. Security Findings and Severity

| ID | Severity | Location | Finding & Impact Assessment |
|---|---|---|---|
| `DEC-LOW-01` | **Low** (Non-Blocking) | `L513-517` | `Invoke-VerifyManifestAndDecryptDirectory` validates `$art.name.EndsWith('.enc')` before stripping `.enc` and joining with `$OutputDir`, without an explicit `[System.IO.Path]::GetFileName($art.name) -ne $art.name` path-traversal rejection guard. **Mitigation:** In the verified backup directory, `backup_manifest.json` contains only plain basenames, and `L488-503` additionally enforces exact existence, size, and SHA-256 agreement with `SHA256SUMS.txt` prior to decryption, preventing unverified arbitrary paths in normal operation. |
| `DEC-LOW-02` | **Low** (Non-Blocking) | `L686` | `if ($DecryptOnly)` does not reject an empty (`Length -eq 0`) `$secPass` immediately after `Read-Host -AsSecureString`. **Mitigation:** An empty passphrase still fails closed at `HMAC-SHA256` verification (`AUTHENTICATION_FAILED` at `L399-401`) without creating plaintext output, unless the backup itself were ever encrypted with an empty passphrase. |
| `DEC-LOW-03` | **Low** (**Implemented Post-CLS-05B.2 Audit**) | `L405`, `L519` (historical) | Output files originally inherited their single-SID `FullControl` NTFS ACL from `$OutputDir` without explicit per-file `Set-PathLockedToCurrentUser -TargetPath $outPath`. **Resolution:** Closed via `AUD-MED-01`/`AUD-MED-02`/`AUD-LOW-02` in [cls05b2_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_defect_remediation_report.md): `cls05b1_capture_post44_backup.ps1` now applies directory `ContainerInherit \| ObjectInherit`, sets explicit per-file ACLs on every decrypted artifact, clears `ReadOnly` before overwrite, and configures UTF-8 stream encodings. |
| `DEC-INFO-01` | **Informational** | `L468-529` | Decryption scope is manifest-driven (`backup_manifest.json` -> `encrypted_artifacts`). For `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227`, the inspected manifest explicitly specifies strictly the two expected encrypted artifacts (`localexchange_cloud_post_cls04_20261227.dump.enc` and `roles.sql.enc`). |

---

## 7. Required Corrections & Optional Hardening

- **Pre-execution required corrections:** **None.** No blocking, critical, high, or medium defects were found. Modification of [`cls05b1_capture_post44_backup.ps1`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) is **not required** before proceeding with operator-executed offline verification of `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227`.
- **Optional future hardening (post-CLS-05B.2; item 3 implemented):**
  1. Reject any manifest artifact `name` where `[System.IO.Path]::GetFileName($art.name) -ne $art.name` (`DEC-LOW-01`).
  2. Reject `$secPass.Length -eq 0` before deriving keys in `-DecryptOnly` (`DEC-LOW-02`).
  3. Implemented in post-CLS-05B.2 remediation: `Set-PathLockedToCurrentUser -TargetPath $outPath` per decrypted file plus directory inheritance flags (`DEC-LOW-03` / `AUD-MED-01`).

---

## 8. Final Verdict

**`APPROVED FOR OPERATOR EXECUTION`**

The `-DecryptOnly` implementation in [`cls05b1_capture_post44_backup.ps1`](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) is strictly isolated from Supabase Cloud and PostgreSQL dump/migration workflows, enforces manifest/hash pre-verification and constant-time Encrypt-then-MAC authentication before any plaintext write, protects plaintext output with single-SID NTFS ACLs and secure cleanup, and is safe for local operator execution during **CLS-05B.2** offline verification.
