# ADR-014: Google Maps Platform Integration

**Status:** Proposed (Confirmed Stack Baseline — Pending Billing/Quota Setup in Stage 9/11)  
**Date:** 2026-11-26

## Context
Users need interactive zone maps in discovery and reliable public landmark search/selection (banks, metro stations, malls) for meeting-point proposals.

## Decision
Use **Google Maps Platform** (`google_maps_flutter` Maps SDK for Android/iOS + Places API / Geocoding API for public venue selection). Do **not** assume unlimited free Places/Geocoding usage—enforce Autocomplete debouncing, session tokens, restricted platform API keys, and hard Google Cloud daily quotas.

## Alternatives
- **OpenStreetMap / MapLibre:** Lower licensing cost, but significantly weaker Indian commercial POI/landmark search accuracy for public meeting points.

## Consequences
- Native mobile Maps SDK loads are unlimited free; Places/Geocoding receive 10k global or 70k India-specific free Essentials requests/month before tiered billing.

## Risks
- Unthrottled Places Autocomplete keystrokes can exhaust monthly free caps quickly; mitigated by >=400ms debounce, session tokens, and hard daily quotas.
