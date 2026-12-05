# Monthly Cost Estimates (100 / 1,000 / 10,000 MAU) — LocalExchange

**Research Date:** 2026-11-26  
**Warning:** *These figures are planning estimates based on public pricing verified on `2026-11-26` and explicit behavioral assumptions. They are **not** guaranteed bills. Exchange rate assumption: 1 USD ≈ ₹84–₹86 (unverified variable).*

---

## 1. Explicit Usage Assumptions

| Driver | 100 MAU (Closed Pilot) | 1,000 MAU (Early City Launch) | 10,000 MAU (Multi-Neighborhood) |
|---|---|---|---|
| **OTP Logins / Month** | 2 OTPs/user = 200 SMS | 2.5 OTPs/user = 2,500 SMS | 3 OTPs/user = 30,000 SMS |
| **Active Intents / Month** | 150 intents | 2,000 intents | 25,000 intents |
| **Confirmed Allocations / Month** | 80 allocations | 1,200 allocations | 15,000 allocations |
| **Peak Concurrent Realtime Users** | < 20 | ~60–150 | ~400–800 (approaches/exceeds 500 Pro base) |
| **Places API Calls (Venue Search)** | 400 requests | 6,000 requests | 60,000 requests (exceeds 10k free SKU cap) |
| **LiveKit Audio Calls** | 40 calls × 3 min × 2 participants = 240 participant-mins | 600 calls × 3 min × 2 participants = 3,600 participant-mins | 7,500 calls × 3 min × 2 participants = 45,000 participant-mins |
| **Audio Downstream Bandwidth** | ~32 kbps Opus ≈ ~0.24 MB/min/leg (~0.06 GB) | ~0.86 GB | ~10.8 GB |

---

## 2. Cost Breakdown by Component & Scale

### A. Fixed & Platform Base Costs
| Service | 100 MAU (Dev/Pilot) | 1,000 MAU (Prod MVP) | 10,000 MAU (Growth Prod) | Category |
|---|---|---|---|---|
| **Supabase Base** | $0 (Free, pauses if idle) or $25 (Pro recommended) | **$25/mo** (Pro + Micro compute) | **$25/mo** + Small/Medium Compute (**+$15–$50/mo** net) + optional **PITR ($100/mo)** | Fixed |
| **LiveKit Cloud Plan** | $0 (Build hard-cap, ≤ 5k mins) | $0 (Build if < 5k mins) or **$50/mo** (Ship recommended for SLA/no hard cap) | **$50/mo** (Ship) | Fixed |
| **Firebase Cloud Messaging** | $0 | $0 | $0 | Free Core |
| **Google Maps Native SDK** | $0 (unlimited mobile map loads) | $0 | $0 | Free Allowance |
| **Apple / Google Play Store Accounts** | $99/yr Apple + $25 one-time Play (~$10/mo amortized) | ~$10/mo amortized | ~$10/mo amortized | Fixed (External) |

### B. Usage-Based & Provider-Dependent Costs
| Cost Item | 100 MAU | 1,000 MAU | 10,000 MAU | Notes |
|---|---|---|---|---|
| **India DLT SMS (MSG91)** | ~₹50–₹60 (~$0.70) | ~₹625–₹750 (~$8–$9) | ~₹5,400–₹7,000 (~$65–$85) | Provider-dependent (~₹0.18–₹0.25 + 18% GST/SMS). Excludes one-time ~₹5,900 DLT fee. |
| **Google Places API Overages** | $0 (within free caps) | $0 (within free caps) | **Global billing:** ~$140–$220+ est. (exceeds 10k Essentials / 5k Pro caps); **India-billed:** ~$0–$50 est. (within 70k Essentials cap; Pro fields like `displayName` capped at 35k free) | Places Autocomplete + Details SKU tier depends on field mask (`displayName`/`types` triggers Pro SKU). |
| **Supabase Overages (Realtime/Egress/Edge)** | $0 | $0 | ~$10–$30 est. | Realtime concurrent >500 adds $10 per 1,000 peak connections; Edge >2M adds $2/1M. |
| **LiveKit Usage Overages** | $0 | ~$0–$5 (if on Ship) | ~$24–$35 est. | ~45k mins @ $0.0005/min (~$22.50) + ~11 GB downstream @ $0.12/GB (~$1.30), subject to Ship included allotments. |

---

## 3. Summary Monthly Range (Excluding Legal/Compliance Retainers)

| Scale | Minimum Barebones (No PITR / Free Tiers Where Possible) | Recommended Production-Safe Posture |
|---|---|---|
| **100 MAU (Pilot)** | **~$1–$15 / month** (plus one-time store & DLT registration) | **~$26–$35 / month** (Supabase Pro prevents 7-day pause) |
| **1,000 MAU (MVP Launch)** | **~$35–$45 / month** | **~$85–$185 / month** (Supabase Pro + Ship + optional $100 PITR) |
| **10,000 MAU (Growth)** | **~$250–$380 / month** | **~$390–$550 / month** (Small/Med Compute + PITR + Ship + Places overages) |

### Unknown / Unverified Cost Factors
1. Exact Google Places API India regional INR overage slabs beyond the 70k Essentials / 35k Pro free caps, and Autocomplete session-token hit ratio.
2. LiveKit Ship plan exact included WebRTC connection-minute bundle (if any beyond 5k agent mins) vs pure metered overages, and whether DPDP data-residency posture requires LiveKit Scale ($500/mo for region pinning) or self-hosted Mumbai (`ap-south-1`).
3. SMS OTP retry/failure amplification and CAPTCHA provider cost (e.g., Cloudflare Turnstile free vs enterprise).
4. Indian legal, compliance, and DLT entity incorporation costs.
