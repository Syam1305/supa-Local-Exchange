# LocalExchange — January 10 MVP Sprint
## Day 1: Complete Project Status and Gap Audit

- **Audit Date:** 2026-12-20
- **Target Deadline:** 2027-01-10 (21 remaining build days, ~5–6 hrs/day = ~105–126 hrs capacity)
- **Workspace:** `C:\Projects\LocalExchange` (Git branch: `main`, READ-ONLY audit — 0 source/Cloud edits)
- **SDK & Stack:** Flutter `3.44.8` / Dart `3.12.2`, Supabase PostgreSQL `17.12` + PostGIS `3.3.7` + `pg_cron 1.6.4`, Android (`minSdk 24`, `targetSdk`/`compileSdk 36`)
- **Static & Unit Checks:** `flutter analyze` **0 issues** (`ANALYZE_EXIT=0`), `flutter test` **170 / 170 passed** (`0` failed, `0` skipped across 32 test files), `git diff --check` **exit 0**

---

## 1. Executive Summary

LocalExchange has a **production-hardened, security-audited core** covering Phone OTP authentication, identity/profile onboarding (`LEX-XXXXXX`), Cash ↔ UPI liquidity intent management, privacy-preserving coarse-zone Map/List discovery, atomic match requests and capacity reservations, public venue meeting proposals, dual-confirmation offline completion, dispute filing, and an AAL2-gated moderator workspace backed by **30 applied Supabase migrations** and **26/26 RLS-enabled tables**.

However, the app is **NOT yet feature-complete for a real-user Android MVP launch** on January 10, 2027. Three high-impact user-facing modules have database schemas/RLS policies on the backend but **incomplete RPCs and zero Flutter UI**:
1. **In-app Peer Text Chat** (`conversations`, `conversation_participants`, `messages`): missing client/auto conversation creation (`GAP-01`) and zero Flutter chat UI.
2. **Trust & Safety User Actions** (`user_blocks`, `submit_user_report`, `reputation_events`): backend controls exist, but zero Flutter UI exists to block/unblock a peer, report abuse, or view reputation history.
3. **Temporary Live Meetup Location Sharing** (`temporary_location_shares`): missing client start/ping/stop RPCs (`GAP-02`) and zero Flutter live-share UI.

Additionally, **Push Notifications (`FCM` / `device_tokens`)**, **Google Places Venue Picker** (currently 5 hardcoded city presets in `PublicVenuePresets`), **separate Production Supabase environment (`env.prod.local.json`)**, **fresh release `.aab` verification**, and **Cloud runtime verification for empty/moderator tables (Gate 2 -> Gate 3)** must be completed before launch.

---

## 2. Verification & Repository Health Baseline

| Check | Command / Scope | Observed Result |
|---|---|---|
| Static Analysis | `flutter analyze` | `No issues found! (ran in 19.8s)` (`exit 0`) |
| Flutter Tests | `flutter test --no-pub -r json --timeout 30s` | `170` passed, `0` failed, `0` skipped (`32` test files; repository/HTTP-mocked) |
| Dependencies | `flutter pub outdated --no-transitive` | All current dev deps up-to-date; 4 patch/minor direct upgrades available (`geolocator 14.2.0`, `go_router 18.2.1`, `supabase_flutter 2.18.5`, `google_maps_flutter 2.20.1`) |
| SQL Verification Suites | `supabase/tests/*.sql` (13 suites in Stage 4.13A) | `13 / 13` passed on isolated PG `17.12` |
| Backup & Restore | Stage 4.13B Gate 1 | Fresh Cloud dump (`1,564,378` bytes) restored to PG `17.12` (`exit 0`, `0` errors, `16/16` row-count parity) |
| Git Hygiene | `git status --short` & `git --no-pager diff --check` | `exit 0`; 30 modified tracked files + untracked Stage 4.39–4.46 migrations/moderation/tests/docs (strictly preserved) |

---

## 3. Domain-by-Domain Feature Audit

### 3.1 Complete (`COMPLETE`)
1. **Architecture, Routing, Theme & Config Hardening:**
   - Clean feature-first layout (`lib/app`, `lib/core`, `lib/features/*`, `lib/services`).
   - `GoRouter 18.1.4` (`app_router.dart`) with `StatefulShellRoute.indexedStack` (5 tabs: Home, Intents, Matches, Profile, Settings) and auth/onboarding/profile/MFA redirect guards.
   - `EnvConfig` (`env_config.dart`) enforces HTTPS in staging/production/release, rejects `development` fallback in release builds, blocks `service_role`/`sb_secret_` keys, supports `ALLOWED_SUPABASE_HOSTS`, and disables `/diagnostics` in production/release.
   - `AppLogger` redacts Indian mobile numbers and JWTs; `IdempotencyKeyManager` & SQL `idempotency_keys` protect mutations.
2. **Authentication & Session Management:**
   - Phone OTP (`signInWithOtp`, `verifyOTP`) in `SupabaseAuthRepository`, cold-start restore, offline `SignOutScope.local` fallback, `PGRST301`/JWT expiry handling (`AuthFailureException`), bidirectional multi-device logout isolation verified on staging (`Stage 4.11`).
3. **Profile & LocalExchange Identity:**
   - `provision_user()` + `update_my_profile()`, server-issued `LEX-XXXXXX` ID, mandatory onboarding (`IdentitySetupScreen`, `ProfileFormScreen`), profile edit, Profile screen showing private auth phone locally + server reliability standing.
4. **Liquidity Intent Management:**
   - `MyIntentsScreen`, `CreateIntentScreen` (with Review step, approximate locality hubs `LocalityPresets`, INR ₹100–₹2,00,000, radius 500m–25km, validity, notes), `IntentDetailScreen` (edit, Pause/Resume, Cancel, history), idempotency + SHA-256 request hashing.
5. **Matching, Allocations & Exchange Lifecycle:**
   - `MatchesHubScreen` & `MatchRequestDetailScreen`: `create_match_request`, `respond_to_match_request` (accept/reject/withdraw with atomic reservation hold), `propose_meeting_point`, `respond_to_meeting_proposal` (approve/reject/withdraw), dual `confirm_exchange_completion`, `cancel_allocation` (with late-cancel check), `open_exchange_dispute` (`OpenDisputeSheet`), overdue indicators, `pg_cron` (`2` jobs) + `expire-stale-allocations` Edge Function.

### 3.2 Partially Complete (`PARTIALLY_COMPLETE`)
1. **Google Maps & Venue Location Selection:**
   - *Working:* `DiscoverIntentsScreen` + `DiscoveryMapView` show privacy-safe ~1.1 km snapped coarse zones, clustered markers, 650m circles, explicit opt-in foreground GPS (`GeolocatorDeviceLocationService`, never auto-requested, never uploaded to Supabase).
   - *Gap:* `ProposeMeetingSheet` relies on 5 hardcoded `PublicVenuePresets` (4 cities) + manual place/address fields reusing preset coordinates instead of an interactive Google Places / map pin picker for arbitrary safe public venues.
2. **Conversations & Text Messaging:**
   - *Working:* `conversations`, `conversation_participants`, `messages` schema + RLS + `F-CLD-03` bilateral block gate + automatic `read_only` freeze on dispute + moderator read-only projection in `ModeratorDisputeDetailScreen`.
   - *Backend Gap (`GAP-01`):* `respond_to_match_request('accept')` does not create a `conversations` row or `conversation_participants` rows; `authenticated` has `SELECT`-only on `conversations` & `conversation_participants` with no creation RPC.
   - *Flutter Gap:* Zero peer chat repository, provider, Realtime subscription, or `ExchangeChatScreen`.
3. **Temporary Live Location Sharing:**
   - *Working:* `temporary_location_shares` table, max 60m TTL `CHECK`, RLS scoping active-only shares to counterparty, auto-revocation on dispute open/resolve.
   - *Backend Gap (`GAP-02`):* Zero client RPCs to start, update coordinates, or stop sharing (`authenticated` has `SELECT`-only).
   - *Flutter Gap:* Zero UI/map overlay in `MatchRequestDetailScreen` to toggle or view peer live meetup location.
4. **User Blocking & Reporting:**
   - *Working:* `user_blocks` table + `authenticated` INSERT/SELECT/DELETE + `private.is_blocked_pair` + block enforcement in discovery/matches/chat; hardened `submit_user_report` RPC (`20261209154000`).
   - *Flutter Gap:* Zero UI/repositories to block/unblock a peer, list blocked users, or submit/view safety reports (`user_reports`).
5. **Reputation System:**
   - *Working:* Server `reputation_events`, `reliability_tier`, and exchange counters update automatically and show summary badges on Profile and Match cards.
   - *Flutter Gap:* No `reputation_events` timeline screen explaining reliability changes.
6. **Moderator & Dispute Tooling (`BLOCKED` in live Cloud / `PARTIALLY_COMPLETE` for admin recovery UI):**
   - *Working:* M1/M2/M6-A/M6-B/M6-C database RPCs + Flutter Moderator Dashboard/Queue/Detail/Resolve/MFA Gate (`AAL2`) pass all local PG 17 & 170 Flutter tests.
   - *Gaps:* (a) `mods = 0` and `disputes = 0` on staging Cloud (`MOD-AAL-LIVE-01`, `RLS-06` blocked until owner-approved canary/Stage 4.13B); (b) Admin stale-dispute RPCs (`admin_list_stale_exchange_disputes`, `admin_reassign_exchange_dispute`, `admin_recover_stale_exchange_dispute`) have no Flutter admin UI yet.
7. **Android Build & Release Configuration:**
   - *Working:* `android/app/build.gradle.kts` (`minSdk 24`, R8 `isMinifyEnabled=true`, `isShrinkResources=true`, release signing guard, `proguard-rules.pro`, `allowBackup=false`, `data_extraction_rules.xml`), upload keystore exists at `C:\LocalExchangeSigning\localexchange-upload.jks`, `android/key.properties` sets signing keys + `MAPS_API_KEY`.
   - *Gaps:* (a) No `env.prod.local.json` (`False`) or separate production Supabase project configured yet; (b) `app-release.apk` on disk dates to `2026-12-17` (pre-Stage 4.2 migration); no post-M7.1.1 release `.aab` build or `apksigner` / `jarsigner` check completed yet; (c) `MAPS_API_KEY_RELEASE` not split from debug `MAPS_API_KEY`.
8. **Shell Placeholder Naming (Minor Hygiene):**
   - `HomePlaceholderScreen`, `ProfilePlaceholderScreen`, `SettingsPlaceholderScreen` contain production logic under placeholder class/file names.

### 3.3 Not Implemented (`NOT_IMPLEMENTED`)
1. **Push Notifications (FCM):** `device_tokens` and `notification_events` tables exist, but `pubspec.yaml` lacks Firebase Messaging, Flutter lacks token registration/deep-linking, and no worker dispatches `notification_events`.
2. **Appeals System:** `appeals` table + RLS exist in `202611270004`, with zero client/moderator RPCs and zero Flutter UI. *(Recommended: defer to v1.1 post-Jan 10 unless essential.)*
3. **Voice Calling (LiveKit):** `call_sessions` & `call_participants` tables exist and `LIVEKIT_WSS_URL` env key exists, with zero LiveKit SDK, token Edge Function, or call UI. *(Recommended: defer to v1.1 post-Jan 10; ship reliable text chat for MVP.)*

### 3.4 Broken (`BROKEN`)
- **None (`0`)** detected in implemented features (`flutter analyze` `0`, `flutter test` `170/170`, Stage 4.13A `13/13`, Stage 4.13B Gate 1 restore `0` errors). All blocking items are missing/unimplemented flows or unverified Cloud runtime prerequisites.

---

## 4. Security Blockers & Critical Dependencies

1. **Stage 4.13B Gate 2 -> Cloud Acceptance Blockers:**
   - Staging Cloud (`odfnltinkpjwsafvjbon`) currently has `mods = 0`, `disputes = 0`, `conversations = 0`, `messages = 0`, `temporary_location_shares = 0`, `user_blocks = 0`. Notice `supabase` CLI identifies `odfnltinkpjwsafvjbon` as `"environment": "production"` despite Flutter staging config. Do **not** pollute real/production records; validate new chat/share migrations on **isolated local PG 17.12** first, then execute authorized Cloud verification only under explicit owner approval (or on a dedicated disposable staging project).
2. **Separate Production Supabase Project (`env.prod.local.json` missing):**
   - Android release MVP cannot ship pointing at staging. Needs a dedicated production Supabase project, Phone OTP/Twilio credentials, all migrations deployed cleanly, and `env.prod.local.json` with `APP_ENV=production` + `ALLOWED_SUPABASE_HOSTS`.
3. **Google Maps Release Key Restrictions & Play Signing:**
   - Add dedicated `MAPS_API_KEY_RELEASE` restricted to `com.localexchange.local_exchange` + release/Play-signing SHA-1 certificate fingerprint.
4. **End-to-End Dependency Chain:**
   - Client Conversation RPC (`GAP-01`) -> Flutter Chat UI -> Report/Block UI (`user_reports`, `user_blocks`) -> Push Notification triggers (`FCM`) -> Live Location Share RPC (`GAP-02`) + Flutter Map overlay -> Production Release Build & Two-Device Hardware QA.

---

## 5. Recommended Implementation & Scope Decisions for Jan 10 MVP

- **Must-Ship MVP Scope (Complete by Jan 10):** Auth, Profile, Intents, Discovery (+ Google Places / map pin picker upgrade for meeting proposals), Matching/Allocations/Sessions, **Peer Text Chat (`GAP-01` + UI)**, **User Block & Report UI**, **Temporary Meetup Location Sharing (`GAP-02` + UI)**, **FCM Push Notifications**, **Moderator Dispute Resolution (+ Admin recovery ops runbook/UI)**, Production Supabase + Signed `.aab`.
- **Defer to v1.1 (Post-Jan 10) to Protect Reliability:** LiveKit voice calling (`call_sessions`), Self-service `appeals` UI, iOS release, Admin dashboard web UI (manage admin stale recovery via runbook/CLI if time tightens).

---

## 6. Realistic Day-by-Day Backlog (Dec 20, 2026 – Jan 10, 2027, 5–6 hrs/day)

| Day | Date | Focus Area | Concrete Deliverables | Est. Hrs |
|---:|---|---|---|---:|
| **1** | Dec 20 | **Status & Gap Audit (Today)** | Complete read-only audit, Gate 2 planning, Jan 10 backlog (`jan10_day1_*`) | Done |
| **2** | Dec 21 | **Security Gate 2 & Android Signing Check** | Complete Stage 4.13B Gate 2 plan (`docs/stage4/`), rebuild staging `--release` `.apk`/`.aab`, verify `apksigner`/`jarsigner` + `MAPS_API_KEY_RELEASE` split | 5–6h |
| **3** | Dec 22 | **Chat Backend (`GAP-01`)** | Migration updating `respond_to_match_request('accept')` to auto-create `conversations` + `conversation_participants` & `get_my_conversations` / `mark_conversation_read` RPCs; PG 17 SQL tests | 5–6h |
| **4** | Dec 23 | **Chat Client Data & State** | `ChatRepository` + `ChatProvider` (`messages` paginated fetch, idempotent `client_message_id` send, soft delete, Realtime updates, `42501`/block handling), unit tests | 5–6h |
| **5** | Dec 24 | **Chat UI & Integration** | `ExchangeChatScreen` + entry button & unread state in `MatchRequestDetailScreen` + locked `read_only` banner on disputes + widget tests | 5–6h |
| **6** | Dec 25 | **User Block & Report Backend Verification + Client Repos** | `TrustRepository` (`user_blocks` CRUD, `submit_user_report`, `reputation_events` fetch), unit tests | 5–6h |
| **7** | Dec 26 | **User Block, Blocked List & Report UI** | Block/Unblock dialog & Report modal on `MatchRequestDetailScreen` + `BlockedUsersScreen` in Settings + `ReputationHistoryScreen` in Profile + widget tests | 5–6h |
| **8** | Dec 27 | **Live Location Share Backend (`GAP-02`)** | Migration for `start_temporary_location_share`, `update_temporary_location_share`, `stop_temporary_location_share` RPCs (strict <=60m TTL, active participant & unblocked checks, PG 17 tests) | 5–6h |
| **9** | Dec 28 | **Live Location Share Flutter UI** | Foreground opt-in share toggle, countdown badge, live peer marker card/map view inside `MatchRequestDetailScreen`, auto-clear on dispute/completion, widget tests | 5–6h |
| **10** | Dec 29 | **Interactive Public Meeting Point Picker** | Upgrade `ProposeMeetingSheet` with map-pin / Google Places search for public meeting venues while preserving public-place attestation | 5–6h |
| **11** | Dec 30 | **FCM Setup & Device Token Registration** | Add Firebase Android config + `firebase_messaging`, `DeviceTokenRepository` (`device_tokens` upsert/deactivate on logout), notification channel setup | 5–6h |
| **12** | Dec 31 | **Push Notification Dispatcher** | Supabase Edge Function / pg_cron webhook dispatching `notification_events` to FCM (new match request, accepted match, meeting proposal, new message, dispute alert) | 5–6h |
| **13** | Jan 1 | **Moderator Admin Recovery + Patch Upgrades** | Optional admin stale-dispute tab (or finalize CLI ops runbook), apply safe minor dependency updates (`supabase_flutter`, `go_router`, `geolocator`), run 13+ SQL suites | 5–6h |
| **14** | Jan 2 | **Authorized Staging Cloud Acceptance** | With owner approval: execute Stage 4.13B authorized staging tests covering chat, blocks, reports, live shares & temporary TOTP moderator canary (`mods=0` verified post-test) | 5–6h |
| **15** | Jan 3 | **Production Supabase Project Setup** | Create dedicated production Supabase project, push all migrations cleanly, configure Auth/Twilio OTP, `pg_cron` jobs, Edge Functions, verify `26/26`+ RLS parity | 5–6h |
| **16** | Jan 4 | **Production Backup Drill & Env Lock** | Create `env.prod.local.json` (`APP_ENV=production`, `ALLOWED_SUPABASE_HOSTS`), `MAPS_API_KEY_RELEASE` Play SHA-1 restriction, isolated PG 17 restore rehearsal from prod | 5–6h |
| **17** | Jan 5 | **UI/Copy Polish & Placeholder Rename** | Rename `HomePlaceholderScreen`/`ProfilePlaceholderScreen`/`SettingsPlaceholderScreen`, legal/Terms/Privacy screens/links, connectivity & error polish | 5–6h |
| **18** | Jan 6 | **Full Regression & Security Freeze** | `flutter analyze`, full `flutter test`, full PG 17 SQL security suite, `git diff --check`, code freeze except P0 bugfixes | 5–6h |
| **19** | Jan 7 | **Two-Device Physical Android E2E QA** | Full physical-device E2E test (OTP -> intent -> map discovery -> match -> chat -> live share -> venue -> confirm -> block/report -> dispute + mod AAL2) | 5–6h |
| **20** | Jan 8 | **Fix QA Findings & Build Production Artifacts** | Resolve any P0/P1 findings from physical QA, rebuild signed production `.aab` + `.apk`, verify `apksigner` / `jarsigner` & zero diagnostics/secrets | 5–6h |
| **21** | Jan 9 | **Google Play Console & Closed Track Prep** | Play Store listing, Data Safety declaration (SMS OTP / foreground optional location), privacy policy URL, upload `.aab` to Internal/Closed Testing | 5–6h |
| **22** | Jan 10 | **MVP Launch & Post-Release Verification** | Final smoke check on Play release build, verify health/cron/auth metrics, monitor initial rollout cleanly | 4–5h |
