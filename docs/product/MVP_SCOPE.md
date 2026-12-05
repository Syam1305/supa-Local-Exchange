# MVP Scope & Feature Boundaries — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)

---

## 1. Purpose

This document strictly separates **MVP (v1.0)** capabilities from **Post-MVP / Future** items and **Prohibited Capabilities** (which violate LocalExchange's non-custodial boundary).

---

## 2. In-Scope for MVP (20 Core Capabilities)

| # | Capability | Stage | Notes / Constraints |
|---|---|---|---|
| 1 | Phone number OTP registration and login | Stage 3 | Supabase Phone OTP only; India DLT-compliant SMS provider required for production |
| 2 | Permanent public LocalExchange ID (`LEX-XXXXXX`) | Stage 3 | Non-credential, CSPRNG-generated, immutable |
| 3 | Basic user profile | Stage 4 | Display name, preferred city, preferred language, optional short bio |
| 4 | Profile completion & basic verification status | Stage 4 | Tracks phone verification + profile completeness; no Aadhaar/PAN KYC |
| 5 | Create, edit, pause, resume, and cancel liquidity intents | Stage 5 | Integer paise; strict invariant checks when editing amounts |
| 6 | Nearby liquidity discovery | Stage 6 | PostGIS `ST_DWithin` over approximate locations; distance bands only |
| 7 | Automatic matching suggestions | Stage 6 | Deterministic server-side ranking by amount fit, proximity, overlap, reliability |
| 8 | Manual browsing and match requests | Stage 6–7 | Filter by liquidity type, amount range, distance; send `match_request` |
| 9 | Mutual match acceptance | Stage 7 | Target user explicitly accepts before allocation reservation occurs |
| 10 | Partial matching & independent allocations | Stage 7 | Multiple allocations per intent (e.g., ₹5,000 → ₹2,000 + ₹3,000) |
| 11 | Reservation & cancellation lifecycle | Stage 7 | Atomic locking, TTL expiry, reservation release back to intent |
| 12 | Text-only private chat | Stage 8 | Scoped to allocation participants via Supabase Realtime + RLS |
| 13 | Private in-app audio calling | Stage 8 | LiveKit audio-only WebRTC, short-lived server tokens, no phone exposure |
| 14 | Public meeting-point proposal & approval | Stage 9 | Google Maps/Places public venues; requires mutual approval |
| 15 | Exchange completion confirmation | Stage 9 | Dual independent confirmation required; optional short-lived live location share |
| 16 | Reporting and blocking | Stage 10 | Confidential reports; immediate mutual block enforcement |
| 17 | Basic transparent reputation system | Stage 10 | Objective event counts and reliability tier; no opaque score deductions |
| 18 | Push notifications | Stage 11 | Firebase Cloud Messaging (FCM) for workflow events |
| 19 | Basic administrative moderation capabilities | Stage 10 | Moderator/Admin queue for disputes, reports, suspensions, and appeals |
| 20 | Privacy controls & account deletion workflow | Stage 4 / 10 | Consent controls, location share revocation, DPDP-aligned deletion/anonymization |

---

## 3. Explicitly Out of Scope for MVP (Post-MVP Roadmap)

| Feature | Reason Deferred | Re-evaluation Trigger |
|---|---|---|
| **Formal KYC (Aadhaar eKYC, PAN, DigiLocker, Video KYC)** | High regulatory compliance burden (UIDAI/KUA licensing, DPDP data minimization) unless legally mandated | Legal review (`LEGAL REVIEW REQUIRED`) confirms statutory mandate |
| **Image / Voice-Note / File Attachments in Chat** | Storage moderation, CSAM/abuse scanning, egress cost; text-only suffices for meeting coordination | Post-MVP trust & safety maturity |
| **Video Calling** | Unnecessary privacy risk and high LiveKit bandwidth cost for cash/UPI coordination | No current product need |
| **Multi-hop / Triangular Matching (A → B → C → A)** | High coordination failure risk and atomic UX complexity; direct opposite-side partial allocations solve split amounts | Post-MVP liquidity graph research |
| **Social / OAuth Sign-In (Google, Apple)** | Phone OTP establishes 1-to-1 telecom friction against Sybil spam; OAuth adds account-linking edge cases | User onboarding feedback post-MVP |
| **Saved Safe-Zone Venue Directory / Partner Shops** | Requires merchant onboarding and commercial partnerships | Post-MVP city expansion |
| **Multi-Currency Support** | MVP is strictly India INR (`paise`) | International expansion |
| **Web / Desktop Client** | Mobile-first local meetup coordination; Flutter mobile targets Android and iOS | Post-MVP demand |

---

## 4. Permanently Prohibited (Product Boundary Violations)

These capabilities must **never** be built without a fundamental business-model, licensing, and regulatory pivot:
- Custodial wallets, escrow accounts, or stored INR balances.
- Automated UPI collect requests, UPI intent links embedded for platform settlement, or payment gateway integration.
- Automated bank balance verification (Account Aggregator / screen scraping).
- Automated penalty deductions or financial slashing on user cancellations/disputes.
- Exposing user phone numbers, home addresses, or unconsented continuous background GPS tracking.
