# ADR-005: Phone OTP Authentication & India DLT SMS Hook

**Status:** Proposed — Requires TRAI DLT Registration & Provider Validation  
**Date:** 2026-11-26

## Context
MVP requires simple, phone-anchored authentication for Indian mobile users without collecting formal KYC documents or exposing personal phone numbers.

## Decision
Use **Supabase Phone OTP** as the sole authentication method for MVP. Route production Indian SMS delivery via Supabase Auth's **Send SMS Hook** Edge Function connected to a TRAI DLT-compliant Indian SMS gateway (e.g., MSG91) rather than relying on high-cost international routes.

## Alternatives
- **Default Twilio International Route:** Bypasses local DLT setup initially, but costs ~₹7.00–₹7.30/SMS (~25–40× higher than domestic DLT routes) and uses generic numeric headers.
- **Email/Password or Social OAuth:** Increases fake multi-account spam and friction for cash/UPI users in India.

## Consequences
- Phone numbers remain confined to `auth.users.phone`.
- Requires completing TRAI DLT Principal Entity, Header, and OTP Content Template registration (~₹5,900 one-time) before public India launch.

## Risks
- SMS pumping / OTP bombing attacks causing unexpected bills; mitigated via OTP cooldowns, per-IP/phone rate limits, and CAPTCHA/Play Integrity in Stage 3/11.
