# LocalExchange — Stage 4 Pre-Staging Verification
## Phase 1: Migration Sequence, Integrity & Checksum Audit

- **Audit Date:** 2026-12-23
- **Workspace:** `C:\Projects\LocalExchange`
- **Git Repository Root & `HEAD`:** `C:/Projects/LocalExchange` (`d20edaf1dcc7dba30f5dd9dcc01bdc33f8779495`)
- **Companion Manifest:** [stage4_pre_staging_phase1_migration_manifest.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_pre_staging_phase1_migration_manifest.json)
- **Final Verdict:** **`READY FOR DISPOSABLE STAGING`**

---

## 1. Part A — Workspace, Config & Naming Convention Verification

- **Current Directory & Git Root:** Confirmed `C:\Projects\LocalExchange` (`git rev-parse --show-toplevel` = `C:/Projects/LocalExchange`, `git rev-parse HEAD` = `d20edaf1dcc7dba30f5dd9dcc01bdc33f8779495`).
- **Working-Tree State:** Preserved all pre-existing tracked modifications (`25` modified tracked files across router/chat/matching/discovery/settings/SQL & Dart tests), committed `HEAD` migrations (`#1`–`#31`), and untracked Stage 4 files (`#32`–`#35`, `lib/features/trust/`, `test/features/trust/`, `verify_stage4_day6_7_block_and_report.sql`, and `docs/stage4/` reports).
- **`supabase/config.toml`:** `project_id = "local_exchange"`, `[api] schemas = ["public", "extensions"]`, `[db] major_version = 15`, `[auth.mfa.totp]` enabled, and local test OTP entries present without any Cloud credentials.
- **Naming & Versioning Convention:**
  - LocalExchange uses Supabase CLI's chronologically ordered numeric prefix convention (`<version>_<snake_case_description>.sql`), **not** consecutive `0001..0035` numbering:
    - Migrations `#1`–`#13` (`202611270001`–`202612020005`): 12-digit `<YYYYMMDD><NNNN>` prefixes.
    - Migrations `#14`–`#35` (`20261205072725`–`20261222200000`): 14-digit `<YYYYMMDDHHMMSS>` timestamps.
  - Because `202612020005 < 20261205072725` in ASCII/lexicographical comparison, all 35 prefixes sort strictly ascending in intended execution order with **zero duplicates, zero missing prerequisites, and zero filename collisions**.

---

## 2. Part B — Complete Migration Inventory (`35` Migrations)

Checksums generated with `Get-FileHash supabase\migrations\*.sql -Algorithm SHA256`:

| # | Version | Exact Filename | Size (B) | SHA-256 Checksum | Class | Tests / Implementation Report |
|---:|---|---|---:|---|---|---|
| 1 | `202611270001` | `202611270001_extensions_and_helpers.sql` | 658 | `0B8C2D25493FED26676057B6415145D1158BD92CF4F25E80EBF39C15507F7F5E` | Op / Schema | `verify_stage2_schema.sql` / Stage 2 |
| 2 | `202611270002` | `202611270002_identity_and_liquidity_tables.sql` | 6712 | `F4609AE664B892941093E564B44246CB1D68531D6F5AAB24E3CC7FDFCF5AB66D` | Schema | `verify_stage2_schema.sql`, `phase1`, `phase2` / Stage 2 |
| 3 | `202611270003` | `202611270003_matching_and_coordination_tables.sql` | 8935 | `0D82610FD47E5C885EAA0956255819EB435D710B2506CCD5D10CE39F5ECD6DB6` | Schema | `verify_stage2_schema.sql`, `phase4`, `phase7` / Stage 2 |
| 4 | `202611270004` | `202611270004_communication_trust_and_ops_tables.sql` | 15614 | `BDCECF3EE631C3F071A3F94CD71E3FF05F3ECFFBCB19EBA2A77A851392C12B9A` | Schema | `verify_stage2_schema.sql`, `batch2`, `day6_7` / Stage 2 |
| 5 | `202611270005` | `202611270005_security_helpers_and_rls.sql` | 19381 | `30FD4209BDBA847C2BA36075DBD159DEC8412C31F1A6BC3C9FDC78DBC24EE306` | Security | `verify_stage2_schema.sql`, `verify_stage4_35_hardening.sql` / Stage 2 |
| 6 | `202611300001` | `202611300001_identity_provisioning_and_profile_rpcs.sql` | 13223 | `1C397DB434F0F7B082DD224EB144A482790B0BC6C9F30F5A813A1DC05987AC0D` | Schema / Sec | `verify_stage4_phase1_identity.sql` / Stage 4 |
| 7 | `202611300002` | `202611300002_revoke_authenticated_identity_writes.sql` | 488 | `1F1418BEEF13C8A177EC7977199E20229A8DA88A6A7127D78EF4BFC3F33A4F94` | Security | `verify_stage4_phase1_identity.sql` / Stage 4 |
| 8 | `202611300003` | `202611300003_liquidity_intent_rpcs.sql` | 34336 | `801983B047FEEDED357F488A67F7A2119FC8A2C1E819F046A4626211B5DA9131` | Schema / Sec | `verify_stage4_phase2_intents.sql` / Stage 4 |
| 9 | `202612020001` | `202612020001_intent_discovery_rpc.sql` | 12124 | `6AC88B1E0AF3AF41C8AD380F3AB2E36603C5A2FBCF07F29DEC383AA40D3E730F` | Security | `verify_stage4_phase3_discovery.sql` / Stage 4 |
| 10 | `202612020002` | `202612020002_match_requests_and_allocations.sql` | 32686 | `7E730CFEE6D630141FF7B73EBFCE637E2685A3613FEDE07A985EAF424EF61900` | Schema / Sec | `verify_stage4_phase4_matching.sql` / Stage 4 |
| 11 | `202612020003` | `202612020003_lifecycle_expiry_and_cancel_allocation.sql` | 29517 | `FCF567AAA772D215321A64E551D3BE66EE97D4EB3B75251106A7EE63CD3824FD` | Op / Sec | `verify_stage4_phase5_lifecycle.sql` / Stage 4 |
| 12 | `202612020004` | `202612020004_phase6_security_and_reputation_fixes.sql` | 13478 | `7635D0545A0E691F2BFFC569FA1D8A01EF2C9EC6624636751BB389225425DCA5` | Security | `verify_stage4_phase6_final.sql` / Stage 4 |
| 13 | `202612020005` | `202612020005_discovery_coarse_zone_coords.sql` | 12478 | `7DE43AF77BD99044675D8B958EAB908A4F4C633C0372379B3D7C6DF4B47A230B` | Security | `verify_stage4_phase3_discovery.sql` / Stage 4 |
| 14 | `20261205072725` | `20261205072725_fix_overdue_liquidity_intent_validation.sql` | 11051 | `15C1AC4A935E105FB09BE363D91B9049AAE33B07C51F149D686F55517135E2C1` | Security | `verify_stage4_overdue_intent_fix.sql` / Stage 4 |
| 15 | `20261206033449` | `20261206033449_exchange_session_lifecycle_rpcs.sql` | 94351 | `C6B3666102C077BC309E81CF279C3DAE7D63629290BD6D579F1A5B64F631B392` | Schema / Sec | `verify_stage4_phase7_exchange_session.sql` / Stage 4 |
| 16 | `20261206082200` | `20261206082200_fix_location_proposal_ordering.sql` | 10391 | `748AE2464C43F2D70E702872F82AAE9D976F66A8F2F9E4FF6E7A57639B3FB905` | Schema | `verify_stage4_phase7_exchange_session.sql` / Stage 4 |
| 17 | `20261206102611` | `20261206102611_harden_notification_events_update_grant.sql` | 618 | `AF529B7221AF19D7340BEC190C02DE26FE62FA1C429229D3970735366FAC2B43` | Security | `verify_stage4_notification_permissions.sql` / Stage 4 |
| 18 | `20261207100825` | `20261207100825_enable_postgis_extensions_schema.sql` | 63 | `5BABF33C3AD4268BF4C1DA9FDBC7835FB20DE8E2ED61DD7D15FABDD483A3504D` | Operational | `verify_stage2_schema.sql` / Stage 4.43–4.44 |
| 19 | `20261207100919` | `20261207100919_enable_pg_cron.sql` | 167 | `334FA028C2775539AEC724587167DAAEE1D74E4A08CE0BDCFBAC561C8E40DC92` | Operational | `verify_stage4_42_idempotency_retention.sql` / Stage 4.43–4.44 |
| 20 | `20261209064322` | `20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql` | 22107 | `5911DE3F5C629464F6D5E237BF01B7D095A02B1BB62E64280B54A3031B45E7AC` | Security | `verify_stage4_35_hardening.sql` / Stage 4.43 |
| 21 | `20261209154000` | `20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql` | 32719 | `929CC86E6F4CDBD24DF064AAC13C5B5F952FE34487F1E3393CE7427663B12E81` | Security | `verify_stage4_39_batch1.sql` / Stage 4.43 |
| 22 | `20261209162000` | `20261209162000_stage_4_39_batch2_exchange_dispute_lifecycle.sql` | 41366 | `77093C57F85CBF99FC3985B01DB2E2ABFAEF1070E293BDE95F74175AF1C114F6` | Security | `verify_stage4_39_batch2_disputes.sql` / Stage 4.43 |
| 23 | `20261210150000` | `20261210150000_stage_4_40_intent_lifecycle_idempotency.sql` | 29184 | `2E1E561A286531CF87DD53936F52D1521A0F1AAA818E5837A2F22FD58BEC72D0` | Security | `verify_stage4_40_intent_idempotency.sql` / Stage 4.44 |
| 24 | `20261210160000` | `20261210160000_stage_4_42_idempotency_retention_and_sha256.sql` | 149844 | `B8D625353C2908E0C72F2B3E10F284DA2BAD1F5A80F8B9B97A22847D7F9AE46B` | Sec / Op | `verify_stage4_42_idempotency_retention.sql` / Stage 4.44 |
| 25 | `20261211120000` | `20261211120000_stage_4_45_m1_moderator_security_hardening.sql` | 36681 | `A5EBFD552494DE6D1B660730F06F7E6BB95310267E7F1C1983C7F6FD9DDD755E` | Sec / Schema | `verify_stage4_45_m1_moderator_hardening.sql` / Stage 4.45 M1 |
| 26 | `20261211130000` | `20261211130000_stage_4_45_m2_moderator_rpcs.sql` | 25387 | `7D1839EFC943867FBF2AD848556147E3118DB4A7CE8F8A73F763ACA2D229E426` | Security | `verify_stage4_45_m2_moderator_rpcs.sql` / Stage 4.45 M2 |
| 27 | `20261216150000` | `20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql` | 32128 | `3521242889134A5AA6DA0AC934FF3C4C1620C890D744E4955EFD8547861996CD` | Security | `verify_stage4_45_m6_a_authorization_remediation.sql` / Stage 4.45 M6-A |
| 28 | `20261216160000` | `20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql` | 34311 | `4E2A3F04D4D682A9948514CCE93C7A1350D03C2F38A5631B25A99E85ED9FDE75` | Schema / Sec | `verify_stage4_45_m6_b_*.sql/.ps1` / Stage 4.45 M6-B |
| 29 | `20261216170000` | `20261216170000_stage_4_45_m6_c_detail_truncation_metadata.sql` | 13806 | `672BDAA32F764BF80350C81E4034085F5D137D332DD19C83405AAE8952AAD712` | Security | `verify_stage4_45_m6_c_*.sql/.ps1` / Stage 4.45 M6-C |
| 30 | `20261218000000` | `20261218000000_stage_4_2_f_cld_03_option_a.sql` | 4312 | `EE0F74BF7999602A58506F5B3CC878FF5599590094D121F8CC816829EC84E7E0` | Security | `verify_stage4_3_f_cld_03_blocked_pair.sql` / Stage 4.2, 4.9 |
| 31 | `20261220150000` | `20261220150000_day3_conversations_and_chat_rpcs.sql` | 52982 | `A52AC841C1F5EE0AC4119D14E3CC7853CDA5352632E867D9C830229BA6B5F47F` | Sec / Data | `verify_day3_conversations_and_chat.sql`, `13_a` / Day 3 Reports |
| 32 | `20261221120000` | `20261221120000_day3_messages_security_remediation.sql` | 17545 | `C7F1C8C47A10B655E018310C2C86122E6C5CC53881D0547463A5109BB503E657` | Security | `verify_day3_conversations_and_chat.sql` + 6 suites / Day 3 Remediation |
| 33 | `20261222120000` | `20261222120000_day6_7_trust_block_report_foundation.sql` | 37366 | `C067794B70736EB7FCD26C6E585D79024A3242E4EA477CF4FF266CB626467D45` | Schema / Sec | `verify_stage4_day6_7_block_and_report.sql` / Day 6-7 Phase 1 |
| 34 | `20261222180000` | `20261222180000_day6_7_sec_db_01_trust_permission_hardening.sql` | 6841 | `9B26BB6FD7E2D2023C91202CEC85FE1D3D16E77E9A1D8EC51F58589695C4373D` | Security | `verify_stage4_day6_7_block_and_report.sql` + 7 suites / Phase 4.2 |
| 35 | `20261222200000` | `20261222200000_day6_7_sec_db_02_enumeration_remediation.sql` | 17363 | `FDFA15644B614B05A9A844A67AF7E70CD49AF90EBDF33A2B1FBB464A1C9BED97` | Security | `verify_stage4_day6_7_block_and_report.sql`, `35_hardening` / Phase 4.4 |

---

## 3. Part C — Focus on Pending Stage 4 Chain (`#30`–`#35`)

- **Cloud Staging (`odfnltinkpjwsafvjbon`) Baseline:** Applied through `#30` (`20261218000000`). **Pending (`5` files):** `#31` (`20261220150000`), `#32` (`20261221120000`), `#33` (`20261222120000`), `#34` (`20261222180000`), `#35` (`20261222200000`).
- **Protected Local PG 15 (`supabase_db_local_exchange`) Baseline:** Applied through `#29` (`20261216170000`). **Unapplied (`6` files):** `#30`–`#35`.
- **Git `HEAD` vs Working Tree:** `#1`–`#31` are committed in `HEAD`; `#32`–`#35` are untracked working-tree files (`??`).
- **Target Migration Alignment:** `#32` (`20261221120000`), `#33` (`20261222120000`), `#34` (`20261222180000`), and `#35` (`20261222200000`) correspond to Day 3 chat remediation, Day 6–7 trust foundation, `SEC-DB-01`, and `SEC-DB-02`, respectively, in exact ascending version order.

---

## 4. Part D — Pending Chain Dependency & Safety Review

- **DDL & Signature Evolution:**
  - `#30` creates schema `private` + `private.is_blocked_pair(uuid,uuid)`, narrows `public.is_blocked_pair(uuid,uuid)`, and updates `messages_insert_active_non_blocked`. (Note: `#30` retains a stale `-- REVIEW DRAFT ONLY` header comment from before it was committed.)
  - `#31` adds conversation/chat RPCs, updates `_build_my_match_request_payload` and `respond_to_match_request`, backfills missing conversations for existing allocations (`ON CONFLICT DO NOTHING`), and temporarily publishes `public.conversations` & `public.messages` to `supabase_realtime`.
  - `#32` revokes all direct `public.messages` privileges from `PUBLIC`/`anon`/`authenticated`, drops the 3 `messages_*` RLS policies (overwriting `#30`'s policy cleanly), adds `trg_messages_before_update_guard`, removes `public.messages` from `supabase_realtime`, and pins `private` in `send_exchange_message`. **Ordering dependency:** `#31` + `#32` must execute sequentially (`#30 -> #31 -> #32`).
  - `#33` adds 5 operational indexes (`CREATE INDEX IF NOT EXISTS`), tightens `user_blocks` SELECT/DELETE RLS policies (`DROP POLICY IF EXISTS`), adds `trg_user_blocks_revoke_location_shares`, creates the 5 Day 6–7 trust RPCs, and adds `is_counterparty_blocked_by_me` to `_build_conversation_summary` (`#31` dependency!) and `_build_my_match_request_payload` (`#31` dependency!).
  - `#34` (`SEC-DB-01`) revokes direct `user_blocks` privileges and legacy `submit_user_report(UUID, ...)` `EXECUTE` from `PUBLIC`/`anon`/`authenticated` and asserts invariants inline via `DO $$`.
  - `#35` (`SEC-DB-02`) replaces `block_counterparty` and `submit_counterparty_report` and asserts `SEC-DB-01` invariants inline. **Ordering dependency:** `#33` -> `#34` -> `#35` must ship atomically together so no window exposes `#33` without `SEC-DB-01`/`SEC-DB-02`.
- **Re-Run & Transaction Safety:** Migrations `#30`–`#35` contain **zero** top-level `BEGIN;`/`COMMIT;` blocks, **zero** unguarded `CREATE TABLE`/`CREATE INDEX`/`CREATE POLICY`, **zero** unpinned `SECURITY DEFINER` functions, and **zero** destructive data deletions (`DROP POLICY` removes only obsoleted direct-access `messages_*` policies and replaced policies).

---

## 5. Part E — Verification Coverage Matrix

| Migration Range | Verification Suites (`supabase/tests/`) | Historical Verification Status |
|---|---|---|
| `#1`–`#24` (`202611270001`–`20261210160000`) | Stage 2, Phase 1–7, `overdue_intent_fix`, `notification_permissions`, `35_hardening`, `39_batch1/2`, `40`, `42` | **Executed PASS** on disposable PG 17.12 (`stage4_day6_7_phase4_2` / `4_4`: `24/24` PASS) & Cloud (`stage4_9`) |
| `#25`–`#29` (`M1`–`M6-C`) | `m1`, `m2`, `m6_a`, `m6_b`, `m6_c` SQL + `m6_b_concurrency.ps1`, `m6_c/d_gotrue_aal2*.ps1` | **Executed PASS** on disposable PG 17.12 + PG 15.20 (SQL `m1`–`m6_c`); Kong-specific AAL2 PS1 scripts passed in `32`-mig report (`stage4_day3`), omitted in Kong-less `34/35`-mig runs |
| `#30` (`F-CLD-03 Option A`) | `verify_stage4_3_f_cld_03_blocked_pair.sql` | **Executed PASS** on `35/35` disposable PG 17.12 (`stage4_day6_7_phase4_4`) & Cloud (`stage4_9`) |
| `#31`–`#32` (Day 3 Chat & Remediation) | `verify_day3_conversations_and_chat.sql`, `13_a_fixtures.sql`, `13_a_http_and_aal2.ps1`, `batch2_disputes`, `m1`, `m6_a` | **Executed PASS** on `32/32`, `34/34`, & `35/35` disposable PG 17.12; live Realtime WS verified in `32`-mig Conditional Report (`SEC-07`), not re-run in Phase 4.4 |
| `#33`–`#35` (Day 6–7 + `SEC-DB-01/02`) | `verify_stage4_day6_7_block_and_report.sql`, `verify_stage4_35_hardening.sql`, `39_batch1.sql`, `13_a` SQL/HTTP | **Executed PASS** on `35/35` disposable PG 17.12 + GoTrue + PostgREST (`stage4_day6_7_phase4_4`) |

---

## 6. Part F — Environment Compatibility Assessment

1. **Disposable PostgreSQL `17.12` Target:** **Fully compatible** (`35/35` previously verified end-to-end). Requires `pgcrypto` + `postgis` (`extensions`), `pg_cron` (`pg_catalog`), GoTrue `auth.*`, and `supabase_realtime` publication (present in `public.ecr.aws/supabase/postgres:17.12`).
2. **Existing Protected Local `PostgreSQL 15.20` (`supabase_db_local_exchange`):** `#20`, `#25`, `#28` cleanly guard PG17 `REVOKE MAINTAIN` behind `IF pg_catalog.current_setting('server_version_num')::int >= 170000`, so `#30`–`#35` have zero PG17-only syntax blockers—however, `supabase_db_local_exchange` must remain untouched per protection rules.
3. **Supabase Cloud `PostgreSQL 17.12` (`odfnltinkpjwsafvjbon`):** **Technically compatible** for `#31`–`#35` once deployed together with a fresh `pg_dump` backup. (Native Windows PG `18.4` is not a standalone Supabase runtime due to missing Supabase-managed `auth`/`cron`/`supabase_realtime`/roles.)

---

## 7. Part G — Checksum Integrity & Historical Comparison

- **`#31`–`#35` Pending Chain:** **5 / 5 exact byte-for-byte SHA-256 matches** against prior Day 3 (`A52AC841...`, `C7F1C8C4...`), Phase 1 (`C067794B...`), Phase 4.2 (`9B26BB6F...`), and Phase 4.4 (`FDFA1564...`) reports.
- **`#25`–`#30` Historical Cloud Discrepancy (Explained & Non-Semantic):**
  Disk SHA-256 hashes on `#25`–`#30` differ from Cloud deployment checksums recorded in [`stage4_9_staging_cloud_migration_deployment_report.md`](file:///C:/Projects/LocalExchange/docs/stage4/stage4_9_staging_cloud_migration_deployment_report.md) (`36,681` vs `35,737` on `M1`, etc.). Normalizing `\r\n` -> `\n` in memory proves **6 / 6 exact matches**:
  - `20261211120000`: LF `35,737` B -> `64117266B4B08939477A2E471AA3D172F3B2AFFEE1FD426990BF439AB86FD7DD` (**EXACT MATCH**)
  - `20261211130000`: LF `24,770` B -> `667E1F3F7DE952F09B442E896D51124140D83BB81CB36551E47569ABF6AA2CDB` (**EXACT MATCH**)
  - `20261216150000`: LF `31,344` B -> `F09844B4133B3DF1521BFD73CDC3EBAD006F9AA3E4131270B4E291879C63D537` (**EXACT MATCH**)
  - `20261216160000`: LF `33,421` B -> `C922B69DFF98DBD7C5EEADAA555CD2A182937E942F20EF0CFDB47FF677A6CFB0` (**EXACT MATCH**)
  - `20261216170000`: LF `13,488` B -> `AF91A6B2703296BE299C20A7FFA1AC93871F71AFC4D45D1C531BFBC738DF842A` (**EXACT MATCH**)
  - `20261218000000`: LF `4,205` B -> `FE51B036DF2ABE482282A9BA9030D72A5187842777923223F4A20479FABACD14` (**EXACT MATCH**)
  - **Root cause:** Windows CRLF checkout vs Linux LF authoring; **zero SQL content was modified**. Note `#32`–`#35` remain untracked relative to `HEAD`, and `#31`+`#32` plus `#33`–`#35` must ship together whenever promoted.

---

## 8. Final Verdict & Safety Confirmation

### Verdict: **`READY FOR DISPOSABLE STAGING`**

- **Explicit Read-Only Confirmation:** Zero migrations were applied, zero SQL queries executed, zero Supabase CLI push/deploy commands ran, and `supabase_db_local_exchange` (PG `15.20`), Supabase Cloud `odfnltinkpjwsafvjbon`, native Windows PostgreSQL `18.4`, existing source/migration/test files, Git `HEAD`, stashes, and working-tree modifications remain completely untouched.
