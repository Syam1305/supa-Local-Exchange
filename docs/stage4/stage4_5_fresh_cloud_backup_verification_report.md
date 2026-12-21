# LocalExchange — Stage 4.5: Fresh Supabase Cloud Backup & Verification Report

**Stage:** 4.5 (Fresh Supabase Cloud Backup & Verification — Backup-Only Closure)  
**Workspace:** `C:\Projects\LocalExchange`  
**Verified Cloud Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project`)  
**Date:** 2026-12-18  
**Final Verdict:** **BACKUP VERIFIED**

> **Verification Scope Distinction (Important):**
> 1. **Backup Archive Validation:** **VERIFIED** (`pg_dump -Fc` exit `0`, non-zero `1,406,567` bytes, SHA-256 verified, PostgreSQL 17.12 `pg_restore --list` exit `0`, `1,714` TOC entries readable).
> 2. **Rotated Database Password Authentication:** **VERIFIED** (the Supabase database password was rotated/reset by the user and authenticated cleanly via masked `Read-Host -AsSecureString` + restrictive temporary `PGPASSFILE` during the manual execution of `C:\LocalExchangeBackups\create_stage4_5_backup.ps1`).
> 3. **Full Database Restore Testing (`pg_restore` into an isolated PG 17 instance):** **NOT YET PERFORMED** — archive structure/TOC readability is verified, whereas live `pg_restore` execution into a target DB has not been tested.

---

## 1. Phase 1 — Preflight Results (Verified Read-Only)

| Check Item | Observed Evidence | Status |
| :--- | :--- | :---: |
| Linked Supabase Project | `odfnltinkpjwsafvjbon` (`praasad1305's Project`) | **PASS** |
| Cloud PostgreSQL Version | `PostgreSQL 17.12 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`server_version_num = 170012`) | **PASS** |
| Staging App Target | `env.cloud.local.json`: `APP_ENV=staging`, host `odfnltinkpjwsafvjbon.supabase.co` | **PASS** |
| Cloud Migration Baseline | `24` remote migrations (`202611270001`–`20261210160000`, `0` unexpected Cloud-only migrations) | **PASS** |
| Pending Migrations | Exactly `6` pending local migrations (`M1`, `M2`, `M6-A`, `M6-B`, `M6-C`, `F-CLD-03 Option A`) | **PASS** |
| Users & Moderators on Cloud | `users = 4`, `mods = 0` (`moderator`/`admin` count = `0`) | **PASS** |
| Backup Destination | `C:\LocalExchangeBackups` (outside Git repository) | **PASS** |

---

## 2. Latest Verified Pre-Stage-4.5 Cloud Backup Artifact

Created manually by the operator using `C:\LocalExchangeBackups\create_stage4_5_backup.ps1` with interactive masked password entry (`Read-Host -AsSecureString`), temporary restrictive `PGPASSFILE`, and `PGSSLMODE=require`, and independently re-verified by Stage 4.5 audit checks:

| Property | Independently Verified Value |
| :--- | :--- |
| **Backup File Path** | `C:\LocalExchangeBackups\localexchange_cloud_pre_stage4_5_20261218_160752.dump` |
| **File Size** | `1,406,567` bytes |
| **Timestamp (UTC Write / Dump Header)** | `2026-12-18 16:09:52 UTC` (archive header created at `2026-12-18 16:08:10 UTC`) |
| **SHA-256 Checksum** | `3CB1D19C343887A2EB2BC893E08B3A42DC2D7AF19479DFF679E4E9AC9EA2CF57` |
| **PostgreSQL Client Image** | `public.ecr.aws/supabase/postgres:17.12.0.002` (`pg_dump` `17.12`, archive format `CUSTOM` `1.16-0`, `gzip`) |
| **Cloud Target Project** | `odfnltinkpjwsafvjbon` |
| **`pg_restore --list` Exit Code** | `0` (`PG_RESTORE_LIST_EXIT=0`, `1,729` total lines) |
| **Archive TOC Entry Count** | `1,714` non-comment TOC entries (archive header summary: `1,721`) |
| **Rotated Password Auth Status** | **Authenticated successfully** via rotated Supabase database password (`pg_dump -Fc` exited `0`) |
| **Temp Credential Cleanup** | `LEFTOVER_TEMP_PGPASS_COUNT=0` in `%TEMP%` (`finally` scrub + removal verified) |
| **Full Restore Test Status** | **NOT YET PERFORMED** (readability verified via `--list`; restore execution not yet tested) |

---

## 3. Historical Backup Inventory (`C:\LocalExchangeBackups\`, All Preserved Untouched)

No prior or intermediate backup was overwritten or deleted:

| Filename | Size (Bytes) | UTC Last Write | Role / Context |
| :--- | :---: | :--- | :--- |
| `config.toml.pre_stage4_45_m6_d_20261216_180947.bak` | `952` | `2026-12-04 11:25:06 UTC` | Historical config backup |
| `localexchange_cloud_pre_stage4_20261207_153331.dump` | `0` | `2026-12-07 10:03:32 UTC` | Historical 0-byte initial probe |
| `localexchange_cloud_pre_stage4_20261207_153441.dump` | `387,174` | `2026-12-07 10:05:13 UTC` | Pre-Stage-4 baseline dump |
| `localexchange_pre_stage4_35_20261209_115802.dump` | `1,038,408` | `2026-12-09 06:31:00 UTC` | Pre-Stage-4.35 local dump |
| `localexchange_cloud_pre_stage4_44_20261211_072755.dump` | `764,577` | `2026-12-11 07:31:43 UTC` | Pre-Stage-4.44 Cloud dump (`20` migrations) |
| `localexchange_cloud_pre_stage4_5_20261218_155053.dump` | `1,406,209` | `2026-12-18 15:52:59 UTC` | Earlier manual Stage 4.5 dump |
| `localexchange_cloud_pre_stage4_5_20261218_155334.dump` | `1,406,250` | `2026-12-18 15:55:37 UTC` | Earlier manual Stage 4.5 dump |
| `localexchange_cloud_pre_stage4_5_20261218_160400.dump` | `1,406,487` | `2026-12-18 16:06:19 UTC` | Earlier manual Stage 4.5 dump |
| `localexchange_cloud_pre_stage4_5_20261218_160752.dump` | `1,406,567` | `2026-12-18 16:09:52 UTC` | **Latest verified pre-Stage-4.5 Cloud backup** |

---

## 4. Phase 5 — Preservation Audit

- **Cloud Migrations & Schema:** No migrations pushed (`mig_cnt = 24`); zero SQL writes or manual schema edits performed.
- **Cloud Auth, RLS, Users, Roles, MFA & Twilio:** Zero modifications (`users = 4`, `mods = 0`).
- **Backups:** All historical backups and the backup script (`create_stage4_5_backup.ps1`, `7,477` bytes) preserved untouched.
- **Protected Config & Git:** `supabase/config.toml` SHA-256 unchanged (`5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E`); zero commits, pushes, resets, or secret disclosures; `git --no-pager diff --check` exited `0`.
