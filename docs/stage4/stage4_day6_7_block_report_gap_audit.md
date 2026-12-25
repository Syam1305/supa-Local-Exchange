# LocalExchange — Stage 4 Day 6–7: Blocking & Reporting Feature Gap Audit

- **Date:** 2026-12-22
- **Authoritative Workspace:** `C:\Projects\LocalExchange` (`branch: main`)
- **Repository:** `https://github.com/Syam1305/supa-Local-Exchange.git`
- **Cloud Reference (Unmodified):** `odfnltinkpjwsafvjbon` (staging, currently at 30 applied migrations; Day 3 local checkpoint is at 32 local migrations)
- **Audit Scope:** Strictly read-only architectural, security, database, Flutter UI, and test coverage audit for **User Blocking**, **Unblocking**, **User Reporting**, **Interaction Restrictions**, **Admin/Moderation Report Handling**, and **UX Flows**.
- **Prerequisite Baseline Preserved:** Stage 4 Day 3 Chat Security Remediation local acceptance checkpoint (32 local migrations, 0 edits to source/migrations/tests during this audit).

---

## 1. Executive Summary

LocalExchange already has a security-hardened PostgreSQL persistence foundation for **blocking** (`public.user_blocks`), **reporting** (`public.user_reports` and `public.submit_user_report`), **pair-isolation anti-oracle controls** (`private.is_blocked_pair` and `public.is_conversation_pair_unblocked`), and **backend interaction gates** across discovery, match creation/acceptance, venue coordination, exchange completion, and messaging.

However, **none of the Blocking or Reporting workflows are usable from the Flutter application today**, and **the backend exposes an architectural identity mismatch that prevents safe Flutter integration without new RPCs**:

1. **Zero Flutter Implementation:** Across all 99 Dart files under `lib/`, there is no `TrustRepository` (or equivalent block/report repository), no block/report domain models or Riverpod providers, no Blocked Users management screen, no Block/Report action menus in Discovery, Match Request Details, or Exchange Chat, and no Report Submission modal/form.
2. **Client-Server Identity Boundary Mismatch (Critical Architectural Gap):** By design, Flutter domain models (`CompatibleIntentCandidate`, `MatchRequestRecord`, `MatchAllocationSummary`, `ExchangeConversationSummary`) receive **only** masked `counterparty_public_id` (`LEX-XXXXXX`) and **never receive internal `platform_users.id` UUIDs**. Yet:
   - `public.user_blocks` currently expects direct PostgREST `INSERT`/`DELETE` with `blocked_user_id UUID` and writes zero `audit_logs`.
   - `public.submit_user_report(p_reported_user_id UUID, ...)` requires the caller to pass internal `p_reported_user_id UUID` directly, which the Flutter client does not possess.
3. **Zero Admin/Moderation Report Handling RPCs or UI:** While M6-A restricted `user_reports` direct `SELECT` to the reporter or an `aal2` admin (`is_admin_user()`, excluding ordinary `moderator`s), there are no admin RPCs to list, inspect, or resolve `user_reports`, no Day-3-compatible RPC path for an admin to read messages in a reported `conversation_id` when no `disputes` row exists, and no Flutter report-review UI in `lib/features/moderation/`.
4. **Missing Proactive UI State & Secondary Indexes:** Client match/conversation summaries expose no non-oracle blocked state indicator (`is_blocked_by_me`), `user_blocks` lacks a reverse index `(blocked_user_id, blocker_user_id)`, `user_reports` lacks operational indexes on `reported_user_id`, `(status, created_at)`, `allocation_id`, and `conversation_id`, and block creation does not revoke active `temporary_location_shares`.

### Aggregate Classification Summary (23 Audited Controls)

| Status | Count |
|---|---:|
| `PASS` | 8 |
| `PARTIAL` | 6 |
| `MISSING` | 8 |
| `NOT VERIFIED` | 1 |
| **Total** | **23** |

**Overall Verdict:** **`READY WITH CONDITIONS`** — Backend database tables and security invariants are strong enough to build Day 6–7 without re-architecting core schemas, **provided** implementation begins with a dedicated forward SQL migration adding server-derived `counterparty_public_id`/context-scoped Block, Unblock, Blocked-Users List, and Report Submission RPCs plus required indexes before wiring Flutter UI, and honors the Day 3 Cloud deployment prerequisite before any live Cloud testing.

---

## 2. Classification Matrix (All 23 Controls)

| # | Domain | Control / Component Audited | Status | Evidence (Verified Paths & Lines) |
|---:|---|---|---|---|
| 1 | DB Schema | `user_blocks` table schema, FK cascades & uniqueness/anti-self constraints | `PASS` | [202611270004_communication_trust_and_ops_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270004_communication_trust_and_ops_tables.sql#L119-L127) |
| 2 | DB Schema | `user_blocks` reverse lookup index `(blocked_user_id, blocker_user_id)` | `MISSING` | [202611270004_communication_trust_and_ops_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270004_communication_trust_and_ops_tables.sql#L119-L127) |
| 3 | DB Schema | `user_reports` schema, checks, `updated_at` trigger & open-report unique index | `PASS` | [202611270004_communication_trust_and_ops_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270004_communication_trust_and_ops_tables.sql#L132-L164), [20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql#L37-L44) |
| 4 | DB Schema | `user_reports` operational indexes (`reported_user_id`, `(status, created_at)`, `allocation_id`, `conversation_id`) | `MISSING` | [202611270004_communication_trust_and_ops_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270004_communication_trust_and_ops_tables.sql#L132-L166) |
| 5 | DB Schema | `user_reports` category taxonomy coverage vs. product abuse scenarios | `PARTIAL` | [202611270004_communication_trust_and_ops_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270004_communication_trust_and_ops_tables.sql#L138-L147) |
| 6 | DB Security | `user_blocks` RLS, `is_active_platform_user()` consistency, direct-write UUID exposure & `audit_logs` | `PARTIAL` | [202611270005_security_helpers_and_rls.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270005_security_helpers_and_rls.sql#L233), [202611270005_security_helpers_and_rls.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270005_security_helpers_and_rls.sql#L413-L426), [20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql#L28-L34) |
| 7 | DB Security | `user_reports` direct `INSERT` revocation & reporter/non-self `aal2` admin `SELECT` RLS | `PASS` | [20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql#L38-L39), [20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql#L294-L303) |
| 8 | DB Security | `F-CLD-03` block-pair anti-oracle (`private.is_blocked_pair`, `is_conversation_pair_unblocked`) | `PASS` | [20261218000000_stage_4_2_f_cld_03_option_a.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261218000000_stage_4_2_f_cld_03_option_a.sql#L1-L107) |
| 9 | DB RPCs | Server-derived block, unblock & blocked-users listing RPCs (`public_id`/context resolution) | `MISSING` | Absent across all 32 SQL migrations (`supabase/migrations/*.sql`) |
| 10 | DB RPCs | `submit_user_report` RPC validation, advisory lock, 4 KB evidence guard, rate limits & audit | `PARTIAL` | [20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql#L49-L346) |
| 11 | DB RPCs | Server-derived counterparty report RPC (`match_request_id`/`allocation_id`/`conversation_id`) & `get_my_submitted_reports` | `MISSING` | Absent across all 32 SQL migrations (`supabase/migrations/*.sql`) |
| 12 | Interactions | Discovery exclusion (`discover_compatible_intents` filters blocked pairs in both directions) | `PASS` | [202612020005_discovery_coarse_zone_coords.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202612020005_discovery_coarse_zone_coords.sql#L205) |
| 13 | Interactions | Match creation & acceptance gating (`create_match_request`, `respond_to_match_request('accept')`) | `PASS` | [20261210160000_stage_4_42_idempotency_retention_and_sha256.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261210160000_stage_4_42_idempotency_retention_and_sha256.sql#L1278-L1279), [20261220150000_day3_conversations_and_chat_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql#L570-L573) |
| 14 | Interactions | Post-block coordination blocking, preserved escape hatches (`decline`/`withdraw`/`cancel`/`open_dispute`) & UI state indicator | `PARTIAL` | [20261210160000_stage_4_42_idempotency_retention_and_sha256.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261210160000_stage_4_42_idempotency_retention_and_sha256.sql#L1963-L3375), [20261220150000_day3_conversations_and_chat_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261220150000_day3_conversations_and_chat_rpcs.sql#L145-L535), [20261221120000_day3_messages_security_remediation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261221120000_day3_messages_security_remediation.sql#L215-L220) |
| 15 | Interactions | Active `temporary_location_shares` revocation when a user block is created | `PARTIAL` | Revoked on dispute (`20261210160000:3303-3308`), not on block creation (`user_blocks` has no trigger/RPC) |
| 16 | Moderation | Dispute (`disputes`) vs. Report (`user_reports`) separation & immutable dispute evidence | `PASS` | [20261210160000_stage_4_42_idempotency_retention_and_sha256.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261210160000_stage_4_42_idempotency_retention_and_sha256.sql#L3107-L3375), [20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql#L320-L784) |
| 17 | Moderation | Admin `user_reports` queue, detail, resolution, audit/chat-inspection RPCs & Flutter UI | `MISSING` | [20261211130000_stage_4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211130000_stage_4_45_m2_moderator_rpcs.sql#L170-L617), [moderation_repository.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/data/moderation_repository.dart#L17-L44), [moderation_dashboard_screen.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/presentation/moderation_dashboard_screen.dart#L20-L35) |
| 18 | Flutter UI/Data | Existing repository `USER_BLOCKED` & `CONVERSATION_UNAVAILABLE` error mapping | `PASS` | [matching_repository.dart](file:///C:/Projects/LocalExchange/lib/features/matching/data/matching_repository.dart#L595-L600), [chat_repository.dart](file:///C:/Projects/LocalExchange/lib/features/chat/data/chat_repository.dart#L339-L344) |
| 19 | Flutter UI/Data | `TrustRepository`, block/report domain models & Riverpod state providers | `MISSING` | 0 files across 99 Dart files in `lib/` |
| 20 | Flutter UI/Data | UI entry points (Discovery, Match Detail, Chat, Blocked Users Settings, Report Form) & routes | `MISSING` | [route_names.dart](file:///C:/Projects/LocalExchange/lib/app/router/route_names.dart#L1-L90), [settings_placeholder_screen.dart](file:///C:/Projects/LocalExchange/lib/features/settings/presentation/settings_placeholder_screen.dart#L1-L136), [exchange_chat_screen.dart](file:///C:/Projects/LocalExchange/lib/features/chat/presentation/exchange_chat_screen.dart#L205-L250), [match_request_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/matching/presentation/match_request_detail_screen.dart#L256-L310) |
| 21 | Tests & Runtime | PostgreSQL SQL & HTTP/AAL2 tests for `user_blocks` RLS, `submit_user_report`, `F-CLD-03`, block denials & RLS isolation | `PARTIAL` | [verify_stage4_35_hardening.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_35_hardening.sql#L70-L473), [verify_stage4_39_batch1.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_39_batch1.sql#L306-L466), [verify_stage4_3_f_cld_03_blocked_pair.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_3_f_cld_03_blocked_pair.sql#L42-L394), [verify_stage4_13_a_fixtures.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_fixtures.sql#L305-L384), [verify_stage4_13_a_http_and_aal2.ps1](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_13_a_http_and_aal2.ps1#L299-L321), [verify_stage4_45_m6_a_authorization_remediation.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m6_a_authorization_remediation.sql#L358-L564) |
| 22 | Tests & Runtime | Flutter unit, provider & widget tests for blocking, unblocking & reporting flows | `MISSING` | 0 Trust/Block/Report tests in `test/` |
| 23 | Tests & Runtime | Post-Day-3 Cloud staging parity & live end-to-end runtime verification | `NOT VERIFIED` | Cloud project `odfnltinkpjwsafvjbon` at 30 migrations vs. 32 local; 0 active moderator/admin accounts; Day 6–7 flows not yet built |

---

## 3. Existing Database Inventory (`user_blocks`, `user_reports`, RPCs, Triggers, RLS, Indexes)

### 3.1 `public.user_blocks`

- **Definition** ([202611270004_communication_trust_and_ops_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270004_communication_trust_and_ops_tables.sql#L119-L127)):
  - Columns: `id UUID PRIMARY KEY DEFAULT gen_random_uuid()`, `blocker_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE`, `blocked_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE`, `reason VARCHAR(200) NULL`, `created_at TIMESTAMPTZ NOT NULL DEFAULT now()`.
  - Constraints: `chk_user_blocks_distinct CHECK (blocker_user_id <> blocked_user_id)`, `uq_user_blocks_pair UNIQUE (blocker_user_id, blocked_user_id)`.
- **Grants & Privileges** ([202611270005](file:///C:/Projects/LocalExchange/supabase/migrations/202611270005_security_helpers_and_rls.sql#L233), [20261209064322](file:///C:/Projects/LocalExchange/supabase/migrations/20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql)):
  - `GRANT SELECT, INSERT, DELETE ON public.user_blocks TO authenticated;` (`UPDATE` and `MAINTAIN` are not granted).
- **RLS Policies** ([202611270005](file:///C:/Projects/LocalExchange/supabase/migrations/202611270005_security_helpers_and_rls.sql#L413-L426), [20261209154000](file:///C:/Projects/LocalExchange/supabase/migrations/20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql#L28-L34)):
  - `user_blocks_select_blocker`: `USING (blocker_user_id = public.current_platform_user_id())`
  - `user_blocks_insert_blocker`: `WITH CHECK (blocker_user_id = public.current_platform_user_id() AND blocker_user_id <> blocked_user_id AND public.is_active_platform_user())`
  - `user_blocks_delete_blocker`: `USING (blocker_user_id = public.current_platform_user_id())`
- **Gaps Identified:**
  - **No reverse index** on `(blocked_user_id, blocker_user_id)`: `private.is_blocked_pair(a, b)` checks both directions (`(a, b)` and `(b, a)`). While `(blocker_user_id, blocked_user_id)` is backed by `uq_user_blocks_pair`, looking up `blocker_user_id = b AND blocked_user_id = a` works by leading `blocker_user_id`, whereas queries filtering by `blocked_user_id` or join predicates scanning reverse pairs benefit from an explicit `(blocked_user_id, blocker_user_id)` index.
  - **`SELECT` and `DELETE` policies omit `public.is_active_platform_user()`:** A suspended user can still read or delete their blocks via direct PostgREST queries (inconsistent with `INSERT` and with active-user RPC guards).
  - **Direct PostgREST `INSERT`/`DELETE` bypasses business-rule safeguards:** Direct table inserts require client knowledge of `blocked_user_id` UUID (unavailable in Flutter), write no `audit_logs` record, have no block-spam rate limit or reason control-character sanitization, and do not revoke any active `temporary_location_shares`.

### 3.2 `public.user_reports`

- **Definition** ([202611270004_communication_trust_and_ops_tables.sql](file:///C:/Projects/LocalExchange/supabase/migrations/202611270004_communication_trust_and_ops_tables.sql#L132-L164)):
  - Columns: `id`, `reporter_user_id` (`ON DELETE RESTRICT`), `reported_user_id` (`ON DELETE RESTRICT`), `allocation_id` (`ON DELETE SET NULL`), `conversation_id` (`ON DELETE SET NULL`), `category` (`no_show`, `harassment`, `suspected_fraud`, `unsafe_location`, `off_platform_solicitation`, `other`), `description` (`CHECK (char_length(description) BETWEEN 10 AND 2000)`), `evidence_refs_jsonb` (`DEFAULT '{}'`), `status` (`submitted`, `under_review`, `resolved_action_taken`, `resolved_dismissed`, `appealed`), `reviewed_by_admin_id`, `resolution_notes`, `created_at`, `updated_at`.
  - Constraint: `chk_user_reports_distinct CHECK (reporter_user_id <> reported_user_id)`.
  - Trigger: `trg_user_reports_updated_at` ([202611270004](file:///C:/Projects/LocalExchange/supabase/migrations/202611270004_communication_trust_and_ops_tables.sql#L348-L350)).
  - Unique open-report index: `uq_user_reports_open_interaction` on `(reporter_user_id, reported_user_id, COALESCE(allocation_id, zero), COALESCE(conversation_id, zero)) WHERE status IN ('submitted', 'under_review')` ([20261209154000](file:///C:/Projects/LocalExchange/supabase/migrations/20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql#L37-L44)).
- **Grants & RLS** ([20261209064322](file:///C:/Projects/LocalExchange/supabase/migrations/20261209064322_stage_4_35_harden_reports_maintain_and_partial_expiry.sql#L38-L39), [20261216150000](file:///C:/Projects/LocalExchange/supabase/migrations/20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql#L294-L303)):
  - `INSERT` is revoked from `authenticated`, `anon`, and `PUBLIC`; `SELECT` is granted to `authenticated`.
  - `user_reports_select_reporter_or_mod`: allows `reporter_user_id = public.current_platform_user_id() OR (public.is_admin_user() AND reported_user_id <> public.current_platform_user_id())`.
  - Moderators (`role = 'moderator'`) and reported users (`reported_user_id`) **cannot** read `user_reports`.
- **`public.submit_user_report(...)` RPC** ([20261209154000](file:///C:/Projects/LocalExchange/supabase/migrations/20261209154000_stage_4_39_batch1_security_and_lifecycle_fixes.sql#L49-L346)):
  - Signature: `(p_reported_user_id UUID, p_category TEXT, p_description TEXT, p_allocation_id UUID DEFAULT NULL, p_conversation_id UUID DEFAULT NULL, p_evidence_refs JSONB DEFAULT '{}'::jsonb)`.
  - Enforces: authenticated & `active` account, per-reporter advisory lock (`hashtextextended('submit_user_report:' || v_reporter_id, 0)`), anti-self check, target user existence check, category allowlist, control-character normalization + 10..2000 char description length, 4 KB flat JSONB / scalar-array evidence check (max 16 keys, string <=256, array <=10 items <=64 chars, zero nested objects/arrays), **mandatory interaction context** (`p_allocation_id IS NOT NULL OR p_conversation_id IS NOT NULL`, verified for both reporter and reported user), rate limit (`>= 5` in 1h or `>= 15` in 24h), duplicate open-report check, and `audit_logs` insert (`'user_report.submitted'`).
- **Gaps Identified:**
  - **Requires internal `p_reported_user_id UUID`:** Flutter UI cannot invoke `submit_user_report` without either breaking the platform UUID non-exposure contract or adding a server-derived counterparty RPC wrapper.
  - **No `match_request_id` context support:** A user experiencing abusive solicitation or spam in an unsolicited `pending` / `declined` / `withdrawn` match request has no `allocation_id` or `conversation_id`, so `submit_user_report` rejects with `INTERACTION_CONTEXT_REQUIRED`.
  - **Missing query indexes on `user_reports`:** Only the PK and `uq_user_reports_open_interaction` exist; there are no indexes on `(reported_user_id)`, `(status, created_at)`, `(allocation_id)` or `(conversation_id)`, which will degrade rate/admin queue/RLS `EXISTS` queries as volume grows.
  - **Taxonomy note:** The 6 existing categories (`suspected_fraud`, `harassment`, `unsafe_location`, `no_show`, `off_platform_solicitation`, `other`) cover primary physical-exchange and fraud/harassment risks. Potential product concepts like *Fake identity / impersonation*, *Misleading liquidity info*, and *Spam / repeated misuse* do not have separate enum values today; per audit guidance not to add categories unless clearly justified, Flutter should either map them explicitly with helper descriptions to `suspected_fraud` / `other` or document any forward `CHECK` constraint migration carefully.

---

## 4. Blocking & Unblocking Capabilities Audit

| Capability | Current State | Finding |
|---|---|---|
| Block from Match Detail (pending / active / past) | `MISSING` | `MatchRequestRecord` exposes `counterpartyPublicId` (`LEX-XXXXXX`), not peer UUID. No `block_counterparty_from_match(p_match_request_id, p_reason, p_idempotency_key)` RPC exists; `MatchRequestDetailScreen` ([match_request_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/matching/presentation/match_request_detail_screen.dart#L256-L310)) has no Block action. |
| Block from Exchange Chat | `MISSING` | `ExchangeConversationSummary` ([exchange_conversation.dart](file:///C:/Projects/LocalExchange/lib/features/chat/domain/exchange_conversation.dart)) exposes `counterpartyPublicId`, not peer UUID. No `block_counterparty_from_conversation` RPC or Block menu exists in [exchange_chat_screen.dart](file:///C:/Projects/LocalExchange/lib/features/chat/presentation/exchange_chat_screen.dart#L205-L250). |
| Block from Discovery candidate | `MISSING` | `CompatibleIntentCandidate` ([compatible_intent_match.dart](file:///C:/Projects/LocalExchange/lib/features/discovery/domain/compatible_intent_match.dart)) exposes `intentId` and `counterpartyPublicId` (`LEX-XXXXXX`), not owner UUID. Evaluating whether discovery-level blocking uses `intent_id` (`block_counterparty_from_intent`) or `counterparty_public_id` (`block_user_by_public_id`) is required to prevent blind UUID enumeration while supporting candidate dismissal/blocking. |
| Unblock user | `MISSING` | Only direct `DELETE FROM public.user_blocks` exists; no `unblock_user(p_blocked_public_id TEXT)` or `unblock_user(p_block_id UUID)` RPC exists with active-user gating and `audit_logs`. |
| View Blocked Users list | `MISSING` | No `get_my_blocked_users()` RPC exists (would safely join `platform_users`/`user_profiles` server-side to return `block_id`, `blocked_public_id`, `display_name`, optional `reason`, `created_at` without exposing `blocked_user_id` UUID). Settings ([settings_placeholder_screen.dart](file:///C:/Projects/LocalExchange/lib/features/settings/presentation/settings_placeholder_screen.dart#L1-L136)) and RouteNames ([route_names.dart](file:///C:/Projects/LocalExchange/lib/app/router/route_names.dart#L1-L90)) contain no Blocked Users route or screen. |
| Self-block & duplicate-block prevention | `PASS` (DB only) | `chk_user_blocks_distinct` and `uq_user_blocks_pair` prevent self/duplicate blocks at DB level; server RPC should treat duplicate active block as idempotent or clear domain error (`USER_ALREADY_BLOCKED`). |

---

## 5. User Reporting Capabilities Audit

| Capability | Current State | Finding |
|---|---|---|
| Submit report from Match Detail or Exchange Chat | `PARTIAL` (DB) / `MISSING` (UI & wrapper RPC) | Backend `submit_user_report` exists with strong validation & 5/1h, 15/24h rate limits, but requires raw `p_reported_user_id UUID`. Flutter has no `submit_match_counterparty_report` RPC wrapper accepting `(match_request_id / allocation_id / conversation_id, category, description, evidence_refs, idempotency_key)`. |
| Report category, description (10–2000), sanitization & evidence validation | `PASS` (DB) / `MISSING` (Flutter) | Server trims, strips control chars, enforces 10–2000 length, validates 4 KB scalar/flat-array JSONB evidence, and records `audit_logs`. Client validator & form do not exist yet. |
| Duplicate open-report protection | `PASS` (DB) | `uq_user_reports_open_interaction` prevents duplicate `'submitted'`/`'under_review'` reports per `(reporter, reported, allocation, conversation)` tuple. |
| View user's own submitted reports (optional status check) | `MISSING` | `user_reports_select_reporter_or_mod` permits `SELECT` for `reporter_user_id`, yet exposes `reported_user_id` UUID if queried raw. No `get_my_submitted_reports()` RPC returns sanitized summaries with `reported_public_id`. |
| Evidence upload safety | `PASS` (scope guard) | Currently LocalExchange allows structured metadata `evidence_refs_jsonb` (no arbitrary unmoderated Storage binary upload surface is exposed for `user_reports`), keeping attachment attack surface minimal. |

---

## 6. Post-Block Interaction Enforcement & Restrictions Audit

Verified across PostgreSQL RPC definitions in `supabase/migrations/`:

| Interaction Path | When Blocked (`private.is_blocked_pair`) | Classification & Notes |
|---|---|---|
| **Intent Discovery** (`discover_compatible_intents`) | **Excluded bidirectionally** (`AND NOT public.is_blocked_pair(...)` at `202612020005:205`) | `PASS` — Hidden both for blocker and blocked user without revealing block existence. |
| **Create Match Request** (`create_match_request`) | **Rejected** (`USER_BLOCKED: Cannot match with a blocked user` at `20261210160000:1278-1279`) | `PASS` — Mapped cleanly in `matching_repository.dart:595-600` to `'This peer is currently unavailable for coordination.'`. |
| **Accept Match Request** (`respond_to_match_request('accept')`) | **Rejected** (`USER_BLOCKED: Cannot accept request between blocked users` at `20261220150000:570-573`) | `PASS` — Prevents new reservation between blocked users. |
| **Decline / Withdraw Pending Request** (`respond_to_match_request('decline'/'withdraw')`) | **Allowed** (`20261220150000:495-535` runs before `accept`'s block check) | `PASS` — Users retain ability to clear pending requests cleanly. *(Note: blocking does not automatically withdraw pending requests.)* |
| **Propose / Respond to Venue** (`propose_meeting_point`, `respond_to_meeting_proposal`) | **Rejected** (`USER_BLOCKED` at `20261210160000:1963-1964,2250-2251`) | `PASS` (DB); `PARTIAL` (UX) — Server blocks venue coordination, though Match Detail UI shows active proposal controls because `MatchAllocationSummary` has no blocked flag. |
| **Confirm Completion** (`confirm_exchange_completion`) | **Rejected** (`USER_BLOCKED` at `20261210160000:2530-2531`) | `PASS` — Prevents advancing exchange completion across a block. |
| **Cancel Allocation & Open Dispute** (`cancel_allocation`, `open_exchange_dispute`) | **Allowed** (`20261210160000:2804-3106,3107-3375` do NOT reject on `is_blocked_pair`) | `PASS` — Crucial safety escape hatches remain open so frozen liquidity can still be released or escalated. |
| **Exchange Chat** (`send_exchange_message`, `get_my_conversations`, `get_conversation_messages`) | Sending **rejected** with neutral `'CONVERSATION_UNAVAILABLE'` (`20261221120000:215-220`); history **readable** (`20261220150000:817-980`); Realtime `conversations` update not emitted on block | `PARTIAL` — Anti-oracle neutral error in `send_exchange_message` & `chat_repository.dart:339-344` is excellent, **but** `_build_conversation_summary` exposes no non-oracle `is_blocked_by_me` / `is_interaction_blocked` boolean for read-only UX (while `is_conversation_pair_unblocked(uuid)` exists at DB level, exposing mutual block vs blocker side needs careful anti-oracle UI design!). |
| **Live Location Shares** (`temporary_location_shares`) | Revoked on dispute (`20261210160000:3303-3308`), **NOT revoked on block creation** | `PARTIAL` — When live location sharing (GAP-02) is used, inserting into `user_blocks` does not currently revoke an active `temporary_location_shares` row for that pair. |

---

## 7. Security, Privacy & Anti-Enumeration Audit

1. **Identity Isolation (`platform_users.id` UUID Non-Exposure):**
   - Flutter repositories and models strictly keep peer identities masked as `LEX-XXXXXX` (`public_id`).
   - Direct client writes to `user_blocks` or calling `submit_user_report(p_reported_user_id)` violate this boundary unless replaced/wrapped by server-side `SECURITY DEFINER` RPCs that resolve `counterparty_user_id` internally from `match_request_id` / `allocation_id` / `conversation_id` / `intent_id` / `public_id`.
2. **`F-CLD-03` Block-Pair Privacy (`20261218000000`):**
   - `public.is_blocked_pair(uuid, uuid)` is revoked from `PUBLIC`, `anon`, and `authenticated` and moved to `private.is_blocked_pair(uuid, uuid)`.
   - `public.is_conversation_pair_unblocked(uuid)` restricts callers strictly to verified participants of that conversation.
   - **Critical UI Privacy Rule:** Any client-facing blocked state or error message shown when the *counterparty* blocked the caller must remain indistinguishable from generic peer-unavailability/frozen states (`"This peer is currently unavailable for coordination"`, `"Messaging is unavailable because this exchange is frozen or blocked"`), whereas the *blocker* may see their own `"You blocked this peer"` state (sourced strictly from caller-owned `user_blocks` rows).
3. **Report Secrecy (`reported_user_id` Blindness):**
   - Verified in `user_reports_select_reporter_or_mod` ([20261216150000](file:///C:/Projects/LocalExchange/supabase/migrations/20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql#L294-L303)): reported users can **never** view report counts, reporter identity, category, or description. Regular `moderator` accounts are also denied; only non-self `aal2` `admin` users have oversight `SELECT`.
4. **Input Validation, Rate Limiting & Concurrency Serialization:**
   - `submit_user_report` already serializes on `hashtextextended('submit_user_report:' || v_reporter_id, 0)` and caps submissions at `5/1h` and `15/24h`.
   - New block/unblock RPCs should similarly serialize per caller (`block_user:<caller_id>`), normalize & length-bound `reason` (max 200 chars, strip control chars, block phone/URL/handle leaks), rate-limit abusive block/unblock cycling if needed, apply optional `p_idempotency_key`, and write `audit_logs` (`user_block.created`, `user_block.removed`).

---

## 8. Moderation & Dispute Compatibility Audit

1. **Clean Domain Separation:**
   - `disputes` handles financial/session freeze and liquidity escrow resolution (`resolved_completed` / `resolved_cancelled` / `closed`) scoped to `assigned_moderator_id` or `admin` (`aal2`).
   - `user_reports` handles behavioral safety/fraud/harassment reporting with zero automatic financial mutation or automatic reputation penalty. This separation is intact (`PASS`).
2. **Moderation Gap for `user_reports` (`MISSING`):**
   - [20261211130000_stage_4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211130000_stage_4_45_m2_moderator_rpcs.sql#L170-L617) (`get_my_moderation_capabilities`, `get_moderator_dispute_queue`, `get_moderator_dispute_detail`) and [moderation_repository.dart](file:///C:/Projects/LocalExchange/lib/features/moderation/data/moderation_repository.dart#L17-L44) handle `disputes` exclusively.
   - Zero RPCs exist for an `aal2` admin to:
     - List `user_reports` (`get_admin_user_reports_queue`)
     - Inspect report details (`get_admin_user_report_detail`) including redacted participant summaries and scoped messages of `conversation_id` (**crucial after Day 3 `REVOKE ALL ON public.messages`** removed direct table SELECT even from admins!)
     - Transition report status / record `resolution_notes` / set `reviewed_by_admin_id` (`resolve_user_report`)
   - For January 10 MVP scope: user-facing Block + Report submission **can ship independently** of an Admin Report Review UI if admin triage initially happens via audited SQL/admin runbook or in a subsequent M-series admin batch; however, **admin RPCs for reviewing/resolving reports (including Day-3-compatible message reading) remain a prerequisite for closed-loop operational safety.**

---

## 9. Flutter UX, Navigation & Architecture Audit

Inspecting all 99 files in `lib/` confirms:
- **Router (`route_names.dart`, `app_router.dart`):** Protected authenticated routes cover `/home`, `/profile`, `/settings`, `/intents/*`, `/discover`, `/matches`, `/matches/:id`, `/chats`, `/chats/:id`, `/moderation/*`, and `/diagnostics`. No `/settings/blocked-users` or report route exists.
- **Settings ([settings_placeholder_screen.dart](file:///C:/Projects/LocalExchange/lib/features/settings/presentation/settings_placeholder_screen.dart#L1-L136)):** No "Blocked Users" navigation tile exists.
- **Discovery (`discover_intents_screen.dart`, [discovery_candidate_action_bar.dart](file:///C:/Projects/LocalExchange/lib/features/discovery/presentation/widgets/discovery_candidate_action_bar.dart#L1-L77)):** Candidate cards display `Request Match` only; no Block overflow action exists.
- **Match Request Detail ([match_request_detail_screen.dart](file:///C:/Projects/LocalExchange/lib/features/matching/presentation/match_request_detail_screen.dart#L256-L310)):** AppBar contains only a Refresh button; body has `Open Dispute` (for active `meeting_confirmed` / `in_progress` allocations) and `Cancel` / `Decline` / `Withdraw`, with zero **Block Peer** or **Report Peer** controls.
- **Exchange Chat ([exchange_chat_screen.dart](file:///C:/Projects/LocalExchange/lib/features/chat/presentation/exchange_chat_screen.dart#L205-L250)):** AppBar navigates to Match Details and Refreshes chat; no overflow menu with **Block Peer**, **Unblock**, or **Report Peer** exists, and no pre-send blocked banner is shown when the caller has blocked the peer.
- **Error Handling Consistency ([matching_repository.dart](file:///C:/Projects/LocalExchange/lib/features/matching/data/matching_repository.dart#L595-L600), [chat_repository.dart](file:///C:/Projects/LocalExchange/lib/features/chat/data/chat_repository.dart#L339-L344)):** Existing repositories already surface neutral non-oracle user messages on `USER_BLOCKED` and `CONVERSATION_UNAVAILABLE`.

---

## 10. Test Coverage & Verification Gap Analysis

1. **PostgreSQL & PostgREST Security Tests (`PARTIAL`):**
   - Existing SQL/HTTP suites (`verify_stage4_35_hardening.sql`, `verify_stage4_39_batch1.sql`, `verify_stage4_3_f_cld_03_blocked_pair.sql`, `verify_stage4_13_a_fixtures.sql`, `verify_stage4_13_a_http_and_aal2.ps1`, `verify_stage4_45_m6_a_authorization_remediation.sql`, `verify_stage4_phase3_discovery.sql`, `verify_day3_conversations_and_chat.sql`) thoroughly verify:
     - Direct `user_blocks` `INSERT`/`SELECT`/`DELETE` RLS isolation and `is_active_platform_user()` on `INSERT`.
     - `F-CLD-03` revocation of `public.is_blocked_pair` and participant-only `is_conversation_pair_unblocked`.
     - `submit_user_report` validation, advisory lock, 4 KB JSONB guard, 5/1h & 15/24h rate limits, duplicate open-report rejection, and admin-vs-moderator `SELECT` RLS isolation.
     - Block rejection in discovery, match requests, exchange coordination, and messaging.
   - **Missing SQL tests:** Zero tests cover server-derived block/unblock/list RPCs, `match_request_id` context reporting, `user_blocks_delete_blocker`/`SELECT` active-account parity, or block-triggered `temporary_location_shares` revocation.
2. **Flutter Unit / Provider / Widget Tests (`MISSING`):**
   - Zero tests exist in `test/` for Trust models, `TrustRepository` RPC calls/error mapping (self-block, duplicate report, rate limit `RATE_LIMIT_EXCEEDED`, `REPORT_ALREADY_OPEN`, `INTERACTION_CONTEXT_REQUIRED`), `BlockedUsersNotifier` / `ReportSubmissionController`, or widget interactions (Block confirmation, Report validation 10–2000 chars, Blocked Users list & unblock, Discovery/Chat/Match overflow menus).
3. **Cloud Runtime Verification (`NOT VERIFIED`):**
   - Staging Cloud (`odfnltinkpjwsafvjbon`) is at 30 migrations (behind local 32-migration Day 3 baseline) with 0 active moderator/admin accounts. Live two-device end-to-end tests of blocking/unblocking/reporting in Android Staging APK cannot be verified until Day 3 + Day 6–7 migrations are safely built and deployed.
