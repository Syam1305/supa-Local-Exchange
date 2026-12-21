# LocalExchange — January 10 MVP Sprint
## Day 2: Implementation Dependency Analysis, Scope & Execution Backlog

- **Date:** 2026-12-20
- **Sprint Window:** Dec 21, 2026 – Jan 10, 2027 (`21` build days @ `5–6 hrs/day` = `105–126 hrs` capacity)
- **Workspace:** `C:\Projects\LocalExchange` (Git branch: `main`, READ-ONLY Day 2 audit — 0 code/Cloud edits)
- **Current Verified Baseline:** `flutter analyze` `0` issues · `flutter test` `170/170` passed · `30` Cloud migrations · `26/26` RLS tables · Stage 4.13A `13/13` SQL suites passed · Stage 4.13B Gate 1 backup/restore verified

---

## 1. Safe MVP Scope Classification (January 10 Cutline)

| Classification | Features | Rationale |
|---|---|---|
| **`MVP_REQUIRED`** | 1. Authentication & Profile (`LEX-XXXXXX`)<br>2. Liquidity Intents (CRUD, Pause/Resume, Cancel, Idempotency)<br>3. Matching & Match Requests<br>4. Exchange Sessions & Dual Confirmation<br>5. Interactive Meeting-Point Selection (`ProposeMeetingSheet` upgrade)<br>6. Conversations & Text Chat (`GAP-01` + UI)<br>7. User Blocking & Reporting (`GAP-03`, `GAP-04` + UI)<br>8. Essential Privacy & Security (`F-CLD-03`, RLS, `AAL2`, Gate 2/3)<br>9. Working Signed Android Production Build (`GAP-06` + `env.prod.local.json`) | Complete, safe, trustworthy non-custodial Cash <-> UPI exchange loop end-to-end without bloated unverified surface area |
| **`MVP_OPTIONAL`** | Basic FCM Push Notifications (`device_tokens`, `notification_events` dispatcher) | Execute only if core `MVP_REQUIRED` flows & tests stabilize ahead of buffer; in-app refresh still works without push |
| **`DEFER_TO_V1_1`** | 1. LiveKit Voice Calling (`call_sessions`, `call_participants`, `LIVEKIT_WSS_URL`)<br>2. Self-Service Appeals Interface (`appeals`)<br>3. Advanced Reputation Analytics (`reputation_events` timeline UI beyond profile summary)<br>4. Temporary Live Meetup Location Sharing (`temporary_location_shares`, `GAP-02`) beyond the public meeting-point workflow | High implementation + E2E complexity without blocking safe public-venue Cash <-> UPI coordination; avoids rushing live tracking/media permissions before Jan 10 |
| **`BLOCKED`** | Live Cloud Moderator `AAL2` & Dispute Runtime Acceptance (`MOD-AAL-LIVE-01`, `RLS-06`) | Blocked in Cloud staging by `mods = 0` & `disputes = 0`; requires explicit Gate 2/3 owner sign-off (already `170/170` & PG 17 verified locally) |

---

## 2. Detailed Feature & Dependency Analysis (Task B)

### 2.1 Conversation Creation & Participant Management (`GAP-01`)
- **Existing Backend:** Tables `public.conversations` (`allocation_id UNIQUE ON DELETE CASCADE`, `status IN ('active','read_only','closed','blocked')`) and `public.conversation_participants` (`last_read_at`, `is_muted`); helpers `is_conversation_participant(UUID)`, `is_conversation_pair_unblocked(UUID)`; RLS `conversations_select_participant_or_reported_mod`, `conversation_participants_select_members`, `conversation_participants_update_own`; `GRANT SELECT` (plus `UPDATE (last_read_at, is_muted)` on participants).
- **Existing Flutter:** None for participants (only `ModeratorConversationSummary` in `lib/features/moderation/domain/moderator_dispute_detail.dart`).
- **Missing Backend Capabilities:**
  1. `respond_to_match_request` (`p_action = 'accept'`) creates `match_allocations` + `exchange_sessions`, **but does not insert `conversations` or `conversation_participants`**.
  2. `_build_my_match_request_payload` omits `conversation` metadata (`id`, `status`, `unread_count`).
  3. No `ensure_exchange_conversation(p_allocation_id UUID)` / `mark_conversation_read(p_conversation_id UUID)` RPC (needed for accepted/legacy active allocations), and `confirm_exchange_completion` / `cancel_allocation` should transition conversation status (`closed` or `read_only`) cleanly while preserving `open_exchange_dispute` (`read_only`).
- **Required Navigation & Screens:** Add `conversation` summary onto `MatchAllocationSummary`, add "Open Exchange Chat" button inside `MatchRequestDetailScreen`, route `/matches/:requestId/chat` (`RouteNames.exchangeChat`).
- **Existing Tests:** `verify_stage4_13_a_fixtures.sql` (privileged seed), `verify_stage4_45_m1.sql`.
- **New Tests Required:** SQL suite proving auto-creation on `accept`, idempotency, outsider `42501` denial, status transitions; Flutter unit + widget tests.
- **Dependencies:** Depends on `respond_to_match_request` & `match_allocations`; blocks **2.2 Text Messaging**.

### 2.2 Text Messaging
- **Existing Backend:** `public.messages` (`conversation_id`, `sender_user_id`, `body_text` `1..2000` chars, `client_message_id`, `deleted_at`, unique `uq_messages_idempotent`), `GRANT SELECT, INSERT` + `UPDATE (deleted_at) TO authenticated`.
- **Existing Flutter:** None (only `ModeratorChatMessage` read model in `moderation`); `IdempotencyKeyManager` already reusable.
- **Missing Capabilities:** Client `ChatRepository` (fetch paginated messages, `INSERT` with `IdempotencyKeyManager` `client_message_id`, `PATCH deleted_at` soft delete, `mark_conversation_read`), `ChatProvider`, Realtime subscription (`PostgresChangeEvent` filtered by `conversation_id`).
- **Required UI:** `ExchangeChatScreen` (message list, `<= 2000` char input, retry failed send with same `client_message_id`, soft delete own message, read-only/blocked banner).
- **Existing Tests:** Stage 4.13A HTTP/SQL negative & positive message tests.
- **New Tests Required:** `ChatRepository` idempotent retry & `PGRST301`/`42501`/`23514` error mapping tests, `ExchangeChatScreen` widget tests.
- **Dependencies:** Blocked by **2.1 Conversation Creation**; shares block enforcement with **2.4 User Blocking**.

### 2.3 Message Authorization & RLS
- **Existing Backend (`COMPLETE`):** Migration `20261218000000_stage_4_2_f_cld_03_option_a.sql`: `private.is_blocked_pair`, revoked `public.is_blocked_pair`, `public.is_conversation_pair_unblocked(UUID)` enforced inside `messages_insert_active_non_blocked` (`WITH CHECK`: `sender = current_platform_user_id`, active account, participant, active conversation, unblocked pair). Dispute `open_exchange_dispute` sets `conversations.status = 'read_only'`.
- **Existing Flutter:** `SupabaseMatchingRepository` `PGRST301` -> `AuthFailureException`.
- **Gaps:** Map `42501` RLS rejection in `ChatRepository` UI to neutral copy ("Messaging is unavailable because this exchange is frozen or blocked") without leaking who blocked whom.
- **Tests Required:** Neutral `42501` error-mapping widget tests + re-run `verify_stage4_3_f_cld_03_blocked_pair.sql` after chat migration.

### 2.4 User Blocking & Unblocking (`GAP-03`)
- **Existing Backend (`COMPLETE`):** `public.user_blocks` (`blocker_user_id`, `blocked_user_id`, `reason` `<= 200` chars, `chk_user_blocks_distinct`, `uq_user_blocks_pair`), RLS (`user_blocks_select_blocker`, `user_blocks_insert_blocker`, `user_blocks_delete_blocker`), `GRANT SELECT, INSERT, DELETE TO authenticated`, block checks inside `discover_compatible_intents`, `create_match_request`, `is_conversation_pair_unblocked`.
- **Existing Flutter:** Zero repository/provider/UI.
- **Missing Backend Capability:** `_build_my_match_request_payload` returns `counterparty_public_id` (`LEX-XXXXXX`), **NOT** `counterparty_user_id` (`UUID`). To avoid leaking raw peer UUIDs on match payloads while letting users block/unblock safely, add server-scoped RPCs: `block_counterparty_from_match(p_match_request_id UUID, p_reason TEXT DEFAULT NULL)`, `get_my_blocked_users()`, and `unblock_user(p_block_id UUID)`.
- **Required Navigation & UI:** Block action in `MatchRequestDetailScreen` and `ExchangeChatScreen` + `BlockedUsersScreen` (`/settings/blocked-users`) accessible from Settings (`SettingsPlaceholderScreen`).
- **New Tests Required:** SQL suite for block helper RPCs + `TrustRepository` unit tests + `BlockedUsersScreen` & Block dialog widget tests.
- **Dependencies:** `match_requests`/`match_allocations`, Settings shell.

### 2.5 User Reporting (`GAP-04`)
- **Existing Backend (`COMPLETE`):** `public.user_reports` + hardened `public.submit_user_report(...)` (`20261209154000`, rate-limited, requires valid interaction context, disallows self-report & duplicate active report; reporter selects own reports).
- **Existing Flutter:** Zero repository/provider/UI.
- **Missing Backend Capability:** Thin `submit_match_counterparty_report(p_category, p_description, p_allocation_id, p_conversation_id, p_evidence_refs)` wrapper RPC deriving `p_reported_user_id` server-side from participant allocation/conversation (preserves zero peer UUID exposure).
- **Required UI:** `ReportUserSheet` (category selector: `no_show`, `harassment`, `suspected_fraud`, `unsafe_location`, `off_platform_solicitation`, `other`; 10–2000 char description) launched from `MatchRequestDetailScreen` & `ExchangeChatScreen`.
- **New Tests Required:** `TrustRepository.submitReport` validation & error tests (`DUPLICATE_OPEN_REPORT`, `42501`, rate limit) + `ReportUserSheet` widget tests.
- **Dependencies:** `match_allocations` / `conversations` interaction context.

### 2.6 Interactive Meeting-Point Selection (`GAP-05`)
- **Existing Backend (`COMPLETE`):** `propose_meeting_point` RPC (accepts arbitrary `exactLat`/`exactLng`, `placeName`, `placeAddress`, optional `googlePlaceId`) + `respond_to_meeting_proposal` + `location_proposals` + `LocationProposal` domain model.
- **Existing Flutter:** `ProposeMeetingSheet` (`PublicVenuePresets` with 5 static presets) + `google_maps_flutter 2.18.1`.
- **Missing Capabilities:** `ProposeMeetingSheet` always submits `_selectedPreset.lat`/`.lng` even if the user edits text. Upgrade `ProposeMeetingSheet` with an interactive `GoogleMap` center-pin picker + venue search/preset chips so `exactLat`/`exactLng` match the chosen landmark (zero backend migration needed), plus add a map preview card for proposed/approved meetings on `MatchRequestDetailScreen` (strictly without auto-requesting GPS).
- **New Tests Required:** Widget tests using a testable map canvas provider verifying custom pin coordinates flow into `proposeMeetingPoint`.
- **Dependencies:** `google_maps_flutter`, `MAPS_API_KEY`.

### 2.7 Android Release Build Configuration (`GAP-06` + `GAP-07`)
- **Existing Configuration:** `android/app/build.gradle.kts` (`com.localexchange.local_exchange`, `minSdk >= 24`, Java 17, R8 `isMinifyEnabled = true`, `isShrinkResources = true`, fail-closed signing guard, `proguard-rules.pro`); `C:\LocalExchangeSigning\localexchange-upload.jks` & `android/key.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`, `MAPS_API_KEY`); `EnvConfig` (`env_config.dart`).
- **Missing / Gaps:** Post-4.2 signed staging `.aab`/`.apk` verification (`app-release.apk` on disk is `2026-12-17`); split `MAPS_API_KEY_RELEASE` with upload + Play App Signing SHA-1 restrictions; **`env.prod.local.json` missing (`False`)** and dedicated production Supabase project not yet created; `GAP-07` placeholder renames (`HomePlaceholderScreen`, `ProfilePlaceholderScreen`, `SettingsPlaceholderScreen`) + legal links.

---

## 3. Recommended Implementation Order & Day-by-Day Backlog (Dec 21 – Jan 10)

Total `MVP_REQUIRED` estimate: **~62–72 hours** across `21` available days (`105–126 hrs` capacity -> **~35–40% schedule buffer** for QA, bugfixes, optional FCM, and Play Console review).

| Day | Date | Workstream | Scope | Concrete Tasks & Verification | Est. Hrs |
|---:|---|---|---|---|---:|
| **3** | Dec 21 | **Android Staging Release Check + Chat Backend (`GAP-01`)** | `MVP_REQUIRED` | Split `MAPS_API_KEY_RELEASE`, verify staging `--release` `.apk`/`.aab` (`apksigner`/`jarsigner`); SQL migration for `conversations` auto-create on `accept`, `ensure_exchange_conversation`, `mark_conversation_read`, payload field + PG 17 SQL tests | 5.5h |
| **4** | Dec 22 | **Chat Repository & Riverpod State** | `MVP_REQUIRED` | Update `MatchAllocationSummary`; build `ChatMessage`, `ChatRepository` (fetch, idempotent send, soft-delete, read cursor, neutral `42501`/`PGRST301`), `ChatProvider` + Realtime + unit tests | 5.5h |
| **5** | Dec 23 | **Exchange Chat UI & Routing** | `MVP_REQUIRED` | Build `ExchangeChatScreen` + `/matches/:requestId/chat` + entry button & frozen/blocked banner in `MatchRequestDetailScreen` + widget tests | 5.5h |
| **6** | Dec 24 | **Block & Report Backend Wrappers + TrustRepository** | `MVP_REQUIRED` | SQL RPCs (`block_counterparty_from_match`, `get_my_blocked_users`, `unblock_user`, `submit_match_counterparty_report`); PG 17 SQL tests + `TrustRepository` + unit tests | 5.5h |
| **7** | Dec 25 | **Block, Blocked Users & Report Flutter UI** | `MVP_REQUIRED` | `BlockUserDialog` & `ReportUserSheet` in `MatchRequestDetailScreen` / `ExchangeChatScreen` + `BlockedUsersScreen` in Settings + widget tests | 5.5h |
| **8** | Dec 26 | **Interactive Meeting-Point Picker (`GAP-05`)** | `MVP_REQUIRED` | Interactive `GoogleMap` center-pin picker inside `ProposeMeetingSheet` + meeting location preview card in `MatchRequestDetailScreen` + widget tests | 5.5h |
| **9** | Dec 27 | **Placeholder Cleanup, Legal Links & Regression** | `MVP_REQUIRED` | Rename placeholder screens (`GAP-07`); Terms/Privacy links; `flutter analyze`, full `flutter test`, full PG 17 SQL suites | 5h |
| **10–11** | Dec 28–29 | **Two-Device Staging E2E** | `MVP_REQUIRED` | Verify full loop on 2 emulators/devices: OTP -> intent -> map -> match accept -> chat -> venue pin -> confirm -> block/unblock -> report -> dispute freeze | 8h total |
| **12–13** | Dec 30–31 | **Optional FCM Push Notifications *(Gated)*** | `MVP_OPTIONAL` | **Only if Days 3–11 are green:** Firebase Android setup + `firebase_messaging`, `device_tokens` sync/cleanup, Edge Function dispatcher for `notification_events` | 8–10h total |
| **14–15** | Jan 1–2 | **Production Supabase Project & Migrations** | `MVP_REQUIRED` | Provision production Supabase, push all migrations, configure production Phone OTP / Twilio & `pg_cron`, verify `26/26`+ RLS & `mods = 0`, write `env.prod.local.json` (`APP_ENV=production`, `ALLOWED_SUPABASE_HOSTS`) | 8h total |
| **16** | Jan 3 | **Production Backup Drill & Maps SHA-1 Lock** | `MVP_REQUIRED` | Lock `MAPS_API_KEY_RELEASE` to `com.localexchange.local_exchange` + upload/Play SHA-1; isolated PG 17 `pg_dump`/`pg_restore` drill from prod | 5h |
| **17–18** | Jan 4–5 | **Physical Two-Device QA & Code Freeze** | `MVP_REQUIRED` | Full real-phone QA on production release build, resolve P0/P1 findings, freeze code (`0` analyzer issues, full unit/widget/SQL pass) | 10h total |
| **19** | Jan 6 | **Final Signed Production `.aab` + Play Console Prep** | `MVP_REQUIRED` | Build `flutter build appbundle --release --dart-define-from-file=env.prod.local.json`, verify `jarsigner` & `apksigner`, complete Play Store listing, Data Safety, Privacy Policy URL | 5.5h |
| **20–21** | Jan 7–8 | **Play Closed Testing Rollout & Review Buffer** | `MVP_REQUIRED` | Upload `.aab` to Internal/Closed Testing, verify Maps & OTP on Play-signed install, absorb Play review latency | 6h total |
| **22** | Jan 9–10 | **MVP Launch & Post-Release Verification** | `MVP_REQUIRED` | Final smoke check, promote Jan 10 MVP release, monitor auth OTP success, `pg_cron` expiry, `0` critical errors | 5h |

---

## 4. Critical Risks & January 10 Feasibility Verdict

- **Feasibility Verdict: `FEASIBLE (HIGH CONFIDENCE)`** because **`temporary_location_shares` (`GAP-02`), LiveKit voice calling, `appeals` UI, and detailed reputation analytics are cleanly deferred to v1.1**, keeping `MVP_REQUIRED` at **~62–72 hours** inside `105–126` available hours.
- **Critical Risks:**
  1. **Play App Signing vs Upload SHA-1 for Maps:** Register both upload keystore SHA-1 and Play App Signing SHA-1 on `MAPS_API_KEY_RELEASE` or Maps tiles fail on Play-installed builds.
  2. **Production SMS/OTP Lead Time:** Provision production Twilio/DLT SMS templates early (by **Jan 1**) so carrier/compliance approval does not slip launch day.
  3. **Legacy Accepted Allocations Missing Conversations:** Ensure `GAP-01` both auto-creates on `accept` and idempotently backfills/ensures conversations on active allocations.
  4. **Staging Moderation Acceptance (`BLOCKED`):** Requires Gate 2/3 owner sign-off (`mods = 0` restored immediately after canary) — keep local PG 17 + Flutter CI green independently.
