# Third-Party Services Evaluation — LocalExchange

**Research Date:** 2026-11-26  
All pricing and quota limits below were verified against official vendor documentation and pricing pages on `2026-11-26`. Pricing is subject to vendor changes and must be re-verified before production provisioning.

---

## 1. Supabase (`supabase.com/pricing`, `supabase.com/docs`)

### Plan & Limits Comparison
| Metric | Free Plan ($0/mo) | Pro Plan ($25/mo base) | Notes / Impact on LocalExchange |
|---|---|---|---|
| **Active Projects** | 2 projects (pauses after **7 days** inactivity) | Unlimited (pay per compute; includes **$10 compute credit** covering 1 Micro instance) | Free is suitable only for dev/staging; production **must** use Pro to avoid auto-pausing |
| **Auth MAUs** | 50,000 MAUs | 100,000 MAUs ($0.00325/additional MAU) | Covers Phone OTP user records; **does not include SMS gateway fees** |
| **Database Disk** | 500 MB (Nano shared CPU) | 8 GB ($0.125/GB overage) | Adequate for 25 tables + PostGIS at 100–10k MAU |
| **Egress** | 5 GB DB + 5 GB cached | 250 GB uncached + 250 GB cached ($0.09/GB uncached, $0.03/GB cached) | Discovery & chat JSON payloads are lightweight |
| **Realtime** | 200 peak concurrent connections, 2M messages/mo | 500 peak concurrent connections ($10 per 1,000), 5M messages/mo ($2.50/1M) | Scope Realtime subscriptions strictly to active screens |
| **Edge Functions** | 500,000 invocations/mo | 2,000,000 invocations/mo ($2/1M) | Used for SMS hook, LiveKit tokens, FCM push, cron sweeps |
| **Backups & PITR** | No automated backups | Daily backups (7 days); **PITR is NOT included** (starts at **$100/mo** add-on) | Production financial-coordination audit integrity strongly favors PITR once live |
| **Connections (Supavisor)** | Nano: 60 direct / 200 pooler | Micro: 60 direct / 200 pooler; Small ($15/mo extra net): 90 direct / 400 pooler | Use Supavisor transaction pooling; upgrade compute before concurrency bottleneck |

### Phone OTP / India SMS Provider Dependency
Supabase does **not** send SMS itself and does **not** natively configure regional Indian gateways like MSG91 in dashboard forms. LocalExchange uses Supabase Auth's **Send SMS Hook** (Edge Function) calling a DLT-registered Indian SMS provider:
- **MSG91 (India-centric):** ~₹0.16–₹0.25 + 18% GST per SMS depending on volume slab; requires Indian DLT PE/Header/Template mapping (one-time operator DLT fee ~₹5,900 incl. GST).
- **Twilio (Global fallback):** ~$0.0832/SMS (~₹6.50–₹7.00+) to India, still requires DLT registration — ~30x more expensive than MSG91 for Indian traffic.

---

## 2. Google Maps Platform (`mapsplatform.google.com/pricing`)

Google replaced the legacy universal $200 monthly credit with **per-SKU monthly free usage tiers** (non-pooling across SKUs; requires a Google Cloud billing account).

| SKU | Free Monthly Allowance | Paid Rate Beyond Free Cap | LocalExchange Usage |
|---|---|---|---|
| **Maps SDK for Android & iOS** | **Unlimited** free native mobile dynamic map loads | $0 | Discovery approximate area circles & meeting-point view |
| **Places API (Autocomplete / Details)** | Global: 10k Essentials / 5k Pro per mo; **India-billed:** 70k Essentials / 35k Pro per mo | Autocomplete ~$2.83/1,000+ (global ref); Place Details billed at highest field SKU (`location`/`formattedAddress` = Essentials; `displayName`/`types` = Pro) | **Only** invoked when user searches for a public meeting venue |
| **Geocoding API** | Global: 10,000/mo; India-billed: 70,000/mo | ~$5.00/1,000+ (global ref) | Minimized/optional (Places returns coordinates directly) |
| **Routes API** | Global: 10,000/mo; India-billed: 70,000/mo | Per-request / matrix element | **Deferred** (use external Google Maps app deep-link for navigation) |

---

## 3. LiveKit (`livekit.io/pricing` — Proposed)

| Plan / Metric | Details (Researched Nov 2026) |
|---|---|
| **Build (Free — $0/mo)** | ~5,000 WebRTC participant minutes/mo, ~50 GB transfer; **hard cap** (calls fail once exhausted). Dev/early pilot only. |
| **Ship ($50/mo base)** | Production tier (includes 5,000 AI agent mins + overage billing; **region pinning is NOT included in Ship**). |
| **Scale ($500/mo base)** | Compliance features (SOC 2/HIPAA), **region pinning**, higher concurrency limits. |
| **Metered WebRTC Media** | Connection compute starts around **$0.0005/min** (10s min per session); **Upstream bandwidth is free**; **Downstream bandwidth** starts around **$0.12/GB** (rounded to 0.01 GB). *(AI Agent minute fees do not apply since LocalExchange uses human-to-human audio only.)* |
| **Self-Hosting Option** | LiveKit Server is open source; can be self-hosted on cloud VMs + TURN if cloud tier minimums become uneconomic, at the cost of DevOps maintenance. |

---

## 4. Firebase Cloud Messaging (`firebase.google.com/pricing`)

- **FCM Push Delivery:** **100% Free** (unlimited messages, no per-notification fee) on both Firebase **Spark** and **Blaze** plans.
- **Distinction:** Only other Firebase services (Firestore, Cloud Functions, Storage, Phone Auth via Firebase) incur charges. LocalExchange uses **only FCM** for push transport, keeping Firebase direct cost at **$0/month**.
