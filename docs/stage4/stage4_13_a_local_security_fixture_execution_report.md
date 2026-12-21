# LocalExchange — Stage 4.13A: Isolated Local Security Fixture Execution Report

**Date:** 2026-12-20  
**Test Run ID:** `stage413a_20261220_065243_c0c5d8`  
**Window Start (UTC):** `2026-12-20T06:52:43Z`  
**Workspace:** `C:\Projects\LocalExchange` (Git branch `main`)  
**Target Environment:** **Isolated Local PostgreSQL `17.12` Only** (`odfnltinkpjwsafvjbon` untouched; zero Cloud writes)  
**Final Verdict:** **`PASS`**

---

## 1. Environment & Database Isolation Proof

| Check | Observed Proof |
|---|---|
| Workspace & Git state | `C:\Projects\LocalExchange`, branch `main`, all prior uncommitted edits preserved, `.env` absent, `env.dev.local.json` local dev only |
| Protected `supabase/config.toml` SHA-256 | `5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E` (unchanged) |
| Isolated Docker bridge network | `stage413a_net` (disposable, **0 host ports exposed**) |
| PostgreSQL engine & version | `public.ecr.aws/supabase/postgres:17.12.0.002` — **`PostgreSQL 17.12 on x86_64-pc-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit`** (`server_version_num = 170012`) |
| Isolated Auth & API stack | `public.ecr.aws/supabase/gotrue:v2.199.0` (`stage413a_gotrue`, `200`) + `public.ecr.aws/supabase/postgrest:v16.6` (`stage413a_postgrest`, `200 /rpc/health_ping`), ephemeral random credentials kept in memory |
| Applied schema baseline | `30 / 30` forward-only migrations (`202611270001`–`20261218000000`) |
| Initial baseline counts | `0|0|0|0|0|0|0` (`platform_users|disputes|conversations|messages|user_blocks|temporary_location_shares|audit_logs`) |
| Cloud safety confirmation | Zero Cloud writes, zero Cloud users/moderators created, zero Cloud migrations or Auth changes |

---

## 2. Test Scripts Created (Local Only)

- **Category A (Transactional SQL `BEGIN ... ROLLBACK`):** [verify_stage4_13_a_fixtures.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_fixtures.sql)
- **Category B (Real HTTP GoTrue TOTP + PostgREST + RPC):** [verify_stage4_13_a_http_and_aal2.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_http_and_aal2.ps1)

---

## 3. Category A — Transactional SQL Security Scenarios (`24 / 24 PASS`, Rolled Back to Zero)

Executed in one atomic `BEGIN; ... ROLLBACK;` session on `stage413a_pg17_db` using six synthetic `[STG-FIX]` identities (`SYNTH-FIX-A/B/C`, `SYNTH-MOD-1/2`, `SYNTH-ADMIN-1`) and `[SYNTHETIC_COORD]` coordinates:

| Scenario | Verified Assertions & Observed SQLSTATEs | Result |
|---|---|---|
| **Identity Setup** | `6` synthetic accounts provisioned via `provision_user()` + `update_my_profile()`; consumer roles `A/B/C` confirmed `'user'`/`'active'`. | **`PASS`** |
| **A — Dispute Isolation** | Intent -> match accept -> approved location proposal -> `open_exchange_dispute`: opener `A` & peer `B` see `1` dispute; outsider `C` sees `0`; conversation locks to `read_only`; active `temporary_location_shares` auto-revoked (`current_point = NULL`); self-moderation (`42501`) and unassigned `aal2` resolution (`42501`) denied; admin reassignment writes `dispute_assignment_history`. | **`PASS`** |
| **B — Conversation & Message Isolation** | Privileged-seeded `conversations` + `conversation_participants`: `A` inserts message, `B` reads `1`, outsider `C` reads `0`, unassigned `aal2` `MOD-2` reads `0`; `read_only` conversation rejects insert (`42501`); `DELETE FROM conversations` cascades dependent participants & messages cleanly (`0` rows remaining). | **`PASS`** |
| **C — User Blocking** | `A` inserts `user_blocks` on `B`; `A` sees `1`, `B` & `C` see `0`; `is_conversation_pair_unblocked` returns `false`; blocked insert rejected (`42501`); discovery excludes peer & `create_match_request` denied (`42501`); `public.is_blocked_pair` & `private.is_blocked_pair` denied to `authenticated` (`42501`); client `DELETE` unblocks & restores `is_conversation_pair_unblocked = true` + discovery. | **`PASS`** |
| **D — Temporary Location Privacy** | Pre-match `discover_compatible_intents` snaps `[SYNTHETIC_COORD]` to 6-char geohash cell; `user_profiles` has `0` coordinate columns; `C` sees `0` `location_proposals`; `B` sees only `1` `active` share out of `3` (`active`, clock-expired, `revoked`); `A` sees `3`, `C` sees `0`; `61m` share violates `chk_temp_loc_max_ttl` (`23514`); dispute revokes active share (`B` drops to `0`). | **`PASS`** |
| **E — Message Insert Authorization** | Negative rejections (zero rows persisted): outsider `C` (`42501`), spoofed `sender_user_id` (`42501`), blocked pair (`42501`), `read_only` conv (`42501`), empty body (`23514`), `2001`-char body (`23514`). Positives: valid `[STG-FIX] ping` inserted, duplicate `client_message_id` rejected (`23505`), `A` soft-delete (`deleted_at`) visible to `B`. | **`PASS`** |
| **F — Moderator `AAL2` & Immutability** | `aal1` moderator `claim_exchange_dispute` & `get_moderator_dispute_queue` rejected (`42501`); `aal2` claim + idempotent replay pass; `MOD-1` assignment-scoped reads (`user_profiles`, `location_proposals`, `messages`, `audit_logs`) succeed while unassigned `MOD-2` sees `0` and gets `42501` on detail/resolve; `audit_logs` and `dispute_assignment_history` reject `UPDATE`, `DELETE`, and `TRUNCATE` with `SQLSTATE 42501`. | **`PASS`** |
| **Post-Rollback Verification** | Verified outside transaction: `auth.users | platform_users | intents | allocations | disputes | history | convs | msgs | blocks | shares | audit_logs` = **`0|0|0|0|0|0|0|0|0|0|0`**. | **`PASS`** |

---

## 4. Category B — Real HTTP GoTrue + TOTP `aal2` + PostgREST & Clean DB Recreation (`PASS`)

Executed live HTTP calls against `stage413a_gotrue` and `stage413a_postgrest` backed by `stage413a_pg17_db`:

- **Anon & GoTrue Auth (`CATB_PASS|ANON-DENY`, `GOTRUE-TOTP`):** `GET /platform_users` -> `401`, `POST /rpc/is_blocked_pair` -> `401`; 5 synthetic identities (`A=LEX-3VZL8S`, `B=LEX-VZVRHR`, `C=LEX-W5DS9S`, `M1=LEX-NQJ72K`, `M2=LEX-NJFFDB`) provisioned cleanly and `M1`/`M2` verified real GoTrue TOTP `aal2` sessions (`401`/`200`).
- **HTTP Discovery & Live Shares (`HTTP-DISCOVERY`, `HTTP-SCN-D-SHARES`):** `200` coarse zone discovery; `GET /temporary_location_shares` -> `200` (`B=1`, `A=3`, `C=0`).
- **HTTP Message Negatives & Positives (`HTTP-SCN-E-NEG`, `HTTP-SCN-B-E-POS`):** outsider `403/42501`, spoof `403/42501`, empty `400/23514`, length `2001` `400/23514`; valid insert `201`, duplicate `409/23505`, `PATCH deleted_at` `204`, `C` & `MOD-2` read `0` rows.
- **HTTP User Blocks & `F-CLD-03` (`HTTP-SCN-C-FCLD03`, `HTTP-SCN-C-UNBLOCK`):** `POST /user_blocks` `201`, `B`/`C` read `0`, `POST /rpc/is_blocked_pair` `403/42501`, `Accept-Profile: private` `406/PGRST106`, `is_conversation_pair_unblocked` `false`, blocked insert `403/42501`; client `DELETE /user_blocks` `204` restored `is_conversation_pair_unblocked = true`.
- **HTTP Dispute & GoTrue TOTP `aal1`/`aal2` (`HTTP-SCN-A-DISPUTE`, `HTTP-SCN-F-AAL2`):** `open_exchange_dispute` `200`, `C` sees `0`, share auto-revoked (`B=0`), `conv1` rejects insert (`403`); `MOD-1` `aal1` claim rejected (`403/42501`); `MOD-1` `aal2` claim `200`, detail `200`, `MOD-2` `aal2` detail/resolve `403`, `MOD-1` `aal2` resolve `200`.
- **Reversible Cleanup & Isolated DB Discard/Recreate:** Reversible fixtures cleared to `0|0|0` (`blocks|conv2|shares`); disposable containers torn down and recreated cleanly (`RECREATED_CLEAN_BASELINE=0|0|0|0|0|0|0`).

---

## 5. Regression Suites, Flutter Checks & Git Integrity (`PASS`)

| Suite / Check | Result | Details |
|---|---|---|
| Clean Recreated PG `17.12` SQL Regression Suites (`13/13`) | **`PASS`** | `verify_stage2_schema`, `verify_stage4_3_f_cld_03_blocked_pair`, `verify_stage4_35_hardening`, `verify_stage4_39_batch1`, `verify_stage4_39_batch2_disputes`, `verify_stage4_40_intent_idempotency`, `verify_stage4_42_idempotency_retention`, `verify_stage4_45_m1_moderator_hardening`, `verify_stage4_45_m2_moderator_rpcs`, `verify_stage4_45_m6_a_authorization_remediation`, `verify_stage4_45_m6_b_moderator_reassignment_and_recovery`, `verify_stage4_45_m6_c_detail_truncation_metadata`, and `verify_stage4_13_a_fixtures` — **`13/13` exit `0`**, `POST_SUITE_BASELINE=0|0|0|0|0|0|0`, `LEFTOVER_STAGE413A_CONTAINERS=NONE` |
| `flutter analyze` | **`PASS`** | `No issues found! (ran in 208.1s)` (`ANALYZE_EXIT=0`) |
| `flutter test --no-pub -r compact --timeout 30s` | **`PASS`** | `170 / 170` All tests passed! (`FLUTTER_TEST_EXIT=0`, `0` skipped, `0` failed) |
| `git --no-pager diff --check` | **`PASS`** | Exit `0`; all prior uncommitted work preserved |
| Newly Identified Defects | **`None (0)`** | *(Note: confirmed existing Stage 4.12 gaps remain unchanged — `conversations` and `temporary_location_shares` have no client creation RPC yet, requiring privileged setup in Category B.)* |

---

## 6. Stage 4.13A Completion Status

Stage 4.13A is **complete (`PASS`)** on isolated local PostgreSQL `17.12`. Per Section 12, execution stops here without proceeding to Stage 4.13B/4.13C, modifying Supabase Cloud, deploying migrations, or committing Git changes.
