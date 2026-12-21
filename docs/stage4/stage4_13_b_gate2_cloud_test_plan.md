# LocalExchange — Stage 4.13B Gate 2: Controlled Cloud Security Test Plan & Safety Assessment

- **Date:** 2026-12-20
- **Workspace:** `C:\Projects\LocalExchange` (Git branch: `main`)
- **Target Cloud Project:** `odfnltinkpjwsafvjbon` (`APP_ENV=staging` in `env.cloud.local.json`; labeled `environment: production` in Supabase CLI project metadata — treat all Cloud writes as production-impacting)
- **PostgreSQL / Schema Baseline:** `PostgreSQL 17.12`, `30` applied migrations, `26/26` public tables RLS-enabled, `0` pending migrations
- **Cloud Writes Executed During Gate 2:** `0` (strictly read-only planning & assessment)
- **Gate 2 Verdict:** **`READY FOR OWNER APPROVAL — READ-ONLY TESTS AVAILABLE`**

---

## 1. Executive Summary

Stage 4.13A proved all `24` SQL (`BEGIN ... ROLLBACK`) security checks, `13` GoTrue TOTP `aal2` / PostgREST HTTP checks, `13/13` SQL regression suites, and `170/170` Flutter tests on isolated PostgreSQL `17.12`. Stage 4.13B Gate 1 verified a fresh Cloud backup (`1,564,378` bytes) and full isolated PostgreSQL `17.12` restore (`exit 0`, `0` errors, `16/16` row-count parity).

On live Cloud `odfnltinkpjwsafvjbon`, read-only tests covering **anonymous denial (`A`)**, **existing-account profile/intent/match/allocation visibility (`B`, `C`)**, **`F-CLD-03` helper denial (`G` read-only subset)**, and **non-moderator fail-closed catalog/capability checks (`I` read-only subset)** are safe without mutating data (requiring active Phone OTP sessions on attached devices for authenticated checks `B`/`C`/`G1`). Conversely, **Conversations/Messaging (`D`, `E`)**, **Temporary Location Shares (`F`)**, **Write Block/Unblock (`G2`)**, **Live Dispute Lifecycle (`H`)**, **Live Moderator `AAL1/AAL2` (`I2`)**, and **Moderator Reassignment/History (`J`)** currently have `0` Cloud fixtures (`disputes=0`, `dispute_assignment_history=0`, `conversations=0`, `messages=0`, `temporary_location_shares=0`, `user_blocks=0`, `mods=0`) and would require Cloud mutations—including **permanent immutable `audit_logs` and `dispute_assignment_history` (`ON DELETE RESTRICT`) rows**. Therefore, irreversible tests (`H`, `J`) should remain **`LOCAL_ONLY`** (or use a separate disposable Cloud project), while reversible/canary staging tests require explicit separate owner approval.

---

## 2. Previous-Gate Evidence Reconciled

| Artifact / Source | Scope Covered | Passed | Blocked / Missing | Note |
|---|---|---:|---:|---|
| [stage4_13_a_local_security_fixture_execution_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_13_a_local_security_fixture_execution_report.md) & [stage4_13_a_security_test_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_13_a_security_test_matrix.json) | Isolated PG `17.12` SQL + GoTrue `aal2` + PostgREST + `13/13` SQL suites + `170/170` Flutter | `24` SQL + `13` HTTP + `13` suites | `0` | Proves local behavior; does not by itself prove live Cloud runtime |
| [stage4_13_b_gate1_restore_verification_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_13_b_gate1_restore_verification_report.md) & [stage4_13_b_gate1_restore_verification_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_13_b_gate1_restore_verification_matrix.json) | Live Cloud preflight baseline, backup SHA-256 & isolated PG `17.12` restore | `16/16` counts + security invariants | `0` | Separate `stage4_13_b_gate1_cloud_readiness_report.md` / `.json` do not exist on disk; Gate 1 preflight evidence is captured in the restore deliverables |
| [stage4_11_two_user_cloud_rls_acceptance_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_11_two_user_cloud_rls_acceptance_report.md) | Live Cloud 2-user OTP (`LEX-MFD6BB`, `LEX-MEFAUF`), `RLS-01..05,08`, `F-CLD-03`, logout isolation | `13` Cloud checks | `6` blocked | `RLS-06`, `RLS-07`, `RLS-08-TLS`, `RLS-09`, `FCLD03-AUTH-04`, `MOD-AAL-LIVE-01` blocked by `0` fixtures / `0` mods |
| [stage4_10_live_cloud_security_acceptance_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_10_live_cloud_security_acceptance_report.md) | Live Cloud `anon` PostgREST probes + catalog checks | `19/19` `anon` + `10` catalog | `11` auth runtime | Auth runtime moved forward in Stage 4.11 (`13/19` unblocked) |
| [stage4_12_security_fixture_matrix.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_12_security_fixture_matrix.json) & [stage4_12_cloud_execution_safety_checklist.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_12_cloud_execution_safety_checklist.md) | Fixture gaps (`GAP-01`, `GAP-02`), synthetic identity plan, cleanup/immutability rules | Approved planning baseline | Cloud approval pending | Confirms `conversations` & `temporary_location_shares` lack client creation RPCs |

---

## 3. Cloud Prerequisite Findings (Read-Only Baseline + Current Device Check)

- **Cloud Data Counts (Gate 1 Baseline, `odfnltinkpjwsafvjbon`):**
  - `platform_users`: `4` (`role IN ('moderator','admin') = 0`), `user_profiles`: `4`
  - `liquidity_intents`: `2`, `match_requests`: `1`, `match_allocations`: `1`, `exchange_sessions`: `1`, `location_proposals`: `1`
  - `reputation_events`: `2`, `audit_logs`: `21`
  - Empty fixture tables (`0` rows each): `disputes = 0`, `dispute_assignment_history = 0`, `conversations = 0`, `conversation_participants = 0`, `messages = 0`, `temporary_location_shares = 0`, `user_blocks = 0`
- **Identity Distinction & Separation:**
  - Two existing staging test accounts (`LEX-MFD6BB`, `LEX-MEFAUF`) were verified in Stage 4.11 as distinct `role='user'` test identities (`LEX-MFD6BB` participates in the historical match/allocation fixture; `LEX-MEFAUF` is an unrelated user).
  - Because `platform_users = 4`, `2` additional accounts exist in Cloud without test-account designation in Stage 4.11; treat those `2` accounts strictly as **non-fixture protected accounts** (never read, target, block, message, or modify).
- **Current Device / Session Availability (Observed This Session):**
  - `adb devices -l`: **`0` attached emulators/devices** at present (`emulator-5554` and `emulator-5556` not connected; zero OTPs/JWTs stored on disk). Authenticated read-only Cloud checks (`B`, `C`, `G1`) are **`SAFE_READ_ONLY`** once the owner connects devices and authenticates `LEX-MFD6BB` / `LEX-MEFAUF`, and **`BLOCKED_AUTH_SESSION`** in an unattended CLI run. *(Direct `supabase.exe db query --remote --read-only` hit sandbox permission denial on `.temp\project-ref`; counts reflect the verified Gate 1 snapshot.)*

---

## 4. Test Candidate Matrix (Scenarios A–J)

| ID | Scenario & Security Property | Classification | Read-Only Cloud Possible? | Existing Data / Sessions | Safe Now / Local vs Cloud |
|---|---|---|---|---|---|
| **A** | **Anonymous access denial:** `anon` denied (`401`/`404`) across all `26` public tables and private RPCs; only `health_ping` exposed | `SAFE_READ_ONLY` | **Yes** (0 mutations) | No session or rows needed | Safe now; re-verifies Stage 4.10 `19/19` anon probes |
| **B** | **Authenticated user isolation (own data):** Authenticated user reads only own `platform_users`, `user_profiles`, `liquidity_intents`, `intent_status_history` | `SAFE_READ_ONLY` *(now `BLOCKED_AUTH_SESSION` until OTP)* | **Yes** (0 mutations) | Existing test rows (`4` profiles, `2` intents); `0` live devices connected right now | Safe read-only once `LEX-MFD6BB` & `LEX-MEFAUF` authenticate via Phone OTP |
| **C** | **Cross-user visibility restrictions:** `UserA` cannot read `UserB` profile/intents; outsider `UserB` reads `0` rows from `UserA` match, allocation, session, proposal & `audit_logs` | `SAFE_READ_ONLY` *(now `BLOCKED_AUTH_SESSION` until OTP)* | **Yes** (0 mutations) | Existing `match_requests=1`, `match_allocations=1`, `exchange_sessions=1`, `location_proposals=1`, `audit_logs=21` | Safe read-only once both test sessions are active; never query the other 2 accounts |
| **D** | **Conversation participant isolation:** Participant-only `conversations`/`messages` reads; outsider & unassigned mod denied; `read_only` lock enforced | `BLOCKED_MISSING_FIXTURE` (`LOCAL_ONLY` until `GAP-01` + approved staging window) | **No** (`conversations = 0`, no client creation RPC) | `0` rows; requires allocation + privileged SQL seed (`GAP-01`) | Do not mutate Cloud now; verified in Stage 4.13A PG 17 (`PASS`) |
| **E** | **Message authorization & anti-spoofing:** Reject outsider, spoofed `sender_user_id`, blocked pair, `read_only` conv, length bounds; enforce `client_message_id` idempotency | `BLOCKED_MISSING_FIXTURE` + `REQUIRES_SEPARATE_CLOUD_WRITE_APPROVAL` | **No** (`messages = 0`, write `INSERT` probes required) | `0` rows; depends on Scenario D seed | Keep `LOCAL_ONLY` until `GAP-01` implementation & approved staging test |
| **F** | **Temporary location-share visibility & expiry:** Scoped active-only recipient read (`expires_at > now`, `revoked_at IS NULL`), max 60m TTL, auto-revoke on dispute | `LOCAL_ONLY` + `BLOCKED_MISSING_FIXTURE` *(Deferred to v1.1)* | **No** (`temporary_location_shares = 0`, `GAP-02` lacks client RPC) | `0` rows; no client start/update RPC | Keep `LOCAL_ONLY`; feature deferred to v1.1 per Day 2 scope |
| **G** | **User-block restrictions & `F-CLD-03`:** **(G1)** RPC/schema probing (`is_blocked_pair` -> `403`, `private` -> `406`); **(G2)** live `INSERT`/`DELETE` `user_blocks` isolation & chat/match denial (`RLS-09`) | **G1:** `SAFE_READ_ONLY` *(if authed)*; **G2:** `BLOCKED_MISSING_FIXTURE` + `REQUIRES_SEPARATE_CLOUD_WRITE_APPROVAL` | **G1: Yes**; **G2: No** (`user_blocks = 0`, requires `INSERT` + `DELETE`) | **G1** needs OTP session; **G2** needs synthetic `A`/`B`/`C` test accounts + write approval | Run **G1** read-only with OTP sessions; hold **G2** for approved synthetic test window |
| **H** | **Dispute access & assignment-scoped moderator isolation:** Opener/peer vs outsider `0`, `claim_exchange_dispute`, unassigned `aal2` denied `42501`, scoped evidence read | `BLOCKED_MISSING_FIXTURE` + `BLOCKED_MODERATOR_PREREQUISITE` | **No** (`disputes = 0`, `mods = 0`) | Would write permanent `audit_logs` & `ON DELETE RESTRICT` `disputes` rows | **`LOCAL_ONLY`** on PG 17 (or disposable Cloud project) unless owner approves permanent staging audit rows |
| **I** | **AAL1 vs AAL2 moderator authorization:** **(I1)** catalog `aal2` checks + non-mod `not_moderator` fail-closed; **(I2)** live `aal1` denial (`42501`) & TOTP `aal2` execution | **I1:** `SAFE_READ_ONLY`; **I2:** `BLOCKED_MODERATOR_PREREQUISITE` | **I1: Yes**; **I2: No** (`mods = 0`, needs TOTP canary + Cloud mutations) | `mods = 0`, `0` moderator MFA factors on Cloud | **I1** safe now; **I2** requires `moderator_provisioning_and_revocation_runbook.md` sign-off |
| **J** | **Moderator reassignment & recovery authorization:** `admin_list_stale_*`, `admin_reassign_*`, `admin_recover_stale_*` & `dispute_assignment_history` immutability | `LOCAL_ONLY` | **No** (`dispute_assignment_history = 0`, `mods = 0`) | Creates **irreversible** `dispute_assignment_history` + `audit_logs` + **5 `ON DELETE RESTRICT` FKs** | Strictly **`LOCAL_ONLY`** (or dedicated disposable Cloud project); never run against shared staging |

---

## 5. Safety & Rollback Assessment for Mutating Tests

| Mutating Operation | Tables & Records Affected | Immutable Audit / History Created? | Cleanup / Rollback Possible? | Cleanup Privilege Needed | Could Affect Existing Users? | Recommended Target Environment |
|---|---|---|---|---|---|---|
| Synthetic user signup (`SYNTH-FIX-A/B/C`) | `auth.users`, `platform_users`, `user_profiles` | Minimal until referenced by `disputes` / `user_reports` / `audit_logs` | Yes (disable/suspend Auth user) **until** referenced by `ON DELETE RESTRICT` tables | Auth Admin (`service_role`) | Zero if isolated synthetic phone numbers only | Dedicated disposable Cloud project or approved synthetic staging pool |
| Workflow RPCs (`create_my_liquidity_intent`, `create_match_request`, `respond_to_match_request`, `propose_meeting_point`) | `liquidity_intents`, `intent_status_history`, `match_requests`, `match_allocations`, `match_events`, `exchange_sessions`, `location_proposals`, `audit_logs` | `open_exchange_dispute` writes **`audit_logs`** (`42501` immutable); workflow writes `match_events` | Partial (`cancel_allocation` / `cancel_my_liquidity_intent` mark terminal state; rows remain) | Participant JWT or `service_role` | Low if paired strictly among `[STG-FIX]` accounts (block discovery during window) | Local PG 17 first; Staging only under explicit write approval |
| Privileged conversation seed + `messages` probes (`D`, `E`) | `conversations`, `conversation_participants`, `messages` | **No `audit_logs`** unless linked to `disputes` or `user_reports` | **Yes (`ON DELETE CASCADE`)** via `DELETE FROM public.conversations WHERE id = ...` if undisputed | Privileged SQL / `service_role` | Zero if scoped to synthetic allocation | Approved Stage 4.13B staging test or Local PG 17 |
| User block/unblock write test (`G2`) | `user_blocks` | **No `audit_logs`** | **Yes — 100% self-reversible** via blocker's client `DELETE /rest/v1/user_blocks` | Blocker `authenticated` JWT | Zero if target is synthetic `SYNTH-FIX-B` | Approved Stage 4.13B staging test or Local PG 17 |
| Live location share seed (`F`) | `temporary_location_shares` | **No `audit_logs`** | Yes (`DELETE` via privileged SQL if non-disputed) | Privileged SQL / `service_role` | Zero if scoped cleanly | **`LOCAL_ONLY` (Deferred to v1.1)** |
| Open/claim/resolve dispute + TOTP moderator canary (`H`, `I2`) | `disputes`, `match_allocations`, `exchange_sessions`, `reputation_events`, `audit_logs`, `platform_users.role`, `auth.mfa_factors` | **Yes — permanent `audit_logs` + `disputes` (`ON DELETE RESTRICT`)** | **Data rows NOT deletable** (`42501`); moderator role **must** be revoked (`role='user'`, `account_status='suspended'`, TOTP/session revoked -> `mods=0`) | Auth Admin + Privileged SQL | Low if strictly `[STG-FIX]`; leaves permanent audit trail | Local PG 17 primary; Staging only with explicit owner canary sign-off |
| Reassignment / stale recovery (`J`) | `dispute_assignment_history`, `disputes`, `audit_logs` | **Yes — permanent `dispute_assignment_history` (`5` `ON DELETE RESTRICT` FKs) + `audit_logs`** | **NO** — permanent FK lock on disputes, allocations, and 3 moderator/admin rows | Would violate immutability triggers (FORBIDDEN) | Locks moderator/admin test accounts permanently | **`LOCAL_ONLY`** (or throwaway Cloud project) |

---

## 6. Recommended Minimal Safe Gate 2 Scope & Owner Approval Gates

1. **Safe Gate 2 Read-Only Scope:** Run **Scenario A** (`anon` PostgREST denial + catalog) + **Scenario I1** (`get_my_moderation_capabilities` fail-closed + `pg_proc` `aal2`), plus **Scenarios B, C, and G1** if the owner boots `emulator-5554`/`emulator-5556` and authenticates `LEX-MFD6BB` and `LEX-MEFAUF` via Phone OTP (`0` Cloud writes).
2. **Strictly `LOCAL_ONLY`:** **Scenario F** (deferred to v1.1), **Scenario J** (`admin_reassign_*` / `dispute_assignment_history`), and any immutability trigger tamper probes.
3. **Explicit Owner Approvals Required Before Mutating Staging Tests:** (1) `[STG-FIX]` synthetic accounts or separate disposable Cloud project; (2) Reversible writes (`G2` `user_blocks`, plus `D`/`E` post-`GAP-01`); (3) Optional TOTP moderator canary (`H`/`I2`) per `moderator_provisioning_and_revocation_runbook.md` with immediate revocation (`mods=0`).

**Stopped cleanly at Gate 2 planning boundary. Zero Cloud writes, migrations, or account modifications executed.**
