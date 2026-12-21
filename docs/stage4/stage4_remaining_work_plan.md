# LocalExchange — Stage 4 Remaining Work & Closure Plan

**Created:** 2026-12-20  
**Workspace:** `C:\Projects\LocalExchange`  
**Cloud Project:** `odfnltinkpjwsafvjbon` (`APP_ENV=staging`, PostgreSQL `17.12`)  
**Current Stage 4 Verdict:** **`NOT READY — REMAINING WORK`**  
**Target:** Close all Stage 4 verification/parity gaps cleanly before resuming MVP feature work (`Day 6+` blocking/reporting/map picker) and production rollout.

---

## 1. Execution Sequence Overview

| Phase | Gate / Focus | Blocking? | Cloud Writes? | Exit Criterion |
|---|---|---|---|---|
| **Phase 1** | Local Post-Day-3 Verification & Regression Closure | **YES (P0)** | None (Local Only) | `flutter analyze` `0` issues, `git diff --check` `0`, full `flutter test` passed, all PG `17.12` SQL suites (including Day 3) passed |
| **Phase 2** | Migration Parity Decision & Stage 4.13B Gate 2 Cloud Run | **YES (P0/P1)** | None for Gate 2 Read-Only *(Push only if Day 3 deploy approved)* | Gate 2 read-only groups `A–F, G1, I` executed and signed off (`0` failures) |
| **Phase 3** | Conditional Cloud Write Approval *(If Requested: Day 3 Push + Fixture/Mod Checks)* | Optional Gate *(P1 if testing live disputes/chat/mods)* | **YES — Requires Explicit Approval + Fresh Backup** | Fresh `.dump` backup verified; approved migrations/fixtures/MOD-AAL-LIVE-01 pass & clean up `0` synthetic residue |
| **Phase 4** | Production Auth, Transport & Android Signing Hardening | **YES before Production (P1)** | Dashboard Config Only (Auth/Maps) | `EnvConfig` HTTPS guard (`M-01`), Cloud Dashboard TOTP MFA (`H-03`) & `F-CLD-04`, `MAPS_API_KEY_RELEASE`, signed `.aab`/`.apk` (`H-02`) |
| **Phase 5** | MVP Scope Disposition & Git Change Control | **YES before Tagging (P2)** | None | `GAP-02`, `M6-B` `admin_*` UI, `GAP-03`/`GAP-04` tracked cleanly; clean reviewed Git commits on `main` |

---

## 2. Detailed Action Plan

### Phase 1 — Close Post-Day-3 Local Verification (`P0`, Zero Cloud Impact)

Run from a normal Windows PowerShell session in `C:\Projects\LocalExchange` (where Docker Desktop, Flutter, and local files are accessible):

```powershell
cd C:\Projects\LocalExchange

# 1. Code formatting, whitespace & static analysis
git --no-pager diff --check
flutter analyze

# 2. Full Flutter unit, widget, security & new Day 3 chat tests
flutter test --no-pub --timeout 30s
```

Then spin up the isolated local PostgreSQL `17.12` test instance (or use the project's Stage `4.13A` PG `17.12` harness) and verify:
- All migrations `202611270001` through `20261220150000` apply cleanly in order (`31/31`).
- [verify_day3_conversations_and_chat.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_day3_conversations_and_chat.sql) passes (`_ensure_allocation_conversation`, `respond_to_match_request('accept')`, idempotent replay, neutral `42501` block checks, Realtime RLS safety).
- [verify_stage4_3_f_cld_03_blocked_pair.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_3_f_cld_03_blocked_pair.sql), [verify_stage4_42_idempotency_retention.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_42_idempotency_retention.sql), and all Stage `4.13A` PG `17.12` suites re-pass (`0` regressions on `respond_to_match_request`).
- Update [jan10_day3_chat_implementation_report.md](file:///C:/Projects/LocalExchange/docs/sprint/jan10_day3_chat_implementation_report.md) with observed exit codes and test counts.

---

### Phase 2 — Reconcile Cloud Migration Parity & Run Gate 2 Read-Only Verification (`P0/P1`)

1. **Choose Staging Deployment Sequencing:**
   - **Option A (Recommended before continuing MVP Cloud E2E):** After Phase 1 is 100% green, take a fresh PG `17.12` Cloud backup via `C:\LocalExchangeBackups\create_stage4_5_backup.ps1`, run `supabase db push --dry-run`, obtain explicit deployment approval, push `20261220150000_day3_conversations_and_chat_rpcs.sql` (`31/31` parity), and then run Gate 2 read-only verification.
   - **Option B (Strictly Read-Only Gate 2 First):** Keep Cloud at `30` migrations and `20261220150000` local-only while running Gate 2 groups `A`, `D`, `E`, `F`, `I`, plus interactive OTP groups `B`, `C`, `G1` using [stage4_13_b_gate2_cloud_test_plan.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_13_b_gate2_cloud_test_plan.md).
2. **Verify Gate 2 Read-Only Outcomes:**
   - Confirm `A` (`anon` denials), `D` (`aal2` moderator guard), `E` (`public.is_blocked_pair` + `_ensure_allocation_conversation` ACL lock), `F` (`audit_logs` + `dispute_assignment_history` immutability + `0` `MAINTAIN`), and `I` (`26/26` RLS + healthy `pg_cron` jobs `lex_expire_stale_lifecycle_records` & `lex_cleanup_expired_idempotency_keys`).
   - Confirm `B` (`RLS-01..05`, `RLS-08-LP`), `C` (`FCLD03-AUTH-01..03`), and `G1` (`0`-row `GET []`) with two legitimate staging OTP sessions (`LEX-MFD6BB`, `LEX-MEFAUF`), logging out cleanly afterwards.

---

### Phase 3 — Optional Owner-Approved Cloud Write Verification (`P1`, Gated)

Execute **only** with explicit separate written owner approval:
- **G2 (Temporary Synthetic Fixture Verification):** Seed and deterministically purge temporary synthetic rows strictly to test live Cloud `RLS-06` (disputes), `RLS-07` (conversations/messages + Realtime), `RLS-09` (blocks), `FCLD03-AUTH-04` (blocked message INSERT denial), and `RLS-08-TLS` (`temporary_location_shares`), following [stage4_12_cloud_execution_safety_checklist.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_12_cloud_execution_safety_checklist.md).
- **H (`MOD-AAL-LIVE-01`, Gate 3):** Verify Cloud Dashboard TOTP MFA is enabled (`H-03`), provision one designated non-participant moderator via the M2 provisioning runbook, test `aal1` denial (`42501 MFA_REQUIRED`) vs `aal2` assigned-only approval (`42501 DISPUTE_ACCESS_DENIED` on unassigned/self), then revoke/demote if staging should remain `mods = 0`.

---

### Phase 4 — Production Security & Android Release Hardening (`P1`)

1. **Transport Fail-Closed Patch (`M-01`):** Update `EnvConfig.validateSupabaseConfig()` in [env_config.dart](file:///C:/Projects/LocalExchange/lib/app/config/env_config.dart) to enforce `uri.scheme == 'https'` when `isProduction || isReleaseBuild`, with focused unit test coverage.
2. **Cloud Auth Dashboard Checks (`H-03`, `F-CLD-04`):**
   - Enable/verify TOTP MFA enrollment & verification in Supabase Cloud Auth Settings.
   - Review `F-CLD-04` (`Leaked password protection` in Auth Dashboard — low risk for OTP-only auth, close/document explicitly).
   - Verify production Twilio SMS / TRAI DLT registration for real Indian `+91` OTP delivery.
3. **Android Release Signing & Maps Hardening (`H-02`, `L-01`):**
   - Split `MAPS_API_KEY_RELEASE` restricted to `com.localexchange.local_exchange` upload + Play App Signing SHA-1s.
   - Clean up release metadata (`android:label` in `AndroidManifest.xml`, `build.gradle.kts` TODO comment).
   - Rebuild staging signed release APK & AAB (`flutter build apk --release --dart-define-from-file=env.cloud.local.json`, `flutter build appbundle --release ...`) and verify R8 + signing certificate (`apksigner` / `jarsigner`).
   - Provision dedicated production Supabase project and `env.prod.local.json` (`APP_ENV=production`) ahead of Play Console release.

---

### Phase 5 — Final Stage Disposition & Change Control (`P2`)

1. **Formally Close/Track Deferred Controls:**
   - **Day 6–7 MVP (`GAP-03` / `GAP-04`):** Complete `TrustRepository` + Flutter user blocking & reporting UI before MVP freeze (per Day 2 backlog).
   - **`GAP-02` (`temporary_location_shares`) & `M6-B` `admin_*` UI (`M-02`):** Formally confirm deferral to `v1.1` / SQL operational runbook so they do not hold Stage 4 closure hostage.
2. **Commit & Tag Baseline:** Review and commit validated Stage 4 migrations, docs, and verified Flutter features cleanly on `main` (without committing `.local.json`, `key.properties`, or `.jks` files).

---

## 3. Target Stage 4 Closure Criteria (`READY FOR STAGE 4 CLOSURE`)

Stage 4 may be marked **`READY FOR STAGE 4 CLOSURE`** only once **all** of the following hold simultaneously:
- [ ] Zero unverified local changes (`flutter analyze` = `0`, full `flutter test` 100% green, all PG `17.12` SQL suites 100% green on current working tree).
- [ ] Local and Cloud staging migration sets are explicitly reconciled (`0` unreviewed drift).
- [ ] Stage `4.13B` Gate 2 read-only checks complete cleanly (`0` failures), with `G2`/`H` either explicitly executed & cleaned up OR formally accepted as closed via isolated PG `17.12` (`4.13A`) evidence.
- [ ] `EnvConfig` HTTPS release guard (`M-01`) implemented and tested; Cloud TOTP MFA & production SMS readiness verified.
- [ ] Fresh PG `17.12` Cloud backup verified after any final Stage 4 push.
