# MVP Acceptance Criteria — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)

---

## MVP Launch Readiness Criteria

The LocalExchange MVP is **not** eligible for public release until every criterion below is verified:

1. **Non-Custodial Boundary:** Zero wallet balances, escrow accounts, UPI payment initiation, or bank-balance verification claims exist anywhere in the codebase or UI.
2. **Monetary & Concurrency Safety:**
   - 100% of currency fields use `BIGINT` paise (DB) / `int` paise (Dart).
   - 9/9 partial-allocation & concurrency tests pass in CI against PostgreSQL.
3. **Authorization & Privacy:**
   - All 25 tables have RLS enabled and pass automated `pgTAP` cross-user isolation tests.
   - Zero `service_role` or third-party secrets exist in the Flutter binary or repo.
   - Discovery responses contain zero exact user coordinates (`approx_location` is grid-snapped; distance returned as coarse bands).
   - Phone numbers are absent from `user_profiles`, `conversations`, `messages`, `call_participants`, and `notification_events` payloads.
4. **Communication & Calling:**
   - Only active, non-blocked allocation participants can exchange chat messages or obtain 5-minute audio-only LiveKit tokens.
5. **Trust, Safety & DPDP Readiness:**
   - Reports never trigger automatic reputation deductions.
   - Users can block counterparties instantaneously and request DPDP account deletion/anonymization.
6. **External & Legal Pre-Launch Gates:**
   - TRAI DLT PE/Header/Template registration approved for Indian SMS OTP.
   - Google Cloud Console hard quotas & billing alerts active on Maps/Places keys.
   - Formal written sign-off from qualified Indian regulatory/payments/privacy counsel on all `LEGAL REVIEW REQUIRED` items in [REGULATORY_RESEARCH.md](../research/REGULATORY_RESEARCH.md).
