# LocalExchange — CLS-04 Phase 4B: Production Migration Deployment Rehearsal

**Project:** LocalExchange  
**Workspace:** `C:\Projects\LocalExchange` (`main` @ `e4427f2e623907dcfd273b2d90879f8139680d5c`)  
**Supabase Cloud Reference:** `odfnltinkpjwsafvjbon` (PostgreSQL `17.12`, read-only inspection only)  
**Supabase CLI:** `v3.6.0`  
**Phase 4B Verdict:** **A. READY FOR EXPLICIT OWNER DEPLOYMENT AUTHORIZATION**

---

## 1. Executive Summary

This report documents the end-to-end production deployment rehearsal of all **14 pending LocalExchange SQL migrations** (positions `#31` through `#44`, comprising the 13 previously audited migrations plus corrective migration `20261226132352_phase4_4_provision_user_phone_verification_hardening.sql`) against an exact restored snapshot of the linked production database `odfnltinkpjwsafvjbon` inside a completely isolated, disposable Docker stack (`lex_cls04_p4b_*`).

All 14 pending migrations applied cleanly in exact Supabase CLI timestamp order (`14/14 PASS`) without modifying existing Cloud rows, without privilege regressions, and while enforcing strict `phone_confirmed_at` validation in `public.provision_user()`. Zero protected Cloud mutations were executed; all disposable Docker containers, networks, and volumes were removed after verification (`P4B_TEARDOWN_REM=0`).

---

## 2. Step 1 — Baseline Revalidation (Live Cloud & Git)

Read-only verification before rehearsal confirmed exact parity between local state, backup baseline, and live Cloud:

| Check | Verified Value |
|---|---|
| Local Git branch & `HEAD` | `main` @ `e4427f2e623907dcfd273b2d90879f8139680d5c` |
| Local migration files | `44` `.sql` files in `supabase/migrations/` (`202611270001` – `20261226180000`) |
| Cloud PostgreSQL version | `PostgreSQL 17.12 on aarch64-unknown-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` |
| Cloud applied migrations | `30` (`202611270001` – `20261218000000`) |
| Cloud pending migrations | `14` (positions `#31`–`#44` inclusive of `20261226132352` at CLI position `41`) |
| Cloud `public` tables / RLS | `26` tables / `26` RLS-enabled (`rls_enabled=26`) |
| Cloud live row counts | `6` `auth.users`, `4` `platform_users`, `4` verified `verification_records`, `4` `'phone_verified'` `user_profiles` |
| Cloud `public.user_reports` `relacl` | `{postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres,authenticated=r/postgres}` (`auth_ins=false, auth_upd=false, auth_del=false`) |
| Cloud active cron jobs | `2` (`lex_cleanup_expired_idempotency_keys` `0 * * * *`, `lex_expire_stale_lifecycle_records` `* * * * *`) |

### Phase 3 / 3B Pre-Deployment Backup Integrity

Backup directory `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350` remains unmodified and intact:

| Artifact | Size (bytes) | SHA-256 |
|---|---:|---|
| `roles.sql` | 297 | `25873CEC56A2CC6514E204F420231777F85C03DA818CAA7090CDCDFA89776ECD` |
| `schema.sql` | 379,007 | `09BC94A060F16324AEDF4A3DA4C4B1A299A43B242F1C2DC3D2D73C83CB1EB6E3` |
| `data.sql` | 43,727 | `261DD1F648E1DD4EDC6295E80D375AFC8907060353EB4904527F2D14C7C1A4A7` |
| `platform_excluded_metadata.json` | 8,940 | `9AF2E2724048E85CF159C1D108A5DFE436C6F9094B37BB187775D807446E47D0` |

---

## 3. Step 2 — Phase 4A Security Matrix Correction

Updated `docs/stage4/stage4_cls04_phase4a_live_security_review.md` and `docs/stage4/stage4_cls04_phase4a_function_security_matrix.json` to distinguish:
- **Current Cloud (`#30`) permission state:** `public.submit_user_report(uuid,text,text,uuid,uuid,jsonb)` still has `EXECUTE` granted to `authenticated`, while its live function body enforces `auth.uid()`, active account status, self-report denial, dual-participant allocation/conversation validation, and rate limits.
- **Expected post-deployment (`#34`+) state:** Migration `#34` (`20261222180000_day6_7_sec_db_01_trust_permission_hardening.sql`) explicitly revokes direct `EXECUTE` on `submit_user_report(...)` from `authenticated`, confirmed during rehearsal (`SUBMIT_USER_REPORT_AUTH_EXEC|false`).

---

## 4. Step 3 — Chronological Order & Dependency Audit

Verified Supabase CLI (`v3.6.0`) migration sort order and dependencies across all 14 pending migrations (`#31`–`#44`):

- Corrective migration `20261226132352_phase4_4_provision_user_phone_verification_hardening.sql` sorts at **CLI position `41` of `44`** (11th pending migration), strictly between `#40` (`20261226120000`) and `#42` (`20261226140000`).
- **Dependency check:** `20261226132352` requires only the Phase 4.2 schema extensions introduced in `#37` (`20261224140000`), which executes four positions earlier.
- **Conflict check:** Zero symbol or object overlap with CLS-02 Part 2 migrations `#40` (`20261226120000`), `#42` (`20261226140000`), `#43` (`20261226160000`), or `#44` (`20261226180000`).
- **No timestamp duplicates:** All 44 version keys (`202611270001` – `20261226180000`) are strictly unique.

---

## 5. Step 4 — Isolated Cloud-Snapshot Deployment Rehearsal

### 5.1 Disposable Stack Topology
- PostgreSQL `17.12.0.002` + GoTrue `v2.199.0` + Storage-API `v1.103.0` + PostgREST `v16.6` + Kong `2.8.1` (`lex_cls04_p4b_*`), isolated Docker bridge network, dedicated ephemeral volume, loopback-bound gateway.
- Restored exact `#30` Cloud snapshot (`roles.sql`, `schema.sql`, `data.sql`, plus `30` `schema_migrations` records and `2` `cron.job` records from `platform_excluded_metadata.json` -> `BASELINE_30_RESTORED=true`).

### 5.2 Important Backup/Restore Operational Discovery (`pg_default_acl` Nuance)
During snapshot restoration onto a fresh `supabase/postgres:17.12.0.002` cluster, a critical PostgreSQL `pg_dump` nuance was identified:
- `supabase db dump --schema-only` omits `REVOKE ALL ON TABLE ... FROM anon, authenticated` statements because `pg_dump` assumes an empty target database without pre-existing default ACLs, and places `ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon","authenticated","service_role"` at the bottom of `schema.sql`.
- Because `supabase/postgres:17.12.0.002` ships with `ALTER DEFAULT PRIVILEGES ... GRANT ALL ON TABLES TO anon, authenticated` already active at `initdb`, restoring raw `schema.sql` directly onto a fresh container caused newly created tables (such as `public.user_reports`) to falsely inherit `INSERT/UPDATE/DELETE` grants unless initdb `pg_default_acl` entries in `public` are cleared before loading `schema.sql`.
- **Cloud verification:** Live Cloud `odfnltinkpjwsafvjbon` is NOT affected — its live `public.user_reports.relacl` is `{postgres=arwdDxtm/postgres,service_role=arwdDxtm/postgres,authenticated=r/postgres}` (`auth_ins=false, auth_upd=false, auth_del=false`).
- **Runbook update:** Any disaster-recovery restore using `C:\LocalExchangeBackups\localexchange_cloud_pre_cls04_20261226_091350\schema.sql` MUST clear initdb `pg_default_acl` grants in `public` prior to executing `schema.sql`.

### 5.3 Pending Migrations Rehearsal Execution (`14 / 14 PASS`)

All 14 pending migrations executed sequentially without errors or warnings:

| CLI Seq | Version | Migration File | Duration (ms) | Result |
|---:|---|---|---:|---|
| 31 | `20261220150000` | `20261220150000_day3_conversations_and_chat_rpcs.sql` | 370.1 | PASS |
| 32 | `20261221120000` | `20261221120000_day3_messages_security_remediation.sql` | 376.0 | PASS |
| 33 | `20261222120000` | `20261222120000_day6_7_trust_block_report_foundation.sql` | 344.6 | PASS |
| 34 | `20261222180000` | `20261222180000_day6_7_sec_db_01_trust_permission_hardening.sql` | 318.9 | PASS |
| 35 | `20261222200000` | `20261222200000_day6_7_sec_db_02_enumeration_remediation.sql` | 375.7 | PASS |
| 36 | `20261224120000` | `20261224120000_phase4_1_moderator_onboarding_hardening.sql` | 351.4 | PASS |
| 37 | `20261224140000` | `20261224140000_phase4_2_account_deletion_anonymization.sql` | 382.2 | PASS |
| 38 | `20261224180000` | `20261224180000_phase4_2_security_remediation.sql` | 314.1 | PASS |
| 39 | `20261225120000` | `20261225120000_phase4_2_def03_def04_remediation.sql` | 296.6 | PASS |
| 40 | `20261226120000` | `20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql` | 345.4 | PASS |
| 41 | `20261226132352` | `20261226132352_phase4_4_provision_user_phone_verification_hardening.sql` | 237.6 | PASS |
| 42 | `20261226140000` | `20261226140000_phase4_3_migration40_security_remediation.sql` | 290.9 | PASS |
| 43 | `20261226160000` | `20261226160000_phase4_3_r02_messages_allocation_alignment.sql` | 270.0 | PASS |
| 44 | `20261226180000` | `20261226180000_phase4_3_cls02_utc_serialization.sql` | 252.4 | PASS |

### 5.4 Post-Rehearsal Database & Runtime Assertions

| Assertion | Observed Result |
|---|---|
| Schema migrations ledger | `LEDGER_44_OK\|44\|DISTINCT\|44\|MAX\|20261226180000` |
| RLS coverage across `public` tables | `RLS_TABLES_OK\|29\|29` |
| Unpinned `SECURITY DEFINER` functions in `public` | `UNPINNED_SECDEF\|0` |
| `submit_user_report(...)` `authenticated` `EXECUTE` | `SUBMIT_USER_REPORT_AUTH_EXEC\|false` (revoked by `#34`) |
| `public.messages` `authenticated` `INSERT/UPDATE/DELETE` | `MESSAGES_AUTH_PRIVS\|false,false,false` |
| `supabase_realtime` publication tables | `REALTIME_TABLES\|public.conversations` |
| CLS-02 RPCs `TimeZone=UTC` setting | `CLS02_UTC_OK\|5` |
| Preserved existing Cloud rows | `EXISTING_CLOUD_ROWS\|6\|4\|4\|4` (`6` `auth.users`, `4` `platform_users`, `4` `verified` `verification_records`, `4` `'phone_verified'` `user_profiles`) |
| Active SQL cron jobs preserved | `CRON_ACTIVE\|2` |
| Unconfirmed Cloud user `provision_user()` test | `CLOUD_UNCONFIRMED_USER_PROVISION_SAFE_PASS` (stays `'unverified'`, zero fabricated `verification_records`) |
| Populated-snapshot SQL regression suites | `POPULATED_SNAPSHOT_SQL_SUITES_PASS=27/27` (`verify_stage4_13_a_fixtures.sql` passed all `24` inner checks; its post-`ROLLBACK` empty-DB count check expects `0` rows whereas the populated snapshot holds Cloud rows `6\|4\|2\|1\|...\|21`; already `28/28` on fresh DBs in Phase 1) |
| Live GoTrue CLS-01 Onboarding + MFA E2E | `CLS01_LIVE_GOTRUE_ONBOARDING_MFA_E2E_PASSED=true` |
| Live GoTrue CLS-02 Part 2 AAL2 E2E | `CLS02_PART2_GOTRUE_AAL2_E2E_PASS` |
| Disposable container cleanup | `P4B_TEARDOWN_REM=0` |

---

## 6. Deployment Authorization Conclusion

**Final Verdict:** **A. READY FOR EXPLICIT OWNER DEPLOYMENT AUTHORIZATION**

All 14 pending migrations (`#31`–`#44`) have been verified in exact CLI execution order against a live snapshot of `odfnltinkpjwsafvjbon`, with full backup verification, post-deployment invariant validation SQL ready (`docs/stage4/stage4_cls04_phase4b_post_deployment_validation.sql`), and zero blocking SQL defects remaining.
