# LocalExchange — CLS-04 Phase 4D: Final Production Preflight Report

**Audit Timestamp (Local / UTC):** `2026-12-26T19:51:24+05:30` / `2026-12-26T14:21:24Z`  
**Workspace:** `C:\Projects\LocalExchange`  
**Environment:** Windows host, Supabase CLI `v3.6.0`, Target PostgreSQL `17.12` (`17.12.0.002`)  
**Supabase Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · `ap-south-1` · `production`)  
**Final Verdict:** **`A. READY FOR EXPLICIT OWNER DEPLOYMENT AUTHORIZATION.`**

---

## 1. Git & Workspace State

Inspected read-only (zero staging, commits, resets, or file edits to tracked code/migrations):

| Check | Observed Value | Status |
|---|---|---|
| Current branch | `main` | **MATCH** |
| Local `HEAD` | `e4427f2e623907dcfd273b2d90879f8139680d5c` | **MATCH** |
| `origin/main` (cached ref) | `e4427f2e623907dcfd273b2d90879f8139680d5c` (`HEAD == origin/main`) | **MATCH** |
| Tracked modified / staged / deleted | `0` modified / `0` staged / `0` deleted | **CLEAN** |
| `git diff --check` | Exit `0` (clean) | **PASS** |
| Untracked files | `23` expected CLS-04 files: `22` reports/matrices/SQL/checklists in `docs/stage4/stage4_cls04_*` + corrective migration `supabase/migrations/20261226132352_phase4_4_provision_user_phone_verification_hardening.sql` | **EXPECTED** |
| Pending migrations (`#31`–`#44`) | All `14` present in `supabase/migrations/`, sorted `20261220150000` – `20261226180000` | **PASS** |

---

## 2. Live Supabase Cloud State (Read-Only Inspection)

Inspected strictly read-only via `supabase projects list`, `supabase migration list --linked`, `supabase functions list`, `supabase backups list`, `supabase inspect db blocking --remote`, `supabase config diff`, and a single read-only `SELECT jsonb_build_object(...)` query via `supabase db query --remote --read-only`:

| Check | Observed Cloud State | Status |
|---|---|---|
| Project identity (`supabase/.temp/project-ref` + Cloud) | `odfnltinkpjwsafvjbon` (`praasad1305's Project`, `ap-south-1`, `production`) | **MATCH** |
| Project status | `ACTIVE_HEALTHY` (`linked: true`) | **PASS** |
| Live PostgreSQL engine & `version()` | `PostgreSQL 17.12 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`17.12.0.002`) | **MATCH** |
| Applied migration baseline | `30` applied (`mig_distinct = 30`, `mig_max = 20261218000000`) | **MATCH** |
| Pending migrations | Exact `14` pending (`20261220150000` – `20261226180000`, incl. `20261226132352`) | **MATCH** |
| Remote / local migration drift | `0` remote-only migrations (`migration list --linked` exit `0`) | **NONE** |
| Deployed Edge Functions | `0` (`functions: []`) — expected pre-Step-6 state | **EXPECTED** |
| Blocking database locks | `0` blocking queries (`inspect db blocking --remote` -> `rows: []`, exit `0`) | **PASS** |
| `public` tables / RLS coverage | `26` tables / `26` RLS enabled | **MATCH** |
| Live aggregate counts (zero PII) | `auth.users=6`, `phone_confirmed_at IS NOT NULL=4`, `platform_users=4`, `verified verification_records=4`, `phone_verified user_profiles=4` | **MATCH** |
| `vault.secrets` count | `0` | **CONFIRMED** |
| Active `pg_cron` jobs (`cron.job`) | `2` active: `lex_expire_stale_lifecycle_records` (`* * * * *`), `lex_cleanup_expired_idempotency_keys` (`0 * * * *`) | **MATCH** |
| Cloud PITR / Managed Backups (`backups list`) | `walg_enabled: true`, **`pitr_enabled: false`**, `backups: []` | **CONFIRMED DISABLED** |
| Cloud Auth configuration (`config diff`) | Matches `supabase/config.toml` for `auth.sms.enable_confirmations = true`, `auth.mfa.totp.enroll_enabled = true`, and `auth.mfa.totp.verify_enabled = true`; remote enforces `auth.email.enable_confirmations = true`. *(Notes: remote holds two non-local test-OTP overrides and `auth_leaked_password_protection` dashboard `WARN` remains from Phase 4A — Class B pre-Flutter cleanup.)* | **VERIFIED** |

---

## 3. Migration File & Manifest Verification (`44 / 44`)

Full SHA-256 and byte-size recomputation across all `44` `.sql` files in `supabase/migrations/` matched [stage4_cls04_phase4b_migration_execution_manifest.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_migration_execution_manifest.json) with **`TOTAL_MIGS=44|MISMATCHES=0`**. Pending sequence (`#31`–`#44`):

| CLI Pos | Version | File | Bytes | SHA-256 | Manifest Match |
|---:|---|---|---:|---|---|
| 31 | `20261220150000` | `20261220150000_day3_conversations_and_chat_rpcs.sql` | 52,982 | `A52AC841C1F5EE0AC4119D14E3CC7853CDA5352632E867D9C830229BA6B5F47F` | Exact |
| 32 | `20261221120000` | `20261221120000_day3_messages_security_remediation.sql` | 17,545 | `C7F1C8C47A10B655E018310C2C86122E6C5CC53881D0547463A5109BB503E657` | Exact |
| 33 | `20261222120000` | `20261222120000_day6_7_trust_block_report_foundation.sql` | 37,366 | `C067794B70736EB7FCD26C6E585D79024A3242E4EA477CF4FF266CB626467D45` | Exact |
| 34 | `20261222180000` | `20261222180000_day6_7_sec_db_01_trust_permission_hardening.sql` | 6,841 | `9B26BB6FD7E2D2023C91202CEC85FE1D3D16E77E9A1D8EC51F58589695C4373D` | Exact |
| 35 | `20261222200000` | `20261222200000_day6_7_sec_db_02_enumeration_remediation.sql` | 17,363 | `FDFA15644B614B05A9A844A67AF7E70CD49AF90EBDF33A2B1FBB464A1C9BED97` | Exact |
| 36 | `20261224120000` | `20261224120000_phase4_1_moderator_onboarding_hardening.sql` | 22,138 | `1D89691CDFF561DDA8FBA706AD2667247F1CBFA47A8126729529C301D171F81A` | Exact |
| 37 | `20261224140000` | `20261224140000_phase4_2_account_deletion_anonymization.sql` | 46,629 | `418E8DC5B3C390A73B713355CD9B9247F6C1325130357F197726C69A940A0791` | Exact |
| 38 | `20261224180000` | `20261224180000_phase4_2_security_remediation.sql` | 32,994 | `42E5BBC8DCF5127499FD75E37497404B1B4CC35668171D39DEF6436AF8978A14` | Exact |
| 39 | `20261225120000` | `20261225120000_phase4_2_def03_def04_remediation.sql` | 43,930 | `9885E22F7A96CB8BE330A483F3B7CCC200998958632712D9DC14EA6AC62E29CD` | Exact |
| 40 | `20261226120000` | `20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql` | 62,929 | `5981C8BA4305F0FE1D90681659ABF17E0DCEAFA279C75F73C11C9505E3A7DEBA` | Exact |
| 41 | `20261226132352` | `20261226132352_phase4_4_provision_user_phone_verification_hardening.sql` | 8,413 | `9DFAD4EF35F23CA54F704260A2DE4BB221EDD5FEDC161717F957573FBC7ACAE4` | Exact |
| 42 | `20261226140000` | `20261226140000_phase4_3_migration40_security_remediation.sql` | 42,532 | `EBCC146F5A6BBEDC2443DD3487EBFA1DC495206546F49E98A90671CCCEF528B2` | Exact |
| 43 | `20261226160000` | `20261226160000_phase4_3_r02_messages_allocation_alignment.sql` | 15,388 | `90AB84F23CC8D3ECAB39052922BA8713E860FC3E0258FBE84713EB5F3B15B8AD` | Exact |
| 44 | `20261226180000` | `20261226180000_phase4_3_cls02_utc_serialization.sql` | 4,863 | `3B364B44037E9FD6EC06891F1B6452E5DD1D31B845AA503BC4EB1547840B73CD` | Exact |

---

## 4. Corrected Post-Deployment Validation SQL Verification

Inspected [stage4_cls04_phase4b_post_deployment_validation.sql](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_post_deployment_validation.sql) without executing it against Cloud:

- **Size & SHA-256:** `12,051` bytes, `CD108B40AA71B224A42E33C985CE280B1A0C5E4249BE748A7E25CF19FA99A80D`
- **Parity with Phase 4C test evidence:** File UTC modification timestamp `2026-12-26 14:10:28 UTC` precedes [stage4_cls04_phase4c_validation_test_results.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4c_validation_test_results.json) (`2026-12-26 14:11:30 UTC`) — zero edits after passing Phase 4C verification.
- **Confirmed content checks:**
  - Read-only `SELECT` assertions only (`readonly_ok=True`).
  - Query #7 uses `basic_verification_status` (`has_basic_ver=True`, `has_ver_tier=False`).
  - Query #11 validates all `14` verified RPC signatures via `to_regprocedure(...)` and explicit role grant expectations.
  - Query #3 audits all `SECURITY DEFINER` functions across both `public` and `private` schemas (`covers_priv_pub=True`).

---

## 5. Pre-Deployment Backup Verification

All four artifacts in `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350` are readable and match Phase 3B / Phase 4B SHA-256 checksums identically:

| File | Bytes | SHA-256 | Status |
|---|---:|---|---|
| `roles.sql` | 297 | `25873CEC56A2CC6514E204F420231777F85C03DA818CAA7090CDCDFA89776ECD` | **MATCH** |
| `schema.sql` | 379,007 | `09BC94A060F16324AEDF4A3DA4C4B1A299A43B242F1C2DC3D2D73C83CB1EB6E3` | **MATCH** |
| `data.sql` | 43,727 | `261DD1F648E1DD4EDC6295E80D375AFC8907060353EB4904527F2D14C7C1A4A7` | **MATCH** |
| `platform_excluded_metadata.json` | 8,940 | `9AF2E2724048E85CF159C1D108A5DFE436C6F9094B37BB187775D807446E47D0` | **MATCH** |

---

## 6. CLI Command Preflight & Dry-Run Results

Verified on installed Supabase CLI **`v3.6.0`**:

- `npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes migration list --linked`: Exit **`0`** (`30` remote, `14` pending, `0` drift; note CLI deprecation notice: `--linked` will be replaced by `--remote` in v4).
- `npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes db push --linked --skip-vault --dry-run`: Exit **`0`** (`"dryRun":true,"upToDate":false`, exact 14 pending migrations listed in chronological order `#31`–`#44`).
- `npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes db push --linked --dry-run`: Exit **`0`** (same 14 pending migrations; `--skip-vault` remains recommended on actual push to prevent writing local `config.toml` vault entries).

---

## 7. Recovery Readiness & Pairing Rules Check

- **Migration Pairing Rules Verified:** [stage4_cls04_phase4b_release_authorization_checklist.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_release_authorization_checklist.md) explicitly prohibits incomplete states for `#31` without `#32`, partial `#37`–`#39`, and `#40` without `#42`–`#44` (with `20261226132352` chronologically at `#41`), providing exact stop and forward-fix / owner-approved restore decisions.
- **Recovery Readiness Confirmed:** References [stage4_cls04_phase3b_recovery_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase3b_recovery_runbook.md), includes the mandatory `pg_default_acl` reset before `schema.sql`, documents Cloud PITR as **disabled (`pitr_enabled: false`)**, and requires explicit owner approval for any production recovery.

---

## 8. Blockers & Non-Blocking Warnings

### Blockers (Class A)
- **None (`0` unresolved stop conditions).**

### Non-Blocking Warnings / Downstream Prerequisites (Class B / Informational)
1. **CLI `--linked` flag deprecation:** CLI `v3.6.0` accepts `--linked` cleanly today (`exit 0`), while warning that `--remote` is preferred before CLI v4. Both `--linked` and `--remote` behave identically against linked `odfnltinkpjwsafvjbon`; using `--remote` (or keeping `--linked` cleanly for this v3.6.0 release) avoids future v4 breakage.
2. **Downstream Edge Functions & CI gate (post-SQL deploy, pre-Flutter rollout):** `0` Edge Functions deployed on Cloud (`expire-stale-allocations`, `request-account-deletion`, `reconcile-account-deletions`), `deno test` (`NBW-02`) pending in CI, and `.github/workflows/reconcile_account_deletions.yml` secrets pending setup.
3. **Cloud Auth Config Warnings (post-SQL deploy, pre-Flutter rollout):** Remote Cloud Auth currently holds two non-local `auth.sms.test_otp` overrides (`config diff` exit `2`) and `auth_leaked_password_protection` disabled `WARN` (Phase 4A). Do **not** run `supabase config push` blindly because local `config.toml` differs on `db.major_version` (`15` vs `17`), `api.schemas`, `db.pooler`, and `auth.email.enable_confirmations` (`false` local vs `true` Cloud).
4. **Cloud PITR Disabled:** Verified `pitr_enabled: false`; fallback recovery relies on the verified Phase 3B dump package under explicit owner approval (or an owner-initiated `pg_dump -Fc` right before push if desired).

---

## 9. Exact Proposed Production Deployment Command

**Execute ONLY after explicit owner authorization:**

```powershell
npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes db push --remote --skip-vault --yes
```

### Flag-by-Flag Explanation
- `npx --offline`: Runs the project-installed Supabase CLI (`v3.6.0`) without attempting network package resolution.
- `--workdir "C:\Projects\LocalExchange"`: Pins the exact workspace containing `supabase/migrations/` and linked `supabase/.temp/project-ref` (`odfnltinkpjwsafvjbon`).
- `--agent yes`: Forces structured non-interactive CLI agent output and prompt handling.
- `db push`: Applies all unapplied local migrations (`#31`–`#44`) sequentially in timestamp order inside `supabase_migrations.schema_migrations`.
- `--remote`: Targets the linked production Supabase Cloud project (`odfnltinkpjwsafvjbon`, replacing deprecated `--linked` per v3.6.0 CLI help).
- `--skip-vault`: Prevents updating remote Supabase Vault secrets from local config files during migration push (`0` secrets intended here).
- `--yes`: Non-interactively confirms hosted target execution once owner authorization has been granted.

**Immediate Mandatory Post-Push Verification Command (Read-Only):**
```powershell
npx --offline supabase --workdir "C:\Projects\LocalExchange" --agent yes db query --remote --read-only -f "C:\Projects\LocalExchange\docs\stage4\stage4_cls04_phase4b_post_deployment_validation.sql"
```

---

## 10. Final Verdict

**`A. READY FOR EXPLICIT OWNER DEPLOYMENT AUTHORIZATION.`**

Deployment remains paused awaiting explicit owner approval.
