# LocalExchange — Non-Custodial Liquidity Matching & Coordination Platform

> **Current Phase:** **Stage 4 Complete (Phases 1–6) + Google Maps & Foreground My Location** — Identity Provisioning (`LEX-XXXXXX`), Profiles, Liquidity Intents, Coarse-Zone Discovery (List + Map + My Location), Match Requests & Allocations, and Lifecycle Expiry are implemented. Offline meetup confirmation, exchange completion, Realtime chat, LiveKit calling, disputes, and FCM push arrive in **Stage 5+**.

LocalExchange is a **non-custodial, peer-to-peer liquidity discovery and coordination platform** designed for India. It connects individuals who have opposite physical cash and UPI liquidity needs so they can discover each other nearby, communicate privately, mutually agree on a public meeting location, and independently coordinate an offline exchange.

---

## 1. Fundamental Product Boundary

LocalExchange is strictly an **information, discovery, matching, communication, and coordination platform**.

LocalExchange **MUST NOT**:
- Hold, pool, escrow, or custody user funds.
- Transfer money between users.
- Operate a wallet, ledger of spendable user balances, or stored-value instrument.
- Initiate, route, verify, or settle UPI transactions.
- Act as a payment gateway, payment aggregator, or payment system operator.
- Claim to verify possession of declared cash or bank/UPI balances.
- Guarantee that any matched offline exchange will occur.
- Treat a match reservation or single-party confirmation as proof of an actual money transfer.

---

## 2. Verified Flutter & Supabase Environment

| Component | Verified Version / Status |
|---|---|
| Flutter SDK | `3.44.8` (`stable` channel, DevTools `2.57.0`) |
| Dart SDK | `3.12.2` (`stable`) |
| Primary Target | Android (`minSdk >= 24`, Kotlin/Gradle KTS, foreground location only) |
| Secondary Scaffold | iOS & Web (cleanly scaffolded) |
| Supabase CLI / Docker | Local stack supported (`env.dev.local.json`, gitignored); Cloud-ready 13 migrations |

### Installed Dependencies (`pubspec.yaml`)
- `flutter_riverpod: ^3.5.0` — State management (`NotifierProvider`)
- `go_router: ^18.1.4` — Declarative routing (`StatefulShellRoute.indexedStack`)
- `supabase_flutter: ^2.18.3` — Supabase Auth & RPC client integration
- `google_maps_flutter: ^2.18.1` — Coarse-zone discovery map rendering
- `geolocator: ^14.1.1` — Opt-in, local-only foreground `My Location` overlay
- `cupertino_icons: ^1.0.8` — iOS icon assets
- `flutter_lints: ^6.0.0` (dev) — Static lint rules

*(Stage 5+ packages such as `firebase_messaging` and `livekit_client` remain uninstalled.)*

---

## 3. Project Folder Structure

```text
lib/
├── main.dart                                        # Startup EnvConfig + SupabaseBootstrap + ProviderScope
├── app/
│   ├── app.dart                                     # MaterialApp.router + light/dark themes
│   ├── config/env_config.dart                       # --dart-define config + service_role key guard
│   ├── router/                                      # Auth + provisioning + profile GoRouter guards
│   └── theme/                                       # Material 3 Light & Dark themes, tokens, ThemeModeNotifier
├── core/                                            # AppException, AppLogger (redaction), PaiseFormatter, shared widgets
├── services/
│   └── supabase_bootstrap.dart                      # Safe single-instance Supabase.initialize (graceful if unconfigured)
└── features/
    ├── auth/                                        # PhoneValidator, AuthState, SupabaseAuthRepository, PhoneEntry, OtpVerify
    ├── diagnostics/                                 # Dev-only BackendHealthRepository (health_ping), Diagnostics screen
    ├── discovery/                                   # Coarse-zone discovery RPC, List/Map views, My Location controller & service
    ├── home/                                        # Authenticated summary dashboard & quick actions
    ├── identity/                                    # provision_user() (LEX-XXXXXX), IdentitySetupScreen, ProfileFormScreen
    ├── intents/                                     # Cash <-> UPI intent CRUD, locality presets, pause/resume/cancel, status history
    ├── matching/                                    # Match requests, atomic reservation holds, accept/decline/withdraw/cancel hold
    ├── onboarding/                                  # SplashScreen, WelcomeScreen
    ├── profile/                                     # Provisioned profile details, standing & Sign Out
    ├── settings/                                    # ThemeMode switching, environment status, Diagnostics entry
    └── shell/                                       # Bottom navigation shell (Home, Intents, Matches, Profile, Settings)

supabase/
├── config.toml                                      # Local Supabase CLI config (test_otp / placeholder Twilio)
├── functions/
│   └── expire-stale-allocations/index.ts            # Optional HTTP expiry trigger (Bearer service_role)
├── migrations/
│   ├── 202611270001_extensions_and_helpers.sql      # pgcrypto, postgis (extensions schema), set_updated_at()
│   ├── 202611270002_identity_and_liquidity_tables.sql
│   ├── 202611270003_matching_and_coordination_tables.sql
│   ├── 202611270004_communication_trust_and_ops_tables.sql
│   ├── 202611270005_security_helpers_and_rls.sql    # Hardened helpers, health_ping(), 25-table RLS policies
│   ├── 202611300001_identity_provisioning_and_profile_rpcs.sql
│   ├── 202611300002_revoke_authenticated_identity_writes.sql
│   ├── 202611300003_liquidity_intent_rpcs.sql
│   ├── 202612020001_intent_discovery_rpc.sql
│   ├── 202612020002_match_requests_and_allocations.sql
│   ├── 202612020003_lifecycle_expiry_and_cancel_allocation.sql
│   ├── 202612020004_phase6_security_and_reputation_fixes.sql
│   └── 202612020005_discovery_coarse_zone_coords.sql
└── tests/
    ├── verify_stage2_schema.sql                     # 25 tables, RLS 25/25, PostGIS, BIGINT, search_path, grants
    ├── verify_stage4_phase1_identity.sql
    ├── verify_stage4_phase2_intents.sql
    ├── verify_stage4_phase3_discovery.sql
    ├── verify_stage4_phase4_matching.sql
    ├── verify_stage4_phase5_lifecycle.sql
    └── verify_stage4_phase6_final.sql
```

---

## 4. Setup, Run & Backend Instructions

### Environment Configuration
1. Copy `env.example.json` to `env.dev.local.json` (gitignored):
   ```powershell
   Copy-Item env.example.json env.dev.local.json
   ```
2. Add only `SUPABASE_URL` and `SUPABASE_ANON_KEY` (publishable/anon key) when connecting to a local or cloud Supabase project. **Never** place `SUPABASE_SERVICE_ROLE_KEY`, database passwords, or third-party server secrets in client configuration files.
3. For Android Maps rendering, supply `MAPS_API_KEY` in gitignored `android/key.properties` or via environment variable (`android/app/build.gradle.kts`).
4. Without `env.dev.local.json`, the Flutter app launches safely in offline foundation mode (`BackendHealthStatus.unconfigured`).

### Local Supabase Prerequisites
1. Ensure **Docker Desktop** and **Supabase CLI** are installed.
2. Start local services (and apply migrations cleanly with `npx supabase db reset` only on fresh local dev setup):
   ```powershell
   npx supabase start
   npx supabase status
   ```
3. Run the verification scripts in `supabase/tests/` (`BEGIN ... ROLLBACK`) against local Postgres to verify schema, RLS, RPC isolation, discovery privacy, and lifecycle rules.

### Flutter Commands
```powershell
# Format code
dart format lib test

# Static analysis
flutter analyze --no-pub

# Run unit & widget tests sequentially
flutter test --no-pub --no-test-assets -j 1

# Run app with local env file
flutter run --dart-define-from-file=env.dev.local.json
```

---

## 5. Confirmed Technology & Implementation Status

| Layer | Technology / Scope | Status |
|---|---|---|
| Mobile App Shell & Design System | Flutter `3.44.8`, Riverpod `^3.5.0`, GoRouter `^18.1.4`, Material 3 | **Implemented (Stage 1)** |
| Database Schema & RLS Baseline | 25 tables, `BIGINT` integer paise, PostGIS (`extensions`), 33 RLS policies | **Implemented (Stage 2)** |
| Phone OTP Authentication | `SupabaseAuthRepository`, `AuthNotifier`, route guards | **Implemented (Stage 3)** *(local `[auth.sms.test_otp]`; hosted SMS requires provider / Send SMS Hook + TRAI DLT)* |
| Identity & Profile Provisioning | `provision_user()` (`LEX-XXXXXX`), `update_my_profile(...)`, `ProfileFormScreen` | **Implemented (Stage 4 Phase 1)** |
| Liquidity Intent Lifecycle | Create/read/edit/pause/resume/cancel RPCs, ~1.1 km snapping + 6-char geohash | **Implemented (Stage 4 Phase 2)** *(UI publishes directly as `active`; backend also supports `draft`)* |
| Discovery, Maps & My Location | `discover_compatible_intents`, List + Google Maps zone clusters, opt-in local foreground `My Location` | **Implemented (Stage 4 Phase 3 + Maps/Location)** *(GPS stays local; never uploaded)* |
| Match Requests & Allocations | Send/accept/decline/withdraw, atomic reservation holds, `ProposeMatchSheet` | **Implemented (Stage 4 Phase 4)** |
| Lifecycle Expiry & Cancellation | `pg_cron` (`* * * * *`), lazy read expiry, `cancel_allocation`, `expire-stale-allocations` Edge Function | **Implemented (Stage 4 Phases 5–6)** |
| Meetup Coordination, Completion & Trust | `exchange_sessions`, `location_proposals`, `meeting_confirmed` / completion RPCs, tier updates | **Schema Only — Stage 5+ (Not Implemented in RPCs/UI)** |
| Chat, Voice Calling, Safety & Push | Realtime `messages`, LiveKit `call_sessions`, blocking/reporting/disputes UI, FCM push | **Schema Only — Stage 5+ (Not Implemented in RPCs/UI)** |

---

## 6. Repository & Documentation Map

### Product (`docs/product/`)
- [Product Requirements Document (PRD)](docs/product/PRD.md)
- [MVP Scope & Feature Boundaries](docs/product/MVP_SCOPE.md)
- [User Roles & Permission Matrix](docs/product/USER_ROLES.md)
- [User Workflows & State Transitions](docs/product/USER_WORKFLOWS.md)
- [UX Architecture & Screen Specifications](docs/product/UX_ARCHITECTURE.md)

### Architecture (`docs/architecture/`)
- [System Architecture](docs/architecture/SYSTEM_ARCHITECTURE.md)
- [Database Design (25 Tables & PostGIS)](docs/architecture/DATABASE_DESIGN.md)
- [API Specification (RPCs, Edge Functions & Realtime)](docs/architecture/API_SPECIFICATION.md)
- [Integration Architecture](docs/architecture/INTEGRATION_ARCHITECTURE.md)
- [Flutter Application Architecture](docs/architecture/FLUTTER_ARCHITECTURE.md)
- [Architecture & Sequence Diagrams (Mermaid)](docs/architecture/ARCHITECTURE_DIAGRAMS.md)
- [Architecture Decision Records (ADR-001 to ADR-015)](docs/architecture/adr/)

### Security & Privacy (`docs/security/`)
- [Security Architecture](docs/security/SECURITY_ARCHITECTURE.md)
- [Row Level Security (RLS) Policy Matrix](docs/security/RLS_POLICIES.md)
- [Location Privacy Architecture](docs/security/LOCATION_PRIVACY.md)
- [Threat Model (STRIDE)](docs/security/THREAT_MODEL.md)
- [Trust, Reputation & Safety Policy](docs/security/TRUST_AND_SAFETY.md)

### Research (`docs/research/`)
- [India Regulatory & Legal Research](docs/research/REGULATORY_RESEARCH.md)
- [Third-Party Services Evaluation](docs/research/THIRD_PARTY_SERVICES.md)
- [Cost Estimates (100 / 1,000 / 10,000 MAU)](docs/research/COST_ESTIMATES.md)

### Development & Audit (`docs/development/`, `docs/audit/`)
- [Staged Development Roadmap (Stages 0–11)](docs/development/DEVELOPMENT_ROADMAP.md)
- [Test Strategy & Concurrency Scenarios](docs/development/TEST_STRATEGY.md)
- [MVP Acceptance Criteria](docs/development/ACCEPTANCE_CRITERIA.md)
- [Antigravity Development Rules](docs/development/ANTIGRAVITY_RULES.md)
- [Stage 0 Completion Report](docs/audit/STAGE_0_COMPLETION_REPORT.md)
- [Stage 0.1 Architecture Audit Report](docs/audit/STAGE_0_1_AUDIT_REPORT.md)
- [Stage 1 Completion Report](docs/audit/STAGE_1_COMPLETION_REPORT.md)
- [Stage 2 Completion Report](docs/audit/STAGE_2_COMPLETION_REPORT.md)
- [Stage 3 Completion Report](docs/audit/STAGE_3_COMPLETION_REPORT.md)

---

## 7. Current Limitations & Next Milestone

 HEAD
- **Implemented Scope:** Stages 0–4 (Phone OTP, Identity & Profile provisioning, Liquidity Intent lifecycle, Coarse-zone Discovery + Google Maps + foreground-only My Location, Match Requests & Atomic Allocations, and Expiry / Pre-Confirmation Cancellation).
- **Current Limitations:**
  - Schema tables for Stage 5+ features (`exchange_sessions`, `location_proposals`, `temporary_location_shares`, `conversations`, `messages`, `call_sessions`, `user_blocks`, `user_reports`, `disputes`, `appeals`, `device_tokens`, `notification_events`) do not yet have client RPCs or Flutter UI.
  - Because no RPC transitions allocations to `meeting_confirmed` or `completed` yet, `late_cancellation` penalties and `completed_exchanges_count` / `reliability_tier` progression are not reachable from the client UI.
  - `android/app/build.gradle.kts` currently uses `debug` signing config for `release` builds; a production release keystore is required before Play Store distribution.
- **Git Status:** Initialized in `C:\Projects\LocalExchange` with `origin` pointing to `https://github.com/Syam1305/supa-Local-Exchange.git`.
- **Next Milestone:** Synchronize latest workspace to GitHub `main`, execute Supabase Cloud staging migration, and proceed to Stage 5 (Meeting Coordination, Chat & Safety).

- **Completed:** Stage 0, Stage 0.1, Stage 1, Stage 2 (Supabase Foundation), **Stage 3 (Phone OTP Authentication)**.
- **Not Started:** Stage 4 (Profiles & Identity Provisioning `LEX-XXXXXX`) and all later stages.
- **Git Status:** . Initialized; connected to GitHub
- **Next Gate:** User review of Stage 3 (and optional local `[auth.sms.test_otp]` / live SMS testing) before approving **Stage 4 — Profiles & Verification**.
 df42cac (Add new files and update project)
