# LocalExchange — Stage 4.11: Two-User Authenticated Cloud RLS Acceptance Report

**Date:** 2026-12-20  
**Workspace:** `C:\Projects\LocalExchange`  
**Cloud Project Reference:** `odfnltinkpjwsafvjbon` (`https://odfnltinkpjwsafvjbon.supabase.co`)  
**Environment:** `APP_ENV=staging` | PostgreSQL `17.12`  
**Final Verdict:** **`PASS WITH CONDITIONS`**

---

## 1. Executive Summary

Both independent staging test accounts authenticated cleanly through the normal Supabase Phone OTP flow on the verified Stage 4.11A staging APK (`com.localexchange.local_exchange`) across two separate Android emulators:

- **Device 1 (`emulator-5554` — User A):** `UserA` (`LEX-MFD6BB`) · Mumbai · `role=user` · `aal=aal1`
- **Device 2 (`emulator-5556` — User B):** `SwapTester` (`LEX-MEFAUF`) · Pune · `role=user` · `aal=aal1`

Across live authenticated Cloud & dual-device acceptance checks, **13 checks PASSED, 0 FAILED, and 6 remain BLOCKED** solely due to strict read-only / zero-moderator test constraints (`disputes=0`, `dispute_assignment_history=0`, `conversations=0`, `messages=0`, `temporary_location_shares=0`, `user_blocks=0`, and `mods=0` on Cloud). Every non-empty Cloud RLS table (`platform_users`, `user_profiles`, `liquidity_intents`, `intent_status_history`, `match_requests`, `match_allocations`, `match_events`, `exchange_sessions`, `location_proposals`, and `audit_logs`), all read-only `F-CLD-03` helper protections, cold-start restoration, **bidirectional logout isolation**, Cloud moderator catalog guards, and full Flutter checks (**`0` analyzer issues, `170/170` tests passed**) succeeded with **zero confirmed defects** and **zero Cloud mutations**.

Because 6 required runtime checks remain blocked without synthetic fixtures or a provisioned moderator account, a full `PASS` is withheld and the verdict is **`PASS WITH CONDITIONS`**.

---

## 2. Independent Authentication & Device Verification

| Check | Device 1 (`emulator-5554` / User A) | Device 2 (`emulator-5556` / User B) | Status |
|---|---|---|---|
| Supabase Phone OTP auth | Requested & verified against `odfnltinkpjwsafvjbon` | Requested & verified against `odfnltinkpjwsafvjbon` | **`PASS`** |
| Home UI & profile hydration | `UserA (LEX-MFD6BB) • Mumbai` (`profile_completed=true`) | `SwapTester (LEX-MEFAUF) • Pune` (`profile_completed=true`) | **`PASS`** |
| JWT session claims | `role=authenticated`, `aal=aal1`, `iss_staging=True`, `active=True` | `role=authenticated`, `aal=aal1`, `iss_staging=True`, `active=True` | **`PASS`** |
| Distinct user identity | `DISTINCT_SUBS=True`, `LEX-MFD6BB != LEX-MEFAUF` | Verified independent | **`PASS`** |
| Logcat credential scan | `JWT=False`, `SB_KEY=False`, `RT=False` | `JWT=False`, `SB_KEY=False`, `RT=False` | **`PASS`** |

---

## 3. Read-Only Cloud Authenticated RLS & `F-CLD-03` Matrix (`13 PASS / 0 FAIL / 6 BLOCKED`)

All queries used each device's own authenticated JWT against `https://odfnltinkpjwsafvjbon.supabase.co` with zero service-role simulation and zero Cloud writes. Notice that `LEX-MFD6BB` (User A) is a historical Stage 4.44.1 counterparty while `LEX-MEFAUF` (User B) is an unrelated user, providing both **positive participant reads** and **negative outsider exclusions** purely read-only:

| Test ID | Target Tables / RPC | User A (`LEX-MFD6BB`) | User B (`LEX-MEFAUF`) | Result |
|---|---|---|---|---|
| `RLS-01` | Own `platform_users`, `user_profiles` | `200/1` (`LEX-MFD6BB`, `Mumbai`) | `200/1` (`LEX-MEFAUF`, `Pune`) | **`PASS`** |
| `RLS-02` | Cross-account `platform_users`, `user_profiles` | Querying `LEX-MEFAUF` -> `200/0` rows | Querying `LEX-MFD6BB` -> `200/0` rows | **`PASS`** |
| `RLS-03` | `liquidity_intents`, `intent_status_history` | Own `200/1` & `200/5`; `neq` -> `200/0` | Own `200/0`; `neq` -> `200/0` | **`PASS`** |
| `RLS-04` | `match_requests`, `match_allocations`, `match_events` | `200/1`, `200/1`, `200/6` | `200/0`, `200/0`, `200/0` | **`PASS`** |
| `RLS-05` | `exchange_sessions` | `200/1` | `200/0` | **`PASS`** |
| `RLS-06-AUDIT` | `audit_logs` (`21` Cloud rows) | `200/0` | `200/0` | **`PASS`** |
| `RLS-06` | `disputes`, `dispute_assignment_history` (`0` Cloud rows) | `200/0` | `200/0` | **`BLOCKED — NO EXISTING FIXTURE`** |
| `RLS-07` | `conversations`, `conversation_participants`, `messages` (`0` rows) | `200/0` | `200/0` | **`BLOCKED — NO EXISTING FIXTURE`** |
| `RLS-08` | `location_proposals` | `200/1` | `200/0` | **`PASS`** |
| `RLS-08-TLS` | `temporary_location_shares` (`0` Cloud rows) | `200/0` | `200/0` | **`BLOCKED — NO EXISTING FIXTURE`** |
| `RLS-09` | `user_blocks` (`0` Cloud rows) | `200/0` | `200/0` | **`BLOCKED — NO EXISTING FIXTURE`** |
| `FCLD03-AUTH-01` | `POST /rest/v1/rpc/is_blocked_pair` | `403` (`42501`) | `403` (`42501`) | **`PASS`** |
| `FCLD03-AUTH-02` | `private.is_blocked_pair` (`Accept-Profile: private`) | `406` (`PGRST106`) | `406` (`PGRST106`) | **`PASS`** |
| `FCLD03-AUTH-03` | `POST /rest/v1/rpc/is_conversation_pair_unblocked` (random UUID) | `200` (`false`) | `200` (`false`) | **`PASS`** |
| `FCLD03-AUTH-04` | `messages_insert_active_non_blocked` runtime INSERT | Not executed (read-only) | Not executed (read-only) | **`BLOCKED — NO EXISTING FIXTURE`** |
| `MOD-AAL-LIVE-01` | Live Cloud moderator `AAL1`/`AAL2` execution (`mods=0`) | `get_my_moderation_capabilities` -> `not_moderator` | `get_my_moderation_capabilities` -> `not_moderator` | **`BLOCKED — NO AUTHORIZED MODERATOR TEST ACCOUNT`** |

---

## 4. Cold-Start & Bidirectional Logout Session Isolation (`PASS`)

| Scenario (`UI-ISO-01..03`) | Observed Evidence | Result |
|---|---|---|
| Cold restart on both devices (`UI-ISO-02`) | `am force-stop` + relaunch restored `LEX-MFD6BB` (`Mumbai`) on `emulator-5554` and `LEX-MEFAUF` (`Pune`) on `emulator-5556`; zero cross-device reuse. | **`PASS`** |
| User A logout (`emulator-5554`) -> User B stays active (`UI-ISO-03` dir 1) | `Sign Out` on `emulator-5554` set `USER_A_PREFS_HAS_JWT=False` and returned to Welcome (`Sign In with Phone OTP`); `emulator-5556` stayed on Home (`LEX-MEFAUF`) and Cloud `GET /rest/v1/platform_users` returned `200/cnt=1` (`LEX-MEFAUF`). | **`PASS`** |
| Re-login User A -> User B logout (`emulator-5556`) -> User A stays active (`UI-ISO-03` dir 2) | After User A re-logged in (`LEX-MFD6BB`, `DISTINCT_SUBS=True`), `Sign Out` on `emulator-5556` set `USER_B_PREFS_HAS_JWT=False` and returned to Welcome (`Sign In with Phone OTP`); `emulator-5554` stayed on Home (`LEX-MFD6BB`) and Cloud `GET /rest/v1/platform_users` + `user_profiles` returned `200/cnt=1` (`LEX-MFD6BB`, `Mumbai`, `profile_completed=true`). | **`PASS`** |

---

## 5. Read-Only Cloud Catalog & Moderator Security Inspection (`PASS`)

Executed via `npx --yes --offline supabase db query --remote --read-only` against `odfnltinkpjwsafvjbon`:

- `applied_migs = 30`, `pub_tables = 26`, `rls_tables = 26`, **`mods = 0`**, `anon_secdef_cnt = 0`, `unsafe_searchpath_cnt = 0`, `ibp_auth_exec = false`, `priv_auth_usage = false`.
- All `11` moderator/admin functions inspected in `pg_proc`:
  - `_current_jwt_aal`: `prosecdef=true`, `search_path=pg_catalog, public, extensions`, `anon_exec=false`, `auth_exec=false`.
  - `admin_list_stale_exchange_disputes`, `admin_reassign_exchange_dispute`, `admin_recover_stale_exchange_dispute`, `claim_exchange_dispute`, `get_moderator_dispute_detail`, `get_moderator_dispute_queue`, `get_my_moderation_capabilities`, `is_admin_user`, `is_moderator_or_admin`, `resolve_exchange_dispute`: all `10` have `prosecdef=true`, `search_path=pg_catalog, public, extensions`, `anon_exec=false`, `references_aal2=true`.
- Live moderator `AAL1`/`AAL2` execution (`MOD-AAL-LIVE-01`) remains **`BLOCKED — NO AUTHORIZED MODERATOR TEST ACCOUNT`** (`mods=0`).

---

## 6. Final Flutter & Workspace Validation (`PASS`)

- `flutter analyze`: **`No issues found! (ran in 117.8s)`** (`ANALYZE_EXIT=0`)
- `flutter test --no-pub -r compact --timeout 30s`: **`170/170` All tests passed!** (`FLUTTER_TEST_EXIT=0`)
- `git --no-pager diff --check`: **`DIFF_CHECK_EXIT=0`**
- `supabase/config.toml` SHA-256: `5D05C9529FCFCD2D40ACDE930CF70FF87A96E3F5DD4E78B3E6B58C6F962BA41E` (unchanged)
- Confirmed defects: **None (`0`)**.
- Zero Cloud writes, zero migrations, zero role/user/Auth/Twilio modifications, and all uncommitted changes preserved.
