# ADR-006: Three-Tier Identity Model (`auth.users.id`, `platform_users.id`, `LEX-ID`)

**Status:** Proposed (Confirmed Stack Baseline — Pending Stage 0.1 Audit)  
**Date:** 2026-11-26

## Context
Exposing Supabase Auth UIDs or raw database primary keys publicly couples application data to authentication internals, while exposing phone numbers breaks user privacy.

## Decision
Enforce three distinct identifiers:
1. `auth.users.id` (Supabase Auth UID — authentication only).
2. `platform_users.id` (Internal PostgreSQL UUID — all application foreign keys).
3. `platform_users.public_id` (Immutable, cryptographically random `LEX-XXXXXX` — public human-shareable ID, never an auth credential).

## Alternatives
- **Using `auth.uid()` directly as public ID or sole FK:** Leaks auth UIDs or breaks clean separation if auth provider/phone re-linking ever changes.

## Consequences
- Clean decoupling between Supabase Auth and domain tables; phone numbers are never duplicated into `platform_users` or `user_profiles`.

## Risks
- Slight join overhead mapping `auth.uid()` → `platform_users.id`; mitigated by a fast indexed `current_platform_user_id()` helper function.
