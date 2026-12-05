# ADR-011: Approximate Location Privacy & Consent-Based Meeting Points

**Status:** Proposed (Confirmed Stack Baseline — Pending Stage 0.1 Audit)  
**Date:** 2026-11-26

## Context
Peer-to-peer cash/UPI users face physical stalking, robbery, and home-address inference risks if discovery leaks precise coordinates or allows trilateration.

## Decision
Never collect home addresses or background GPS. Store only snapped/fuzzed `approx_location` coordinates on `liquidity_intents`, forbid direct PostgREST `SELECT` on others' intents, return only quantized distance bands (`< 1 km`, `1–2 km`, `2–5 km`, `> 5 km`) and area labels in `discover_compatible_intents`, isolate `location_proposals.exact_point` to the two matched participants, and restrict `temporary_location_shares` to explicit opt-in (`<= 60 min` hard ceiling with `15–30 min` UI presets, instantly revocable).

## Alternatives
- **Showing exact pins or exact `0.42 km` distances on discovery maps:** Enables trivial 3-point trilateration of users' locations.

## Consequences
- Prevents coordinate scraping and exact distance trilateration while keeping neighborhood discovery usable.

## Risks
- Sparse areas with 1 active user still reveal approximate neighborhood presence; mitigated by instructing users to select public transit/commercial hubs rather than residential streets.
