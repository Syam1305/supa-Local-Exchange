# Integration Architecture — LocalExchange

**Document Version:** 1.3 (Stage 3 Updated Baseline)

---

## 1. Integration Overview

LocalExchange integrates four external platforms alongside Supabase Core:
1. **Supabase Platform** (`supabase_flutter ^2.18.3`, initialized once at startup via `SupabaseBootstrap` using `publishableKey`; Phone OTP authentication via `SupabaseAuthRepository` + `AuthNotifier`; PostgreSQL/PostGIS, RLS, Edge Functions, Realtime, plus `health_ping` diagnostic RPC)
2. **India DLT SMS Provider via Supabase Auth Send SMS Hook** (e.g., MSG91, pending commercial onboarding)
3. **Google Maps Platform** (Maps SDK for Android/iOS, Places API for public meeting-point selection)
4. **Firebase Cloud Messaging (FCM)** (Push notifications)
5. **LiveKit Cloud** (Proposed audio-only WebRTC calling)

---

## 2. Supabase Auth + India DLT SMS Integration

- **Requirement:** Under TRAI TCCCPR 2018, OTP SMS delivery to Indian mobile numbers requires Principal Entity (PE) registration, Header (Sender ID), approved Content Templates, and PE-TM binding on an Indian DLT portal.
- **Stage 3 Local & Cloud Auth Setup:**
  - `supabase/config.toml` enables `[auth.sms]` (`enable_signup = true`, `enable_confirmations = true`).
  - For local offline testing without an SMS gateway, configure `[auth.sms.test_otp]` in `supabase/config.toml` and restart the local Supabase stack (`supabase stop && supabase start`). Never hardcode test OTPs in Flutter source code.
  - For live cloud Indian OTP delivery, configure a Supabase Auth **Send SMS Hook** Edge Function or supported gateway backed by approved TRAI DLT PE/Header/Template IDs.
- **Integration Pattern:**
  - Supabase Auth generates the OTP and calls a Supabase Edge Function (`send-sms-otp-hook`) signed with a Supabase Hook secret.
  - The Edge Function forwards `{ phone, otp, template_id }` to the DLT-compliant Indian SMS aggregator (e.g., MSG91) using a server-side API key stored in Supabase Edge Function Secrets.
  - **Fallback / Abuse Protection:** Supabase Auth rate limits + CAPTCHA (e.g., Turnstile/hCaptcha) on OTP requests prevent SMS-pumping attacks.

---

## 3. Google Maps Platform Integration

- **Client SDK (`google_maps_flutter`):** Displays approximate discovery radius circles and mutually agreed public meeting points on Android and iOS.
- **Public Venue Search (Places API — New / Autocomplete + Place Details Basic):**
  - Used **only** during Meeting Coordination (`propose_meeting_point`) so users select verifiable public landmarks (metro stations, shopping malls, public plazas, bank exteriors) rather than residential coordinates.
  - Request only minimal fields in Place Details (New): `location` and `formattedAddress` fall under the **Essentials** SKU tier (10k global / 70k India monthly free cap), whereas adding `displayName` or `types` elevates the entire Place Details call to the **Pro** SKU tier (5k global / 35k India monthly free cap). Keep the venue name from the Autocomplete session when possible, or explicitly budget `displayName` under Pro SKU limits.
- **API Key Hardening:** Separate Android (restricted by SHA-1 + package name) and iOS (restricted by bundle ID) API keys, plus Google Cloud daily hard quotas and billing alerts.
- **Routes / Geocoding:** Not required for MVP discovery; meeting-point links can open native Google Maps app via deep-link if the user wants turn-by-turn navigation, keeping Routes API costs at zero for MVP.

---

## 4. Firebase Cloud Messaging (FCM) Integration

- **Client:** `firebase_core` + `firebase_messaging` retrieves the device FCM token on login and calls `register_device_token` RPC. On logout or account deletion, `unregister_device_token` deactivates it.
- **Server Dispatch:**
  - Database triggers insert events into `notification_events`.
  - A webhook / Edge Function (`dispatch-push-notification`) reads active `device_tokens` for `recipient_user_id` and sends messages via the **FCM HTTP v1 API** using OAuth2 service-account credentials stored in Supabase Edge Function Secrets.
- **Payload Privacy:** Push notification payloads use generic summaries (e.g., *"New match request received"*, *"New message in LocalExchange"*) and contain only deep-link IDs (`allocation_id`), never monetary amounts, phone numbers, or addresses on lock screens.

---

## 5. LiveKit Cloud Integration (Proposed — Subject to Validation)

- **Role:** Provides WebRTC audio SFU transport so two matched users can talk in-app without disclosing phone numbers.
- **Token Flow:**
  1. Flutter app calls `create-call-token` Edge Function with `allocation_id`.
  2. Edge Function verifies JWT, allocation status, non-blocked status, and rate limits against PostgreSQL.
  3. Edge Function generates a **5-minute (300s) JWT** signed with `LIVEKIT_API_SECRET`:
     - `room`: `lex_call_<allocation_id_hash>`
     - `identity`: `platform_user.public_id` (e.g., `LEX-8F29K7`)
     - `canPublish`: `true` (audio only), `canSubscribe`: `true`, `canPublishSources`: `['microphone']` (no video/screen share).
  4. Flutter `livekit_client` connects to `LIVEKIT_WSS_URL` using the short-lived token.
- **Termination & Safety:**
  - Incoming call notification is delivered via Realtime + high-priority FCM data message.
  - If a user blocks the counterparty or the allocation cancels/disputes, a server call invokes LiveKit's `deleteRoom` API to sever active audio immediately.

---

## 6. Secret Management & Boundary Rules

| Secret | Stored In | Never Exposed To |
|---|---|---|
| `SUPABASE_SERVICE_ROLE_KEY` | Supabase Edge Function Secrets | Flutter app / Git |
| `MSG91_API_KEY` / DLT Secrets | Supabase Edge Function Secrets | Flutter app / DB public tables |
| `LIVEKIT_API_KEY` & `LIVEKIT_API_SECRET` | Supabase Edge Function Secrets | Flutter app |
| `FCM_SERVICE_ACCOUNT_JSON` | Supabase Edge Function Secrets | Flutter app |
| `GOOGLE_MAPS_ANDROID_KEY` / `IOS_KEY` | Build env (`--dart-define` / native manifest restricted by app signature) | Unrelated backend services |
