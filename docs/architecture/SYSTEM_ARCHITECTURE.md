# System Architecture — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)

---

## 1. Architectural Overview

LocalExchange adopts a **serverless, database-centric mobile architecture** built on **Flutter** and **Supabase (PostgreSQL + PostGIS + Auth + Realtime + Edge Functions)**. No separate Node.js or custom backend server is required.

### Core Architectural Layers

1. **Presentation & Client Layer (Flutter Mobile App — Android & iOS)**
   - Riverpod state management, GoRouter navigation, Repository/Service abstraction.
   - Communicates exclusively with Supabase HTTPS endpoints (PostgREST, RPC, Edge Functions, Auth, Realtime WSS), Google Maps SDK / Places, LiveKit WebRTC, and FCM.
   - Holds **only** the Supabase public `anon`/publishable key and short-lived user session JWT. Never holds `service_role` keys or third-party server secrets.

2. **Authentication & Edge Control Layer (Supabase Auth + Edge Functions)**
   - **Supabase Auth:** Phone OTP sign-in (`+91`), JWT issuance (`auth.uid()`), custom Send SMS Auth Hook for India TRAI DLT-compliant SMS delivery (e.g., MSG91).
   - **Supabase Edge Functions (Deno/TypeScript):** Used only where external server secrets, third-party APIs, or cross-service orchestration are required:
     - `provision-user` (idempotent fallback / identity orchestration)
     - `send-sms-otp-hook` (DLT-compliant SMS relay)
     - `create-call-token` (validates active allocation + non-blocked status, mints short-lived LiveKit JWT)
     - `end-call-session` / LiveKit webhook handler
     - `dispatch-push-notification` (sends FCM notifications via HTTP v1 using Google service account secret)
     - `expire-stale-allocations` (scheduled batch release of expired reservations)
     - `request-account-deletion` (DPDP-aligned anonymization + auth purge orchestration)
     - `admin-moderation-action` (audited moderator/admin dispute & suspension actions)

3. **Transactional Core & Authorization Layer (PostgreSQL 15+ / PostGIS + RLS)**
   - **PostgreSQL + PL/pgSQL RPCs:** All state-mutating business logic that spans multiple tables or requires strict monetary/concurrency invariants (`create_liquidity_intent`, `create_match_request`, `respond_to_match_request`, `cancel_allocation`, `confirm_exchange_completion`, `open_dispute`) executes inside `BEGIN ... COMMIT` database transactions with deterministic `SELECT ... FOR UPDATE` row locking.
   - **Row Level Security (RLS):** Enforced on all 25 application tables as defense-in-depth alongside hardened `SECURITY DEFINER` RPCs.
   - **PostGIS (`GEOGRAPHY(Point, 4326)`):** Powers spherical distance matching (`ST_DWithin`) with GiST spatial indexes over approximate/fuzzed coordinates.

4. **Realtime & External Integrations**
   - **Supabase Realtime:** Postgres Changes / Broadcast scoped via RLS for instant match request notifications, allocation state updates, text chat, and temporary live location updates.
   - **Google Maps Platform:** Native map rendering (`google_maps_flutter`), public venue search (Places API), and coordinate resolution for mutually agreed meeting points.
   - **LiveKit Cloud (Proposed):** Audio-only WebRTC rooms using opaque identities (`LEX-XXXXXX`) and 5-minute server-minted JWTs.
   - **Firebase Cloud Messaging (FCM):** Out-of-app push notifications with privacy-minimized payloads.

---

## 2. Responsibility Allocation Matrix

| Concern | Flutter Client | Supabase Auth | Edge Functions | PostgreSQL RPCs | DB Triggers | Realtime |
|---|---|---|---|---|---|---|
| Input UX & form formatting | Primary | — | — | Re-validated | Constraints | — |
| Phone OTP verification & JWT | Initiates | Primary | Send SMS Hook | — | — | — |
| Three-tier ID provisioning | Requests | Creates `auth.users` | Optional hook | Primary (`provision_user`) | Fallback | — |
| Intent CRUD & discovery | Calls RPC | — | — | Primary | History log | — |
| Match request & atomic partial allocation | Calls RPC | — | — | Primary (`FOR UPDATE`) | Invariant check + event log | Pushes state |
| Text chat messages | Subscribes / inserts | — | — | — | Block/rate check + notify | Primary delivery |
| LiveKit voice call tokens | Requests token | — | Primary (holds API secret) | Eligibility query | — | Ringing signal |
| Meeting proposals & temp location share | Map UI + RPC | — | — | Primary | Expiry/consent checks | Live share sync |
| Dual-confirm completion & disputes | Calls RPC | — | — | Primary | Reputation ledger | Pushes state |
| Push notifications (FCM) | Registers token | — | Primary (FCM HTTP v1) | Queues `notification_events` | Enqueue on events | — |
| Expiry sweeps | — | — | Scheduled trigger | Primary batch lock | Audit log | — |

---

## 3. Why No Separate Node.js Backend Is Needed

Supabase PostgreSQL + `PL/pgSQL` RPCs handle transactional concurrency (`SELECT ... FOR UPDATE`), PostGIS spatial queries, and RLS natively without network hops between an external API server and PostgreSQL. Supabase Edge Functions cover the small set of operations requiring third-party secrets (LiveKit API key/secret, FCM service account, DLT SMS gateway key). Adding a separate Node.js backend would duplicate auth, increase latency, add hosting cost, and introduce extra attack surface without solving any unmet requirement.
