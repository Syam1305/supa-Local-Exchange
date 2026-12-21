# LocalExchange — Stage 4.45 M6-B: Moderator Administration (Secure Reassignment & Stale-Claim Recovery) Report

**Date:** 2026-12-16  
**Workspace:** `C:\Projects\LocalExchange`  
**Scope:** Local PostgreSQL / Supabase administrative reassignment & stale-claim recovery implementation (zero Supabase Cloud writes, zero moderator provisioning, zero Flutter production/test edits)  
**Local Database State:** `supabase_db_local_exchange` (`PostgreSQL 15.20 on x86_64-pc-linux-gnu, compiled by gcc (GCC) 15.2.0, 64-bit`), **`28`** applied migrations (`latest_migration = 20261216160000`), `0` committed moderator/admin users  
**Supabase Cloud Status:** **UNCHANGED** (remains at `24` migrations with `0` provisioned moderator/admin accounts; no Cloud push or Auth writes performed)

---

## 1. Executive Summary

Stage 4.45 M6-B closes M5 audit finding **M-02** (`disputes` locked to suspended or revoked moderators, and lack of an audited administrative reassignment and stale-claim recovery workflow) through forward-only migration [20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql).

### Flutter Scope Decision
A **database-only implementation is sufficient** for M6-B:
- Existing Flutter moderation screens (`ModerationDashboardScreen`, `ModerationQueueScreen`, `ModeratorDisputeDetailScreen`) serve moderator claim/resolution workflows and rely strictly on M2 RPCs (`get_moderator_dispute_queue`, `get_moderator_dispute_detail`), whose schemas and compatibility remain 100% intact.
- Once a dispute is reassigned via `admin_reassign_exchange_dispute` or recovered via `admin_recover_stale_exchange_dispute`, recovered `'open'` disputes immediately reappear in eligible moderators' claimable `open` queue, and reassigned `'under_review'` / `'appealed'` disputes immediately transfer `get_moderator_dispute_detail`, M6-A RLS, and `resolve_exchange_dispute` rights from the old assignee to the new active assignee without altering Flutter workflows or exposing admin controls in the client app.

---

## 2. M-02 Problem & Root Cause

Before M6-B:
1. If a moderator claimed a dispute (`disputes.status = 'under_review'`, `assigned_moderator_id = <mod_id>`) or held an `'appealed'` assignment and was subsequently suspended (`account_status <> 'active'`) or role-revoked (`role = 'user'`), `claim_exchange_dispute`, `resolve_exchange_dispute`, and `get_moderator_dispute_detail` locked out other moderators while blocking the suspended/revoked moderator, leaving the dispute stranded without any audited admin RPC for recovery or transfer.
2. There was no append-only history table recording `previous_moderator_id -> new_moderator_id`, initiating admin, action classification (`reassigned`, `unassigned`, `recovered`), reason, and idempotency reference, forcing ad-hoc manual SQL recovery per `docs/stage4/moderator_provisioning_and_revocation_runbook.md` §8.

---

## 3. Schema & RPC Changes

### 3.1 Append-Only Table: `public.dispute_assignment_history`
- **Columns:** `id`, `dispute_id` (`ON DELETE RESTRICT`), `allocation_id` (`ON DELETE RESTRICT`), `previous_moderator_id`, `new_moderator_id`, `initiated_by_admin_id` (`NOT NULL`), `action_type` (`'reassigned' | 'unassigned' | 'recovered'`), `previous_status` (`'open' | 'under_review' | 'appealed'`), `new_status` (`'open' | 'under_review' | 'appealed'`), `reason` (`char_length(btrim(reason))` `10..500`), `idempotency_key`, `created_at`.
- **Constraint (`chk_dispute_assignment_history_target_state`):** Requires `'unassigned'` to have `previous_moderator_id IS NOT NULL`, `new_moderator_id IS NULL`, and `new_status = 'open'`; requires `'reassigned'` and `'recovered'` to have `new_moderator_id IS NOT NULL` and `new_status IN ('under_review', 'appealed')`.
- **Privileges & Immutability:** All client write privileges (`INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`, `REFERENCES`, `TRIGGER`, plus PG17+ `MAINTAIN`) revoked from `PUBLIC`, `anon`, `authenticated`; `BEFORE UPDATE OR DELETE` and `BEFORE TRUNCATE` triggers (`prevent_dispute_assignment_history_mutation()`) enforce append-only immutability even against table owners (`42501 ASSIGNMENT_HISTORY_IMMUTABLE`).
- **RLS (`dispute_assignment_history_select_admin`):** Active AAL2 `admin` callers (`is_admin_non_self_for_dispute(dispute_id)`) may `SELECT` non-self history records without loosening `match_allocations` direct `SELECT` RLS; ordinary users and non-admin moderators see `0` rows.

### 3.2 Administrative RPCs & Helper

| Function | Volatility / Security | Purpose |
|---|---|---|
| `public.is_admin_non_self_for_dispute(p_dispute_id uuid)` | `STABLE SECURITY DEFINER` | Non-self `is_admin_user()` RLS predicate for `dispute_assignment_history` |
| `public.admin_list_stale_exchange_disputes(p_limit int DEFAULT 25, p_cursor_created_at timestamptz DEFAULT NULL, p_cursor_id uuid DEFAULT NULL)` | `STABLE SECURITY DEFINER` | Keyset-paginated read RPC returning non-self `under_review`/`appealed` disputes whose `assigned_moderator_id` is missing, `account_status <> 'active'`, or `role NOT IN ('moderator', 'admin')`, omitting participant PII and coordinates |
| `public.admin_reassign_exchange_dispute(p_dispute_id uuid, p_target_moderator_id uuid, p_reason text, p_idempotency_key uuid DEFAULT NULL)` | `VOLATILE SECURITY DEFINER` | Transfers a non-terminal dispute (`open`, `under_review`, `appealed`) to an eligible active non-participant moderator |
| `public.admin_recover_stale_exchange_dispute(p_dispute_id uuid, p_target_moderator_id uuid DEFAULT NULL, p_reason text DEFAULT ..., p_idempotency_key uuid DEFAULT NULL)` | `VOLATILE SECURITY DEFINER` | Authoritatively verifies the assignee is suspended/inactive/revoked/missing, then either transfers to an eligible active non-participant moderator (`recovered`) or requeues to unclaimed `open` (`unassigned`) |

All functions are owned by `postgres`, pin `search_path=pg_catalog, public, extensions` (or `pg_catalog, public` on the trigger helper), revoke `EXECUTE` from `PUBLIC` and `anon`, and grant `EXECUTE` only to `authenticated` (with trigger helper revoked from `authenticated` as well).

---

## 4. Authorization Model

1. **Identity & Role:** Caller identity is derived exclusively from `auth.uid()` mapped to `platform_users`; rejects unauthenticated (`42501`), unprovisioned (`P0002`), suspended/inactive (`42501`), non-admin moderators (`42501 FORBIDDEN_ADMIN_ONLY`), and ordinary users (`42501`).
2. **MFA Assurance (`aal2`):** Enforced via `public._current_jwt_aal() = 'aal2'` and `public.is_admin_user()`; AAL1 sessions fail closed (`42501 MFA_REQUIRED`).
3. **Anti-Self-Moderation & Anti-Enumeration:** Initiating administrators who opened or participated in the exchange receive the exact same `42501 DISPUTE_ACCESS_DENIED: Dispute not found or not accessible` error as non-existent dispute IDs. Target moderators who opened or participated in the exchange are rejected with `42501 SELF_MODERATION_FORBIDDEN`.
4. **Authoritative Target & Stale Eligibility:** Stale detection and target eligibility are evaluated directly against `public.platform_users` (`account_status = 'active'` and `role IN ('moderator', 'admin')` under `FOR SHARE`); client flags are never accepted. Active moderator assignments cannot be recovered as stale (`55000 ASSIGNMENT_NOT_STALE`).

---

## 5. State-Transition Rules

| RPC | Allowed Prior `disputes.status` | Prior Assignee Requirement | Resulting `disputes.status` & Assignee | Rejected States |
|---|---|---|---|---|
| `admin_reassign_exchange_dispute` | `'open'`, `'under_review'`, `'appealed'` | Any (except same active target `55000 SAME_ASSIGNED_MODERATOR`) | `'open'` -> `'under_review'`; `'under_review'`/`'appealed'` preserved; `assigned_moderator_id = target`, `claimed_at = now()` | `'resolved_completed'`, `'resolved_cancelled'`, `'closed'` (`55000`) |
| `admin_recover_stale_exchange_dispute` (with target mod) | `'under_review'`, `'appealed'` | Current assignee `NOT active` OR `NOT moderator/admin` | Preserves `'under_review'` / `'appealed'`; `assigned_moderator_id = target`, `claimed_at = now()` (`action_type = 'recovered'`) | `'open'` / unassigned (`55000`), active assignee (`55000`), terminal (`55000`) |
| `admin_recover_stale_exchange_dispute` (`target = NULL`) | `'under_review'`, `'appealed'` | Current assignee `NOT active` OR `NOT moderator/admin` | `'open'`, `assigned_moderator_id = NULL`, `claimed_at = NULL` (`action_type = 'unassigned'`) | `'open'` / unassigned (`55000`), active assignee (`55000`), terminal (`55000`) |

---

## 6. Idempotency & Concurrency Design

- **SHA-256 Request Fingerprinting (`_idempotency_prepare` / `_idempotency_store`):** Canonical arrays `['admin_reassign_exchange_dispute', p_dispute_id, p_target_moderator_id, v_reason]` and `['admin_recover_stale_exchange_dispute', p_dispute_id, p_target_moderator_id, v_reason]` are hashed via SHA-256 under advisory transaction lock (`24h` retention). Identical retries return the cached response with zero duplicate `dispute_assignment_history`, `audit_logs`, or `match_events` inserts; reused keys with changed parameters raise `23505 IDEMPOTENCY_CONFLICT`.
- **Deterministic Row Locking & Conditional Updates:** `SELECT ... FOR UPDATE` locks `disputes` -> `match_allocations`, followed by `FOR SHARE` on involved `platform_users`, and conditional `UPDATE public.disputes ... WHERE id = ... AND status = ... AND assigned_moderator_id IS NOT DISTINCT FROM ...` so simultaneous callers serialize safely in PostgreSQL `READ COMMITTED` mode.
- **Privacy in `match_events`:** Timeline `match_events` omit internal operator UUIDs (visible only to participants in `match_events_select_participants_or_mod`), while `dispute_assignment_history` and `audit_logs` record full moderator/admin attribution for AAL2 admin oversight.

---

## 7. Verification Results

### 7.1 Dedicated M6-B Rolled-Back SQL Verification (`verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql`)
**Result:** **PASSED** (`Stage 4.45 M6-B reassignment & stale-recovery SQL verification PASSED.`, `ROLLBACK`)

Verified assertions (Cases 1–14 + static hygiene):
- Static `pg_proc` ownership/`SECURITY DEFINER`/`search_path`/grant checks and `pg_policies` zero blanket `is_moderator_or_admin()` checks.
- Client `INSERT`/`UPDATE`/`DELETE` blocked (`42501`) and owner immutability triggers (`BEFORE UPDATE`/`DELETE`/`TRUNCATE`) verified on `dispute_assignment_history`.
- Denied AAL1 admin (`42501`), AAL2 non-admin moderator (`42501`), suspended/revoked admin (`42501`), ordinary user (`42501`), unauthenticated caller (`42501`), and non-enumerating self-involved admin (`42501 DISPUTE_ACCESS_DENIED`).
- Rejected ineligible targets (ordinary user `22023`, suspended mod `22023`, missing UUID `22023`), exchange participant target (`42501 SELF_MODERATION_FORBIDDEN`), same current assignee (`55000`), active-moderator stale recovery attempt (`55000 ASSIGNMENT_NOT_STALE`), and terminal disputes (`55000`).
- Verified reassignment (`Mod A -> Mod B`) switches `get_moderator_dispute_detail`, `resolve_exchange_dispute`, and M6-A RLS cleanly; verified suspended moderator (`moderator_inactive_suspended`) requeue recovery back to Mod C `'open'` queue + claim + resolve; verified role-revoked moderator (`moderator_role_revoked`) recovery on `'appealed'` dispute to Mod C + resolve.
- Verified exact single-row `dispute_assignment_history`, `audit_logs`, and `match_events` creation, identical idempotent replay without duplicates, and `23505` conflict rejection on payload mismatch.

### 7.2 Genuine Separate-Connection Concurrency Test (`verify_stage4_45_m6_b_concurrency.ps1`)
Executed inside `supabase_db_local_exchange` using an ephemeral cloned scratch database (`lex_m6b_conc_verify`, dropped in `finally`) and two parallel OS `psql` processes running simultaneous `BEGIN ... COMMIT` transactions under `SET LOCAL ROLE authenticated`:

| Race Scenario | Concurrent Backend PIDs | Observed Outcome |
|---|---|---|
| **Race 1:** Two admins racing `admin_reassign_exchange_dispute(disp1 -> Mod B)` | `7336` vs `7343` | **PASSED** — Conn 1 committed reassignment (`1` history + `1` audit row); Conn 2 blocked on row lock, woke after commit, and rejected with `55000 SAME_ASSIGNED_MODERATOR` |
| **Race 2:** Two admins racing `admin_reassign_exchange_dispute` (`Mod C` vs `Mod B`) | `7364` vs `7370` | **PASSED** — Cleanly serialized (`3` unbroken continuous history rows; `disputes.assigned_moderator_id = Mod B == latest new_moderator_id`) |
| **Race 3:** Two admins racing `admin_recover_stale_exchange_dispute` on suspended mod assignment | `7392` vs `7399` | **PASSED** — Conn 1 recovered dispute to `'open'` (`1` history row); Conn 2 blocked on row lock and rejected with `55000 DISPUTE_NOT_ASSIGNED` |

### 7.3 Regression & Security Verification Suites (All `ON_ERROR_STOP=1`, Rolled Back)

| Suite | Result |
|---|---|
| `supabase/tests/verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql` | **PASSED** |
| `supabase/tests/verify_stage4_45_m6_a_authorization_remediation.sql` | **PASSED** |
| `supabase/tests/verify_stage4_45_m1_moderator_hardening.sql` | **PASSED** |
| `supabase/tests/verify_stage4_45_m2_moderator_rpcs.sql` | **PASSED** |
| `supabase/tests/verify_stage4_39_batch2_disputes.sql` | **PASSED** |
| `supabase/tests/verify_stage4_35_hardening.sql` | **PASSED** |
| `supabase/tests/verify_stage4_42_idempotency_retention.sql` | **PASSED** |

All `7` SQL suites passed with exit code `0`.

---

## 8. Files Created / Modified

- Created: `supabase/migrations/20261216160000_stage_4_45_m6_b_moderator_reassignment_and_recovery.sql`
- Created: `supabase/tests/verify_stage4_45_m6_b_moderator_reassignment_and_recovery.sql`
- Created: `supabase/tests/verify_stage4_45_m6_b_concurrency.ps1`
- Created: `docs/stage4/stage4_45_m6_b_moderator_reassignment_and_recovery_report.md`
- Unchanged: All Flutter source/test files (`lib/`, `test/`), `supabase/config.toml`, M1/M2/M6-A migrations, and Supabase Cloud.

---

## 9. Remaining Risks & Recommended Next Stage

1. **M5 Medium UI/Read Items Remaining:** Audit findings `M-03` (`200`-message cap truncation flag in `get_moderator_dispute_detail`) and `M-04` (Flutter `moderationCapabilityProvider` invalidation on mid-session revocation/AAL2 loss and action `dispute_access_denied` UI tests) remain outside database-only M6-B scope and should be addressed before GA moderator rollout.
2. **Unverified Live Auth & PG 17 Checks:** End-to-end Supabase GoTrue TOTP `aal2` JWT issuance over Kong/PostgREST and PostgreSQL 17 `REVOKE MAINTAIN` behavior remain unverified in this offline local PG 15.20 stack.
3. **Recommended Next Stage:** Execute M6-C (optional M-03/M-04 Flutter & message-truncation polish + live local GoTrue `aal2` HTTP test), followed by explicit owner sign-off to push M1, M2, M6-A, and M6-B migrations to Cloud.
