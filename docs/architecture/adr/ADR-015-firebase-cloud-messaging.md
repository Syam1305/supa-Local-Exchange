# ADR-015: Firebase Cloud Messaging (FCM) Push Notifications

**Status:** Proposed (Confirmed Stack Baseline — Pending Stage 0.1 Audit)  
**Date:** 2026-11-26

## Context
Users must receive timely alerts for incoming match requests, acceptances, chat messages, voice calls, meeting approvals, and expiry warnings even when the app is backgrounded.

## Decision
Use **Firebase Cloud Messaging (FCM)** (`firebase_messaging` in Flutter + FCM HTTP v1 API from Supabase Edge Functions) as the sole push delivery channel, with privacy-redacted lock-screen payloads (no phone numbers, amounts, or addresses).

## Alternatives
- **OneSignal / Expo Push:** Adds third-party vendor dependency and data processor overhead without cost advantage over free FCM.

## Consequences
- $0 messaging delivery cost regardless of notification volume; full control over `device_tokens` and `notification_events` in PostgreSQL.

## Risks
- `firebase_core` 5.x raises Android `minSdk` to 24 and requires APNs setup ($99/yr Apple Developer account) for iOS; OEM aggressive battery savers on Indian Android devices may delay background delivery.
