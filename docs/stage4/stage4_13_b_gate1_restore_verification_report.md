# LocalExchange — Stage 4.13B Gate 1: Isolated Backup Restore Verification Report

- **Timestamp (UTC):** 2026-12-20T07:42:00Z
- **Workspace:** `C:\Projects\LocalExchange` (Git branch: `main`)
- **Backup Artifact:** `C:\LocalExchangeBackups\localexchange_stage413b_gate1_20261220_073301.dump`
- **Cloud Modifications Executed:** None (zero Cloud connections, queries, writes, or migrations during this restore verification)
- **Final Verdict:** **RESTORE VERIFIED — READY FOR GATE 1 OWNER REVIEW**

---

## 1. Executive Summary

The Stage 4.13B Gate 1 Cloud backup (`1,564,378` bytes, `1,775` TOC entries) was successfully restored in full into a disposable, isolated local PostgreSQL `17.12` container (`stage413b_gate1_pg17` on private bridge network `stage413b_gate1_net` with zero published host ports) **without** using `--no-owner` or `--no-acl`.

On initial restore against an unmodified OSS Supabase Docker image (`public.ecr.aws/supabase/postgres:17.12.0.002`), `pg_restore` hit `27` missing-role errors for `supabase_realtime_admin` (matching Stage 4.7 findings; `cron.database_name` was set to `stage413b_restore_db` so all `19` `pg_cron` items succeeded). After pre-creating only `CREATE ROLE supabase_realtime_admin WITH NOINHERIT NOLOGIN;` inside the isolated container (and verifying it holds zero superuser/login/inherit flags and zero `public` table grants), a clean restore into a fresh `stage413b_restore_db` database completed with **`pg_restore` exit code `0`, `0` errors, and `0` warnings**.

All `26` public tables (with `26/26` RLS enabled), `30` migration records (latest `20261218000000`), `PostGIS 3.3.7`, `pg_cron 1.6.4` (`2` jobs), `55` `SECURITY DEFINER` functions (`0` missing `search_path`), `4` immutability triggers, `5` `dispute_assignment_history` foreign keys, all Stage 4 security invariants, and all `16/16` domain table aggregate row counts matched the Gate 1 Cloud preflight baseline verbatim.

---

## 2. Backup Integrity & Tooling Verification

| Check | Pre-Restore | Post-Cleanup | Expected | Status |
|---|---|---|---|---|
| File Path | `C:\LocalExchangeBackups\localexchange_stage413b_gate1_20261220_073301.dump` | Same | Exact file | PASS |
| File Size (bytes) | `1564378` | `1564378` | `1564378` | PASS |
| SHA-256 | `F1C5BB137CB53F484609CDA5298EBE56E5C8F742798683176AA49A26F6F211F5` | `F1C5BB137CB53F484609CDA5298EBE56E5C8F742798683176AA49A26F6F211F5` | Unchanged | PASS |
| `pg_restore --version` | `pg_restore (PostgreSQL) 17.12` | — | `17.12` | PASS |
| `pg_restore --list` exit code | `0` | — | `0` | PASS |
| Archive TOC entries | `1775` | — | `1775` | PASS |

---

## 3. Isolated Container & Network Topology

| Property | Observed Value |
|---|---|
| Docker Server Version | `29.9.3` |
| Container Image | `public.ecr.aws/supabase/postgres:17.12.0.002` |
| Isolated Container | `stage413b_gate1_pg17` (ephemeral in-memory password; deleted after test) |
| Isolated Bridge Network | `stage413b_gate1_net` (deleted after test) |
| `HostConfig.PortBindings` | `{}` (zero host ports published) |
| `NetworkSettings.Ports` | `{"5432/tcp":null}` (zero host port mappings) |
| Backup Mount | `C:\LocalExchangeBackups:/backups:ro` (read-only) |
| Container Startup Flags | `postgres -D /etc/postgresql -c listen_addresses=* -c cron.database_name=stage413b_restore_db` |
| PostgreSQL `version()` | `PostgreSQL 17.12 on x86_64-pc-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`170012`) |

---

## 4. Restore Execution Log Summary

| Phase | Target Database | Options / Prerequisites | Exit Code | Errors | Warnings | Outcome |
|---|---|---|---|---:|---:|---|
| Unmodified Baseline Run 1 | `stage413b_repro_db` | DB name mismatch vs `cron.database_name=stage413b_restore_db`; no `supabase_realtime_admin` | non-zero | `46` | `1` | `19` `pg_cron` errors (expected DB mismatch) + `27` missing `supabase_realtime_admin` errors |
| Unmodified Baseline Run 2 | `stage413b_restore_db` | Matched `cron.database_name=stage413b_restore_db`; no `supabase_realtime_admin` | `1` | `27` | `1` | `0` `pg_cron` errors; all `27` errors were `role "supabase_realtime_admin" does not exist` |
| Clean Isolated Restore | Fresh `stage413b_restore_db` | Matched `cron.database_name=stage413b_restore_db` + isolated `CREATE ROLE supabase_realtime_admin WITH NOINHERIT NOLOGIN;` (no `--no-owner`, no `--no-acl`) | `0` | `0` | `0` | Zero errors, warnings, or fatals in `pg_restore` stderr (`grep -iE 'error\|warning\|fatal'` exit `1`) |

### Isolated Role Remediation Verification
- Created in isolated container only: `CREATE ROLE supabase_realtime_admin WITH NOINHERIT NOLOGIN;`
- Verified attributes in `pg_roles`: `rolsuper = false`, `rolinherit = false`, `rolcanlogin = false`
- Verified `public` table privileges in `information_schema.role_table_grants`: `0` grants

---

## 5. Restored Schema, Extensions, Security & Row-Count Verification

### 5.1 Extensions, Migrations, and Schema Integrity

| Check | Restored Value | Gate 1 Cloud Baseline | Status |
|---|---|---|---|
| `postgis` version | `3.3.7` (`GEOS 3.14.1`, `PROJ 9.7.1`, `PGSQL 170`) | `3.3.7` | PASS |
| `pg_cron` version / jobs | `1.6.4` / `2` scheduled jobs | Installed / active | PASS |
| Applied migrations | `30` (latest: `20261218000000`) | `30` (latest: `20261218000000`) | PASS |
| `public` tables / RLS enabled | `26` / `26` | `26` / `26` | PASS |
| Moderator / admin accounts | `0` | `0` | PASS |

### 5.2 Security & Privilege Invariants

| Invariant | Observed Value | Status |
|---|---|---|
| `anon` grants on `public` tables | `0` | PASS |
| `anon` executable non-extension `public` functions | `1` (`health_ping`) | PASS |
| `authenticated` table write grants (`INSERT/UPDATE/DELETE`) | `4` intentional RLS-guarded grants (`device_tokens:DELETE`, `messages:INSERT`, `user_blocks:DELETE`, `user_blocks:INSERT`); `0` on `audit_logs` & `dispute_assignment_history` | PASS |
| `audit_logs` client writes (`INSERT,UPDATE,DELETE`) | `false` | PASS |
| `dispute_assignment_history` client writes (`INSERT,UPDATE,DELETE`) | `false` | PASS |
| `SECURITY DEFINER` functions (`public`, `private`) / unsafe `search_path` | `55` / `0` | PASS |
| Immutability triggers on `audit_logs` & `dispute_assignment_history` | `4` | PASS |
| `dispute_assignment_history` FKs | `5` (`match_allocations`, `disputes`, `platform_users` x3) | PASS |
| `is_moderator_or_admin()` enforces `aal2` | `true` | PASS |
| `claim_exchange_dispute(uuid,uuid)` enforces `aal2` | `true` | PASS |
| `resolve_exchange_dispute(uuid,text,text,uuid)` checks `assigned_moderator_id` | `true` | PASS |
| `get_moderator_dispute_detail(uuid)` checks `assigned_moderator_id` | `true` | PASS |
| `authenticated` `EXECUTE` on `public.is_blocked_pair(uuid,uuid)` | `false` | PASS |
| `authenticated` `USAGE` on `private` schema (`private.is_blocked_pair` present) | `false` | PASS |
| `audit_logs` RLS policies / `conversations` RLS policy | `1` / `conversations_select_participant_or_reported_mod` | PASS |
| Unconditional `true` RLS policies / blanket moderator policies | `0` / `0` | PASS |

### 5.3 Domain Table Aggregate Row Counts (No PII Exposed)

| Table | Restored Count | Gate 1 Cloud Baseline | Match |
|---|---:|---:|---|
| `public.platform_users` | `4` | `4` | PASS |
| `public.user_profiles` | `4` | `4` | PASS |
| `public.liquidity_intents` | `2` | `2` | PASS |
| `public.match_requests` | `1` | `1` | PASS |
| `public.match_allocations` | `1` | `1` | PASS |
| `public.exchange_sessions` | `1` | `1` | PASS |
| `public.location_proposals` | `1` | `1` | PASS |
| `public.reputation_events` | `2` | `2` | PASS |
| `public.audit_logs` | `21` | `21` | PASS |
| `public.disputes` | `0` | `0` | PASS |
| `public.dispute_assignment_history` | `0` | `0` | PASS |
| `public.conversations` | `0` | `0` | PASS |
| `public.conversation_participants` | `0` | `0` | PASS |
| `public.messages` | `0` | `0` | PASS |
| `public.temporary_location_shares` | `0` | `0` | PASS |
| `public.user_blocks` | `0` | `0` | PASS |

---

## 6. Cleanup & Workspace Preservation Verification

- `docker rm -f stage413b_gate1_pg17` and `docker network rm stage413b_gate1_net` succeeded.
- `docker ps -a --filter name=stage413b` count: `0`; `docker network ls --filter name=stage413b` count: `0`.
- Existing `*_local_exchange` local Supabase containers remained untouched.
- Backup file size (`1564378`) and SHA-256 (`F1C5BB137CB53F484609CDA5298EBE56E5C8F742798683176AA49A26F6F211F5`) verified unchanged after cleanup.
- `git --no-pager diff --check`: exit `0`; `supabase/config.toml` SHA-256: `5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E` (unchanged).

---

## 7. Gate 1 Decision Readiness

Gate 1 restore verification is complete. The archive `localexchange_stage413b_gate1_20261220_073301.dump` is independently proven recoverable into PostgreSQL `17.12` with `0` restore errors/warnings (under isolated `-c cron.database_name=stage413b_restore_db` and isolated `NOINHERIT NOLOGIN` `supabase_realtime_admin` role parity) and `16/16` domain row-count + security-invariant parity with the Cloud baseline. Stopped here per Gate 1 boundary; awaiting owner review before any Gate 2 action.
