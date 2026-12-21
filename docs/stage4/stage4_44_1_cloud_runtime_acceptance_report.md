# LocalExchange — Stage 4.44.1 Cloud Runtime Acceptance Report

**Stage:** Stage 4.44.1 — Two-User Phone OTP, Identity, Session & Exchange Lifecycle E2E Verification  
**Target Supabase Project:** `odfnltinkpjwsafvjbon` (`praasad1305's Project` · `production` Cloud)  
**App Build Profile:** `env.cloud.local.json` (`APP_ENV=staging`, debug APK installed on Android emulators)  
**Test Devices:**  
- **User A:** `emulator-5554` (`UserA`, `LEX-MFD6BB`, platform prefix `58e3793d`, auth prefix `81b155c8`)  
- **User B:** `emulator-5556` (`UserB`, `LEX-RJM9SD`, platform prefix `aa306620`, auth prefix `fe8671d0`)  
**Expected Git HEAD:** `4874f3c4e004257d938a66eba182c94e96ad567a` (verified unchanged)

---

## 1. Executive Summary & Overall Verdicts

| Area | Status | Summary Evidence |
|---|---|---|
| Environment, Analyze & Unit/Widget Tests | **PASS** | `APP_ENV=staging` targeting `odfnltinkpjwsafvjbon`; `flutter analyze` exit `0`; `flutter test` `110/110` passed; `flutter build apk --debug --dart-define-from-file=env.cloud.local.json` exit `0`. |
| Phase 1 — Identity & Profile Hydration (`#1–#6`) | **PASS** | Both users authenticated via manual Phone OTP; distinct `LEX-*` IDs (`LEX-MFD6BB`, `LEX-RJM9SD`), distinct platform/auth UUIDs, `auth_cnt = pu_cnt = up_cnt = 2` (zero duplicate profiles). |
| Phase 2 — Navigation, Cold Restart, Sign-Out & Re-Login (`#1–#7`) | **PASS** | Profile navigation, `am force-stop` cold restart restoration without login flash, User A sign-out (`SignOutScope.global` + local clear) leaving User B unaffected, and User A manual Phone OTP re-login with zero cross-account data bleed. |
| Phase 3 — Pre-Exchange Cloud Baseline | **PASS** | Both accounts `active`; `0` intents, `0` match requests, `0` allocations, `0` sessions, `0` disputes, `0` idempotency keys prior to Phase 4. |
| Phase 4 Step 1 — Create Liquidity Intents | **PASS** | User A created `Have Cash -> Need UPI` (`₹200` / `20000` paise, `d2270723`); User B created `Have UPI -> Need Cash` (`₹150` / `15000` paise, `9f381781`) in `Bandra West, Mumbai` (`approx_geohash = te7u3m`, `3000m`, `status = active`, `version = 1`). |
| Phase 4 Step 2 — Discovery, Match Request & Atomic Accept | **PASS** | User B discovered `d2270723` (`< 1 km`, coarse zone only, zero PII/exact coords), sent `₹100` (`10000` paise) match request (`3aecd573`, `status = pending`, `0` reservations). User A confirmed accept -> single `match_allocations` row (`846bb90c`, `reserved`), both intents updated atomically to `partially_allocated` (`version = 2`, `reserved_amount_paise = 10000`), session `coordinating`. |
| Phase 4 Step 3 — Meeting Proposal, Approval & Location Privacy | **PASS** | User A proposed attested public landmark (`Bandra Railway Station West Concourse`, `d523cc66`, `alloc = meeting_proposed`, `sess = coordinating`); User A could only withdraw (no self-approve). User B approved -> `d523cc66 = approved`, `sess = meeting_agreed`, `agreed_location_proposal_id` & `scheduled_meet_at` set, `alloc = meeting_confirmed`. |
| Phase 4 Step 4 — Dual Completion & Reputation | **PASS** | Single confirmation by User A set `cash_provider_confirmed_at` (`alloc = in_progress`, `sess = awaiting_dual_confirmation`, `completed_amount_paise = 0`, `rep_cnt = 0`). Second confirmation by User B finalized `alloc = completed`, `sess = completed`, `completed_amount_paise = 10000`, `reserved_amount_paise = 0` on both intents, `reputation_events = 2` (`exchange_completed`, `delta_completed = 1`), and `user_profiles.completed_exchanges_count = 1` for both users. |
| F-07 & Intent Lifecycle (`Pause / Resume / Update / Cancel`) | **PASS** | User B paused (`partially_allocated -> paused`), resumed (`paused -> partially_allocated`), and reduced requested amount `₹150 -> ₹100` (`update_my_liquidity_intent`) -> intent transitioned to `completed` (`remaining = 0`, `reserved = 0`, `completed = 10000`, `version = 6`). User A paused (`version = 4`) and cancelled (`version = 5`, `completed_amount_paise = 10000` preserved). |
| Step 5 — UI Double-Tap Guard, Offline Retry & SHA-256 Idempotency | **PASS (Partial) / NOT VERIFIED (Dropped-Response Replay)** | Rapid double-tap on `Pause Intent` emitted only 1 RPC (`b6c6b7dc`); offline `Cancel Intent` surfaced `"Unable to reach server. Check your internet connection."` with zero mutation, then succeeded once (`f1554c20`) after connectivity restored. All `13` Cloud `idempotency_keys` rows use 64-char SHA-256 hashes with 24h TTL. Dropped-response server replay (`same key + payload` / conflict) via proxy interception was **not** run in the uninstrumented UI (already verified locally in Stages 4.40/4.42 SQL & Flutter suites). |
| Dispute Opening & Cancellation Release (Cloud E2E) | **NOT VERIFIED / BLOCKED (Mod Resolution)** | `Open Dispute` UI control was observed active post-venue confirmation (`meeting_agreed` and `awaiting_dual_confirmation`), and `Cancel & Release Reservation` was observed active prior to completion, but neither was triggered in this clean-completion E2E run to avoid leaving an unresolvable `disputed` hold (`moderator` accounts = `0`, moderator resolution **BLOCKED**). |
| Cloud Integrity, Security, Cron & Preservation | **PASS** | `mig_cnt = 24`, `rls_cnt = 25/25`, `maintain_cnt = 0`, `pg_cron` jobs active & error-free (`jobid=1`: `5786/5786`; `jobid=2`: `4/4`), `audit_logs` consistent (`17` entries), `config.toml` SHA-256 and Git `HEAD` untouched. |

---

## 2. Pre-Check & Environment Evidence

- **Git HEAD:** `4874f3c4e004257d938a66eba182c94e96ad567a`
- **`git diff --check`:** exited with code `0`
- **`supabase/config.toml` SHA-256:** `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A`
- **Cloud Migrations:** `24` recorded in `supabase_migrations.schema_migrations`
- **`env.cloud.local.json` flags:** `APP_ENV: staging`, `APP_NAME: LocalExchange`, project match `odfnltinkpjwsafvjbon = True`, `Is_localhost = False`, `Has_ANON_KEY = True`, `Has_LIVEKIT_WSS_URL = False`
- **`flutter analyze`:** `No issues found!` (`exit 0`)
- **`flutter test` (proxy-bypassed loopback):** `110/110` passed (`exit 0`)
- **APK Build:** `flutter build apk --debug --dart-define-from-file=env.cloud.local.json` (`exit 0`)

---

## 3. Phases 1–3 Verification (Identity, Session Persistence & Baseline)

### Phase 1 — Identity & Profile Hydration (`PASS`)
- **User A (`emulator-5554`):** `public_id = LEX-MFD6BB`, `pid_prefix = 58e3793d`, `auth_prefix = 81b155c8`, `role = user`, `account_status = active`, `display_name = UserA`, `preferred_city = Mumbai`, `profile_completed = true`, `reliability_tier = new`, initial `completed_exchanges_count = 0`.
- **User B (`emulator-5556`):** `public_id = LEX-RJM9SD`, `pid_prefix = aa306620`, `auth_prefix = fe8671d0`, `role = user`, `account_status = active`, `display_name = UserB`, `preferred_city = Pune`, `profile_completed = true`, `reliability_tier = new`, initial `completed_exchanges_count = 0`.
- **Separation:** `58e3793d != aa306620` and `81b155c8 != fe8671d0`; Cloud counts `auth_cnt = 2`, `pu_cnt = 2`, `up_cnt = 2` (zero duplicate profiles).

### Phase 2 — Navigation, Cold Restart, Sign-Out & Re-Login (`PASS`)
1. **Tab Navigation:** Home -> Profile -> Home verified on `emulator-5554`.
2. **Cold Restart (`am force-stop com.localexchange.local_exchange`):** Both emulators restored directly to their respective authenticated Home shells (`Platform identity provisioned (LEX-MFD6BB)` on `emulator-5554`; `Platform identity provisioned (LEX-RJM9SD)` on `emulator-5556`) with zero login flash or cross-account leakage.
3. **Sign-Out Isolation:** Tapping `Sign Out` on `emulator-5554` revoked the server session (`Signing out user with scope: global`, `[INFO][SupabaseAuthRepository] User signed out`) and navigated to the Welcome / Phone Sign-In flow while `emulator-5556` remained authenticated as `UserB (LEX-RJM9SD)`.
4. **Re-Authentication:** Manual Phone OTP sign-in by User A restored `UserA (LEX-MFD6BB)` cleanly on `emulator-5554` with `auth_cnt = pu_cnt = up_cnt = 2` unchanged and zero User B state leakage.

### Phase 3 — Clean Cloud Baseline (`PASS`)
Before creating intents: `auth_cnt = 2`, `pu_cnt = 2`, `up_cnt = 2`, `intents_cnt = 0`, `mr_cnt = 0`, `alloc_cnt = 0`, `sess_cnt = 0`, `rep_cnt = 0`, `idem_cnt = 0`.

---

## 4. Phase 4 Step-by-Step Lifecycle & Cloud State Transitions

### Step 1 — Create Liquidity Intents (`PASS`)
- **UI Actions:**
  - User A (`emulator-5554`): `Have Cash -> Need UPI`, `₹200` (`20000` paise), `Bandra West, Mumbai`, `Within 3 km`, `Next 24 hours` -> `Publish Intent`. Logcat: `Created liquidity intent (d...)`.
  - User B (`emulator-5556`): `Have UPI -> Need Cash`, `₹150` (`15000` paise), zone changed `Kothrud, Pune -> Bandra West, Mumbai`, `Within 3 km` -> `Publish Intent`. Logcat: `Created liquidity intent (9f...)`.
- **Cloud State After Step 1:**
  - `d2270723` (`LEX-MFD6BB`): `have=cash`, `need=upi`, `requested=20000`, `reserved=0`, `completed=0`, `remaining=20000`, `status=active`, `approx_geohash=te7u3m`, `version=1`.
  - `9f381781` (`LEX-RJM9SD`): `have=upi`, `need=cash`, `requested=15000`, `reserved=0`, `completed=0`, `remaining=15000`, `status=active`, `approx_geohash=te7u3m`, `version=1`.
  - `idempotency_keys`: `c962e64a` (`LEX-MFD6BB`) & `6b4c5bfa` (`LEX-RJM9SD`) for `create_my_liquidity_intent`, `hash_len = 64`, `status = completed`.

### Step 2 — Discovery, Match Request & Atomic Accept (`PASS`)
1. **Discovery (`emulator-5556`):** Matching against User B's `Have UPI -> Need Cash (₹150)` intent returned `1 compatible intent(s) found`: `UserA (LEX-MFD6BB) | Has Cash -> Needs UPI | 200 rupees | Bandra West, Mumbai • < 1 km | New Member • 0 completed`. Phone numbers, UPI IDs, auth UIDs, and exact coordinates were absent.
2. **Send Match Request (`emulator-5556`):** Sent partial request for `₹100` (`10000` paise). Logcat: `Created match request (3aecd573-c0c1-472b-90cf-904e914f1451)`.
   - **Pre-Accept Cloud State:** `mr_prefix = 3aecd573`, `requester = LEX-RJM9SD`, `target = LEX-MFD6BB`, `proposed_amount_paise = 10000`, `status = pending`, `alloc_cnt = 0`, `total_reserved_paise = 0`.
3. **Accept & Atomic Allocation (`emulator-5554`):** Confirmed `Accept Match & Reserve Capacity?`. Logcat: `Match request accept completed (3aecd573-c0c1-472b-90cf-904e914f1451)`.
   - **Post-Accept Cloud State:**
     - `alloc_cnt = 1` (`846bb90c`, `allocated_amount_paise = 10000`, `alloc_status = reserved`, `mr_status = converted_to_allocation`, `sess_status = coordinating`).
     - User A intent `d2270723`: `requested=20000`, `reserved=10000`, `completed=0`, `remaining=10000`, `status=partially_allocated`, `version=2`.
     - User B intent `9f381781`: `requested=15000`, `reserved=10000`, `completed=0`, `remaining=5000`, `status=partially_allocated`, `version=2`.
     - `idempotency_keys`: added `1a5c591c` (`create_match_request`) and `e114e486` (`respond_to_match_request`), both `hash_len = 64`.

### Step 3 — Meeting Proposal, Approval & Privacy (`PASS`)
1. **Proposal (`emulator-5554`):** Selected public preset `Bandra Railway Station West Concourse`, attested public-place checkbox, submitted. Logcat: `Proposed public meeting point for allocation (846bb90c-...)`.
   - **Pre-Approval State:** User A UI showed `Waiting for LEX-RJM9SD to approve or reject this venue` with only `Withdraw Proposal` available (no self-approve). User B UI showed `Approve Venue` / `Reject`. Cloud DB showed `prop_prefix = d523cc66`, `prop_status = proposed`, `is_public_place_attested = true`, `sess_status = coordinating`, `alloc_status = meeting_proposed`.
2. **Approval (`emulator-5556`):** Approved via `Approve Meeting Location? -> Confirm Approve`. Logcat: `Meeting proposal approve completed (d523cc66-73fa-4aaa-96bc-3f7ce5ce66e9)`.
   - **Post-Approval Cloud State:** `prop_status = approved`, `sess_status = meeting_agreed`, `agreed_prop = d523cc66`, `has_meet_at = true`, `alloc_status = meeting_confirmed`. Exact landmark details became active inside both participants' agreed meeting cards (`Session Status: Meeting agreed`), after remaining excluded from public discovery (`te7u3m`, `< 1 km`).
   - `idempotency_keys`: added `6a343b4f` (`propose_meeting_point`) and `ec2d3b0b` (`respond_to_meeting_proposal`), `hash_len = 64`.

### Step 4 — Dual Completion & Reputation (`PASS`)
1. **First Confirmation (`emulator-5554`, User A):** Confirmed `Confirm Offline Exchange Completed?`. Logcat: `Recorded completion confirmation for allocation (846bb90c-...)`.
   - **Intermediate Single-Confirmed Cloud State (verified before User B acted):** `alloc_status = in_progress`, `sess_status = awaiting_dual_confirmation`, `cash_confirmed = true`, `upi_confirmed = false`, `rep_cnt = 0`; both intents remained `partially_allocated` with `completed_amount_paise = 0` and `reserved_amount_paise = 10000`. Confirmed single confirmation cannot finalize completion.
2. **Second Confirmation (`emulator-5556`, User B):** UI showed `Peer Confirm: Confirmed (11 Dec 2026, 16:36)` before confirming. Confirmed `Confirm Completed`. Logcat: `Recorded completion confirmation for allocation (846bb90c-...)`.
   - **Final Completed Cloud State:**
     - `match_allocations` (`846bb90c`): `status = completed`, `cash_confirmed = true`, `upi_confirmed = true`, `has_completed_at = true`.
     - `exchange_sessions`: `status = completed`.
     - User A intent `d2270723`: `requested=20000`, `reserved=0`, `completed=10000`, `remaining=10000`, `status=partially_allocated`, `version=3`.
     - User B intent `9f381781`: `requested=15000`, `reserved=0`, `completed=10000`, `remaining=5000`, `status=partially_allocated`, `version=3`.
     - `reputation_events`: `2` rows (`LEX-MFD6BB`, `LEX-RJM9SD`), both `event_type = exchange_completed`, `delta_completed = 1`, `delta_cancelled = 0`, `delta_disputed = 0`, `is_verified_platform_event = true`.
     - `user_profiles`: `completed_exchanges_count = 1`, `cancelled_allocations_count = 0` for both `LEX-MFD6BB` and `LEX-RJM9SD`.
     - `idempotency_keys`: added `6b7fb80c` (`LEX-MFD6BB`) and `942fb2cb` (`LEX-RJM9SD`) for `confirm_exchange_completion`, `hash_len = 64`.

---

## 5. Intent Lifecycle Hardening (F-07) & Step 5 Idempotency Checks

1. **User B Intent `9f381781` (`Pause -> Resume -> Update to Completed`, PASS):**
   - `Pause Intent` -> `partially_allocated -> paused`; `Resume Intent` -> `paused -> partially_allocated`.
   - `Edit Intent Details` (`150 -> 100` INR, equal to `completed_amount_paise = 10000` with `reserved = 0`) -> **F-07 verified live on Cloud**: `partially_allocated -> completed`, `remaining_amount_paise = 0`, `reserved_amount_paise = 0`, `completed_amount_paise = 10000`, `version = 6`.
2. **Double-Tap UI Prevention (`emulator-5554`, PASS):**
   - Rapid double-tap on `Pause Intent` for `d2270723` issued a single `pause_my_liquidity_intent` call (`b6c6b7dc`), advancing `version` from `3 -> 4` (`paused`), with zero duplicate audit/idempotency records.
3. **Offline Failure -> Online Retry (`emulator-5554`, PASS):**
   - Disabling emulator Wi-Fi and mobile data before tapping `Confirm Cancel` surfaced `"Unable to reach server. Check your internet connection."` while preserving `d2270723` at `paused` (`version = 4`).
   - Re-enabling connectivity and retrying `Cancel Intent` succeeded once (`f1554c20`, `cancel_my_liquidity_intent`), advancing `d2270723` to `status = cancelled` (`version = 5`, `completed_amount_paise = 10000` preserved, `reserved_amount_paise = 0`).
4. **Cloud SHA-256 `idempotency_keys` Evidence (`PASS`):**
   - All `13` rows recorded across the session have `hash_len = 64` (SHA-256), `status = completed`, and `expires_at > created_at`.
5. **Unverified Runtime Edge Cases (`NOT VERIFIED` / `BLOCKED`):**
   - Live Cloud server-side replay under a **dropped HTTP-200 response** (and conflicting-payload mismatch with the same UUID) was not induced in the uninstrumented UI run (`NOT VERIFIED` on Cloud runtime; previously verified across PostgreSQL regression/concurrency suites in Stages 4.40 & 4.42 and Flutter unit tests).
   - Participant dispute opening (`open_exchange_dispute`) UI button was confirmed enabled at the `meeting_agreed` and `awaiting_dual_confirmation` stages, and not invoked during this happy-path run (`NOT VERIFIED` in Cloud runtime); moderator dispute resolution (`resolve_exchange_dispute`) remains **BLOCKED** pending provisioning of an authorized moderator account (`mod_cnt = 0`).

---

## 6. Post-Test Cloud Database, Security, Cron & Workspace Preservation

| Check | Observed Cloud / Workspace Result | Status |
|---|---|---|
| Schema Migrations | `24` rows in `supabase_migrations.schema_migrations` | **PASS** |
| Domain Row-Level Security | `25` / `25` public domain tables have `rowsecurity = true` | **PASS** |
| PG17 `MAINTAIN` Restrictions | `0` `MAINTAIN` privileges granted to `authenticated`, `anon`, or `PUBLIC` across all public tables | **PASS** |
| `pg_cron` Job #1 (`lex_expire_stale_lifecycle_records`, `* * * * *`) | `active = true`, `5786` runs, `5786` succeeded, `0` non-succeeded | **PASS** |
| `pg_cron` Job #2 (`lex_cleanup_expired_idempotency_keys`, `0 * * * *`) | `active = true`, `4` runs, `4` succeeded, `0` non-succeeded | **PASS** |
| Post-Test Domain Totals | `auth_cnt=2`, `pu_cnt=2`, `up_cnt=2`, `intents_cnt=2` (`1 completed`, `1 cancelled`), `mr_cnt=1`, `alloc_cnt=1` (`completed`), `sess_cnt=1` (`completed`), `rep_cnt=2`, `disp_cnt=0`, `idem_cnt=13`, `audit_logs=17` | **PASS** |
| Git & `config.toml` Preservation | `HEAD = 4874f3c4e004257d938a66eba182c94e96ad567a`, `git diff --check` exit `0`, `config.toml` SHA-256 = `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A`, `24` local migration files | **PASS** |
