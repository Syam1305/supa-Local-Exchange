# LocalExchange — Stage 4.12: Controlled Security Test Fixture Architecture

**Date:** 2026-12-20  
**Workspace:** `C:\Projects\LocalExchange`  
**Target Environment:** Supabase Staging (`odfnltinkpjwsafvjbon`, PostgreSQL `17.12`) & Isolated Local PostgreSQL `17.12`  
**Baseline Prerequisite:** Stage 4.11 (`PASS WITH CONDITIONS` — `13` passed, `0` failed, `6` blocked due to `0` Cloud fixtures / `0` Cloud moderator accounts)  
**Stage 4.12 Status:** **`READY FOR OWNER REVIEW`** *(Planning & Audit Only — Zero Cloud Writes Executed)*

---

## 1. Purpose & Evidence Classification

This architecture defines an isolated, dependency-aware, reversible (or cleanly terminalizable) test fixture design to unblock the six remaining runtime security checks from Stage 4.11 without contaminating real accounts, violating immutable audit rules, or weakening RLS.

Every statement below explicitly distinguishes:
1. **[VERIFIED]** — Behavior directly confirmed in Cloud staging (`odfnltinkpjwsafvjbon`), migrations, `pg_constraint`/`pg_trigger`/`pg_policies`, or Stage 4.10/4.11 runs.
2. **[SCHEMA-GAP / PRIVILEGED-SEED]** — Table exists with RLS, but currently lacks a user-facing creation RPC or client `INSERT` grant.
3. **[PROPOSED-FIXTURE]** — Synthetic staging or local PG test construct requiring owner sign-off before Stage 4.13 execution.

---

## 2. Schema, Foreign-Key, Trigger & RPC Reality Audit (Phase 1)

| Table | Verified Live RLS & Grants (`authenticated`) | Verified Foreign Keys & `ON DELETE` Actions | Verified Triggers & Mutation Rules | Operational / Cleanup Consequence **[VERIFIED]** |
| :--- | :--- | :--- | :--- | :--- |
| `platform_users` | `SELECT` only (`auth_user_id = auth.uid()`); `INSERT`/`UPDATE`/`DELETE` revoked; provisioned only via `provision_user()` (`role = 'user'`). | `auth_user_id -> auth.users(id) ON DELETE RESTRICT`. Referenced with `RESTRICT` by `liquidity_intents`, `match_requests`, `match_allocations`, `messages`, `location_proposals`, `temporary_location_shares`, `disputes`, `dispute_assignment_history`, `user_reports`, `appeals`. | `trg_platform_users_updated_at`. | **[VERIFIED]** Any synthetic user who creates an intent, message, proposal, share, or dispute **cannot** be hard-deleted while those children exist. Cleanup requires terminalizing children or `account_status = 'deleted'` / test isolation. |
| `user_profiles` | `SELECT` owner or assigned active dispute moderator; updated via `update_my_profile()`. | `user_id -> platform_users(id) ON DELETE CASCADE`. | `trg_user_profiles_updated_at`. | Safe only if parent `platform_users` row has zero `RESTRICT` dependents. |
| `match_allocations` | `SELECT` cash/UPI participant or assigned dispute moderator (`20261216150000`). Created via `respond_to_match_request(..., 'accept')`. | `match_request_id -> match_requests(id) RESTRICT`; `cash/upi_provider_intent_id -> liquidity_intents(id) RESTRICT`; `cash/upi_provider_user_id -> platform_users(id) RESTRICT`. | `trg_match_allocations_updated_at`. Writes immutable `audit_logs` on creation/cancel/dispute/resolve. | **[VERIFIED]** Irreversible financial-coordination audit trail (`audit_logs` + `reputation_events`). Cannot hard-delete parent users cleanly on Cloud once disputed. |
| `disputes` | `SELECT` allocation participant, assigned active `aal2` mod, or non-self `aal2` admin. Opened via `open_exchange_dispute()`; claimed via `claim_exchange_dispute()`; resolved via `resolve_exchange_dispute()`. | `allocation_id -> match_allocations(id) UNIQUE RESTRICT`; `opened_by_user_id -> platform_users(id) RESTRICT`; `assigned_moderator_id -> platform_users(id) SET NULL`; `resolved_by_admin_id -> platform_users(id) SET NULL`. | `trg_disputes_updated_at`. `open`/`claim`/`resolve` all write `audit_logs`, `match_events`, `notification_events` and force `conversations.status = 'read_only'` + revoke active `temporary_location_shares`. | **[VERIFIED]** Prerequisite state: allocation MUST be `meeting_confirmed` (within `scheduled_meet_at + 4h`) or `in_progress` AND session status in `('meeting_agreed','ready_to_meet','awaiting_dual_confirmation')`. `open_exchange_dispute` has `UNIQUE(allocation_id)` (1 dispute per allocation). |
| `dispute_assignment_history` | `SELECT` only via `is_admin_non_self_for_dispute(dispute_id)` (`role = 'admin'`, `aal2`, non-participant/non-opener). Written ONLY by `admin_reassign_exchange_dispute()` / `admin_recover_stale_exchange_dispute()`. | **`dispute_id -> disputes(id) RESTRICT`**, **`allocation_id -> match_allocations(id) RESTRICT`**, **`previous/new_moderator_id -> platform_users(id) RESTRICT`**, **`initiated_by_admin_id -> platform_users(id) RESTRICT`**. | **`trg_dispute_assignment_history_immutable_row` (`BEFORE UPDATE OR DELETE -> 42501`)** + **`trg_dispute_assignment_history_immutable_truncate` (`BEFORE TRUNCATE -> 42501`)** + `REVOKE MAINTAIN`. | **[VERIFIED CRITICAL CONSTRAINT]** Once a reassignment row exists in `dispute_assignment_history`, that row **cannot** be deleted/updated/truncated, and its `RESTRICT` FKs permanently lock that `dispute`, `match_allocation`, and all referenced user/moderator/admin `platform_users` rows against deletion. |
| `conversations` | `SELECT` participant, assigned active dispute mod, or non-participant `aal2` admin for active reports. **Zero client `INSERT` policy or RPC exists.** | `allocation_id -> match_allocations(id) UNIQUE CASCADE`. | `trg_conversations_updated_at`. Updated to `'read_only'` by `open_exchange_dispute` & `resolve_exchange_dispute`. | **[SCHEMA-GAP / PRIVILEGED-SEED]** `respond_to_match_request` does **not** auto-create `conversations` or `conversation_participants` yet; fixture creation requires privileged DB / `service_role` SQL seed. |
| `conversation_participants` | `SELECT` (`is_conversation_participant`); `UPDATE (last_read_at, is_muted)` own row. **Zero client `INSERT` policy or RPC exists.** | `conversation_id -> conversations(id) CASCADE`; `user_id -> platform_users(id) CASCADE`. | None beyond PK `(conversation_id, user_id)`. | **[SCHEMA-GAP / PRIVILEGED-SEED]** Must be seeded together with `conversations` via privileged SQL / `service_role` for both allocation providers. |
| `messages` | `SELECT` (`is_conversation_participant` OR assigned active dispute mod); `INSERT` (`sender=caller`, active, member, `is_conversation_pair_unblocked`); `UPDATE (deleted_at)` own rows. | `conversation_id -> conversations(id) CASCADE`; **`sender_user_id -> platform_users(id) RESTRICT`**. `UNIQUE (conversation_id, sender_user_id, client_message_id)`. | Check `char_length(body_text) BETWEEN 1 AND 2000`. Zero `audit_logs` write on `INSERT`. | **[VERIFIED]** `messages` soft-delete (`deleted_at = now()`) works for `sender_user_id`; hard-delete requires deleting the synthetic `conversation` (which cascades `messages`, freeing `sender_user_id` unless retained elsewhere) or running in local PG 17. |
| `user_blocks` | `SELECT`, `INSERT`, `DELETE` where `blocker_user_id = current_platform_user_id()`. Blocked party sees **0** rows. | `blocker_user_id -> platform_users(id) CASCADE`; `blocked_user_id -> platform_users(id) CASCADE`. `UNIQUE (blocker_user_id, blocked_user_id)`, `CHECK (blocker <> blocked)`. | None; does not write `audit_logs`. Direct `public.is_blocked_pair(uuid,uuid)` revoked from `authenticated`; `private.is_blocked_pair` isolated; `is_conversation_pair_unblocked(uuid)` participant-scoped (`20261218000000`). | **[VERIFIED]** Natively reversible via client `DELETE /rest/v1/user_blocks?id=eq.<id>` by `blocker_user_id`. |
| `location_proposals` | `SELECT` active session participants (`status IN ('proposed','approved')` & eligible allocation status) or assigned active dispute mod (`M1-D`/`M6-A`). Mutated via `propose_meeting_point()` & `respond_to_meeting_proposal()`. | `exchange_session_id -> exchange_sessions(id) CASCADE`; `proposed_by_user_id -> platform_users(id) RESTRICT`; `responded_by_user_id -> SET NULL`. | Partial unique index `uq_location_proposals_one_open_per_session` (`status = 'proposed'`); `uq_location_proposals_one_approved_per_session`; `is_public_place_attested = true` CHECK. | **[VERIFIED]** Coarse discovery (`discover_compatible_intents`) uses snapped 6-char geohash box center (`approx_zone_lat/lng`); exact coordinates exist only on `location_proposals` / `temporary_location_shares`. |
| `temporary_location_shares` | `SELECT` sharer always, or recipient ONLY while `status='active' AND expires_at > now() AND revoked_at IS NULL`. **Zero client `INSERT`/`UPDATE` grant or RPC exists.** | `exchange_session_id -> exchange_sessions(id) CASCADE`; **`sharer_user_id -> RESTRICT`**; **`recipient_user_id -> RESTRICT`**. | `trg_temporary_location_shares_updated_at`. `CHECK (sharer <> recipient)`, `CHECK (expires_at <= consent_granted_at + interval '60 minutes')`. Auto-revoked in `open_exchange_dispute` & `resolve_exchange_dispute`. | **[SCHEMA-GAP / PRIVILEGED-SEED]** No client RPC inserts or rotates live location yet. Must be seeded via privileged SQL / `service_role` in fixture tests; can be updated to `'revoked'` or removed cleanly via privileged cleanup if not dispute-locked. |
| `audit_logs` | `SELECT` only for `aal2` admins or `aal2` moderators strictly for their **assigned non-self disputes**. Client writes/TRUNCATE/MAINTAIN revoked. | `actor_user_id -> platform_users(id) SET NULL`. | **`trg_audit_logs_immutable_row` (`BEFORE UPDATE OR DELETE -> 42501`)** + **`trg_audit_logs_immutable_truncate` (`BEFORE TRUNCATE -> 42501`)**. | **[VERIFIED IMMUTABLE]** Rows in `audit_logs` MUST NEVER be deleted or altered. Any Cloud workflow that inserts into `audit_logs` leaves a permanent staging audit record. |

---

## 3. Isolated Test Identity Strategy (Phase 2 — Proposed)

**Non-Negotiable Isolation Rules:**
- **Do NOT touch** existing Cloud accounts (including owner accounts and Stage 4.11 verified accounts `LEX-MFD6BB` / User A and `LEX-MEFAUF` / User B).
- **Do NOT test against production** (`env.cloud.local.json` targets staging `odfnltinkpjwsafvjbon` only; enforce `APP_ENV=staging` pre-flight).
- **Synthetic Naming & Zero Accidental Elevation:** All disposable consumer identities provision strictly via `provision_user()` (`role = 'user'`), with `display_name` prefixed `[STG-FIX]`, synthetic city labels, and no moderator/admin assignment.

| Slot ID | Intended Role | Account State | Supabase Auth Provisioning (`PROPOSED`) | Accidental Privilege Guard |
| :--- | :--- | :--- | :--- | :--- |
| `SYNTH-FIX-A` | Cash Provider / Opener / Blocker / Sharer | `role='user'`, `account_status='active'`, `profile_completed=true` | Owner-approved Supabase Auth Admin creation using dedicated staging test number + `provision_user()` | `role` locked to `'user'` (`202611300002` revokes client writes on `platform_users`) |
| `SYNTH-FIX-B` | UPI Provider / Counterparty / Blocked / Recipient | `role='user'`, `account_status='active'`, `profile_completed=true` | Dedicated staging test number + `provision_user()` | `role` locked to `'user'` |
| `SYNTH-FIX-C` | Unrelated Third-Party Observer / Outsider | `role='user'`, `account_status='active'`, `profile_completed=true` | Dedicated staging test number + `provision_user()` | Zero shared intents/allocations/chats with `A` or `B` |
| `SYNTH-MOD-1` *(Separate Gate)* | Assigned Reviewer (`aal2` TOTP required) | Dedicated operator (`role='moderator'`, `active`), **never trades** | Strictly per `moderator_provisioning_and_revocation_runbook.md` **only after explicit owner sign-off** + TOTP MFA verified first | Cannot self-moderate (`SELF_MODERATION_FORBIDDEN`) |
| `SYNTH-MOD-2` *(Separate Gate)* | Unassigned Peer Moderator (`aal2` TOTP) | Dedicated operator (`role='moderator'`, `active`) | **Prefer Local PG 17.12 only** unless Cloud canary explicitly signed off | Tests unassigned denial (`DISPUTE_ACCESS_DENIED`) |
| `SYNTH-ADMIN-1` *(Separate Gate)* | Non-self Reassignment Admin (`aal2` TOTP) | Dedicated operator (`role='admin'`, `active`) | **Strongly recommend Local PG 17.12 only** because `admin_reassign_*` locks FKs in immutable `dispute_assignment_history` | Enforces `is_admin_non_self_for_dispute` |

---

## 4. Detailed Security Fixture Scenarios (Phase 3)

### Scenario A — Dispute Isolation (`FIX-SCN-A`)
- **Preconditions & Setup Chain:**
  1. `SYNTH-FIX-A` creates active `cash` intent; `SYNTH-FIX-B` creates opposite `upi` intent (`create_my_liquidity_intent`).
  2. `SYNTH-FIX-A` sends `create_match_request`; `SYNTH-FIX-B` calls `respond_to_match_request(..., 'accept')` -> creates `match_allocation` (`reserved`) + `exchange_session` (`coordinating`).
  3. `SYNTH-FIX-A` calls `propose_meeting_point(...)` (public venue with `[SYNTHETIC_COORD]`); `SYNTH-FIX-B` calls `respond_to_meeting_proposal(..., 'accept')` -> transitions allocation to `meeting_confirmed` & session to `meeting_agreed` within the unexpired meetup window.
  4. `SYNTH-FIX-A` calls `open_exchange_dispute(alloc_id, 'amount_mismatch', ...)` -> creates `disputes` (`open`), sets `match_allocations.status = 'disputed'`, `exchange_sessions.status = 'disputed'`, `conversations.status = 'read_only'`, revokes active `temporary_location_shares`, writes immutable `audit_logs`.
- **Assertions (Read-Only After Fixture Setup):**
  - Opener `SYNTH-FIX-A` & Counterparty `SYNTH-FIX-B` read their dispute via `GET /rest/v1/disputes` & `get_my_match_requests` (`200`, 1 row).
  - Unrelated `SYNTH-FIX-C` queries `GET /rest/v1/disputes` & `dispute_assignment_history` -> `200 []` (`0` rows).
  - With `SYNTH-MOD-1`: `aal1` JWT -> `claim_exchange_dispute` rejected (`42501 MFA_REQUIRED`); `aal2` JWT -> `claim_exchange_dispute` succeeds (`under_review`, `assigned_moderator_id = SYNTH-MOD-1`); `SYNTH-MOD-1` can read assigned dispute, session, `location_proposals`, `messages`, `audit_logs` (`target_table='disputes'`); `SYNTH-MOD-2` (`aal2`, unassigned) sees **0** direct `disputes`/`user_profiles`/`messages`/`audit_logs` rows for that dispute and `resolve_exchange_dispute` raises `42501 DISPUTE_ACCESS_DENIED`.
  - Self-involvement check (Local PG 17 preferred): if a participant/opener holds `moderator` or `admin` role at `aal2`, `claim_exchange_dispute`, `resolve_exchange_dispute`, `disputes` admin bypass, and `is_admin_non_self_for_dispute` all deny access.
  - Reassignment history (`dispute_assignment_history`): **Execute in Local PG 17.12 (`verify_stage4_45_m6_b`)** so Cloud never accumulates permanently `RESTRICT`-locked moderator/allocation chains unless owner explicitly authorizes a persistent Cloud canary.

### Scenario B — Conversation & Message Isolation (`FIX-SCN-B`)
- **Preconditions:** Active allocation between `SYNTH-FIX-A` & `SYNTH-FIX-B` (Scenario A steps 1–2 without opening dispute yet), **plus** privileged SQL/`service_role` seed inserting `1` `conversations` (`status='active'`) and `2` `conversation_participants` rows (`SYNTH-FIX-A`, `SYNTH-FIX-B`).
- **Assertions:**
  - `SYNTH-FIX-A` inserts a synthetic benign message (`POST /rest/v1/messages`, unique `client_message_id`); `SYNTH-FIX-B` reads it (`200`, 1 row); `SYNTH-FIX-C` (non-participant) receives `200 []` on `conversations`, `conversation_participants`, and `messages`.
  - Unassigned moderator receives `200 []` on `messages` (`is_assigned_dispute_moderator_for_conversation` = `false`).
  - Inactive/read-only state check: updating `conversations.status = 'read_only'` (or opening dispute) blocks subsequent `POST /rest/v1/messages` (`403 / 42501`).
  - Blocked participant check: see Scenario C / E.

### Scenario C — User Blocking (`FIX-SCN-C`)
- **Preconditions:** Synthetic conversation from Scenario B (or standalone users `SYNTH-FIX-A`, `SYNTH-FIX-B`, `SYNTH-FIX-C`).
- **Assertions:**
  - **Client Block (`POST /rest/v1/user_blocks`):** `SYNTH-FIX-A` inserts block against `SYNTH-FIX-B`.
  - **Asymmetric Visibility:** `SYNTH-FIX-A` (`SELECT` `user_blocks`) sees `1` row; blocked `SYNTH-FIX-B` sees `200 []` (`0` rows); outsider `SYNTH-FIX-C` sees `200 []`.
  - **Blocked Downstream Effects:** `SYNTH-FIX-B` or `SYNTH-FIX-A` `POST /rest/v1/messages` rejected (`403 / 42501`); `create_match_request` / `respond_to_match_request` rejected (`42501 USER_BLOCKED`); `discover_compatible_intents` excludes peer intents.
  - **F-CLD-03 Runtime Probes:** `POST /rest/v1/rpc/is_blocked_pair` -> `403 / 42501`; `Accept-Profile: private` -> `406 / PGRST106`; `is_conversation_pair_unblocked(conv_id)` returns **`false`** while blocked (even though caller is a conversation participant!).
  - **Reversible Unblocking:** `SYNTH-FIX-A` runs `DELETE /rest/v1/user_blocks?id=eq.<id>` -> `204/200`; `is_conversation_pair_unblocked(conv_id)` returns **`true`** again and message insertion resumes cleanly!

### Scenario D — Temporary Exact-Location Privacy (`FIX-SCN-D`)
- **Preconditions:** Active intents + allocation + `exchange_session` between `SYNTH-FIX-A` & `SYNTH-FIX-B`. Use redacted `[SYNTHETIC_COORD]` placeholder points in staging city only (never log coordinates).
- **Assertions:**
  - **Before Mutual Acceptance / Match:** `discover_compatible_intents` returns snapped `approx_zone_lat`/`approx_zone_lng` (6-char geohash box center), **never** `approx_location` or exact venue coordinates; `user_profiles` REST exposes zero location coordinates; `SYNTH-FIX-C` reads `200 []` on `location_proposals` & `temporary_location_shares`.
  - **Location Proposals (RPC-Backed):** `propose_meeting_point` -> `location_proposals` (`proposed`) visible to `A` & `B`, invisible (`200 []`) to `C`; once rejected/withdrawn or allocation cancelled/expired, `location_proposals` returns `200 []` and `_build_my_match_request_payload` nulls `exact_lat`/`exact_lng`/`place_address`.
  - **Temporary Live Location Shares (Privileged Seed):** Seed 3 synthetic rows in `temporary_location_shares` (respecting `expires_at <= consent_granted_at + interval '60 minutes'`):
    1. `active`: `expires_at = now() + 30m`, `revoked_at = NULL` -> sharer `A` sees row; recipient `B` sees row (`200`, 1 row); outsider `C` sees `200 []`.
    2. `expired`: `consent_granted_at = now() - 40m`, `expires_at = now() - 5m`, `status = 'active'` (clock-expired) or `'expired'` -> sharer `A` sees row; recipient `B` receives **`200 []`** because RLS checks `status = 'active' AND expires_at > now() AND revoked_at IS NULL`.
    3. `revoked`: `status = 'revoked'`, `revoked_at = now()` (or auto-revoked when opening dispute) -> recipient `B` receives **`200 []`**.

### Scenario E — Message Insertion Authorization (`FIX-SCN-E`)
Separated strictly into **Write-Negative (No Persisted Row)** vs **Write-Positive (Creates Row)**:
- **Negative / Rejection Probes (Zero Messages Inserted):**
  - Outsider `SYNTH-FIX-C` `POST /rest/v1/messages` with `conversation_id = <A-B conv>` -> `403 / 42501` (`is_conversation_participant` fails).
  - Spoofed `sender_user_id = SYNTH-FIX-B` using `SYNTH-FIX-A` JWT -> `403 / 42501`.
  - Blocked pair (`user_blocks` active between `A` & `B`) -> `403 / 42501` (`is_conversation_pair_unblocked` fails).
  - Inactive conversation (`status IN ('read_only','closed','blocked')`) -> `403 / 42501`.
  - Invalid payload (`body_text = ''` or `> 2000` chars) -> `400 / 23514` (`CHECK` constraint violation).
- **Positive Insert & Soft-Delete (Writes 1 Message Row):**
  - Active unblocked participant `SYNTH-FIX-A` inserts benign `[STG-FIX] ping` with fresh UUID `client_message_id` -> `201 Created`.
  - Replaying identical `(conversation_id, sender_user_id, client_message_id)` -> `409 / 23505` (`uq_messages_idempotent`).
  - `SYNTH-FIX-A` soft-deletes own message via `PATCH /rest/v1/messages?id=eq.<msg_id>` (`deleted_at = now()`) -> `200/204`.

### Scenario F — Moderator `AAL2` Enforcement (`FIX-SCN-F`)
- Covers: `aal1` denial (`42501 MFA_REQUIRED`), `aal2` claim (`claim_exchange_dispute`), `aal2` queue/detail/resolve (`resolved_completed` or `resolved_cancelled`), unassigned `aal2` moderator denial (`42501 DISPUTE_ACCESS_DENIED`), admin self-moderation block (`is_admin_non_self_for_dispute` & `SELF_MODERATION_FORBIDDEN`), assignment-scoped visibility on `user_profiles`/`location_proposals`/`messages`/`audit_logs`, and `audit_logs` + `dispute_assignment_history` immutability triggers (`42501`).
- **Critical Architecture Split:** All destructive, negative-mutation (`UPDATE`/`DELETE`/`TRUNCATE` on immutable tables), and `dispute_assignment_history` (`ON DELETE RESTRICT`) assertions **already pass locally in PostgreSQL 17.12 (`9/9` suites)** and SHOULD continue running in disposable local PostgreSQL 17.12 rather than writing permanent moderator reassignment chains onto Cloud staging. Cloud execution of Scenario F is gated on explicit owner provisioning approval for **at most one time-boxed staging moderator canary**, followed by immediate role revocation.

---

## 5. Reversible Cleanup & Creation/Teardown Order (Phase 4)

Because `audit_logs` and `dispute_assignment_history` enforce hard `42501` immutability triggers and `disputes` / `messages` / `location_proposals` / `match_allocations` enforce `ON DELETE RESTRICT` FKs:

### Safe Creation Dependency Chain
1. `auth.users` (`SYNTH-FIX-A/B/C`) -> `provision_user()` -> `update_my_profile()` (`user_profiles`)
2. *(Optional for Chat/Block)* Client `POST /rest/v1/user_blocks` (or after step 4)
3. `create_my_liquidity_intent` (`A`, `B`) -> `create_match_request` -> `respond_to_match_request('accept')` (`match_allocations` + `exchange_sessions` + `audit_logs`)
4. *(Privileged seed only if Scenario B/D/E)* `INSERT INTO conversations` -> `INSERT INTO conversation_participants` -> `INSERT INTO temporary_location_shares`
5. `propose_meeting_point` -> `respond_to_meeting_proposal('accept')` -> `messages` INSERT (Scenario B/E)
6. *(Only if Scenario A/F)* `open_exchange_dispute` -> *(if Mod Gate)* `claim_exchange_dispute` -> `resolve_exchange_dispute`

### Safe Cleanup & Reversibility Plan
1. **Unblock Cleanup (100% Reversible via Client):** `SYNTH-FIX-A` deletes `user_blocks` row (`DELETE /rest/v1/user_blocks?id=eq.<id>`).
2. **Ephemeral Chat / Share Cleanup (Privileged `service_role` / SQL — When No Dispute/Assignment History Locks Exist):**
   - `DELETE FROM temporary_location_shares WHERE id IN (...)` (leaves zero audit log!).
   - Soft-delete test `messages` via participant `PATCH`, or `DELETE FROM conversations WHERE id = <conv_id>` (`ON DELETE CASCADE` removes `conversation_participants` and `messages` without firing `sender_user_id RESTRICT`, **only** when `user_reports` doesn't reference it — `user_reports.conversation_id` is `ON DELETE SET NULL`).
3. **Allocation / Intent / Dispute Terminalization (Never Cascade-Deleted!):**
   - Do **NOT** delete `audit_logs`, `dispute_assignment_history`, `disputes`, `match_allocations`, or `reputation_events`.
   - Terminalize non-disputed test allocations via `cancel_allocation(...)` (before meeting confirmation -> zero reputation penalty!) and cancel synthetic `liquidity_intents` via `cancel_my_liquidity_intent(...)`.
   - If a Cloud dispute fixture was opened (Scenario A/F), close it cleanly to a terminal status (`resolved_cancelled` via approved canary moderator OR leave tagged `[STG-FIX]`) and deactivate synthetic user accounts (`account_status = 'deleted'` / ban sign-in in Auth Admin) so synthetic fixtures can never be matched by real staging testers.
4. **Moderator Account Cleanup (`moderator_provisioning_and_revocation_runbook.md` Section 6):** Immediately demote `platform_users.role` back to `'user'` (`account_status = 'suspended'`), revoke Auth sessions, and delete MFA factors upon test completion.
