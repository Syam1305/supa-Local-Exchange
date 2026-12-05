# ADR-013: Private In-App Audio Calling via LiveKit

**Status:** Proposed — Subject to Stage 0.1 & Stage 8 Validation  
**Date:** 2026-11-26

## Context
Users coordinating a public meet-up often need quick voice confirmation ("I am near Gate 2") without revealing personal mobile numbers.

## Decision
Use **LiveKit** (audio-only WebRTC SFU) with server-minted short-lived JWTs (`create-call-token` Edge Function), participant identity set to `platform_users.public_id`, video/data publishing disabled, and a 5-minute join token TTL. Evaluate LiveKit Cloud (Build/Ship) vs. Mumbai self-hosted node before Stage 8/11 production (noting LiveKit Cloud region pinning requires Scale $500/mo or self-hosting).

## Alternatives
- **Raw peer-to-peer WebRTC signaling over Supabase Realtime:** Exposes users' public IP addresses to counterparties and suffers higher NAT traversal failure rates on Indian mobile carriers without managed TURN servers.
- **PSTN masked calling (Twilio/Exotel):** Higher per-minute telephony cost in India and carrier masking complexity.

## Consequences
- Preserves phone number and IP privacy via SFU relay; clean room termination on user block.

## Risks
- LiveKit Cloud Build caps at 5,000 participant-minutes/month; Ship tier adds $50/mo fixed cost at 1,000 MAU. Background incoming-call UX on Android/iOS requires careful CallKit/notification testing in Stage 8.
