# LocalExchange — Non-Custodial Liquidity Matching & Coordination Platform

> **Current Phase:** **Stage 3 Complete — Phone OTP Authentication** (Waiting for Stage 4 Approval; Identity Provisioning / `LEX-XXXXXX`, Profiles, Intents, Matching, Maps, Chat & Calling are not yet implemented)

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
| Primary Target | Android (`minSdk >= 24`, Kotlin/Gradle KTS) |
| Secondary Scaffold | iOS (cleanly scaffolded for future build target) |
| Supabase CLI / Docker | Local stack verified running by user (`env.dev.local.json` present) |

### Installed Dependencies (`pubspec.yaml`)
- `flutter_riverpod: ^3.5.0` — State management (`NotifierProvider`)
- `go_router: ^18.1.4` — Declarative routing (`StatefulShellRoute.indexedStack`)
- `supabase_flutter: ^2.18.3` — Supabase client integration (startup bootstrap + health repository)
- `cupertino_icons: ^1.0.8` — iOS icon assets
- `flutter_lints: ^6.0.0` (dev) — Static lint rules

*(Stage 3+ packages such as `google_maps_flutter`, `firebase_messaging`, `geolocator`, and `livekit_client` remain uninstalled.)*

---

## 3. Project Folder Structure (Stage 3)

```text
lib/
├── main.dart                                        # Startup EnvConfig + SupabaseBootstrap + ProviderScope
├── app/
│   ├── app.dart                                     # MaterialApp.router + light/dark themes
│   ├── config/env_config.dart                       # --dart-define config + service_role key guard
│   ├── router/                                      # Auth-protected GoRouter + AuthRouterListenable
│   └── theme/                                       # Material 3 Light & Dark themes, tokens, ThemeModeNotifier
├── core/                                            # AppException (incl. AuthFailureException), AppLogger, PaiseFormatter, widgets
├── services/
│   └── supabase_bootstrap.dart                      # Safe single-instance Supabase.initialize (graceful if unconfigured)
└── features/
    ├── auth/                                        # PhoneValidator, AuthState, SupabaseAuthRepository, AuthNotifier, PhoneEntry, OtpVerify
    ├── diagnostics/                                 # Dev-only BackendHealthRepository, provider, Diagnostics screen
    ├── home/presentation/home_placeholder_screen.dart
    ├── onboarding/presentation/
    ├── profile/presentation/profile_placeholder_screen.dart   # Auth-aware status + private phone + Sign Out
    ├── settings/presentation/settings_placeholder_screen.dart # ThemeMode + Diagnostics + Sign Out
    └── shell/presentation/main_shell_screen.dart

supabase/
├── config.toml                                      # Local Supabase CLI project config
├── migrations/
│   ├── 202611270001_extensions_and_helpers.sql      # pgcrypto, postgis (extensions schema), set_updated_at()
│   ├── 202611270002_identity_and_liquidity_tables.sql
│   ├── 202611270003_matching_and_coordination_tables.sql
│   ├── 202611270004_communication_trust_and_ops_tables.sql
│   └── 202611270005_security_helpers_and_rls.sql    # Hardened helpers, health_ping(), 25-table RLS policies
└── tests/
    └── verify_stage2_schema.sql                     # Post-migration SQL verification checks
```

---

## 4. Setup, Run & Backend Instructions

### Environment Configuration
1. Copy `env.example.json` to `env.dev.local.json` (gitignored):
   ```powershell
   Copy-Item env.example.json env.dev.local.json
   ```
2. Add only `SUPABASE_URL` and `SUPABASE_ANON_KEY` (publishable/anon key) when connecting to a local or cloud Supabase project. **Never** place `SUPABASE_SERVICE_ROLE_KEY`, database passwords, or third-party server secrets in client configuration files.
3. Without `env.dev.local.json`, the Flutter app launches safely in offline foundation mode (`BackendHealthStatus.unconfigured`).

### Local Supabase Prerequisites (Optional for Local DB Verification)
To run migrations locally:
1. Install **Docker Desktop** (WSL2 backend on Windows) and start it.
2. Install **Supabase CLI** (e.g., via Scoop or release binary).
3. Run:
   ```powershell
   supabase start
   supabase db reset
   ```
4. Apply `supabase/tests/verify_stage2_schema.sql` against the local Postgres database to verify all 25 tables, PostGIS, and RLS policies live.

### Flutter Commands
```powershell
# Format code
dart format lib test

# Static analysis (use --no-pub if OneDrive locks ios/Flutter/ephemeral/Packages/.packages)
flutter analyze --no-pub

# Run unit & widget tests sequentially
flutter test --no-pub --no-test-assets -j 1

# Run app with local env file
flutter run --dart-define-from-file=env.dev.local.json
```

---

## 5. Confirmed Technology Baseline (Full Project)

| Layer | Technology | Status |
|---|---|---|
| Mobile Application | Flutter `3.44.8` / Dart `3.12.2` | **Implemented (Stage 1)** |
| State Management & Routing | `flutter_riverpod ^3.5.0`, `go_router ^18.1.4` | **Implemented (Stage 1)** |
| Supabase Client & Migrations | `supabase_flutter ^2.18.3`, 25-table SQL + PostGIS + RLS | **Implemented (Stage 2 — Verified by user)** |
| Authentication | Supabase Phone OTP (`SupabaseAuthRepository`, `AuthNotifier`, Protected GoRouter) | **Implemented (Stage 3 — Mocked tests pass; live SMS/OTP requires test_otp or DLT)** |
| Maps & Push Notifications | Google Maps Platform, FCM | Planned (Stages 9 & 11) |
| Private In-App Voice Calling | LiveKit (Audio-Only WebRTC) | Proposed — Subject to Stage 8 Validation |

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

## 7. Implementation Status & Next Stage

- **Completed:** Stage 0, Stage 0.1, Stage 1, Stage 2 (Supabase Foundation), **Stage 3 (Phone OTP Authentication)**.
- **Not Started:** Stage 4 (Profiles & Identity Provisioning `LEX-XXXXXX`) and all later stages.
- **Git Status:** Not initialized as a Git repository (`fatal: not a git repository`).
- **Next Gate:** User review of Stage 3 (and optional local `[auth.sms.test_otp]` / live SMS testing) before approving **Stage 4 — Profiles & Verification**.
