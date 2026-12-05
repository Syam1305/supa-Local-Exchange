# Trust, Reputation & Safety Policy — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)

---

## 1. Core Reputation Principles

1. **No Arbitrary Score Deductions:** LocalExchange **must never** apply opaque, automated numerical penalties triggered by unverified user complaints or algorithmic guesswork.
2. **Separation of Fact vs. Allegation:**
   - **Objective Platform Events** (`reputation_events` with `is_verified_platform_event = true`) reflect actions directly observed by the platform state machine (dual-confirmed completed exchanges, post-reservation cancellations).
   - **User-Submitted Allegations** (`user_reports`) represent unverified claims and **never** alter reputation counts or tier automatically.
3. **Reversibility & Transparency:** Every objective event is stored in `reputation_events`; moderation-confirmed reversals append a compensating `appeal_reversal` row and recompute `user_profiles` aggregates transparently.

---

## 2. Events Affecting Reputation & Public Display

### What Is Displayed Publicly (to Discovering / Matched Users)
- `public_id` (`LEX-XXXXXX`)
- `display_name`
- `basic_verification_status` (`phone_verified`)
- `completed_exchanges_count` (dual-confirmed completions)
- `cancelled_allocations_count` (post-reservation cancellations only; pre-acceptance request declines do **not** penalize users)
- `reliability_tier` (`new` | `established` | `trusted` | `restricted`) — derived transparently from objective thresholds (e.g., `established` at `>= 3` completed exchanges with low post-reservation cancellation rate).

### Cancellation Treatment
- **Declining or withdrawing a `match_request` (before acceptance):** Zero reputation impact.
- **Cancelling a `match_allocations` > 30 min before scheduled meetup / shortly after reservation:** Logged neutrally or flagged only if repeated pattern occurs (cool-down rate limit on new requests rather than punitive score crash).
- **Cancelling after `meeting_confirmed` (late cancellation):** Recorded in `reputation_events` (`late_cancellation`) and increments `cancelled_allocations_count`.

---

## 3. Moderation, Disputes & False Report Mitigation

1. **Dispute Lifecycle (`disputes`):**
   - Triggered when dual confirmation stalls, an amount mismatch is claimed, or a safety incident occurs.
   - Freezes `match_allocations.status = 'disputed'`; reservation is neither completed nor released automatically.
   - Moderator reviews objective timeline (`match_events`, `location_proposals`, `conversations` messages scoped to the disputed session) and resolves to `resolved_completed` or `resolved_cancelled`, logging rationale in `audit_logs`.
2. **Report Review (`user_reports`):**
   - Confidentially queued for human moderators.
   - Reported user cannot view reporter identity or raw report text.
   - Potential outcomes: `resolved_dismissed`, warning, temporary suspension, or permanent ban.
3. **Preventing False / Retaliatory Reports:**
   - Reports require an associated `allocation_id` or `conversation_id` (cannot spam reports against strangers with whom no interaction occurred).
   - Moderators track repeat dismissed/malicious reporters; confirmed abusive reporting triggers account warnings/suspension.
4. **Appeals & Reinstatement:**
   - Suspended or sanctioned users retain read-only access to view their suspension/sanction reason and submit a structured appeal in the dedicated `appeals` table (`submit_appeal` RPC, targeting `suspension`, `user_report`, `dispute`, or `reputation_event`).
   - Successful appeals restore `account_status = 'active'` and append `appeal_reversal` in `reputation_events`.
