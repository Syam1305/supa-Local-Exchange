# Location Privacy Architecture — LocalExchange

**Document Version:** 1.0 (Stage 0 Baseline)

---

## 1. Threat Context

In a cash/UPI matching application, location exposure poses **physical safety risks** (targeting users carrying cash, stalking, home-address inference), not merely digital privacy risks.

---

## 2. Privacy Tiers Across the Lifecycle

| Stage | Location Precision | Who Can See It | Storage & Safeguards |
|---|---|---|---|
| **Intent Creation & Discovery** | Approximate snapped grid centroid (~1 km cell) + human-readable `area_label` | Authenticated, profile-complete users via rate-limited `discover_compatible_intents` RPC | Home addresses prohibited; exact GPS **never** stored in `liquidity_intents.approx_location` |
| **Discovery Output** | Distance bands (`< 1 km`, `1–2 km`, `2–5 km`, `> 5 km`) + snapped grid point | Authenticated, non-blocked discovering users | No exact meter distance (prevents trilateration); no raw `SELECT` on `liquidity_intents` |
| **Meeting Point Proposal** | Exact public venue coordinate (`exact_point` + `google_place_id`) | Only the 2 participants of that `exchange_session` | `is_public_place_attested = true`; requires mutual approval |
| **Temporary Live Share (Optional)** | Real-time foreground GPS coordinate | Only `recipient_user_id` during active confirmed session | Off by default; explicit consent; max 60 min TTL; instant revocation; coordinate nulled on expiry/revoke |

---

## 3. Why a Fixed 500m–1km Fuzzing Radius Is Not Enough

A naive implementation that adds random noise within 500m–1km to a user's real coordinate fails under three well-known attacks:
1. **Repeated Query Averaging (Centroid Attack):** If noise is re-sampled on each query or intent edit, an attacker querying repeatedly averages the noisy points to recover the true coordinate.
   - **Mitigation:** Snap coordinates server-side to a **deterministic static spatial grid** (e.g., ~1 km geohash/grid cell centroid) + deterministic per-intent jitter bounded inside the cell rather than re-randomizing per query.
2. **Trilateration via Exact Distances or Radius Probing:** If an API returns exact distances (e.g., `1,342 m`) or lets an attacker slide a narrow 500m query circle around a neighborhood, three overlapping boundary hits pinpoint the stored coordinate.
   - **Mitigation:** Return **coarse distance bands** (`< 1 km`, `1–2 km`, `2–5 km`, etc.) instead of exact meters; enforce rate limits on `discover_compatible_intents` (max 60 queries/hour, max 30 results/query); quantize search origin to the same grid cell.
3. **Sparse Area Inference (Rural / Late-Night k-Anonymity Failure):** In a low-density area with only 1 user within 5 km, a 1 km grid cell still isolates that individual.
   - **Mitigation:** Warn users when creating intents in sparse zones, expand displayed area labels to neighborhood/locality level (`area_label`), and suppress exact distance sub-bands when active intent density in a cell is low (minimum cluster threshold warning / coarse `Nearby (< 5 km)` band).

---

## 4. Background Tracking & Retention Rules

- **No Unconsented Background Tracking:** LocalExchange does **not** collect continuous background GPS location. GPS is read on-demand in foreground during intent area selection and only during an active, explicitly consented `temporary_location_shares` session (terminated immediately on revocation, expiry, cancellation, or completion).
- **Retention & Deletion:**
  - `temporary_location_shares.current_point` is set to `NULL` immediately upon revocation/expiry, and purged within 24 hours.
  - `liquidity_intents.approx_location` is retained only while active and generalized/purged 180 days after terminal state (unless subject to an open dispute/legal hold).
