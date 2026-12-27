# LocalExchange — CLS-05B.2: Independent Offline Backup Verification

**Verification Date:** 2026-12-27  
**Workspace:** `C:\Projects\LocalExchange` (`main` @ `acb0310109c4c63c6af8692367476bc6fa196119`)  
**Target Backup Directory:** `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227`  
**Prior Baseline Backup Checked:** `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350`  
**Verification Mode:** Strictly **OFFLINE & READ-ONLY** (zero Supabase Cloud connections, zero DB writes/restores, zero plaintext files created, zero existing backups modified)  
**Final Readiness Verdict:** **`READY_FOR_AUTHORIZED_DRILL_CONDITIONAL`** *(Phase 1 integrity & `LEXENCv1` framing verified `PASS`; operator-passphrase decryption, live TOC inspection, and `roles.sql` inspection remain `BLOCKED` inside non-interactive Antigravity session without exposing the passphrase).*  
**Subsequent Reconciliation Note (`CLS-05B.2` Remediation):** Interactive operator `-DecryptOnly` and `pg_restore --list` (`1,907` lines / `1,892` TOC entries, exit `0`) were subsequently completed locally and recorded in [cls05b2_restore_readiness_report.json](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_restore_readiness_report.json). Overall drill readiness remains **`NOT_READY` (`DEFAULT_ACL_ACCEPTANCE_BLOCKED`)** pending authoritative post-`#44` and isolated PG `17.12` captures; the remediated plan is **`READY FOR INDEPENDENT RE-REVIEW`** per [cls05b2_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_defect_remediation_report.md).

---

## 1. Phase 1 — Backup Artifact Inspection & Integrity Verification

### 1.1 Directory Inventory (`C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227`)

| File | Bytes | Attributes | Modified (UTC) | Verified SHA-256 | Check Status |
|---|---:|---|---|---|---:|
| `localexchange_cloud_post_cls04_20261227.dump.enc` | `2,044,060` | `Archive` | `2026-12-27T06:57:26.2732615Z` | `DA7A35074948ACA0772B1EBB96DDCBEB493198FD5D5D6B61EFA3616B8B60BC13` | **PASS** |
| `roles.sql.enc` | `6,268` | `Archive` | `2026-12-27T06:57:35.7424497Z` | `B0D46359DA21B2A335C55557570AF8C02829DEE7528252DB5320F18CC529C981` | **PASS** |
| `backup_manifest.json` | `2,476` | `Archive` | `2026-12-27T06:57:49.2583283Z` | `3DFB0A104939FF58852864BC4283C8836CA6E171F436152D0650BA856A6AB668` | **PASS** |
| `SHA256SUMS.txt` | `195` | `Archive` | `2026-12-27T06:57:35.7794480Z` | `8FA6B0A1FAF9601046E7F47DC731989CE9C531BECEAB8FF7DBB2C969E2F5B066` | **PASS** |

### 1.2 Phase 1 Check Results

| Check | Outcome | Evidence & Command Basis |
|---|---|---|
| Target directory exists (`Test-Path`) | **PASS** | `POST_DIR_EXISTS=True` |
| Expected dump SHA-256 parity | **PASS** | Computed `DA7A3507...B8B60BC13` == expected `DA7A3507...B8B60BC13` == manifest (`DUMP_HASH_MATCH=True`) |
| Expected roles SHA-256 parity | **PASS** | Computed `B0D46359...529C981` == expected `B0D46359...529C981` == manifest (`ROLES_HASH_MATCH=True`) |
| Manifest JSON structure & baseline | **PASS** | `project_ref=odfnltinkpjwsafvjbon`, `database_version=17.12`, `capture_timestamp_utc=2026-12-27T06:57:12Z`, `migration_count=44`, `latest_migration=20261226180000`, `public_tables_count=29`, `cron_jobs=2` (`lex_expire_stale_lifecycle_records`, `lex_cleanup_expired_idempotency_keys`), `realtime_publications=["public.conversations"]`, `decryption_verified=true`, `pg_restore_list_exit_code=0`, `pg_restore_toc_entries=1892` |
| UTF-8 no-BOM & Linux `sha256sum -c` | **PASS** | `HAS_UTF8_BOM=False` on both `backup_manifest.json` & `SHA256SUMS.txt`; Docker `postgres:17.12.0.002 --entrypoint sha256sum -c SHA256SUMS.txt` -> `LINUX_SHA256SUM_EXIT=0` (`OK` on both `.enc` files) |
| Absence of plaintext dumps or credentials | **PASS** | `Get-ChildItem -Force` returned strictly the `4` files above (`0` `.dump`, `0` `.sql`, `0` `.pgpass` / key files) |
| Prior pre-CLS-04 backup preserved untouched | **PASS** | `PRE_DIR_EXISTS=True`; `roles.sql` (`297` B, `25873CEC...`), `schema.sql` (`379,007` B, `09BC94A0...`), `data.sql` (`43,727` B, `261DD1F6...`), `platform_excluded_metadata.json` (`8,940` B, `9AF2E272...`) match byte-for-byte |

---

## 2. Phase 2 — Independent Cryptographic & Archive Verification

### 2.1 Format & Design Review (`PASS`)
- Reviewed [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) and [cls05b1_backup_script_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_backup_script_review.md): confirmed `LEXENCv1` Encrypt-then-MAC (`PBKDF2-HMAC-SHA256` @ `600,000` iter -> 64 key bytes split into independent 32B encryption + 32B MAC keys, `AES-256-CBC` PKCS7 with per-file 32B salt & 16B IV, `HMAC-SHA256` over header+ciphertext checked in constant time before decryption).
- **Non-Decrypt Binary Header & Alignment Check on Actual Artifacts (`PASS`):**
  - `localexchange_cloud_post_cls04_20261227.dump.enc`: `magic=LEXENCv1`, `iters=600000`, `total=2,044,060`, `cipherLen=2,043,968` (`aes_cbc_aligned=True`; `plaintext_bytes=2,043,967` + `1` B PKCS7 pad + `60` B header + `32` B HMAC = `2,044,060` B exact).
  - `roles.sql.enc`: `magic=LEXENCv1`, `iters=600000`, `total=6,268`, `cipherLen=6,176` (`aes_cbc_aligned=True`; `plaintext_bytes=6,173` + `3` B PKCS7 pad + `60` B header + `32` B HMAC = `6,268` B exact).

### 2.2 Interactive Decryption, `pg_restore --list` & `roles.sql` Checks (`BLOCKED` in Non-Interactive Agent Session)

| Check | Outcome | Reason & Recorded Evidence |
|---|---|---|
| Live decryption with operator passphrase (`Read-Host -AsSecureString`) | **BLOCKED** | Antigravity runs without a masked interactive console to the user, and policy forbids requesting or passing the encryption passphrase via chat/arguments/logs. Capture-time script reported `decryption_verified=true` in `backup_manifest.json` (`19/19` offline crypto tests also passed on synthetic data in `task-3133`). |
| Live independent `pg_restore --list` TOC object audit (schemas, `29` tables, `97` SecDef, indexes, constraints) | **BLOCKED** | Depends on decrypted `.dump`. Capture-time script recorded `pg_restore_list_exit_code=0`, `pg_restore_toc_entries=1892` inside `backup_manifest.json`. |
| Live decrypted `roles.sql` non-secret inspection | **BLOCKED** | Depends on decrypted `roles.sql`. `roles.sql` was captured via `pg_dumpall --roles-only --no-role-passwords` (`6,173` bytes plaintext), so passwords are excluded; exact statement replay still requires inspection during an operator-unlocked drill. |
| Temporary plaintext cleanup verification (this verification pass) | **PASS** | Zero decryption performed and zero temporary plaintext/credential files created during CLS-05B.2 inspection. |

### 2.3 Operator Local Command for Independent Phase 2 Sign-Off (Optional Before Drill)
Execute in a local Windows PowerShell terminal (never paste the passphrase into chat):

```powershell
$tmpVerify = Join-Path $env:TEMP ('lex_p2_verify_' + [guid]::NewGuid().ToString('N'))
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Projects\LocalExchange\docs\stage5\cls05b1_capture_post44_backup.ps1" -DecryptOnly -DecryptOutputDir $tmpVerify
docker run --rm -v "${tmpVerify}:/v:ro" --entrypoint pg_restore public.ecr.aws/supabase/postgres:17.12.0.002 --list /v/localexchange_cloud_post_cls04_20261227.dump | Select-String 'TABLE public|FUNCTION public|FUNCTION private|POLICY |EXTENSION ' | Select-Object -First 30
# Inspect non-sensitive role names only (never print sensitive attributes):
Select-String -Path (Join-Path $tmpVerify 'roles.sql') -Pattern '^(CREATE|ALTER) ROLE '
# Clean up securely afterwards:
Get-ChildItem -LiteralPath $tmpVerify -Recurse -File | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force }
Remove-Item -LiteralPath $tmpVerify -Recurse -Force
```

---

## 3. Phase 3 — Recovery Readiness Assessment (Post-CLS-04 `#44` Baseline)

| Dimension | Coverage in Post-`#44` Backup + Runbook | Status / Gaps Identified |
|---|---|---|
| **44/44 Migrations & `29` Public Tables & `97` `SECURITY DEFINER` Functions** | Included inside single-transaction `localexchange_cloud_post_cls04_20261227.dump.enc` (`pg_dump -Fc`, `1,892` TOC entries reported, `44` migrations & `29` tables verified at capture). | **PASS** *(in archive; legacy runbook [stage4_cls04_phase3b_recovery_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase3b_recovery_runbook.md) still cites old `#30`/`26`/`57` counts).* |
| **`pg_cron` Jobs (`2` active)** | `cron.job` table rows are included in `pg_dump -Fc` AND snapshotted in `backup_manifest.json` (`lex_expire_stale_lifecycle_records` `* * * * *`, `lex_cleanup_expired_idempotency_keys` `0 * * * *`). | **PASS WITH NOTE**: Target isolated PG `17.12` container MUST start with `-c cron.database_name=<target_db>` so `pg_cron` items replay without errors. |
| **Supabase Realtime Publication (`public.conversations`)** | Included in `pg_dump -Fc` (`backup_manifest.json` records `["public.conversations"]`). | **PASS WITH NOTE**: Must explicitly assert `public.conversations` IS published and `public.messages` is NOT published after restore (note legacy CLI `schema.sql` runbook stripped `ALTER PUBLICATION`). |
| **Supabase Auth (`auth.*`) & Storage (`storage.*`) Dependencies** | Database rows/DDL included in `-Fc`, **but** target container/project must pre-run `gotrue:v2.199.0` & `storage-api:v1.103.0` (or clean up conflicts carefully on `-Fc` restore). | **IMPORTANT LIMITATION**: OSS `postgres:17.12.0.002` lacks managed `supabase_realtime_admin`, and pre-initializing `storage-api`/`gotrue` BEFORE a full `-Fc` dump that already includes `auth`/`storage` DDL creates duplicate-object collisions unless targeting an empty DB with `CREATE ROLE supabase_realtime_admin WITH NOINHERIT NOLOGIN;` OR restoring `--clean`/selective schemas. Test both paths explicitly in CLS-05B.2/B.3 drill! |
| **`supabase_realtime_admin` Role Requirement** | Known Stage 4.13B Gate 1 requirement: `-Fc` dump references `supabase_realtime_admin` ownership/ACLs. | **MISSING FROM LEGACY RUNBOOK**: Isolated OSS container MUST pre-create `CREATE ROLE supabase_realtime_admin WITH NOINHERIT NOLOGIN;` (and `authenticator`/`anon`/`authenticated`/`service_role` if omitted by `--roles-only` filter). |
| **`pg_default_acl` Cleanup Requirement** | Applies whenever restoring **CLI split `schema.sql`** (`pre_cls04`); NOT normally injected by `-Fc` unless initdb default privileges remain on fresh OSS container. | **MUST CHECK POST-RESTORE**: Verify `public.messages` & `public.user_reports` `relacl` grants (`q4_privs`) immediately after any restore. |
| **`roles.sql` (`pg_dumpall --roles-only --no-role-passwords`) Replay Caveat** | Captures global roles without passwords (`6,173` B), **including Supabase internal managed roles** (`supabase_admin`, etc.). | **MUST FILTER FOR OSS DRILL**: Replaying raw `roles.sql` on OSS `postgres:17.12` will warn/error on `supabase_admin` / existing `postgres` role attributes unless filtered to safe non-superuser platform roles or executed with non-fatal error handling BEFORE `pg_restore`. |
| **External Configuration & Non-PostgreSQL Dependencies** | **NOT IN POSTGRES BACKUPS:** Cloud PITR (currently `false`), Auth Dashboard settings (Twilio/TRAI DLT SMS Hook, `test_otp` cleanup, TOTP MFA, HTTPS `site_url`), `3` Edge Functions + secrets, GitHub Actions secrets, Vault secrets (`0`), Storage binary objects (`0`), `env.*.local.json`, restricted `MAPS_API_KEY`, Android upload keystore (`localexchange-upload.jks`). | **RECOVERABLE FROM GIT / SECRETS VAULT ONLY**: Must be tracked and restored per [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md). |

---

## 4. Docker Drill Environment Availability (Verified Locally)

All four Supabase container images required for a future isolated PostgreSQL 17.12 restore drill are already cached on disk:
- `public.ecr.aws/supabase/postgres:17.12.0.002` (`1.57 GB`)
- `public.ecr.aws/supabase/gotrue:v2.199.0` (`97.3 MB`)
- `public.ecr.aws/supabase/storage-api:v1.103.0` (`1.48 GB`)
- `public.ecr.aws/supabase/postgrest:v16.6` (`41.1 MB`)

See [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) for the exact authorized drill runbook (not executed here).
