# Product Requirements Document (PRD) — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)  
**Target Market:** India (INR / UPI + Physical Cash)  
**Platform Boundary:** Non-custodial discovery, matching, communication, and coordination platform

---

## 1. Problem Statement

In India, individuals frequently experience temporary mismatches between **physical cash** and **UPI (digital bank balance)**:
- A person holding physical cash needs funds in their bank/UPI account without visiting a bank branch or cash deposit machine.
- Another person nearby has balance in their UPI-linked bank account and needs physical cash without locating a working ATM or paying ATM/withdrawal friction.

Existing informal workarounds (asking strangers at ATMs or uncoordinated social media/WhatsApp groups) lack structured discovery, partial-amount matching, privacy safeguards (phone numbers and home addresses are exposed), and mutual coordination records.

---

## 2. Product Vision & Core Value Proposition

LocalExchange provides a structured, privacy-preserving mobile coordination layer where:
1. **User A** declares having ₹5,000 in physical cash and needing ₹5,000 via UPI.
2. **User B** declares having ₹2,000 via UPI and needing ₹2,000 in physical cash.
3. **User C** declares having ₹3,000 via UPI and needing ₹3,000 in physical cash.
4. LocalExchange matches **User A** with both **User B** and **User C** through independent **partial allocations** (`200000 + 300000 = 500000` paise), without ever touching funds.
5. Matched pairs coordinate privately via text chat and optional in-app voice calling (without exposing phone numbers), agree on a public meeting location, meet offline, independently execute their own cash/UPI swap, and independently confirm completion.

---

## 3. Strict Non-Custodial Product Boundary

LocalExchange is **not** a financial intermediary. All requirements must preserve the following invariants:
- **No Custody or Escrow:** The platform never holds INR, cash, or digital balances.
- **No Payment Initiation or Routing:** The platform does not embed UPI payment rails, collect APIs, QR generation for settlement, or bank account linking.
- **No Balance Verification:** Displayed intent amounts represent **user declarations**, never verified bank or cash holdings.
- **No Settlement Guarantee:** A match allocation reserves **intent capacity** within LocalExchange's coordination state; it is not a financial guarantee or proof that an offline exchange occurred.
- **Dual Independent Confirmation:** Exchange completion requires independent confirmation from both participating users. Neither the platform nor a single user's tap proves money changed hands.

---

## 4. Target Personas (MVP)

| Persona | Typical Need | Primary Concerns |
|---|---|---|
| **Cash-Rich / UPI-Needy User** (e.g., gig worker, small vendor, traveler with cash tips) | Convert ₹500–₹20,000 cash into UPI | Counterparty reliability, safe public meeting spot, phone privacy |
| **UPI-Rich / Cash-Needy User** (e.g., student, commuter, shopper near cash-only vendors) | Obtain ₹500–₹20,000 cash using UPI | Nearby availability, partial match flexibility, avoiding scams/coercion |
| **Safety & Moderation Operator** | Review abuse reports and formal allocation disputes | Clear objective event logs vs. unverified user allegations |

---

## 5. Functional Requirements

### FR-01: Phone OTP Authentication & Three-Tier Identity
- Users register and authenticate exclusively via **Supabase Phone OTP** in the MVP.
- Upon first sign-in, server-side provisioning creates:
  1. `auth.users.id` (Supabase Auth UID)
  2. `platform_users.id` (Internal PostgreSQL UUID)
  3. `platform_users.public_id` (Permanent public ID formatted `LEX-XXXXXX`, e.g., `LEX-8F29K7`)
- Phone numbers remain inside `auth.users` and are never exposed in public profiles, chat, or calls.

### FR-02: User Profile & Basic Verification Status
- Users set a display name, preferred city, and preferred language.
- Profiles expose only non-PII trust context: `public_id`, `display_name`, `basic_verification_status` (e.g., phone-verified), `reliability_tier`, and objective aggregate counts (`completed_exchanges_count`, `cancelled_allocations_count`).
- Formal KYC (Aadhaar/PAN/Video KYC) is explicitly **out of scope** for MVP pending regulatory review.

### FR-03: Liquidity Intent Management
- Users create an intent specifying:
  - `have_type` (`cash` or `upi`) and `need_type` (opposite of `have_type`)
  - `requested_amount_paise` (integer paise `BIGINT`, e.g., ₹5,000 = `500000` paise; configurable platform min/max bounds, subject to legal review)
  - Approximate area center (`approx_location` fuzzed/snapped; never home address) and `discovery_radius_meters` (`500`–`25,000` m)
  - Availability window (`available_from` to `available_until`)
  - Optional non-PII `notes`
- Users can edit (within allocation constraints: `requested_amount_paise >= reserved_amount_paise + completed_amount_paise`), pause, resume, and cancel intents.

### FR-04: Nearby Discovery & Matching Suggestions
- Authenticated users with completed profiles discover compatible opposite-side intents (`have_type` = requester's `need_type`) within overlapping discovery radii using PostGIS `ST_DWithin`.
- Discovery returns only approximate distance bands / fuzzed area labels and `public_id` — never exact coordinates or home addresses.
- System ranks compatible intents by compatibility (amount fit, distance band, expiry overlap, reliability tier) for automatic suggestions while permitting manual browsing and filtering.

### FR-05: Mutual Match Request & Partial Allocation Engine
- A user sends a `match_request` specifying a `proposed_amount_paise` (`<=` both intents' remaining available amounts).
- A match request does **not** reserve funds or capacity until the target user explicitly accepts.
- Upon acceptance, an atomic PostgreSQL transaction locks both intents in deterministic UUID order (`SELECT ... FOR UPDATE`), validates `reserved_amount_paise + completed_amount_paise + proposed_amount_paise <= requested_amount_paise` on **both** intents, creates a `match_allocations` record, and updates `reserved_amount_paise`.
- One intent may simultaneously participate in multiple independent `match_allocations` up to `requested_amount_paise`.

### FR-06: Private Communication (Text Chat & In-App Voice)
- Text-only private chat (`conversations` + `messages`) becomes available only to the two participants of an accepted allocation.
- In-app audio calling (LiveKit WebRTC) is restricted to active, non-blocked allocation participants via short-lived, server-minted tokens using opaque identities (`LEX-...` or session-scoped participant IDs) — never phone numbers.

### FR-07: Public Meeting Point Coordination & Optional Live Location Share
- Participants propose public meeting points (e.g., metro station, bank lobby exterior, mall entrance) via Google Places / Map selection.
- Proposals require explicit mutual approval before becoming the `agreed_location_proposal_id`.
- Optional temporary live location sharing (`temporary_location_shares`) is **off by default**, requires explicit opt-in consent per session, auto-expires (max 60 minutes), and can be revoked instantaneously.

### FR-08: Dual-Confirmation Exchange Completion, Cancellation & Disputes
- Both `cash_provider` and `upi_provider` independently tap "Confirm Exchange Completed".
- Only after **both** confirmations are recorded does the allocation transition to `completed` and move `allocated_amount_paise` from `reserved_amount_paise` to `completed_amount_paise`.
- Pre-completion cancellations release `reserved_amount_paise` back to `remaining_amount_paise` on both intents.
- Disputed allocations move to `disputed`, freeze reservation release/completion, and enter human moderation review.

### FR-09: Trust, Safety, Reporting, Blocking & Transparent Reputation
- Users can block any user (immediately preventing discovery visibility, match requests, chat messages, and call token issuance) and submit confidential reports.
- Reputation reflects **only objectively verifiable platform events** (completed dual-confirmed exchanges, post-reservation cancellations, moderation-confirmed violations), never unverified single-user reports.

### FR-10: Notifications, Privacy Controls & Account Deletion
- Push notifications via FCM notify users of match requests, acceptances, messages, incoming calls, meeting proposals, and reservation expiries (without leaking sensitive details in notification payloads).
- Users can export/review their data summary and request account deletion/anonymization in accordance with India DPDP Act principles.

---

## 6. Non-Functional Requirements

| Category | Requirement |
|---|---|
| **Monetary Integrity** | 100% integer paise (`BIGINT`); zero floating-point arithmetic for currency; DB check constraint `reserved_amount_paise + completed_amount_paise <= requested_amount_paise`. |
| **Concurrency Safety** | Atomic row-level locking (`SELECT ... FOR UPDATE` in ordered UUID sequence) + idempotency keys on all allocation/completion mutations. |
| **Authorization** | PostgreSQL RLS enabled on all 25 application tables; zero client-side service-role keys; `SECURITY DEFINER` functions hardened with `SET search_path = pg_catalog, public, extensions`. |
| **Location Privacy** | No exact coordinates in discovery responses; k-anonymity / minimum-density and query rate-limiting mitigations documented in [LOCATION_PRIVACY.md](../security/LOCATION_PRIVACY.md). |
| **Availability & Observability** | Structured audit logs for state transitions, call token issuance, and moderation actions; explicit error states and offline awareness in Flutter. |
| **Regulatory Caution** | Clear in-app non-custodial disclosures, India-specific legal review gates prior to public launch ([REGULATORY_RESEARCH.md](../research/REGULATORY_RESEARCH.md)). |
