# Flutter Application Architecture — LocalExchange

**Document Version:** 1.2 (Stage 1 Verified SDK Baseline)  
**Verified Installed SDK (Stage 1):** Flutter `3.44.8` (`stable`), Dart `3.12.2` (`stable`).

---

## 1. Package Baseline (Stage 1 Locked + Future-Stage Targets)

Stage 1 packages resolved via `flutter pub add` against Flutter `3.44.8` / Dart `3.12.2`, plus Stage 0 `pub.dev` targets for Stages 2–11:

| Responsibility | Package | Version / Status | Notes |
|---|---|---|---|
| State Management | `flutter_riverpod` | `^3.5.0` (**Installed Stage 1**) | Use Riverpod 3 `Notifier` / `NotifierProvider` patterns |
| Navigation | `go_router` | `^18.1.4` (**Installed Stage 1**) | Declarative routing + `StatefulShellRoute.indexedStack` |
| Backend Client | `supabase_flutter` | `^2.18.3` | Auth, PostgREST RPCs, Realtime channels (avoid `3.0.0-dev` pre-release for MVP) |
| Maps | `google_maps_flutter` | `^2.19.0` | Native Android/iOS map rendering |
| Push Notifications | `firebase_core`, `firebase_messaging` | `^5.2.0`, `^17.0.0` | Token lifecycle + foreground/background handlers (`firebase_core` requires Android `minSdk >= 24`, Dart `>= 3.12`) |
| Local Notification Display | `flutter_local_notifications` | `^23.0.3` | Foreground notification rendering (requires Flutter `>= 3.44.0`, Dart `>= 3.12`) |
| Geolocation | `geolocator` | `^14.1.2` | Foreground-only permissioned coordinate acquisition (requires Flutter `>= 3.29.0`) |
| Secure Local Storage | `flutter_secure_storage` | `^9.2.4` | Sensitive local tokens/flags (Keychain/KeyStore; Dart `>= 3.0.0`) |
| Voice Calling (Proposed) | `livekit_client` | `^2.13.2` | Audio-only WebRTC room client |

---

## 2. Feature-First Folder Structure

```text
lib/
├── main.dart
├── app/
│   ├── app.dart                  # MaterialApp.router + theme + global error boundary
│   ├── router/
│   │   ├── app_router.dart       # GoRouter config + auth/profile redirect guards
│   │   └── route_names.dart
│   ├── config/
│   │   └── env_config.dart       # Reads --dart-define values (never service_role!)
│   └── theme/
│       └── app_theme.dart        # High-contrast accessible Material 3 tokens
├── core/
│   ├── errors/
│   │   ├── app_exception.dart    # Typed domain/network/auth/concurrency exceptions
│   │   └── error_mapper.dart     # Maps PostgrestException/FunctionsException codes
│   ├── logging/
│   │   └── app_logger.dart       # PII-redacted structured logger
│   ├── money/
│   │   └── paise_formatter.dart  # Integer paise <-> formatted ₹ display (no double math!)
│   ├── network/
│   │   └── connectivity_provider.dart
│   └── widgets/
│       ├── non_custodial_banner.dart
│       ├── async_state_view.dart # Standardized loading/empty/error states
│       └── privacy_badge.dart
├── services/
│   ├── supabase_service.dart
│   ├── location_service.dart     # Foreground permission + local fuzzing helper
│   ├── push_notification_service.dart
│   └── livekit_audio_service.dart
└── features/
    ├── auth/                     # data/, domain/, presentation/
    ├── profile/
    ├── intents/
    ├── discovery/
    ├── matching/
    ├── chat/
    ├── voice_call/
    ├── meeting_coordination/
    ├── safety_disputes/
    └── settings_privacy/
```

---

## 3. Core Engineering Patterns

1. **Repository & Service Layer:** UI widgets never call `Supabase.instance.client` directly. Widgets watch Riverpod providers → Controllers/Notifiers → Repositories → `SupabaseService` / RPC wrappers.
2. **Integer Money Discipline in Dart:** Use `int` (`paise`) across all Dart models, state, and RPC payloads. Input fields parse string rupees/paise directly into `int` paise without passing through `double`.
3. **Idempotency Keys:** Generate a `Uuid().v4()` in the controller/notifier per user submission attempt and reuse it on network retries for `create_match_request`, `respond_to_match_request`, `cancel_allocation`, and `confirm_exchange_completion`.
4. **Error Handling & Concurrency Feedback:** Map PostgreSQL `INSUFFICIENT_REMAINING_LIQUIDITY` and `REQUEST_EXPIRED` errors into calm, actionable UI messages (*"Another user matched this amount first. Remaining capacity updated."*).
5. **Environment & Secrets:** Inject `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `LIVEKIT_WSS_URL` via `--dart-define-from-file`. Never bundle `.env` files containing secrets in Flutter assets.
6. **Offline Behavior:** Show clear offline banner; disable financial-capacity mutations when offline (do not silently queue stale reservation requests); allow viewing cached active session details safely.
7. **Testing:** Unit tests (paise math, mappers, state notifiers), widget tests (accessibility semantics, form validation, empty/error states), and mocked repository integration tests (Stage 1+).
