# LocalExchange — Stage 4 PostgreSQL Environment Inventory

**Preflight Date:** 2026-12-20  
**Workspace:** `C:\Projects\LocalExchange`  
**Audit Mode:** Strictly **READ-ONLY** (zero containers created/stopped/restarted, zero migrations applied, zero SQL test suites executed, zero Cloud writes)  
**Machine-Readable Twin:** [stage4_postgres_environment_inventory.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_postgres_environment_inventory.json)

---

## 1. Host & Container Environment Summary

| Component | Observed Evidence | Security / Compatibility Relevance |
|---|---|---|
| **Docker Engine** | Running (`Docker Desktop`, `com.docker.backend`), client/server `29.9.3` (`linux` / `x86_64`), active context `desktop-linux` (`npipe:////./pipe/dockerDesktopLinuxEngine`) | Ready to host a fresh isolated Linux PostgreSQL `17.12` container and isolated Docker bridge network without host port publishing. |
| **Locally Cached PG 17 Image** | `public.ecr.aws/supabase/postgres:17.12.0.002` (Image ID `0b64586fb841`, `1.57 GB`) + `public.ecr.aws/supabase/gotrue:v2.199.0` (`85c8323c0585`) + `public.ecr.aws/supabase/postgrest:v16.6` (`5ce030c15350`) | Offline-ready; exact PostgreSQL `17.12` image used in Stage `4.1` and Stage `4.13A` without needing network image pulls. |
| **Docker Networks** | `bridge`, `host`, `none`, `supabase_network_local_exchange` (`bridge`) | Existing local dev network stays untouched; disposable testing must use a separate dedicated network. |
| **Native Windows PostgreSQL** | Service `postgresql-x64-18` (`Running`, `Automatic`), PID `7372`, binary `psql (PostgreSQL) 18.4` (`C:\Program Files\PostgreSQL\18`), listening on `0.0.0.0:5432` & `[::]:5432` | Wrong major version (`18.4`), uncertain external ownership, exposed on all interfaces, non-Supabase image — **MUST NOT BE TOUCHED**. |
| **Supabase CLI Stack** | Supabase CLI `3.6.0` (cached), linked project ref (`supabase/.temp/project-ref`) = `odfnltinkpjwsafvjbon`, local dev `supabase/config.toml` (`major_version = 15`) | Running `supabase_db_local_exchange` (`postgres:15.20.0.006`) + Kong/GoTrue/PostgREST/Studio/Realtime/Mailpit/Logflare (`edge_runtime` exited, `vector` restarting); ports `54321–54324`, `54327`. |
| **Project Non-Secret Env Targets** | `env.dev.local.json` (`http://<local-lan-ip>:54321`, `APP_ENV` unset/dev); `env.cloud.local.json` (`https://odfnltinkpjwsafvjbon.supabase.co:443`, `APP_ENV=staging`) | Clearly distinguishes local dev endpoints from Cloud staging; zero secrets or keys read or printed. |
| **Local Migrations & SQL Suites** | `31` files in `supabase/migrations/` (`202611270001` through `20261220150000_day3_conversations_and_chat_rpcs.sql`); `23` `.sql` + `4` `.ps1` test scripts in `supabase/tests/` | Includes unapplied `20261220150000` and [verify_day3_conversations_and_chat.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_day3_conversations_and_chat.sql). |
| **Verified Cloud Backups On Disk** | `C:\LocalExchangeBackups\localexchange_stage413b_gate1_20261220_073301.dump` (`1,564,378` bytes) + prior Stage `4.44` / `4.5` dumps and `config.toml` pre-M6-D backup | Intact external backups; disposable PG `17.12` testing does not touch backup archives unless read-only. |

---

## 2. Discovered Database Candidates & Safety Classifications

| Candidate ID | Host | Port | Database | PostgreSQL Version | PostGIS | Supabase Status | Container | Existing Data (Aggregate) | Migration State | Existing Users (Aggregate) | Disposable Status | Safety Classification |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| **`CLOUD_STAGING`** | `odfnltinkpjwsafvjbon.supabase.co` | `443` *(HTTPS / Pooler)* | `postgres` | `17.12` *(ARM64)* | `3.3.7` | Supabase Cloud Staging (`odfnltinkpjwsafvjbon`, linked) | N/A *(Managed Cloud)* | `intents=2`, `match_requests=1`, `allocations=1`, `disputes=0`, `conversations=0` *(Gate 1 baseline)* | `30` applied (`latest=20261218000000`) | `4` active users, `0` mods/admins *(Gate 1 baseline)* | **Protected** *(Live Cloud)* | **`PROTECTED`** |
| **`LOCAL_SUPABASE_PG15`** | `127.0.0.1` / `0.0.0.0` | `54322` *(published)* | `postgres` | `15.20` (`x86_64`) | `3.3.2` | Local Supabase dev stack (`supabase/config.toml`) | `supabase_db_local_exchange` (`1cc313e21006`, `postgres:15.20.0.006`) | `intents=4`, `allocations=1`, `disputes=0`, `conversations=0`, `messages=0` *(verified read-only)* | `29` applied (`latest=20261216170000`, lacks `20261218000000` & `20261220150000`) | `auth.users=37`, `platform_users=37`, `mods/admins=0` *(verified read-only)* | **Protected** *(Shared dev data + PG15 drift)* | **`PROTECTED`** |
| **`NATIVE_WINDOWS_PG18`** | `0.0.0.0` / `::` | `5432` *(published)* | Unknown *(not queried)* | `18.4` (`psql 18.4`) | Unverified | Standalone native Windows service (`postgresql-x64-18`) | None (`postgres.exe` PID `7372`) | Unknown *(external ownership)* | Unknown | Unknown | **Protected** *(Uncertain ownership + wrong PG18 + non-Supabase)* | **`PROTECTED`** |
| **`DISPOSABLE_ISOLATED_PG17_TARGET`** *(Not yet created)* | `lex_pg17_stage4_verify` *(internal Docker DNS)* | `5432` *(internal only; 0 host ports)* | `postgres` | `17.12` (`x86_64`) | `3.3.7` *(bundled in image)* | Dedicated ephemeral Supabase PG `17.12` (`0b64586fb841`) | Not yet spawned *(template: Stage `4.1` / `4.13A` pattern)* | `0` real records *(fresh init + sequential `31/31` migration replay)* | Target: `31/31` local migrations (`202611270001`–`20261220150000`) | `0` real users *(ephemeral synthetic transaction fixtures only)* | **Confirmed Disposable** *(upon creation approval)* | **`DISPOSABLE TEST DATABASE`** |

---

## 3. Classification Rationale & Mandatory 8-Point Safety Verification

### Why Existing Running Databases Are `PROTECTED`
1. **`CLOUD_STAGING` (`odfnltinkpjwsafvjbon`):** Production-linked remote Cloud database (`APP_ENV=staging`). Any write or unapproved push violates Gate boundaries.
2. **`LOCAL_SUPABASE_PG15` (`supabase_db_local_exchange`):** Verified read-only via `docker exec` today: holds `37` user rows (`auth.users=37`, `platform_users=37`), `4` intents, and `1` allocation; exposes port `54322` on `0.0.0.0`; runs PostgreSQL `15.20` (cannot execute PG `17` `REVOKE MAINTAIN` checks cleanly and lacks `20261218000000_stage_4_2_f_cld_03_option_a.sql`). Must remain undisturbed for local dev continuity.
3. **`NATIVE_WINDOWS_PG18` (`postgresql-x64-18`):** Native Windows service (`PID 7372`, PG `18.4`) listening on `0.0.0.0:5432`. Ownership is outside Docker/LocalExchange repo control, version `18.4` differs from Cloud `17.12`, and it lacks Supabase `auth`, `extensions`, `pg_cron`, and PostgREST role wiring.

### 8-Point Safety Proof for `DISPOSABLE_ISOLATED_PG17_TARGET`
1. **Connection Endpoint:** Dedicated container hostname `lex_pg17_stage4_verify` on internal Docker network `lex_stage4_isolated_net` (`docker exec` loopback / container-internal `psql`, **zero** `-p` host port publishing).
2. **Database Name:** `postgres` inside the disposable container only.
3. **Runtime Location:** Runs inside Docker Engine (`desktop-linux`, `29.9.3`) from cached image `public.ecr.aws/supabase/postgres:17.12.0.002` (`0b64586fb841`).
4. **External Connectivity:** Created on `--internal` (no outbound internet/LAN egress) isolated Docker bridge network; zero published host ports.
5. **Cloud Linkage:** Zero link to `odfnltinkpjwsafvjbon` (no `SUPABASE_ACCESS_TOKEN`, no `.env` Cloud credentials, no CLI `db push`).
6. **Real / Protected Data:** Zero (`0` real users, `0` staging dumps imported; clean `initdb` + `31` repository migrations + rolled-back synthetic transactions only).
7. **Recreate / Teardown Impact:** `docker rm -f` + `docker network rm` removes everything without touching `supabase_db_local_exchange`, `supabase_network_local_exchange`, `postgresql-x64-18`, or any backup archive.
8. **Migration Baseline:** Exact sequential replay of all `31` repo migrations (`202611270001` through `20261220150000`) matches Cloud `30/30` plus the pending `1` Day 3 migration.
