# India Regulatory & Legal Research — LocalExchange

**Research Date:** 2026-11-26  
**Disclaimer:** *This document summarizes statutory and regulatory provisions for engineering and product planning only. It is **not** a legal opinion and cannot substitute for formal review by qualified Indian payments, tax, and privacy counsel.*

---

## 1. Mandatory Research Guardrails

- LocalExchange **does not** assume legal exemption merely because it is non-custodial.
- LocalExchange **does not** assume any arbitrary transaction cap (e.g., ₹50,000/intent or ₹1,00,000/day) guarantees legal compliance.
- LocalExchange **does not** confuse a user's independent offline exchange with a transaction processed by LocalExchange.
- LocalExchange **does not** assume user consent alone satisfies all data protection obligations.
- All open legal questions are explicitly marked **`LEGAL REVIEW REQUIRED`** as pre-launch gates.

---

## 2. Statute-by-Statute Analysis

### 2.1 Payment and Settlement Systems Act, 2007 (PSS Act) — Section 4
- **Provision & Source:** **Section 4(1), Payment and Settlement Systems Act, 2007** (India Code / RBI) prohibits any person other than the RBI from commencing or operating a "payment system" without RBI authorization. Section 2(1)(i) defines a payment system as a system enabling payment between a payer and a beneficiary involving clearing, payment, or settlement service.
- **Product Boundary Assessment:** LocalExchange does not clear, route, settle, hold, or initiate payments, nor does it operate a wallet or UPI collect flow. Users independently execute cash handoffs and bank/UPI transfers outside the app.
- **Remaining Uncertainty (`LEGAL REVIEW REQUIRED`):** Could RBI interpret structured P2P matching of cash-for-UPI counterparties—especially with coordination steppers or dispute moderation—as facilitating or operating an unauthorized payment/money-transfer arrangement, or unauthorized "cash-out / cash-in" agency outside banking/BC frameworks? **Must obtain formal RBI/PSS Act legal opinion prior to public launch.**

### 2.2 Income-tax Act, 1961 — Section 269ST & Section 271DA
- **Provision & Source:** **Section 269ST, Income-tax Act, 1961** (inserted by Finance Act, 2017; Income Tax India / India Code) prohibits any person from receiving an amount of **₹2,00,000 (₹2 lakh) or more** otherwise than by prescribed electronic modes or account-payee cheque/draft: (a) in aggregate from a person in a day, (b) in respect of a single transaction, or (c) in respect of transactions relating to one event or occasion from a person. **Section 271DA** imposes a penalty equal to **100% of the amount received** in cash in contravention (subject to reasonable cause under Section 273B).
- **Product Implication:** Even though LocalExchange is not the recipient of cash, a user receiving ₹2,00,000 or more in physical cash from a counterparty (or across multiple split allocations from/with the same person in one day or event) risks violating Section 269ST. Furthermore, platform limits alone do **not** make a user compliant if they split transactions or combine off-platform cash receipts.
- **Remaining Uncertainty (`LEGAL REVIEW REQUIRED`):** Counsel must confirm whether LocalExchange should enforce hard platform per-intent / rolling-day caps well below ₹2,00,000 (and pair-wise daily limits), what tax-awareness disclosures are required, and whether any intermediary abetment risk exists.

### 2.3 NPCI UPI P2P Transaction Limits & Bank Variations
- **Provision & Source:** **NPCI UPI Guidelines** (NPCI circulars / member bank policies):
  - Standard NPCI Person-to-Person (P2P) ceiling is **₹1,00,000 per transaction / per day**, with velocity limits (up to **20 successful P2P transactions per day**, rolling 30-day limits).
  - **New User / Device Change Cooling Period:** ₹5,000 for the first 24 hours on Android; ₹5,000 per 24 hours for the first 3 days on iOS.
  - **Bank-Specific Discretion:** NPCI explicitly grants member banks discretion to impose lower internal limits (e.g., ₹25,000 or ₹50,000/day, or lower limits on BSBD/Jan Dhan/salary accounts). Higher P2M limits (up to ₹5,00,000) apply only to designated merchant categories, **not P2P**.
- **Product Implication:** LocalExchange must never promise that any user can send up to ₹1,00,000 via UPI, as the sender's issuing bank or new-device cooling window may block the transfer mid-meetup. UX must warn users to verify their own bank's available UPI limit before requesting a match.
- **Remaining Uncertainty (`LEGAL REVIEW REQUIRED`):** Does facilitating repeated P2P UPI transfers between strangers trigger bank fraud/mule-account freezes or NPCI compliance objections?

### 2.4 Prevention of Money Laundering Act, 2002 (PMLA) & FIU-IND
- **Provision & Source:** **PMLA, 2002** & **FIU-IND** frameworks designate banking companies, financial institutions, payment system operators, and (via March 2023 MoF notification S.O. 1072(E)) Virtual Digital Asset Service Providers as **Reporting Entities (REs)** required to register with FIU-IND, appoint a Principal Officer, perform CDD/KYC, and file STRs/CTRs.
- **Product Assessment:** LocalExchange deals strictly in INR cash/UPI discovery without custodying funds or dealing in VDAs. However, informal cash-to-bank conversion carries inherent **money-laundering / mule-account / scam-layering** abuse risks.
- **Remaining Uncertainty (`LEGAL REVIEW REQUIRED`):** Confirm with Indian AML counsel whether LocalExchange could fall under PMLA "intermediary" / payment-system interpretations, whether anti-structuring / velocity monitoring is legally advisable or creates "knowledge" liability, and whether voluntary KYC/PAN thresholds are required before scaling.

### 2.5 Digital Personal Data Protection Act, 2023 (DPDP Act) & DPDP Rules, 2025
- **Provision & Source:** **DPDP Act, 2023** (MeitY; Presidential assent August 11, 2023) and **DPDP Rules, 2025** (notified by MeitY in November 2025, G.S.R. 846(E)) follow a staggered 18-month commencement schedule:
  - **Phase 1 (Nov 2025):** DPBI establishment & preliminary rules.
  - **Phase 2 (Nov 2026):** Consent Manager provisions (Section 6(9), Rule 4).
  - **Phase 3 (Effective May 14, 2027):** Core Data Fiduciary obligations, itemized notice & consent, Data Principal rights (access, correction, erasure), reasonable security safeguards, **72-hour breach reporting**, and penalties.
- **Product Implication:** LocalExchange collects personal data (phone numbers in `auth.users`, approximate/temporary locations, device tokens, profile names). Even prior to full Phase 3 penalty enforcement in May 2027, architecture must already support: purpose-limited collection, clear itemized privacy notice, explicit consent records (`terms_accepted_at`, `privacy_accepted_at`, live-location opt-in), erasure/anonymization (`request-account-deletion`), and cross-border data transfer checks (note: Supabase allows selecting Mumbai `ap-south-1` on Pro, whereas **LiveKit Cloud region pinning requires the $500/mo Scale plan** unless self-hosted in India).
- **Remaining Uncertainty (`LEGAL REVIEW REQUIRED`):** Review DPDP Rules cross-border transfer restrictions, whether WebRTC audio relay routing outside India on LiveKit Build/Ship triggers localization friction, statutory retention conflicts (e.g., retaining `audit_logs` / `disputes` vs. erasure requests), and 72-hour breach reporting playbooks.

### 2.6 TRAI TCCCPR 2018 & DLT Compliance for SMS OTP
- **Provision & Source:** **TRAI Telecom Commercial Communications Customer Preference Regulations (TCCCPR), 2018**.
- **Requirement:** Sending transactional/OTP SMS to Indian `+91` numbers requires: (1) Principal Entity (PE) registration on an operator DLT portal (Jio TrueConnect, Airtel, Vi, SmartPing), (2) Telemarketer PE-TM binding, (3) 6-character Header (Sender ID), and (4) pre-approved OTP Content Templates. Non-DLT SMS traffic is blocked at the telecom network level.
- **Product Implication:** Production Phone OTP cannot work using raw default international templates without Indian DLT registration and an Indian-entity KYC onboarding (PAN/GST/COI).

### 2.7 Other Legal Risks (`LEGAL REVIEW REQUIRED`)
- **RBI Currency & Cash Handling / Informal Banking Risk:** Facilitating peer-to-peer cash conversion at scale may draw scrutiny regarding unlicensed money changing, hawala/layering misuse, or consumer-protection liability if offline robbery/fraud occurs.
- **IT Act, 2000 & IT (Intermediary Guidelines and Digital Media Ethics Code) Rules, 2021:** Under Rule 3(1) & Rule 3(2) (administered by MeitY), intermediaries must publish due-diligence terms/privacy policies, appoint a Grievance Officer whose contact details appear in-app, **acknowledge user complaints within 24 hours**, and **dispose of complaints within 15 days**. Under **Rule 3A**, dissatisfied users may appeal Grievance Officer decisions to the **Grievance Appellate Committee (GAC)** (`gac.gov.in`) within **30 calendar days**. Platform Terms of Service, Grievance Officer designation, and law-enforcement cooperation workflows require Indian IT-law counsel review.

---

## 3. Regulatory Risk Register

| ID | Risk Area | Severity | Current Status | Pre-Launch Gate (`LEGAL REVIEW REQUIRED`) |
|---|---|---|---|---|
| REG-01 | PSS Act Section 4 characterization as payment system / facilitator | Critical | Uncertain | Formal written opinion from Indian fintech/payments counsel |
| REG-02 | Income-tax Act Sec 269ST / 271DA cash receipt exposure | High | Uncertain | Define safe platform caps + multi-allocation daily pair guards with tax counsel |
| REG-03 | PMLA / FIU-IND & mule-account / scam-layering misuse | Critical | Uncertain | AML risk assessment, velocity limits, & law-enforcement escalation SOP |
| REG-04 | DPDP Act 2023 & Rules 2025 (May 2027 full enforcement) | High | In Design | Counsel review of privacy notice, cloud region (`ap-south-1`), & erasure vs audit retention |
| REG-05 | TRAI TCCCPR 2018 DLT registration | High | Mandatory Operational | Register Indian legal entity on DLT portal before Stage 3 production OTP |
| REG-06 | Physical meetup safety & platform intermediary liability | High | In Design | Terms of Service, non-custodial waivers, & IT Rules Grievance Officer setup |
