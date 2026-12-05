# UX Architecture & Screen Specifications — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)

---

## 1. UX Principles

1. **Non-Custodial Clarity:** Never use banking, wallet, "balance", "deposit", or "transfer" metaphors. Always phrase amounts as **Declared Cash/UPI Need** and **Reserved Match Capacity**.
2. **Privacy by Default:** Users see approximate area labels and distance bands during discovery (`~1.2 km away`), never exact map pins of other users' homes or live locations.
3. **Simple, Linear Coordination:** Guide first-time users through clear numbered steps once matched: *Accepted → Chat/Call → Agree Public Spot → Meet & Swap Offline → Both Confirm*.
4. **Safety First:** Prominent safety checklists (public well-lit venue, count cash before UPI / verify bank credit in your own banking app before handing over cash, never share OTP/PIN).

---

## 2. Navigation Architecture (GoRouter)

### Route Groups
- **Auth & Onboarding Routes (Unauthenticated):**
  - `/onboarding` — Product overview + explicit non-custodial & safety disclosures
  - `/auth/phone` — Indian `+91` phone input
  - `/auth/otp` — 6-digit OTP verification
  - `/onboarding/profile-setup` — Mandatory display name, city, language, consent acknowledgment
- **Authenticated App Shell (Bottom Navigation Bar — 4 Tabs):**
  - `/home` — Nearby Discovery & Automatic Match Suggestions
  - `/intents` — My Liquidity Intents (Active, Partial, Paused, History)
  - `/matches` — Match Requests & Active Exchanges
  - `/profile` — Public ID (`LEX-XXXXXX`), Reliability Summary, Privacy & Settings
- **Focused Workflow Routes (Full-Screen / Push Stack):**
  - `/intents/create` & `/intents/:id/edit`
  - `/intents/:id` — Intent detail with partial allocation breakdown bar
  - `/matches/request/:targetIntentId` — Propose match amount (full or partial)
  - `/allocations/:allocationId` — Exchange Coordination Hub (status stepper, chat, call, meeting point, dual confirmation)
  - `/allocations/:allocationId/chat` — Private text-only chat
  - `/allocations/:allocationId/call` — LiveKit active audio call screen
  - `/allocations/:allocationId/meeting-point` — Google Maps public place picker & mutual approval
  - `/allocations/:allocationId/dispute` — Open/view dispute or report counterparty
  - `/activity` — Full activity & exchange history
  - `/settings/privacy` — Consents, blocked users, account deletion request

---

## 3. Core Screen Specifications (15 Screens)

| # | Screen | Key Elements | Empty / Loading / Error States |
|---|---|---|---|
| 1 | **Onboarding** | 3-slide explanation: Non-custodial matching, partial splits, public meetups + "Not a bank/wallet" acknowledgment | N/A (static local assets + consent checkbox validation) |
| 2 | **Phone OTP** | `+91` input, DLT-compliant OTP entry, resend cooldown timer (60s), rate-limit feedback | Loading spinner on OTP verify; explicit invalid/expired/rate-limited error banner |
| 3 | **Profile Setup** | Display name, city selector, preferred language, generated `LEX-XXXXXX` preview | Form inline validation; retry button if `provision_user` fails |
| 4 | **Home / Discovery** | Quick summary of active intent, "Recommended Matches" carousel, filterable nearby feed (distance band, amount, type), disclaimer banner | Empty state: "No nearby compatible intents — expand radius or create an intent"; skeleton loaders; location-permission prompt |
| 5 | **Create / Edit Liquidity Intent** | Cash↔UPI toggle, amount input (₹), area picker (snapped/fuzzed preview circle), radius slider (0.5–25 km), availability window, notes | Validation errors (min/max bounds, editing below reserved amount blocked with explanation) |
| 6 | **Intent Details** | Segmented progress bar (`Completed` / `Reserved` / `Remaining`), list of active partial allocations, Pause/Resume/Cancel actions | Empty allocations state: "No allocations yet — waiting for compatible matches"; disable Cancel if `reserved > 0` |
| 7 | **Match Requests** | Tabs: *Incoming*, *Outgoing*, *Active Allocations*; shows `LEX-XXXXXX`, proposed amount, expiry countdown | Empty state per tab; expired requests clearly badged |
| 8 | **Match / Allocation Details** | 5-step coordination stepper, counterparty `public_id` + objective reliability badge, action cards for Chat, Call, Meeting Point, Complete | Stale state auto-refresh via Realtime; clear banner if cancelled/expired/disputed |
| 9 | **Chat** | Text-only message list, safety banner ("Never share UPI PIN or OTP"), character limit counter (2,000), block/report overflow menu | Empty state: "Start coordinating your public meetup"; offline queue warning; disabled input if blocked/closed |
| 10 | **Voice Call** | Counterparty `public_id` + display name (no phone number), mute/speaker toggles, call timer, safety reminder, red Hang Up button | Connecting/ringing state; microphone permission rationale; token-expired/network-lost graceful recovery |
| 11 | **Meeting Coordination** | Google Maps public venue search/pin, proposal card requiring counterparty approval, optional Live Location Share toggle (15/30 min, explicit consent, countdown, Revoke button) | Map load fallback if quota/network fails; explicit error if non-public/invalid location |
| 12 | **Exchange Completion** | Independent checklist ("I have verified the cash / seen settled credit in my own banking app"), "Confirm Completed" button, partner status indicator (`Waiting for counterparty`), "Open Dispute" link | Prevent accidental double-tap (idempotent); clear dual-confirmation explanation |
| 13 | **Activity History** | Chronological list of past intents, allocations, and outcomes | Empty state + date/status filter |
| 14 | **Reports & Disputes** | Category selector, structured factual description, evidence references (allocation/chat IDs), status tracker & appeal form | Clear notice: "Reports are reviewed by human moderators; submitting false reports may restrict your account" |
| 15 | **Profile & Settings** | Copyable `LEX-XXXXXX` badge, objective stats (`Completed`, `Cancelled`), Blocked Users list, Privacy Policy / DPDP rights, Account Deletion flow | Confirmation modal with active-allocation check before account deletion |

---

## 4. Accessibility & Privacy Indicators

- **Accessibility:** Minimum `48x48 dp` touch targets, semantic labels on all map pins/steppers/amounts, screen-reader-friendly currency formatting (`"5,000 rupees"` instead of raw symbols only), dynamic font scaling support up to `200%`, high-contrast status chips (never color-only state indicators).
- **Privacy Indicators:**
  - Persistent badge on Discovery & Intent Creation: *"Your exact location is hidden. Others only see an approximate area."*
  - Persistent live-banner whenever Temporary Live Location Sharing is active, with one-tap **Stop Sharing**.
  - Voice Call screen explicitly notes: *"Private in-app audio — your phone number is not shared."*
