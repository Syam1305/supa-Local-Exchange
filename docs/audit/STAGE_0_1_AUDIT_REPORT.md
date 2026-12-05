# Stage 0.1 Architecture Audit Report — LocalExchange

**Audit Date:** 2026-11-26  
**Scope:** Independent inspection of all 41 Stage 0 documentation files in `C:\Users\nsyam\OneDrive\Desktop\supa Localexchange`  
**Audit Boundary:** Documentation, security, database, regulatory, and cost audit only. Zero application code, migrations, or cloud resources created.

---

## 1. Executive Summary

An independent line-by-line inspection and automated cross-file audit of the 41 Stage 0 documents uncovered **12 concrete issues** (**5 CRITICAL**, **5 HIGH**, **2 MEDIUM**), including:
- An **authoritative table-count & naming contradiction** between the 23-table schema (`DATABASE_DESIGN.md`, `RLS_POLICIES.md`) and ADRs (`ADR-003`, `ADR-009` referencing 26 tables, plus mismatched column/RPC names in `ADR-006`, `ADR-009`, `ADR-011`, `ADR-012`, `ADR-013`).
- **Missing `idempotency_keys` table** causing replay-vulnerability on `create_liquidity_intent`, `cancel_allocation`, `confirm_exchange_completion`, and `decline`/`withdraw` paths.
- **Missing `appeals` table** forcing suspension and report appeals into `disputes.appeal_notes` (which does not exist when no dispute record exists).
- **`SECURITY DEFINER` `search_path` hardening gap** (`pg_catalog` omitted and `pg_temp` permitted in `SECURITY_ARCHITECTURE.md` / `RLS_POLICIES.md`).
- **Row-level vs. column-level RLS exposure** on `user_profiles` and `liquidity_intents`, plus `request-account-deletion` missing checks for `reserved`/`meeting_proposed`/`meeting_confirmed` allocations.
- **State-machine omissions** (`meeting_proposed --> cancelled_by_upi_provider`, `meeting_confirmed` post-meetup expiry, and `cancelled_by_system` for pre-confirmation suspension).
- **Third-party pricing & Flutter dependency errors** (`flutter_secure_storage: ^10.2.0` vs verified `^9.2.4`; Google Places API New `displayName` Pro SKU escalation; LiveKit Ship missing region pinning).

All **12 technical/documentation issues** have been resolved directly in the Stage 0 files (reconciling the schema to an authoritative **25-table** model), leaving only **external pre-launch operational/legal gates** (`LEGAL REVIEW REQUIRED` items `REG-01`–`REG-06`, LiveKit Stage 8 validation, DLT registration, and Google Cloud billing console verification) open.

---

## 2. Audit Metrics

| Metric | Count / Result |
|---|---|
| Stage 0 documents inspected | **41** (all 41 files read & verified) |
| Stage 0 documents corrected directly | **26** |
| New Stage 0.1 audit deliverables created | **8** (`docs/audit/*`) |
| Total issues identified | **12** (5 CRITICAL, 5 HIGH, 2 MEDIUM) |
| Technical/documentation issues resolved | **12 / 12** |
| Pre-launch legal/operational gates remaining | **6** (`REG-01`–`REG-06` + LiveKit/DLT/Maps console gates) |
| Confirmed stack changes | **0** (all confirmed stack choices retained; LiveKit remains Proposed pending Stage 8) |
| Git repository status | **Not initialized** (`fatal: not a git repository`; left untouched) |

---

## 3. Answers to the 10 Required Audit Questions

1. **Are all architectural decisions consistent?** Previously **No** (ISS-001, ISS-003: ADRs drifted from schema/API names, table count, chat length, and live-share TTL). **Now Yes** after correcting ADRs 003, 006, 009, 011, 012, 013.
2. **Do database entities support every documented user workflow?** Previously **No** (ISS-002 missing `idempotency_keys`; ISS-008 missing `appeals`; ISS-009 missing `location_proposals.proposed_meet_at`). **Now Yes** across the **25-table** schema.
3. **Do API operations match the database model?** Previously **No** (`create_call_token` vs `create-call-token`, `admin_moderate_action` vs `admin-moderation-action`, `request_account_deletion` incomplete allocation check). **Now Yes**.
4. **Are authorization rules consistent with the API specification?** Previously **Partially** (ISS-004 `search_path`, ISS-006 `user_profiles` / `liquidity_intents` direct table `SELECT`). **Now Yes**.
5. **Are privacy promises technically enforceable?** **Yes**, with explicit caveats documented in [LOCATION_PRIVACY.md](../security/LOCATION_PRIVACY.md): PostgREST scraping blocked via owner-only `liquidity_intents` `SELECT`, coarse distance bands prevent exact trilateration, and sparse-area k-anonymity limits are explicitly acknowledged rather than overstated.
6. **Are all lifecycle states defined?** Previously **Partially** (ISS-007 dead `accepted_by_target` state, missing `cancelled_by_upi_provider` from `meeting_proposed`, missing `cancelled_by_system`, missing `meeting_confirmed` expiry). **Now Yes**.
7. **Are partial allocations handled safely?** **Yes** — `BIGINT` paise, `CHECK (reserved + completed <= requested)`, `ORDER BY id ASC FOR UPDATE`, and `idempotency_keys` table protect all concurrent transitions.
8. **Are third-party integrations justified?** **Yes**, with corrected Places API (New) SKU notes (`displayName` → Pro tier), MSG91 + DLT Send SMS Hook rationale, and LiveKit Ship vs. Scale region-pinning caveat.
9. **Are regulatory statements supported by reliable evidence?** **Yes**, verified against India Code, RBI, Income Tax India, NPCI, FIU-IND, MeitY, and TRAI sources (`2026-11-26`); IT Rules 2021 (Rule 3 / Rule 3A GAC) added; all unresolved interpretations remain `LEGAL REVIEW REQUIRED`.
10. **Can the proposed MVP realistically be built using the selected stack?** **Yes** — subject to Stage 8 LiveKit latency/incoming-call validation, TRAI DLT onboarding, and pre-launch Indian counsel sign-off.

---

## 4. Readiness Classification

- **Classification:** **`CONDITIONALLY READY`** (for Stage 1 Flutter Foundation & Stage 2 Supabase Foundation)
- **Rationale:** Zero unresolved CRITICAL architecture, database, concurrency, or security documentation blockers remain. Stage 1 and Stage 2 may proceed once approved, **subject to three explicit restrictions**:
  1. **LiveKit Validation Restriction (Stage 8 Gate):** Do not commit to LiveKit Cloud Ship vs. self-hosted `ap-south-1` until latency, region-pinning/DPDP compliance, and mobile background call UX are validated in Stage 8.
  2. **DLT Onboarding Restriction (Stage 3 Production Gate):** Use Supabase test phone numbers in Stage 3 dev/QA; production Phone OTP cannot launch without completed TRAI DLT registration + Send SMS Hook provider.
  3. **Public Launch Legal Gate (Stage 11 Gate):** Public release is strictly gated on written sign-off from qualified Indian regulatory counsel for `REG-01` through `REG-06`.
