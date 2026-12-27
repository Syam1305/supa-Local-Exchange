# LocalExchange — CLS-05B.1: Interactive Backup Script Review & Execution Guide

**Date:** 2026-12-27 (Updated post-security remediation)  
**Workspace:** `C:\Projects\LocalExchange`  
**Proposed Script:** [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1)  
**Security Remediation Report:** [cls05b1_security_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_security_remediation_report.md)  
**Target Output Directory (Created Only Upon Interactive Execution):** `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227`  
**Execution Status:** **NOT EXECUTED** (saved separately for owner review; existing backups & Cloud untouched)

---

## 1. Pre-Implementation Review of Existing Scripts & Procedures

### Inspected Reference Scripts
- [create_stage413b_gate1_backup.ps1](file:///C:/LocalExchangeBackups/create_stage413b_gate1_backup.ps1) (`157` lines)
- [create_stage4_5_backup.ps1](file:///C:/LocalExchangeBackups/create_stage4_5_backup.ps1) (`187` lines)
- [stage4_cls04_phase3b_recovery_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase3b_recovery_runbook.md)

### Reusable Safe Components Retained
1. **Masked interactive password entry (`Read-Host -AsSecureString`)** + `ZeroFreeBSTR` memory clearing + `pgpass` escaping (`\` and `:`).
2. **Current-user-only NTFS ACLs (`SetAccessRuleProtection($true, $false)`)** applied to temporary directories and `pgpass.conf` BEFORE writing the secret, paired with container-side `chmod 0600 /tmp/.pgpass` + `rm -f` / `trap EXIT` cleanup.
3. **Docker `public.ecr.aws/supabase/postgres:17.12.0.002`** invocation with `PGSSLMODE=require`, non-zero size check, `pg_restore --list` validation, and `finally` overwrite/cleanup.

### Technical Limitations Discovered & Documented
1. **Windows PowerShell `5.1.26100.10248` Desktop (`.NET Framework 4.8`):** `pwsh` (PowerShell 7+) is **not installed**, and `.NET Framework 4.8` does **not** include `System.Security.Cryptography.AesGcm` (.NET Core / .NET 5+ only).
2. **Absent External Crypto CLIs:** `gpg`, `age`, and `openssl` are `NOT_FOUND` on Windows PATH, `postgres:17.12.0.002` contains `pg_dump` `17.12` and `pg_dumpall` `17.12` without `openssl`/`age`/`gpg`, and Python `3.11.9` lacks `cryptography`. Native `.NET 4.8` Encrypt-then-MAC (`PBKDF2-HMAC-SHA256` @ `600,000` iter + `AES-256-CBC` + `HMAC-SHA256` with `CryptoStream(..., leaveOpen: true)`) achieves zero external install dependencies.
3. **Limitations of `pg_dumpall --roles-only --no-role-passwords` & Supabase-Managed Roles:**
   - `--no-role-passwords` avoids `pg_authid` superuser permission blocks on Supabase Cloud, so **role passwords are NOT captured** (by design; target managed roles retain platform credentials).
   - Output still includes cluster-wide Supabase-managed roles (`supabase_admin`, `authenticator`, `anon`, `authenticated`, `service_role`, etc.). When replaying onto a clean OSS `postgres:17.12` Docker target or a pre-initialized replacement Supabase project, raw `CREATE ROLE` / superuser attribute statements may error unless filtered or applied selectively, and isolated OSS `pg_restore` still requires pre-creating `CREATE ROLE supabase_realtime_admin WITH NOINHERIT NOLOGIN;`.
4. **`pg_restore --list` Verification Boundary:** `pg_restore --list` proves custom-archive header validity and Table of Contents (TOC) readability only — **it does NOT decompress every data block or prove full isolated database restoration**. Full recoverability still requires a separate isolated PG `17.12` + `GoTrue v2.199.0` + `Storage-API v1.103.0` + `phase4b_post_deployment_validation.sql` drill.
5. **Storage Exclusion:** Platform Storage objects (`0` buckets/objects currently on Cloud) live outside PostgreSQL dumps.

---

## 2. Security Review Summary (Post-Remediation)

| Security Control | Implementation in Remediated Script |
|---|---|
| **Zero Secret Transmission / Logging** | DB password and encryption passphrase are collected solely via interactive `Read-Host -AsSecureString`; never passed as CLI args, env vars, or written to console/manifest/reports. |
| **Reduced Managed String Exposure (`REV-MED-01`)** | Extracts BSTR UTF-16 code units via `Marshal.ReadInt16` directly into mutable `char[]` -> `byte[]` and streams `pgpass.conf` bytes directly (`\` / `:` escaped on bytes) without allocating immutable managed `String` objects; disposes all `SecureString`s and clears byte arrays in `finally`. |
| **Pre-Storage Encryption (`REV-CRIT-01`, `REV-HIGH-01`)** | Plaintext `.dump` and `roles.sql` stay solely inside an ACL-locked `%TEMP%\lex_cls05b1_<guid>` workspace. `Invoke-AuthenticatedEncrypt` validates/opens plaintext before `CreateNew`, uses `CryptoStream(..., $leaveOpen = $true)` so `$outFs.Flush()`/`Dispose()` completes cleanly before appending the 32-byte `HMAC-SHA256` tag, and wipes any partial `.enc` in `catch`. |
| **Authenticated Decryption (`LEXENCv1` / `REV-MED-02`)** | Reads exact header counts (`Read-ExactBytes`), asserts 16-byte AES-CBC block alignment, verifies `HMAC-SHA256` across full header + ciphertext in constant time **before** AES decryption, validates `backup_manifest.json` + `SHA256SUMS.txt`, ACL-locks `-DecryptOutputDir`, and wipes partial decrypted files on failure. |
| **Cloud Metadata, Mounted Scripts & No-BOM Outputs (`REV-MED-03`, `REV-LOW-01`, Baseline Quote Fix)** | Executes SQL (`baseline.sql`) and shell wrappers (`run_gate.sh`, `run_capture.sh`) via ACL-locked `:ro` mounts (eliminating PowerShell 5.1 Win32 quote-splitting), captures stdout/stderr separately via `System.Diagnostics.Process` (`Invoke-DockerProcess`), enforces strict JSON structure & baseline value gates (`Test-CloudBaselineResponse`, redacting URIs/passwords via `Format-SanitizedDiagnosticText`), records `cron_jobs` & `realtime_publications`, and writes BOM-free UTF-8 metadata (`UTF8Encoding($false)`). |

---

## 3. Dependency Requirements

1. **Windows PowerShell `5.1+`** (`.NET Framework 4.7.2+` / `4.8` verified: `5.1.26100.10248`).
2. **Docker Desktop Running** (`29.9.3`) with `public.ecr.aws/supabase/postgres:17.12.0.002`.
3. **Interactive Windows Console** (masked `Read-Host -AsSecureString` entry of Cloud Postgres password + `>= 16`-char passphrase).
4. **`>= 1.0 GB` Free Disk Space** on `C:` (`6.67 GB` verified available).

---

## 4. Exact Operator Execution Instructions (When Approved)

**Do NOT run inside Antigravity chat.** Open a local Windows PowerShell terminal and execute:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Projects\LocalExchange\docs\stage5\cls05b1_capture_post44_backup.ps1"
```

When prompted interactively:
1. Enter the Cloud Postgres password for `postgres.odfnltinkpjwsafvjbon`.
2. Enter and confirm a strong `>= 16`-character backup encryption passphrase and save it in your offline password manager / vault.

Expected output inside `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227\`:
- `localexchange_cloud_post_cls04_20261227.dump.enc`
- `roles.sql.enc`
- `backup_manifest.json` (UTF-8 without BOM, includes `cron_jobs` & `realtime_publications`)
- `SHA256SUMS.txt` (UTF-8 without BOM, Linux `sha256sum -c` compatible)

---

## 5. Verification Procedure

1. **Pre-Execution Offline Verification:** Confirmed via pure-ASCII AST parse (`AST_PARSE_ERRORS=0`, `43,828` bytes, `1,001` lines, full 64-char SHA-256 `9D60036B1260FD9D376A9457861BBFC496E2F9EFAF581C849EAEECF225536FE` after `CLS-05B.2` `AUD-MED-01`/`AUD-MED-02`/`AUD-LOW-02` hardening; see [cls05b2_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_defect_remediation_report.md) and original `CLS-05B.1` synthetic checks in [cls05b1_security_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_security_remediation_report.md)).
2. **Built-In Execution Verification:** Checks `44` migrations (`20261226180000`), runs `Invoke-VerifyManifestAndDecryptDirectory` against `backup_manifest.json` and `SHA256SUMS.txt`, and executes `pg_restore --list` on decrypted `.dump` before deleting temporary plaintext.
3. **Manual Offline `-DecryptOnly` Verification:**
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Projects\LocalExchange\docs\stage5\cls05b1_capture_post44_backup.ps1" -DecryptOnly -DecryptOutputDir "C:\LocalExchangeBackups\_verify_tmp"
   ```
   Verify wrong passphrase rejects with `AUTHENTICATION_FAILED`, correct passphrase restores & validates both files into ACL-locked `_verify_tmp`, then securely remove `_verify_tmp` when done.
