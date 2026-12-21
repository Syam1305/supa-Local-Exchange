# LocalExchange — Stage 4.8: Pre-Deployment & Release Readiness Checklist

**Project:** LocalExchange  
**Target Supabase Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · Staging (`APP_ENV=staging`))  
**Target PostgreSQL Version:** `17.12` (`server_version_num = 170012`)  
**Scope:** Strictly read-only preparation and gate verification prior to explicit human deployment approval. Zero Cloud writes, zero `supabase db push`, zero role/user changes performed.  

---

## 1. Backup Readiness Verification

| Gate ID | Requirement | Verified Evidence | Status |
| :--- | :--- | :--- | :---: |
| **BK-01** | Latest backup archive exists in external backup directory | `C:\LocalExchangeBackups\localexchange_cloud_pre_stage4_5_20261218_160752.dump` (stored outside Git repo) | **PASS** |
| **BK-02** | Exact file size confirmed | `1,406,567` bytes | **PASS** |
| **BK-03** | Exact SHA-256 checksum confirmed | `3CB1D19C343887A2EB2BC893E08B3A42DC2D7AF19479DFF679E4E9AC9EA2CF57` | **PASS** |
| **BK-04** | PG 17 archive TOC readability (`pg_restore --list`) | `public.ecr.aws/supabase/postgres:17.12.0.002` `pg_restore --list` exited `0` (`1,729` lines / `1,714` TOC entries) | **PASS** |
| **BK-05** | Clean full isolated PostgreSQL 17.12 restore evidence (Stage 4.7) | Restored cleanly into `stage47_restore_db` after creating `NOINHERIT NOLOGIN supabase_realtime_admin`, without `--no-owner` or `--no-acl`: `PG_RESTORE_EXIT=0`, `0` errors, `0` warnings; `13/13` baseline suites passed (`2` expected M1 failures on 24-migration snapshot) | **PASS** |
| **BK-06** | Backup currency against live Cloud baseline | Live Cloud matches snapshot (`24` applied migrations, `25` public tables, `platform_users=4`, `mods=0`, `disputes=0`). Verify no new staging writes occurred right before maintenance window, or capture a fresh timestamped dump if any test activity occurs prior to approval | **PASS (Recheck at Window Start)** |
| **BK-07** | Recovery procedure & platform scope documented | PostgreSQL `.dump` restores DB schemas/data cleanly; Storage binaries, Edge Functions/secrets, Auth SMS/OAuth credentials, Realtime cluster runtime config, and Dashboard settings require Supabase Dashboard PITR / Managed Backups | **PASS** |

---

## 2. Environment & Migration Integrity Verification

| Gate ID | Requirement | Verified Evidence | Status |
| :--- | :--- | :--- | :---: |
| **ENV-01** | Target staging client configuration confirmed | `env.cloud.local.json`: `APP_ENV=staging`, `SUPABASE_URL=https://odfnltinkpjwsafvjbon.supabase.co` | **PASS** |
| **ENV-02** | Linked Supabase CLI target project verified | `supabase/.temp/project-ref` = `odfnltinkpjwsafvjbon`; `migration list --linked` targets `odfnltinkpjwsafvjbon` | **PASS** |
| **ENV-03** | Cloud PostgreSQL server version verified | `PostgreSQL 17.12 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`server_version_num = 170012`) | **PASS** |
| **ENV-04** | Exact `24` applied migrations & `0` Cloud-only migrations | `202611270001` through `20261210160000` applied (`24`), `0` unexpected Cloud-only migrations | **PASS** |
| **ENV-05** | Exact `6` pending migrations & Stage 4.3 SHA-256 parity | `M1` (`64117266B4B08939477A2E471AA3D172F3B2AFFEE1FD426990BF439AB86FD7DD`), `M2` (`667E1F3F7DE952F09B442E896D51124140D83BB81CB36551E47569ABF6AA2CDB`), `M6-A` (`F09844B4133B3DF1521BFD73CDC3EBAD006F9AA3E4131270B4E291879C63D537`), `M6-B` (`C922B69DFF98DBD7C5EEADAA555CD2A182937E942F20EF0CFDB47FF677A6CFB0`), `M6-C` (`AF91A6B2703296BE299C20A7FFA1AC93871F71AFC4D45D1C531BFBC738DF842A`), `F-CLD-03 Option A` (`FE51B036DF2ABE482282A9BA9030D72A5187842777923223F4A20479FABACD14`) — all `6/6` match byte-for-byte | **PASS** |
| **ENV-06** | Strict sequential deployment order in ONE window | `M1 -> M2 -> M6-A -> M6-B -> M6-C -> F-CLD-03 Option A` locked in chronological timestamp order (`20261211120000`–`20261218000000`); `M1` must never ship without `M6-A` | **PASS** |
| **ENV-07** | Public schema baseline & RLS parity pre-push | `25` `public` tables, `25/25` RLS enabled (`relrowsecurity = true`) | **PASS** |
| **ENV-08** | Zero Cloud moderator/admin accounts pre-deployment | `SELECT count(*) FROM public.platform_users WHERE role IN ('moderator','admin')` = `0` (`platform_users = 4`, `auth.users = 6`, `disputes = 0`) | **PASS** |
| **ENV-09** | Workspace config (`supabase/config.toml`) & Git preserved | `supabase/config.toml` SHA-256 unchanged (`5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E`); `git --no-pager diff --check` exit `0` | **PASS** |

---

## 3. Security & Pre-Authorization Gates

| Gate ID | Requirement | Verification / Action Timing | Status |
| :--- | :--- | :--- | :---: |
| **SEC-01** | No moderator/admin account provisioned before all `6` migrations are deployed and verified | Verified `0` Cloud moderators now; `docs/stage4/moderator_provisioning_and_revocation_runbook.md` prohibits promotion until post-deployment verification succeeds | **PASS (Enforced)** |
| **SEC-02** | `supabase_realtime_admin` placeholder NOT created on Cloud | Created only in Stage 4.7 disposable local PG 17 restore container; Cloud manages its own Realtime role | **PASS (Verified)** |
| **SEC-03** | AAL2 (`_current_jwt_aal() = 'aal2'`) and assignment-scoped RLS/RPC controls scheduled for live post-deploy testing | Mapped into Post-Deployment Verification Steps 8–13 (`AAL1` denial, TOTP `AAL2` access, unclaimed `resolve_exchange_dispute` `42501` denial, self-exclusion, `F-CLD-03` probe denial) | **PENDING POST-DEPLOY** |
| **SEC-04** | **F-CLD-04 (Informational):** Auth leaked-password protection (`auth_leaked_password_protection`) | Currently disabled on Cloud Auth (flagged `WARN` by `supabase db advisors` in Stage 4 audit). Low practical impact today because LocalExchange uses Phone OTP exclusively without email/password user sign-in; track as a separate Supabase Dashboard Auth hardening toggle if password auth is ever enabled | **DOCUMENTED (INFO)** |
| **SEC-05** | **Documentation hygiene notes (Zero SQL Impact):** `stage4_3_security_migration_finalization_report.md` is `0` bytes on disk, and `20261218000000_stage_4_2_f_cld_03_option_a.sql` retains its `REVIEW DRAFT ONLY` top comment | Verified by direct file read; SHA-256 of `20261218000000` matches Stage 4.3 digest `FE51B036...` byte-for-byte (`psql`/Postgres ignores `--` comments). Do not edit migration SQL before deployment unless checksum re-verification and re-approval are performed | **DOCUMENTED** |

---

## 4. Explicit Pre-Execution Go / No-Go Sign-Off Block

All technical prerequisites for controlled staging deployment are **verified locally and read-only against Cloud**:

- [x] Verified pre-deployment PG 17 `.dump` backup (`1,406,567` bytes) + clean full Stage 4.7 restore (`exit 0`, `0` errors)
- [x] Verified Cloud target (`odfnltinkpjwsafvjbon`, PG `17.12`, `24` applied, `6` pending, `0` moderators)
- [x] Verified all `6` migration SHA-256 checksums and dependency order (`M1 -> M2 -> M6-A -> M6-B -> M6-C -> F-CLD-03 Option A`)
- [ ] **Explicit Human Deployment Authorization Granted** *(Blocking Gate — Stop Here Until Approved)*
- [ ] **Dry-Run Push (`supabase db push --remote --skip-vault --dry-run`) Verified Immediately Prior to Execution**
- [ ] **Post-Deploy Read-Only Checks + Two-User Cloud Isolation + Authorized TOTP/AAL2 Runtime Verification**
