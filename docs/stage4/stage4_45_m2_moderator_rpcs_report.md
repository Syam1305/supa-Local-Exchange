# LocalExchange — Stage 4.45 Batch M2 Report
## Moderator Read RPCs & Provisioning Runbook (Local Verification)

**Date (UTC):** 2026-12-11
**Stage:** 4.45 — Batch M2 (Local Backend RPCs & Runbook Only)
**Workspace:** `C:\Projects\LocalExchange`
**Local Database:** PostgreSQL `15.20` (`supabase_db_local_exchange` · `127.0.0.1:54322`)
**Local Migrations Applied:** `26` (`202611270001` through `20261211130000`)
**Cloud Migrations:** `24` (M1 & M2 **NOT DEPLOYED**)
**Cloud Moderator/Admin Accounts:** `0`
**Git HEAD:** `4874f3c4e004257d938a66eba182c94e96ad567a` (unchanged)

---

## 1. Executive Summary

Batch M2 implements and locally verifies the three read-only moderator RPCs required for a fail-closed, privacy-preserving moderation dashboard alongside the operational provisioning/revocation runbook:

1. `public.get_my_moderation_capabilities()` (`PASS`)
2. `public.get_moderator_dispute_queue(...)` (`PASS`)
3. `public.get_moderator_dispute_detail(UUID)` (`PASS`)
4. [moderator_provisioning_and_revocation_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/moderator_provisioning_and_revocation_runbook.md) (`PASS`)

All **17 / 17** local SQL verification suites and both two-connection M2 concurrency/revocation/index scenarios passed (`exit code 0`). Cloud remains **NOT DEPLOYED** with zero moderator accounts provisioned.

---

## 2. Schema Inspection Findings

Verified directly against local PostgreSQL `15.20` (`information_schema.columns` & `pg_indexes`) prior to authoring M2:
- `disputes`: includes M1's `assigned_moderator_id`, `claimed_at`, statuses `('open', 'under_review', 'resolved_completed', 'resolved_cancelled', 'appealed', 'closed')`, and `disputes_allocation_id_key` (`UNIQUE (allocation_id)`).
- `match_allocations`, `exchange_sessions`, `conversations`: 1:1 relationships per `allocation_id` (`UNIQUE (allocation_id)`), preventing join multiplication in queue queries.
- `location_proposals`: contains `exact_point`, `place_address`, and `google_place_id`; M2 omits `exact_point` and `place_address` completely, surfacing only `place_name`, `proposed_by_role`, `status`, and timestamps.
- `disputes` evidence model: no separate attachment/evidence storage table exists on `disputes`; legitimate dispute review relies on `disputes.description`, `match_events` timeline, non-coordinate `location_proposals` summary, and `messages` scoped to `conversations.allocation_id`.

---

## 3. Migration Filename & Database Objects Changed

- **Migration Applied Locally:** [20261211130000_stage_4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261211130000_stage_4_45_m2_moderator_rpcs.sql)
- **Indexes Added:** `idx_disputes_queue_order`, `idx_disputes_assigned_created`, `idx_match_events_alloc_created_id`, `idx_messages_conv_created_asc`.
- **Functions Added:**
  - `public.get_my_moderation_capabilities()` (`STABLE SECURITY DEFINER`, `SET search_path = pg_catalog, public, extensions`, `EXECUTE` granted only to `authenticated`, revoked from `PUBLIC, anon`).
  - `public.get_moderator_dispute_queue(TEXT, INT, TIMESTAMPTZ, UUID)` (same security posture).
  - `public.get_moderator_dispute_detail(UUID)` (same security posture).
- **Documents & Tests Created:**
  - [moderator_provisioning_and_revocation_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/moderator_provisioning_and_revocation_runbook.md)
  - [verify_stage4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m2_moderator_rpcs.sql)
  - [stage4_45_m2_moderator_rpcs_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_45_m2_moderator_rpcs_report.md) (this report)

---

## 4. Capability RPC (`get_my_moderation_capabilities`)

- Identifies caller purely from `auth.uid()` (rejecting unauthenticated calls with `42501 UNAUTHORIZED`).
- Computes `aal_verified` from `public._current_jwt_aal() = 'aal2'` and verifies active status + privileged role via `public.is_moderator_or_admin()` and `public.is_admin_user()`.
- Explicitly returns structured non-privileged/denied states (`reason`: `'not_provisioned' | 'account_inactive' | 'not_moderator' | 'mfa_required' | 'denied' | 'authorized'`) while failing closed on `can_access_moderation`, `can_claim_disputes`, `can_resolve_disputes`, and `can_view_all_assigned`. Side-effect-free (`STABLE`).

---

## 5. Queue RPC (`get_moderator_dispute_queue`)

- Requires active `moderator` or `admin` with JWT `aal2` (`42501` otherwise).
- Supports grounded status filters only: `'active'` (default: `open`, `under_review`, `appealed`), `'open'`, `'under_review'`, `'appealed'`, `'resolved_completed'`, `'resolved_cancelled'`, `'closed'`. Bounded `p_limit` (`1..50`) and coupled `(p_cursor_created_at, p_cursor_id)` keyset cursor ordered deterministically by `(d.created_at ASC, d.id ASC)`.
- **Explicit Visibility Split:**
  - **Self-exclusion (all roles):** Disputes involving the caller as opener or cash/UPI provider are always hidden.
  - **Moderators (`role = 'moderator'`):** See only unclaimed `'open'` disputes + disputes actively assigned to or resolved by themselves (`assigned_moderator_id = caller OR resolved_by_admin_id = caller`). Other moderators' claimed disputes are excluded cleanly.
  - **Admins (`role = 'admin'` & `is_admin_user()`):** Explicit oversight policy allows viewing non-self disputes across moderators (documented in migration comments and this report without broadening `'moderator'` access).
- **Queue Fields Returned:** `dispute_id`, `allocation_id`, `status`, `reason_code`, `allocated_amount_paise`, `allocation_status`, `session_status`, `cash_provider_public_id`, `upi_provider_public_id`, `opened_by_role`, `is_assigned_to_me`, `claimed_at`, `resolved_at`, `created_at`, `updated_at`.

---

## 6. Detail RPC (`get_moderator_dispute_detail`)

- Enforces active moderator/admin + `aal2` + strict **assignment-based access** (`d.assigned_moderator_id = v_caller_user_id`) + self-exclusion.
- **Anti-Enumeration Guarantee:** Non-existent dispute UUIDs, self-involved disputes, unclaimed `'open'` disputes, and disputes claimed by another moderator all return the exact same error (`42501 DISPUTE_ACCESS_DENIED: Dispute not found or not accessible`), preventing UUID probing.
- Returns explicit narrow projections: `dispute`, `allocation`, `session`, `participants.cash_provider`/`upi_provider` (`LEX-XXXXXX`, display name, city, tier, counts, `area_label`), non-coordinate `location_proposals` summaries (`place_name`, status, timestamps), allocation-scoped `timeline` (`match_events`), and `conversation` + `messages` (strictly scoped to `conversations.allocation_id = v_alloc.id`, max `200`).

---

## 7. Authorization & Privacy Verification

Verified by [verify_stage4_45_m2_moderator_rpcs.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_45_m2_moderator_rpcs.sql):
- **PASS:** Regex scan on serialized JSON outputs confirmed zero occurrences of `auth_user_id`, phone numbers, `upi_id`, `exact_lat`, `exact_lng`, `place_address`, participant `auth.users` UUIDs, or messages from unrelated conversations (`UNRELATED_SECRET_MESSAGE_DO_NOT_LEAK`).
- **PASS:** Unassigned `aal2` moderator received identical SQLERRM (`DISPUTE_ACCESS_DENIED`) for open, claimed-by-other, and random non-existent UUIDs.
- **PASS:** Ordinary users, `aal1` moderators, suspended moderators, and revoked moderators were rejected cleanly across capabilities, queue, and detail RPCs.

---

## 8. Provisioning & Revocation Runbook Summary

[moderator_provisioning_and_revocation_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/moderator_provisioning_and_revocation_runbook.md) documents:
- Dedicated non-trading operator identities, out-of-band identity verification, explicit owner approval gates, and verified TOTP MFA (`aal2`) prerequisite prior to `platform_users.role` promotion.
- Auditable `role.granted` / `role.revoked` / `account.suspended` transitions, strict prohibition on physical `DELETE FROM platform_users` (audit FK immutability), global Supabase Auth session/refresh-token termination + ban, and emergency incident lockdown procedure.

---

## 9. SQL Verification Results (`17 / 17` Passed)

| Suite | Database Version | Exit Code | Outcome |
|---|---|---|---|
| `verify_stage4_45_m2_moderator_rpcs.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_45_m1_moderator_hardening.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_39_batch2_disputes.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_42_idempotency_retention.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_35_hardening.sql` | PostgreSQL `15.20` | `0` | **PASS** (`MAINTAIN` guard PG17+) |
| `verify_stage4_39_batch1.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| `verify_stage4_40_intent_idempotency.sql` | PostgreSQL `15.20` | `0` | **PASS** |
| Remaining Stage 2 & Stage 4 Phase 1–7 + notification/overdue (`10` files) | PostgreSQL `15.20` | `0` | **PASS (10/10)** |

---

## 10. Concurrency & Index Performance Results

Executed via two independent local `psql` sessions against `supabase_db_local_exchange`:
- **Mid-Pagination Assignment Isolation (`PASS`, `exit = 0`):** Connection 1 (`ModA`) read page 1 (`limit = 1`, got `d1`), Connection 2 (`ModB`) claimed `d2` mid-pagination, Connection 1 read page 2 using `(next_cursor_created_at, next_cursor_id)` -> received **only** `d3` (`0` duplicates, `d2` excluded).
- **Per-Request Detail Re-Authorization (`PASS`, `exit = 0` / denied `exit = 3`):** Connection 1 read `d1` detail cleanly; Connection 2 suspended `ModA`; Connection 1's subsequent `get_moderator_dispute_detail(d1)` call immediately failed with `ACCOUNT_SUSPENDED: Account is not active`.
- **Index Plan Check (`PASS`):** `EXPLAIN` (`enable_seqscan = off`) confirmed `Index Only Scan using idx_disputes_queue_order on disputes` matching `(status = 'open' AND assigned_moderator_id IS NULL ORDER BY created_at ASC, id ASC)`.

---

## 11. M1 Regression Results

- `verify_stage4_45_m1_moderator_hardening.sql`: **PASS (`exit code 0`)**
- `verify_stage4_39_batch2_disputes.sql`: **PASS (`exit code 0`)**
- Participant `open_exchange_dispute`, `claim_exchange_dispute`, `resolve_exchange_dispute`, self-resolution guards, `audit_logs` immutability, and SHA-256 idempotency remain intact.

---

## 12. Known Limitations

1. **Admin Queue Filter Note:** Queue/detail intentionally separate unclaimed `'open'` triage (visible to mods/admins) from detail viewing (requires `claim_exchange_dispute` first); admins wanting un-claimed inspection of another moderator's active case would use future admin reassignment (`dispute.reassigned`), not un-audited snooping.
2. **Evidence & Appeals Extensions:** `get_moderator_dispute_detail` caps chat retrieval at the first `200` chronological messages and returns no external media attachments (none exist in schema); `user_reports` review and `appeals` resolution belong to future optional Batch M6.
3. **Cloud PG 17 Verification:** Live PG `17.12` execution & real GoTrue TOTP `aal2` JWT testing remain **NOT VERIFIED** / **BLOCKED** until approved M1/M2 Cloud deployment and controlled moderator provisioning.

---

## 13. Rollback Considerations

Migration `20261211130000` adds only `4` read indexes and `3` `STABLE` read RPCs (`DROP FUNCTION IF EXISTS ...`, `DROP INDEX IF EXISTS ...` in a forward counter-migration restores prior schema state safely with zero data loss).

---

## 14. Workspace Preservation

- **Git HEAD:** Verify in final check (`4874f3c4e004257d938a66eba182c94e96ad567a`)
- **`supabase/config.toml` SHA-256:** `2615310A78977FAAFEC2EB832CA1B95F05C0490E20FBBD09659555255A8CD18A`
- **Local migration count:** `26` `.sql` files (all applied locally; `0` disputes / `0` active moderators persisted)

---

## 15. Cloud Deployment Status & Final Classifications

**Cloud Deployment Status:** **NOT DEPLOYED** (Cloud `odfnltinkpjwsafvjbon` untouched at `24` migrations, `0` moderator accounts).

| Area | Classification | Notes |
|---|---|---|
| `get_my_moderation_capabilities` | **PASS** | Server-derived role/status/`aal2`, zero leaks, verified locally. |
| `get_moderator_dispute_queue` | **PASS** | Assignment-scoped visibility, deterministic keyset pagination, zero PII. |
| `get_moderator_dispute_detail` | **PASS** | Strict assignment gate, anti-enumeration uniform denial, scoped chat/timeline, coordinates redacted. |
| Provisioning & Revocation Runbook | **PASS** | MFA `aal2`, approval gates, global token revocation, and audit logging documented without execution. |
| Two-Connection & 17-Suite SQL Regressions | **PASS** | `17/17` SQL suites + mid-pagination & revocation races (`exit 0`). |
| Live Cloud Verification & Flutter Moderator UI | **BLOCKED / NOT VERIFIED** | M1/M2 not deployed to Cloud; Flutter moderator UI awaits M3 approval. |
