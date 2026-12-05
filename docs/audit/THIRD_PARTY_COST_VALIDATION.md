# Third-Party Cost & SDK Validation Report — LocalExchange

**Validation Date:** 2026-11-26  
**Sources Audited:** [THIRD_PARTY_SERVICES.md](../research/THIRD_PARTY_SERVICES.md), [COST_ESTIMATES.md](../research/COST_ESTIMATES.md), [FLUTTER_ARCHITECTURE.md](../architecture/FLUTTER_ARCHITECTURE.md), [INTEGRATION_ARCHITECTURE.md](../architecture/INTEGRATION_ARCHITECTURE.md)

---

## 1. Vendor Pricing & Quota Verification Summary

| Service | Official Source (Checked 2026-11-26) | Stage 0 Accuracy | Stage 0.1 Correction Applied |
|---|---|---|---|
| **Supabase** | `supabase.com/pricing`, `supabase.com/docs` | **Accurate** ($0 Free pauses 7d; $25 Pro w/ $10 compute credit, 100k MAU, 250GB+250GB egress, 5M Realtime msgs, 500 peak connections, 2M Edge invocations; PITR starts at $100/mo; Supavisor ~200 pooler on Nano/Micro, 400 on Small) | Updated table reference 23 → 25 tables. |
| **SMS OTP (India)** | `msg91.com`, `twilio.com`, TRAI TCCCPR 2018 | **Accurate** (MSG91 ~₹0.16–₹0.25 + 18% GST + ~₹5,900 one-time DLT vs Twilio ~$0.0832/SMS; Send SMS Hook required) | No math changes; verified 2,500 SMS × ₹0.25 + 18% GST = ₹737.50. |
| **Google Maps Platform** | `developers.google.com/maps/billing-and-pricing/pricing`, Places New field docs | **Partially Incomplete** (stated generic ~10k free & assumed `displayName`/`types` were minimal Basic fields) | Clarified **Global** (10k Essentials / 5k Pro) vs **India-billed** (70k Essentials / 35k Pro) monthly free caps, and corrected that `displayName`/`types` trigger **Pro** SKU billing in Place Details (New). |
| **LiveKit** | `livekit.io/pricing` | **Partially Incomplete** (omitted region-pinning tier restriction) | Clarified Build ($0, 5k participant-min hard cap), Ship ($50/mo, includes 5k agent mins, **NO region pinning**), Scale ($500/mo required for **region pinning**), and $0.0005/min + $0.12/GB downstream metering. |
| **Firebase Cloud Messaging** | `firebase.google.com/pricing` | **Accurate** ($0 unlimited FCM delivery on Spark & Blaze) | Confirmed no changes needed. |
| **Flutter / pub.dev** | `pub.dev`, `docs.flutter.dev/release/release-notes` | **1 Version Mismatch** (`flutter_secure_storage ^10.2.0` unverified; `firebase_core ^5.1.0` older patch) | Corrected `flutter_secure_storage` to `^9.2.4` and `firebase_core` to `^5.2.0`, with explicit SDK floor notes (`minSdk >= 24`, Flutter `>= 3.44.0` for `flutter_local_notifications ^23.0.3`, `>= 3.29.0` for `geolocator ^14.1.2`). |

---

## 2. Unverified Cost Items (Explicitly Flagged)
1. Exact India INR paid overage slabs on Google Maps Places/Geocoding once above 70k/35k monthly free caps (verify in Google Cloud Billing Console during Stage 9/11).
2. LiveKit Ship plan exact bundled WebRTC human connection minutes vs. pure metered `$0.0005/min` billing, and whether DPDP requires Scale ($500/mo) or self-hosted `ap-south-1` LiveKit.
3. Legal counsel retainer and TRAI DLT entity incorporation fees.
