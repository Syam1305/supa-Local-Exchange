# Staged Development Roadmap — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)  
Every stage ends at an explicit **Approval Gate** and must not begin until its prerequisite stages pass.

---

## Stage Overview

| Stage | Name | Prerequisite | Gate Focus |
|---|---|---|---|
| **Stage 0** | Product Definition & Architecture Foundation | None | Complete consistent documentation suite |
| **Stage 0.1** | Architecture Audit, Corrections & Consistency Verification | Stage 0 | Independent verification & zero critical blockers |
| **Stage 1** | Flutter Foundation | Stage 0.1 | App skeleton, Riverpod, GoRouter, paise utilities, theme |
| **Stage 2** | Supabase Foundation | Stage 0.1 | 25-table schema, PostGIS, RLS policies, pgTAP baseline |
| **Stage 3** | Authentication & Identity | Stages 1, 2 | Phone OTP + DLT SMS Hook + 3-tier ID provisioning |
| **Stage 4** | Profiles & Verification | Stage 3 | Profile setup, privacy controls, deletion workflow |
| **Stage 5** | Liquidity Intent Management | Stage 4 | Intent CRUD, paise validation, status history |
| **Stage 6** | Nearby Matching Engine | Stage 5 | PostGIS `ST_DWithin`, privacy-preserving discovery, ranking |
| **Stage 7** | Match Management & Partial Allocation | Stage 6 | Mutual acceptance, `FOR UPDATE` locking, idempotency, expiry |
| **Stage 8** | Communication: Chat & Voice Calling | Stage 7 | Realtime text chat + LiveKit audio-only token & rooms |
| **Stage 9** | Exchange Coordination | Stage 8 | Google Places meeting proposals, temp live share, dual confirm |
| **Stage 10** | Trust & Safety | Stage 7–9 | Reporting, blocking, disputes, objective reputation, mod tools |
| **Stage 11** | Notifications, Testing & Deployment | Stage 10 + Legal Gate | FCM push, full concurrency/E2E/security suite, store release |

---

## Detailed Stage Definitions

### Stage 0 — Product Definition & Architecture Foundation *(Current)*
- **Objective:** Establish complete product, database, API, security, UX, regulatory, and cost baseline.
- **Deliverables:** Full `docs/` hierarchy, 25-table schema design, 15 ADRs, 11 Mermaid diagrams, Stage 0 completion report.
- **Approval Gate:** User approval to enter Stage 0.1 audit.

### Stage 0.1 — Architecture Audit, Corrections & Consistency Verification
- **Objective:** Independently audit every Stage 0 artifact for contradictions, SQL/RLS gaps, concurrency races, privacy flaws, and regulatory overclaims.
- **Deliverables:** `docs/audit/` audit report, issue register, verified/corrected baseline.
- **Risks:** Discovering hidden gaps in partial allocation or regulatory posture.
- **Approval Gate:** Explicit sign-off before creating any Flutter or Supabase code.

### Stage 1 — Flutter Foundation
- **Objective:** Initialize Flutter project (`3.50.x`), Riverpod, GoRouter, typed error handling, `PaiseFormatter`, and environment config (`--dart-define`).
- **Dependencies:** Stage 0.1.
- **Acceptance Criteria:** Clean build on Android/iOS, GoRouter route guards tested, unit tests pass for paise math.
- **Risks:** Package version conflicts; mitigated by `pubspec.lock` verification.

### Stage 2 — Supabase Foundation
- **Objective:** Provision Supabase project, PostGIS extension, all 25 tables, indexes, constraints, RLS policies, and `pgTAP` test suite.
- **Dependencies:** Stage 0.1.
- **Acceptance Criteria:** `pgTAP` passes 100% of constraint and baseline RLS isolation tests.
- **Risks:** Misconfigured RLS or `SECURITY DEFINER` `search_path`; mitigated by automated RLS matrix tests.

### Stage 3 — Authentication & Identity
- **Objective:** Implement Phone OTP auth, Send SMS Hook (DLT provider), and `provision_user` (`LEX-XXXXXX`).
- **Dependencies:** Stages 1, 2, DLT Portal PE/Template approval (for live Indian SMS).
- **Acceptance Criteria:** End-to-end OTP sign-in creates 3-tier identity without storing phone numbers in `user_profiles`.

### Stage 4 — Profiles & Verification
- **Objective:** Profile completion flow, privacy/terms consent logging, and DPDP deletion/anonymization Edge Function.
- **Dependencies:** Stage 3.
- **Acceptance Criteria:** Incomplete profiles blocked from discovery/intents; deletion anonymizes PII cleanly.

### Stage 5 — Liquidity Intent Management
- **Objective:** Intent creation, editing, pause/resume, cancellation, and integer-paise progress bar.
- **Dependencies:** Stage 4.
- **Acceptance Criteria:** Cannot edit `requested_amount_paise` below `reserved + completed`; cannot cancel with active reservations.

### Stage 6 — Nearby Matching Engine
- **Objective:** `discover_compatible_intents` PostGIS RPC, grid-snapped fuzzing, distance bands, and Flutter discovery/filters.
- **Dependencies:** Stage 5.
- **Acceptance Criteria:** Exact coordinates never leaked in network payloads; blocked/suspended users excluded.

### Stage 7 — Match Management & Partial Allocation
- **Objective:** `create_match_request`, `respond_to_match_request` (`FOR UPDATE`), `cancel_allocation`, `expire_stale_allocations`.
- **Dependencies:** Stage 6.
- **Acceptance Criteria:** All 9 partial-allocation & concurrency test scenarios pass under parallel load.

### Stage 8 — Communication: Chat & Voice Calling
- **Objective:** Realtime text-only chat and LiveKit `create-call-token` Edge Function + audio call UI.
- **Dependencies:** Stage 7, LiveKit Cloud validation.
- **Acceptance Criteria:** Non-participants blocked; 5-min audio-only tokens use `public_id`; phone numbers never exposed.

### Stage 9 — Exchange Coordination
- **Objective:** Google Maps/Places public venue proposals, mutual approval, optional revocable live location share, dual confirmation.
- **Dependencies:** Stage 8.
- **Acceptance Criteria:** Capacity shifts to `completed_amount_paise` **only** after both independent confirmations.

### Stage 10 — Trust & Safety
- **Objective:** `user_blocks`, `user_reports`, `disputes`, objective `reputation_events`, and moderator/admin Edge Functions.
- **Dependencies:** Stages 7–9.
- **Acceptance Criteria:** Reports never auto-deduct reputation; disputes freeze reservations cleanly; all admin actions audited.

### Stage 11 — Notifications, Testing & Deployment
- **Objective:** FCM push pipeline (`device_tokens`, `dispatch-push-notification`), full load/security/accessibility QA, and legal sign-off.
- **Dependencies:** Stage 10 + **`LEGAL REVIEW REQUIRED` external counsel sign-off**.
- **Approval Gate:** Production launch authorization after legal, security, and DLT compliance sign-offs.
