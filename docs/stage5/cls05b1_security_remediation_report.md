# LocalExchange — CLS-05B.1: Backup Script Security Remediation Report

**Date:** 2026-12-27  
**Workspace:** `C:\Projects\LocalExchange` (`main` @ `acb0310109c4c63c6af8692367476bc6fa196119`)  
**Remediated Script:** [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) (Pure ASCII: `43,828` bytes / `1,001` lines post-CLS-05B.2 hardening, `NON_ASCII_BYTES=0`, `AST_PARSE_ERRORS=0`, full 64-char SHA-256 `9D60036B1260FD9D376A9457861BBFC496E2F9EFAF581C849EAEECF225536FE`; subsequent `AUD-MED-01`/`AUD-MED-02`/`AUD-LOW-02` hardening documented in [cls05b2_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_defect_remediation_report.md))  
**Updated Guide:** [cls05b1_backup_script_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_backup_script_review.md)  
**Execution Posture:** Offline remediation & synthetic testing ONLY — zero Cloud connections, zero backup runs, zero Git commits, zero changes to `C:\LocalExchangeBackups\`.  
**Final Security Verdict:** **`APPROVED FOR OPERATOR EXECUTION`**

---

## 1. Findings Remediation Matrix (`6 / 6` Closed)

### `REV-CRIT-01` — CryptoStream Premature Output Closure
- **Original Severity:** `CRITICAL`
- **Root Cause:** `Invoke-AuthenticatedEncrypt` constructed `.NET Framework 4.8` `CryptoStream` with the 3-argument constructor (`leaveOpen = false`). Disposing `$cs` closed `$outFs`, causing `$outFs.Flush()` to throw `ObjectDisposedException: Cannot access a closed file.` before computing/appending the 32-byte `HMAC-SHA256` authentication tag.
- **Exact Code Remediation:** Updated `Invoke-AuthenticatedEncrypt` ([cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1)) to construct `CryptoStream($outFs, $enc, Write, $true)` (`leaveOpen = $true`), explicitly dispose `$cs` and `$enc`, call `$outFs.Flush()` and `$outFs.Dispose()`, then compute `HMACSHA256` over the full closed ciphertext file and append the 32-byte tag cleanly.
- **Offline Test Performed & Result:**
  - `T1_ROUND_TRIP`: Encrypted `131,109` B random synthetic binary -> verified `ENC_LEN = 131,212` B (`60` B header + `131,120` B PKCS7 ciphertext + `32` B HMAC tag, `TAG_INCLUDED=True`), decrypted back cleanly with exact SHA-256 parity (`T1_ROUND_TRIP=True`).

### `REV-HIGH-01` — Partial Encrypted File Cleanup on Failure
- **Original Severity:** `HIGH`
- **Root Cause:** `Invoke-AuthenticatedEncrypt` opened `$EncryptedPath` (`FileMode.CreateNew`) before validating/opening `$PlaintextPath`, and did not remove partial `.enc` output in `catch`.
- **Exact Code Remediation:** Added `Test-Path -PathType Leaf` validation + `OpenRead($PlaintextPath)` **before** creating `$EncryptedPath`; tracked `$createdEnc` and wiped/removed partial `$EncryptedPath` via `Remove-FileSecurely` in `catch` without touching pre-existing backups. Outer `catch` likewise securely wipes any partial `$TargetDir` created during an aborted run.
- **Offline Test Performed & Result:**
  - `T7_FAILED_ENCRYPT_CLEANUP`: Invoked `Invoke-AuthenticatedEncrypt` with missing source file -> threw cleanly (`Source plaintext artifact not found`) with `0` partial output (`T7_FAILED_ENCRYPT_CLEANUP=True`).

### `REV-MED-01` — Immutable Managed Strings for Passwords & Passphrases
- **Original Severity:** `MEDIUM`
- **Root Cause:** `Marshal.PtrToStringUni` / `PtrToStringAuto` allocated immutable CLR `System.String` instances for passphrases and DB passwords; `SecureString` handles were not `.Dispose()`d.
- **Exact Code Remediation:** Updated `ConvertFrom-SecureStringToUtf8Bytes` to copy `BSTR` UTF-16 code units via `Marshal.ReadInt16` into a mutable `char[]`, encode to `byte[]`, and `Array.Clear` `$chars`; added `Write-PgPassFileLocked` to stream `pgpass.conf` UTF-8 bytes directly (escaping `\` and `:` on raw bytes); added `.Dispose()` calls on all `SecureString` variables in `finally`.
- **Offline Test Performed & Result:**
  - `T9_PGPASS_ESCAPING`: Tested `Write-PgPassFileLocked` with password containing `:` and `\` (`p@ss:word\slash`), confirming exact escaped output `db.example:5432:postgres:postgres:p@ss\:word\\slash` (`T9_PGPASS_ESCAPING=True`) followed by zero-wipe cleanup (`WIPED_OK=True`).

### `REV-MED-02` — Stream Read Counts, Block Alignment, Manifest/SHA-256 Verification, ACL & Decrypt Cleanup
- **Original Severity:** `MEDIUM`
- **Root Cause:** `Invoke-AuthenticatedDecrypt` ignored `Stream.Read()` return lengths, omitted explicit `cipherLen % 16 == 0` alignment checks, and `-DecryptOnly` skipped `backup_manifest.json`/`SHA256SUMS.txt` checks, omitted ACL locking on `$DecryptOutputDir`, and left partial plaintext after multi-file errors.
- **Exact Code Remediation:** Added `Read-ExactBytes` helper, enforced `($cipherLen -ge 16 -and ($cipherLen % 16) -eq 0)` before key derivation/MAC checks, enforced HMAC verification before creating any output file, added `Invoke-VerifyManifestAndDecryptDirectory` verifying `backup_manifest.json` + `SHA256SUMS.txt` + post-decrypt `plaintext_bytes`/`plaintext_sha256`, ACL-locked `$DecryptOutputDir` via `New-LockedDirectory`, and tracked written files for full `Remove-FileSecurely` + folder removal in `catch`.
- **Offline Tests Performed & Results:**
  - `T2_WRONG_PASS`: `PASS` (`AUTHENTICATION_FAILED`, `LEFTOVER=False`)
  - `T3_MODIFIED_CIPHERTEXT`: `PASS` (`AUTHENTICATION_FAILED`, `LEFTOVER=False`)
  - `T4_MODIFIED_HEADER`: `PASS` (`AUTHENTICATION_FAILED`)
  - `T5_TRUNCATED`: `PASS` across non-aligned mid truncation (`not AES-CBC 16-byte block aligned`), 16-byte block-aligned truncation (`AUTHENTICATION_FAILED`), and short `< 108` B truncation (`Encrypted file too short or corrupt`)
  - `T6_MISSING_ARTIFACT`: `PASS` (`Encrypted artifact not found`)
  - `T8_FAILED_DECRYPT_CLEANUP`: Simulated valid 1st artifact + mismatched 2nd artifact checksum -> wiped 1st plaintext and removed `$DecryptOutputDir` cleanly (`T8_FAILED_DECRYPT_CLEANUP=True`)
  - `T10_DECRYPT_DIR_ACL_LOCKED`: `True` (`Protected=True`, single rule `HP\nsyam:FullControl`)
  - `T11_MANIFEST_TAMPER` & `T12_SHA256SUMS_TAMPER`: Both rejected pre-decryption cleanly (`PASS`)

### `REV-MED-03` — PostgreSQL Backup Metadata & Documentation Completeness
- **Original Severity:** `MEDIUM`
- **Root Cause:** `backup_manifest.json` omitted `cron.job` and `pg_publication_tables` metadata, and docs did not sufficiently highlight `pg_dumpall --roles-only --no-role-passwords` role-filtering limits and `pg_restore --list` vs full isolated restore drills.
- **Exact Code Remediation:** Updated pre-capture read-only Cloud SQL query in [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) to capture non-PII `cron_jobs` and `realtime_publications` into `backup_manifest.json`, recorded explicit `verification_scope`, and expanded Sections 1 & 5 of [cls05b1_backup_script_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_backup_script_review.md) documenting `pg_dumpall --no-role-passwords`, Supabase-managed role replay caveats, and `pg_restore --list` TOC-only limits.
- **Offline Check Performed & Result:** Verified via AST parse (`AST_PARSE_ERRORS=0`, `5,315` tokens) and inspection of generated `backup_manifest.json` schema.

### `REV-LOW-01` — UTF-8 BOM in PowerShell 5.1 Metadata Files
- **Original Severity:** `LOW`
- **Root Cause:** PowerShell 5.1 `Set-Content -Encoding UTF8` prepends a UTF-8 BOM (`0xEF 0xBB 0xBF`), breaking Linux `sha256sum -c` checks inside Docker containers.
- **Exact Code Remediation:** Standardized `backup_manifest.json` and LF-delimited `SHA256SUMS.txt` file writes on `[System.IO.File]::WriteAllText(..., [System.Text.UTF8Encoding]::new($false))`.
- **Offline Test Performed & Result:**
  - `T13_NO_BOM`: Confirmed `backup_manifest.json` & `SHA256SUMS.txt` have zero UTF-8 BOM (`True/True`), `LF_ONLY=True`, and `docker run ... --entrypoint sha256sum public.ecr.aws/supabase/postgres:17.12.0.002 -c SHA256SUMS.txt` passed with `LINUX_SHA256SUM_EXIT=0` (`syn1.bin.enc: OK; syn2.sql.enc: OK`).

### `REV-BUG-01` (Follow-Up) — Line 674 Empty `$gateOut` / PowerShell 5.1 Argument Splitting
- **Observed Error:** `You cannot call a method on a null-valued expression.` on `$gateMeta = (($gateOut | Select-Object -Last 1).ToString()).Trim() | ConvertFrom-Json`, while Docker exited with code `0` and `$gateOut` was null/empty.
- **Confirmed Root Cause (Verified Locally Without Cloud):** In Windows PowerShell 5.1, passing `-c "$gateSql"` inside `$gateCmd` to `docker.exe` left inner `"` quotes unescaped on the Win32 command line. Argument parsing split `-c` right at the `"` before `SELECT pg_catalog.jsonb_build_object(...)`, so `sh -c` ran `psql ... -At -c SELECT` (passing the rest as ignored positional `sh` arguments). In PostgreSQL, bare `SELECT;` is valid SQL with an empty target list returning **0 columns, 0 rows, empty stdout, and exit code `0`**.
- **Exact Code Remediation:**
  - Replaced inline `-c` SQL/shell strings with ACL-locked `:ro` mounted files (`baseline.sql`, `run_gate.sh`, `run_capture.sh`) invoked with simple quote-free positional arguments (`$DbHost $DbPort $DbUser $DbName`).
  - Added `Invoke-DockerProcess` using `System.Diagnostics.Process` to capture stdout and stderr separately while preserving the exact exit code (zero `2>&1` mixing).
  - Added `Test-CloudBaselineResponse` validating exit code, non-empty stdout (`CLOUD_BASELINE_EMPTY_OUTPUT`), presence of JSON (`CLOUD_BASELINE_MISSING_JSON`), valid JSON (`CLOUD_BASELINE_MALFORMED_JSON`), required fields (`CLOUD_BASELINE_INVALID_STRUCTURE`), and expected `db='postgres'`, PG `17.x`, `migrations_total=44`, `migrations_max='20261226180000'`, and `public_tables=29` (`CLOUD_BASELINE_STATE_MISMATCH`).
  - Added `Format-SanitizedDiagnosticText` redacting `postgres://` URIs, `password=...`, and `pgpass` lines from error diagnostics, while retaining full `finally` cleanup on every failure path.

---

## 2. Offline Synthetic Verification Suite Summary (`19 / 19` PASS)

| # | Required Offline Test | Observed Result |
|---:|---|---|
| 1 | Encryption/decryption round trip (`T1`) | **PASS** (`T1_ROUND_TRIP=True`, `TAG_INCLUDED=True`) |
| 2 | Incorrect passphrase rejection (`T2`) | **PASS** (`AUTHENTICATION_FAILED`, `LEFTOVER=False`) |
| 3 | Modified ciphertext rejection (`T3`) | **PASS** (`AUTHENTICATION_FAILED`, `LEFTOVER=False`) |
| 4 | Modified header rejection (`T4`) | **PASS** (`AUTHENTICATION_FAILED`) |
| 5 | Truncated encrypted file rejection (`T5`) | **PASS** (rejected mid, block-aligned, and `<108` B shapes) |
| 6 | Missing encrypted artifact rejection (`T6`) | **PASS** |
| 7 | Failed encryption cleanup (`T7`) | **PASS** (`T7_FAILED_ENCRYPT_CLEANUP=True`) |
| 8 | Failed decryption cleanup (`T8`) | **PASS** (`T8_FAILED_DECRYPT_CLEANUP=True`) |
| 9 | Temporary plaintext & `pgpass` cleanup (`T9`) | **PASS** (`T9_PGPASS_ESCAPING=True`, `WIPED_OK=True`, `FINAL_TMP_CLEANUP=True`) |
| 10 | NTFS ACL verification (`T10`) | **PASS** (`T10_DECRYPT_DIR_ACL_LOCKED=True`) |
| 11 | Manifest integrity verification (`T11`) | **PASS** (`T11_MANIFEST_TAMPER=PASS`) |
| 12 | SHA-256 verification (`T12`) | **PASS** (`T12_SHA256SUMS_TAMPER=PASS`) |
| 13 | UTF-8 no-BOM + Linux `sha256sum -c` (`T13`) | **PASS** (`NO_BOM=True/True`, `LINUX_SHA256SUM_EXIT=0`) |
| 14 | Baseline empty output (`T14`) | **PASS** (`CLOUD_BASELINE_EMPTY_OUTPUT` thrown cleanly) |
| 15 | Baseline missing JSON (`T15`) | **PASS** (`CLOUD_BASELINE_MISSING_JSON` thrown cleanly) |
| 16 | Baseline malformed JSON (`T16`) | **PASS** (`CLOUD_BASELINE_MALFORMED_JSON` thrown cleanly) |
| 17 | Baseline invalid structure & count mismatch (`T17`) | **PASS** (`T17_STRUCTURE_AND_MISMATCH=True/True`) |
| 18 | Nonzero Docker exit + secret redaction (`T18`) | **PASS** (`T18_NONZERO_AND_REDACTED=True`) |
| 19 | Valid baseline JSON & separated Docker streams (`T19`) | **PASS** (`T19_VALID_BASELINE_AND_STREAMS=True`) |

---

## 3. Remaining Non-Blocking Operational Limitations
1. **Cloud Dump Flow Not Yet Executed Live:** Per strict authorization boundaries, live Cloud `psql`/`pg_dump`/`pg_dumpall` connectivity against `odfnltinkpjwsafvjbon` and interactive operator execution remain to be run by the owner.
2. **Archive Framing vs Full Restore Drill:** `pg_restore --list` confirms custom-format TOC integrity only; full isolated `pg_restore` into `postgres:17.12.0.002` + `Gotrue` + `Storage-API` remains a separate CLS-05B.2 drill.
3. **Host Crypto Constraints & Storage Exclusion:** `LEXENCv1` is used because Windows host lacks `gpg`/`age`/`openssl`; `public.*` Storage objects (`0` on Cloud) are not stored in SQL dumps.
4. **Managed `.NET` `Rfc2898DeriveBytes` Byte Array Lifecycle:** While immutable managed `String` allocation for secrets was eliminated, intermediate CLR GC heap relocation of `byte[]` cannot be strictly pinned outside `Array.Clear` before GC in PowerShell 5.1.

---

## 4. Final Security Verdict

**`APPROVED FOR OPERATOR EXECUTION`**
