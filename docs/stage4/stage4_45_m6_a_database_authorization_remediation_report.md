# LocalExchange — Stage 4.45 M6-A: Database Authorization Remediation Report

**Date:** 2026-12-16  
**Workspace:** `C:\Projects\LocalExchange`  
**Scope:** Local PostgreSQL / Supabase database remediation only (zero Supabase Cloud writes, zero moderator provisioning, zero Flutter code/test edits)  
**Target Environment Verified:** Docker container `supabase_db_local_exchange` running `PostgreSQL 15.20 on x86_64-pc-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit` (`27` applied migrations through `20261216150000`)

---

## 1. Executive Summary

Stage 4.45 M6-A remediates the two database authorization findings identified during the M5 Moderator Workflow Integration & Security Audit:

- **H-01 (Closed):** Replaced residual blanket `OR public.is_moderator_or_admin()` direct `SELECT` RLS policies across 13 tables (`disputes`, `audit_logs`, `liquidity_intents`, `user_profiles`, `match_requests`, `match_allocations`, `match_events`, `exchange_sessions`, `intent_status_history`, `reputation_events`, `user_reports`, `appeals`, `conversations`) with assignment-scoped moderator policies and explicitly scoped non-self admin oversight. Preserved all table-level `SELECT` privileges required by Stage 4.35 while preventing direct PostgREST table bypasses of M2 RPC restrictions.
- **M-01 (Closed):** Hardened `public.resolve_exchange_dispute(uuid, text, text, uuid)` to enforce active AAL2 moderator/admin authentication, non-self participation, and strict assignment ownership (`assigned_moderator_id = v_caller_user_id`), explicitly rejecting unclaimed `open` disputes and preventing hijacking of `appealed` disputes by unassigned moderators. Missing disputes, self-involved callers, unclaimed `open` disputes, and disputes assigned to another moderator all fail closed with identical non-enumerating `42501 DISPUTE_ACCESS_DENIED` errors.

Both findings are closed via forward-only migration `supabase/migrations/20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql`, verified against the dedicated rolled-back SQL security suite `supabase/tests/verify_stage4_45_m6_a_authorization_remediation.sql` plus five existing regression suites (`ALL 6 SUITES PASSED`).

---

## 2. Original Vulnerabilities

### 2.1 H-01 — Residual Blanket Moderator `SELECT` Policies
Prior to M6-A, original Stage 4 `SELECT` RLS policies on 13 operational and audit tables still included `OR public.is_moderator_or_admin()`. While M1 tightened `messages`, `location_proposals`, `platform_users`, and `audit_logs` write paths, any active AAL2 moderator could issue direct PostgREST `SELECT` queries against those 13 tables to inspect:
- Unclaimed `open` disputes and disputes assigned to other moderators (`disputes`).
- Unrelated `liquidity_intents` (including approximate coordinates, geohashes, area labels, and notes) and `intent_status_history`.
- Unrelated `user_profiles`, `match_requests`, `match_allocations`, `match_events`, and `exchange_sessions`.
- Non-dispute `audit_logs` and unrelated `disputes` audit entries, as well as `reputation_events`, `user_reports`, `appeals`, and unrelated `conversations`.

Because table-level `SELECT` grants to `authenticated` are intentionally preserved (and asserted by `supabase/tests/verify_stage4_35_hardening.sql`), RLS alone must enforce assignment and oversight isolation.

### 2.2 M-01 — Dispute Resolution Ownership Bypass
Prior to M6-A, `public.resolve_exchange_dispute` permitted an AAL2 moderator/admin to resolve an unclaimed `open` dispute without first acquiring ownership through `claim_exchange_dispute`, and permitted resolving `appealed` disputes without enforcing `assigned_moderator_id = v_caller_user_id`.

---

## 3. Exact Schema, Helper, and Policy Changes

Forward-only migration: `supabase/migrations/20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql`

### 3.1 Assignment-Scoping Security-Definer Helpers
All three helpers are created owned by `postgres` with `SECURITY DEFINER`, `STABLE`, pinned `search_path=pg_catalog, public, extensions`, `EXECUTE` revoked from `PUBLIC` and `anon`, and `EXECUTE` granted strictly to `authenticated`:

1. `public.is_assigned_dispute_moderator_for_allocation(p_allocation_id uuid)`
2. `public.is_assigned_dispute_moderator_for_match_request(p_match_request_id uuid)`
3. `public.is_assigned_dispute_moderator_for_user_profile(p_user_id uuid)`

Each helper requires `public.is_moderator_or_admin()` (active moderator/admin at `aal2`), `d.assigned_moderator_id = current_platform_user_id()`, dispute status in `('under_review', 'appealed', 'resolved_completed', 'resolved_cancelled', 'closed')`, and exclusion of self-involvement (`opened_by_user_id`, `cash_provider_user_id`, `upi_provider_user_id`).

### 3.2 Complete `SELECT` Policy Set Across All 13 Remediated Tables (Live `pg_policies` Verified)

| Table | Active `SELECT` Policy Name | Remediated Access Scope (`TO authenticated`) |
|---|---|---|
| `disputes` | `disputes_select_participants_or_mod` | Allocation participants OR assigned moderator (`is_assigned_dispute_moderator_for_allocation(allocation_id)`) OR non-self `is_admin_user()` (`opened_by_user_id <> current_platform_user_id()` AND `NOT is_allocation_participant(allocation_id)`) |
| `audit_logs` | `audit_logs_select_mod_or_admin` | `is_admin_user()` OR active AAL2 moderator strictly for `target_table = 'disputes'` where `target_id` matches an assigned, non-self dispute in `('under_review', 'appealed', 'resolved_completed', 'resolved_cancelled', 'closed')` |
| `liquidity_intents` | `liquidity_intents_select_owner` | Owner only (`owner_user_id = current_platform_user_id()`); blanket moderator policy `liquidity_intents_select_owner_or_mod` dropped |
| `intent_status_history` | `intent_status_history_select_owner` | Owner via parent `liquidity_intents` only; blanket moderator policy `intent_status_history_select_owner_or_mod` dropped |
| `user_profiles` | `user_profiles_select_own_or_assigned_mod` | Own profile (`user_id = current_platform_user_id()`) OR `is_assigned_dispute_moderator_for_user_profile(user_id)`; blanket policy `user_profiles_select_own_or_mod` dropped |
| `match_requests` | `match_requests_select_participants` | Requester/target participants OR `is_assigned_dispute_moderator_for_match_request(id)` |
| `match_allocations` | `match_allocations_select_participants_or_mod` | Cash/UPI participants OR `is_assigned_dispute_moderator_for_allocation(id)` |
| `match_events` | `match_events_select_participants_or_mod` | Allocation/match-request participants OR `is_assigned_dispute_moderator_for_allocation(allocation_id)` OR `is_assigned_dispute_moderator_for_match_request(match_request_id)` |
| `exchange_sessions` | `exchange_sessions_select_participants_or_mod` | Allocation participants OR `is_assigned_dispute_moderator_for_allocation(allocation_id)` |
| `conversations` | `conversations_select_participant_or_reported_mod` | Conversation participants OR `is_assigned_dispute_moderator_for_conversation(id)` OR non-participant `is_admin_user()` for active non-self `user_reports` (`submitted`, `under_review`, `appealed`) |
| `reputation_events` | `reputation_events_select_own_or_mod` | Subject user (`user_id = current_platform_user_id()`) OR assigned dispute moderator when `allocation_id IS NOT NULL` (`is_assigned_dispute_moderator_for_allocation(allocation_id)`) OR non-self `is_admin_user()` |
| `user_reports` | `user_reports_select_reporter_or_mod` | Reporter (`reporter_user_id = current_platform_user_id()`) OR non-self `is_admin_user()` (`reported_user_id <> current_platform_user_id()`) |
| `appeals` | `appeals_select_appellant_or_mod` | Appellant (`user_id = current_platform_user_id()`) OR non-self `is_admin_user()` (`user_id <> current_platform_user_id()`) |

Complementary M1 policies on `messages` (`messages_select_participant`), `location_proposals` (`location_proposals_select_participants_or_mod`), and `platform_users` (`platform_users_select_own`) remain intact and were confirmed live in `pg_policies`.

---

## 4. Resolution-Function Changes (`public.resolve_exchange_dispute`)

`public.resolve_exchange_dispute(p_dispute_id uuid, p_outcome text, p_resolution_summary text, p_idempotency_key uuid DEFAULT NULL)` was updated in `supabase/migrations/20261216150000_stage_4_45_m6_a_database_authorization_remediation.sql` with `SECURITY DEFINER`, owner `postgres`, `search_path=pg_catalog, public, extensions`, `EXECUTE` revoked from `PUBLIC`/`anon`, and granted to `authenticated`:

1. Enforces authenticated active moderator/admin caller with `aal2` via `is_moderator_or_admin()` (`42501` if not).
2. Validates `p_outcome IN ('resolved_completed', 'resolved_cancelled')` and non-empty `p_resolution_summary`.
3. Acquires row lock on dispute/allocation (`FOR UPDATE`) and checks idempotency via SHA-256 + legacy request matching.
4. Fails closed with identical non-enumerating error `DISPUTE_ACCESS_DENIED: Dispute not found or not accessible` (`ERRCODE = '42501'`) if:
   - The dispute or parent allocation does not exist;
   - Caller is a dispute/allocation participant (`opened_by_user_id`, `cash_provider_user_id`, `upi_provider_user_id`);
   - `v_dispute.status = 'open'` (unclaimed disputes must be claimed via `claim_exchange_dispute` first); or
   - `v_dispute.assigned_moderator_id IS DISTINCT FROM v_caller_user_id` (applies equally to `under_review`, `appealed`, and terminal disputes).
5. Rejects terminal disputes when called by the assigned moderator with `55000 DISPUTE_ALREADY_RESOLVED`.
6. Preserves atomic settlement/cancellation, reputation updates, notification events, and immutable `audit_logs` writes.

---

## 5. Before / After Authorization Behavior

| Scenario / Actor | Before M6-A | After M6-A |
|---|---|---|
| Active AAL2 moderator querying `disputes` directly via PostgREST | Could read all `open`, other-moderator, and own disputes | Reads **only** disputes assigned to them (`under_review`/`appealed`/terminal) unless participating |
| Active AAL2 moderator querying `liquidity_intents` / `intent_status_history` / unrelated `user_profiles` | Could read all users' intents, locations, history, and profiles | `0` rows on `liquidity_intents` and `intent_status_history` (owner-only); `user_profiles` limited to own + currently assigned dispute participants |
| Active AAL2 moderator querying `audit_logs` directly | Could enumerate all system audit logs | Reads **only** `target_table = 'disputes'` rows for disputes assigned to them |
| Active AAL2 admin querying oversight tables | Blanket access across all 13 tables including self records & unrelated intents | Non-self oversight on `disputes`, `audit_logs`, `user_reports`, `appeals`, `reputation_events`, and actively reported `conversations`; denied unrelated `liquidity_intents`, `user_profiles`, `match_allocations`, `exchange_sessions` |
| Moderator calling `resolve_exchange_dispute` on unclaimed `open` dispute | Allowed (bypassed claim ownership) | Rejected with `42501 DISPUTE_ACCESS_DENIED: Dispute not found or not accessible` |
| Unassigned moderator calling `resolve_exchange_dispute` on `appealed` dispute | Could resolve `appealed` dispute without assignment | Rejected with `42501 DISPUTE_ACCESS_DENIED: Dispute not found or not accessible` |
| Unassigned moderator probing non-existent vs claimed vs terminal dispute | Mixed states | Identical `42501 DISPUTE_ACCESS_DENIED: Dispute not found or not accessible` |
| Assigned AAL2 moderator calling `resolve_exchange_dispute` on claimed `under_review` / `appealed` dispute | Allowed | Allowed; idempotent replay returns identical payload with zero duplicate audit/notification rows |

---

## 6. Local Verification & Regression Results

Executed locally against `supabase_db_local_exchange` (`PostgreSQL 15.20 on x86_64-pc-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit`):

| Suite | Scope Covered | Result |
|---|---|---|
| `supabase/tests/verify_stage4_45_m6_a_authorization_remediation.sql` | Static `pg_proc`/`pg_policies` checks, participant access, unassigned/assigned/AAL1/admin direct RLS matrix across all 13+3 tables, M2 RPC compatibility, `open`/`appealed`/hijack/non-existent/AAL1/self-mod/suspended/idempotency/terminal `resolve_exchange_dispute` tests | **PASSED** (`Stage 4.45 M6-A authorization remediation verification PASSED.`, `ROLLBACK`) |
| `supabase/tests/verify_stage4_45_m1_moderator_hardening.sql` | AAL2 checks, capability gating, claim concurrency/ownership, M1 triggers & audit immutability | **PASSED** (`ROLLBACK`) |
| `supabase/tests/verify_stage4_45_m2_moderator_rpcs.sql` | Queue pagination, detail payload, privacy redaction, non-assigned rejection | **PASSED** (`ROLLBACK`) |
| `supabase/tests/verify_stage4_39_batch2_disputes.sql` | End-to-end exchange dispute open/claim/resolve complete & cancel lifecycle (updated for M1+M6-A claim-before-resolve invariant) | **PASSED** (`ROLLBACK`) |
| `supabase/tests/verify_stage4_35_hardening.sql` | Table/function privilege matrix across 14 domain tables, report & audit log security | **PASSED** (`ROLLBACK`) |
| `supabase/tests/verify_stage4_42_idempotency_retention.sql` | SHA-256 idempotency, conflict detection, replay protection (updated for M6-A claim-before-resolve invariant) | **PASSED** (`ROLLBACK`) |

**Live Catalog Verification:**
- `supabase_migrations.schema_migrations`: `total_migrations = 27`, `latest_migration = 20261216150000`.
- All 8 moderation RPCs/helpers (`claim_exchange_dispute`, `get_moderator_dispute_detail`, `get_moderator_dispute_queue`, `get_my_moderation_capabilities`, `is_assigned_dispute_moderator_for_allocation`, `is_assigned_dispute_moderator_for_match_request`, `is_assigned_dispute_moderator_for_user_profile`, `resolve_exchange_dispute`) verified `owner = postgres`, `prosecdef = t`, `proconfig = {"search_path=pg_catalog, public, extensions"}`, `pub_exec = f`, `anon_exec = f`, `auth_exec = t`.

---

## 7. Remaining Risks & Pre-existing Test Adjustments

1. **Test-fixture updates to pre-M1 scripts:** `supabase/tests/verify_stage4_39_batch2_disputes.sql` and `supabase/tests/verify_stage4_42_idempotency_retention.sql` pre-dated `claim_exchange_dispute` and called `resolve_exchange_dispute` directly on unclaimed `open` disputes; both were updated minimally to call `claim_exchange_dispute` before `resolve_exchange_dispute` while preserving every existing assertion.
2. **Stage 4.45 M6-B client/UX items still open (out of M6-A scope):** Non-blocking Flutter UX items identified in M5 (stale session cache handling across account changes, `M-02`..`M-04` UI conflict/retry polish) remain unaddressed until M6-B.
3. **GoTrue live MFA / AAL2 JWT issuance unverified locally:** Local SQL verification exercised `request.jwt.claims` with simulated `aal1`/`aal2` JWT claims inside PostgreSQL transactions; end-to-end Supabase Auth MFA enrollment and AAL2 token minting remain unverified against Cloud.

---

## 8. Cloud Deployment Blockers

1. **Pending Cloud migration push:** Migrations `20261211120000` (M1), `20261211130000` (M2), and `20261216150000` (M6-A) have **not** been pushed to Supabase Cloud (`24` migrations currently on Cloud).
2. **Zero Cloud moderators provisioned:** Following `docs/stage4/moderator_provisioning_and_revocation_runbook.md`, controlled Cloud moderator provisioning with enrolled TOTP/MFA (`aal2`) has not yet been performed.
3. **Pending M6-B & explicit Go/No-Go approval:** M6-B Flutter hardening and explicit authorization for Cloud deployment are still required before any Cloud write or provisioning.
