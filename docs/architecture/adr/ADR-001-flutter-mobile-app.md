# ADR-001: Flutter Mobile Application (Riverpod + GoRouter)

**Status:** Proposed (Confirmed Stack Baseline — Pending Stage 0.1 Audit)  
**Date:** 2026-11-26

## Context
LocalExchange targets Indian Android and iOS smartphone users who need fast, reliable discovery, maps, push notifications, realtime chat, and audio calls from a single codebase.

## Decision
Build the mobile client using **Flutter** (targeting SDK 3.50.x / Dart 3.14.x), **Riverpod** (`flutter_riverpod`) for reactive state management, and **GoRouter** (`go_router`) for declarative deep-link-capable navigation and auth/profile/suspension guards.

## Alternatives
- **React Native:** Strong ecosystem, but bridge/native-module churn for Maps + WebRTC + FCM and weaker compile-time type safety than Dart 3.
- **Native Kotlin + Swift:** Doubles MVP engineering effort and delays feature parity across Android and iOS.

## Consequences
- Single codebase across Android/iOS with strong typing and testability via Riverpod provider overrides.
- Requires careful SDK compatibility verification (`firebase_core`, `geolocator`, `livekit_client`) during Stage 1.

## Risks
- Package breaking changes across major Flutter releases (`flutter_riverpod` 3.x vs 2.x; `geolocator` 14.x SDK floors). Mitigated by resolving exact pins in Stage 1.
