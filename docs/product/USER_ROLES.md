# User Roles & Permission Matrix — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)

---

## 1. Role Definitions

LocalExchange distinguishes **system privilege roles** (`platform_users.role`) from **contextual relationship states** (whether an authenticated user owns an intent, is matched, or is in an exchange session).

| Role / State | How Determined | Description |
|---|---|---|
| **Unauthenticated Visitor** | No valid Supabase Auth JWT | App user prior to completing Phone OTP sign-in. |
| **Registered User** | Valid JWT + `platform_users.account_status = 'active'` + `role = 'user'` | Authenticated user who may or may not have completed profile setup. |
| **User with Active Liquidity Intent** | Registered User owning ≥ 1 row in `liquidity_intents` with `status IN ('active','partially_allocated')` | Can receive/browse matches up to remaining available paise. |
| **Matched User** | Registered User who is `requester_user_id` or `target_user_id` on an active `match_requests` or `match_allocations` row | Unlocks bilateral acceptance, private chat, and voice calling (once allocation is reserved). |
| **User in Exchange Session** | Matched User whose `match_allocations.status` is in active coordination (`reserved` through `in_progress`) with an `exchange_sessions` row | Can propose/approve public meeting points, optionally share temporary live location, and independently confirm completion or open a dispute. |
| **Suspended User** | `platform_users.account_status = 'suspended'` (or `banned`) | Account restricted due to moderation action or active review. |
| **Moderator / Support Operator** | `platform_users.role = 'moderator'` (verified via server-side claim / `platform_users`) | Handles user reports, disputes, appeals, and temporary holds via audited admin tools. |
| **Authorized Administrator** | `platform_users.role = 'admin'` | Full governance access (role assignment, permanent bans, system configuration, audit inspection), strictly logged in `audit_logs`. |

---

## 2. Capability & Access Matrix

| Capability | Unauthenticated | Registered (Incomplete Profile) | Registered (Complete Profile) | Active Intent Owner | Matched / Session Participant | Suspended User | Moderator | Admin |
|---|---|---|---|---|---|---|---|---|
| View onboarding & non-custodial disclosures | Yes | Yes | Yes | Yes | Yes | Yes | Yes | Yes |
| Request / verify Phone OTP | Yes | N/A | N/A | N/A | N/A | Login blocked / Appeal notice | Yes | Yes |
| Read/update own `user_profiles` | No | Yes | Yes | Yes | Yes | Read-only + Appeal | Own | Own |
| Create/edit/pause/cancel own `liquidity_intents` | No | No (must complete profile) | Yes | Yes | Yes (cannot lower below reserved+completed) | No (active intents paused/frozen) | No | Emergency cancel only (audited) |
| Discover nearby intents (approximate) | No | No | Yes | Yes | Yes | No | No | No |
| View exact coordinates of unmatched users | **Never** | **Never** | **Never** | **Never** | **Never** | **Never** | **Never** | Audit-only if incident |
| Send `match_requests` | No | No | Yes (requires active own intent) | Yes | Yes | No | No | No |
| Accept/decline incoming `match_requests` | No | No | No | Target owner only | Target owner only | No | No | No |
| Cancel own `match_allocations` (pre-completion) | No | No | No | No | Participant only | No (released/reviewed by mod) | Override w/ dispute | Override w/ audit |
| Read/send messages in `conversations` | No | No | No | No | Participant only (non-blocked) | No | Disputed/reported review only (audited) | Audited incident review |
| Request LiveKit call token (`call_sessions`) | No | No | No | No | Participant only (non-blocked, active allocation) | No | No | No |
| Propose / approve `location_proposals` | No | No | No | No | Session participant only | No | No | No |
| Start / revoke `temporary_location_shares` | No | No | No | No | Session participant (explicit consent) | No | No | No |
| Confirm exchange completion | No | No | No | No | Own side only (`cash_provider` or `upi_provider`) | No | Resolve disputed only | Resolve disputed only |
| Open dispute (`disputes`) | No | No | No | No | Session participant only | Appeal only | Review & resolve | Review & resolve |
| Submit `user_reports` / `user_blocks` | No | No | Yes | Yes | Yes | Appeal only | View queue | View queue |
| Suspend / reinstate users | No | No | No | No | No | No | Temporary suspension (logged) | Full (logged) |
| Read `audit_logs` | No | No | No | No | No | No | Scoped moderation logs | Full (read-only) |

---

## 3. Critical Role Enforcement Rules

1. **Client claims are never trusted:** Role checks for `moderator` and `admin` are enforced via PostgreSQL `platform_users.role` checks in `SECURITY DEFINER` RPCs / Edge Functions and RLS policies, never via client-editable metadata (`user_metadata`).
2. **Profile completeness gate:** Users cannot create intents, browse discovery, or send match requests until `user_profiles.profile_completed = true` and `platform_users.account_status = 'active'`.
3. **Suspended user containment:** When a user is suspended:
   - Existing `active` / `paused` intents without allocations are paused/locked.
   - Any active `match_allocations` are flagged for counterparty notification and moderation review (never silently marked completed).
   - Chat sending and LiveKit call token generation are immediately blocked.
4. **Separation of moderation & end-user privileges:** Moderators cannot impersonate users, modify monetary amounts on non-disputed intents, or read private chats unrelated to an open report/dispute.
