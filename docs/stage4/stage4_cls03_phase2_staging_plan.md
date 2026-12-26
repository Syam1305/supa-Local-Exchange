# LocalExchange — CLS-03 Phase 2: Controlled Baseline Reconciliation & Staging Plan

**Date (UTC):** 2026-12-26  
**Workspace:** `C:\Projects\LocalExchange` (`https://github.com/Syam1305/supa-Local-Exchange.git`)  
**Branch / Verified HEAD:** `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a`  
**Phase Boundary:** Reconciliation & staging plan preparation ONLY. Zero `.git/index` edits, zero commits, zero pushes, and zero source/migration/test modifications performed.

---

## 1. Final Verdict

### **Verdict: A. READY FOR OWNER STAGING AUTHORIZATION**

All `65` working-tree paths (`63` pre-CLS-03 paths + `2` Phase 1 deliverables) revalidated cleanly against [stage4_cls03_proposed_baseline_manifest.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls03_proposed_baseline_manifest.json) with **`0` SHA-256 mismatches**, **`0` secret exposures**, **`43 / 43` migration hash parity**, and all owner decisions (**`DEC-01`–`DEC-03`**) applied into `5` dependency-ordered logical commit groups (`57` verified baseline target files; plus the `2` Phase 2 plan/manifest files documented cleanly for Group 5 inclusion).

**Mandatory Phase 3 Execution Precondition:** `.git/index` currently holds `28` pre-existing staged entries spanning multiple groups, `4` stale `AM` blobs, and **`5` `DEC-01`-excluded documents**. Before executing Commit Group 1, Phase 3 MUST explicitly unstage those `28` entries (`git reset HEAD -- ...` on explicit staged paths, zero working-tree modification) so each group stages cleanly from exact working-tree files only.

---

## 2. Revalidated Baseline & Approved Owner Decisions

### Baseline State (Prior to Writing Phase 2 Deliverables)
- **Branch / HEAD:** `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a`
- **`.git/index` (Unchanged):** `66,888` bytes | `2026-12-25T13:39:36Z` | SHA-256 `D3FC6F7669CE0C07B977881139549F115D0D98B633B41102F2ED1D2617E09500`
- **Counts:** `porcelain=65` | `staged=28` (`21 A`, `7 M`) | `unstaged=8` (`4 AM` + `4 M`) | `untracked=33` (`31` pre-Phase 1 + `2` Phase 1) | `renames=0` | `copies=0` | `conflicts=0`
- **Phase 1 Deliverables Verified on Disk:**
  - [stage4_cls03_phase1_git_reconciliation_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls03_phase1_git_reconciliation_report.md) (`24,628 B`, SHA-256 `F9F2C0BD1747B1D97CCC6009B91DF912BF93C5C3FDF524EB3FF6EEFD7905E889`)
  - [stage4_cls03_proposed_baseline_manifest.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls03_proposed_baseline_manifest.json) (`33,501 B`, SHA-256 `98B357A00AD988AF5FD520CB0C5F06D553C6DBB8E7724B1E8EC097C835B3D06D`)

### Applied Owner Decisions
- **`DEC-01` (Exclude `8` Interim/Diagnostic Docs):** Retained safely on disk, omitted from all 5 commit groups. **Note:** `5` of these `8` are currently staged (`A `) in `.git/index` and must be unstaged (`git reset HEAD -- ...`) before committing:
  - *Currently Staged (`A `) -> MUST Unstage:* `docs/stage4/stage4_final_evidence_and_working_tree_review.md`, `docs/stage4/stage4_phase4_2_def03_def04_remediation_report.md`, `docs/stage4/stage4_phase4_2_def03_def04_execution_matrix.json`, `docs/stage4/stage4_phase4_3_migration40_independent_security_review.md`, `docs/stage4/stage4_phase4_3_migration41_independent_security_review.md`
  - *Currently Untracked (`??`) -> Leave Untracked:* `docs/stage4/stage4_cls02_unexpected_git_staging_investigation.md`, `docs/stage4/stage4_phase4_3_flutter_admin_moderation_implementation_report.md`, `docs/stage4/stage4_phase4_3_flutter_admin_moderation_independent_review.md`
- **`DEC-02` (Preserve Historical Matrix):** `docs/stage4/stage4_final_completion_matrix.json` (`125CFA6B413474F60B79A07B863575D87803E9E2E10B0F671CD03847C67D66FD`) verified unmodified tracked in `HEAD` and outside all commit sets.
- **`DEC-03` (Logical Milestone-Grouped Commits + CLS-03 Docs):** Structured into `5` ordered groups below including both CLS-03 Phase 1 deliverables in Group 5 (`57` verified existing files total; Phase 2 plan & manifest noted for co-staging in Group 5 so `0` orphaned CLS-03 docs remain).

---

## 3. Migration Hash Reconciliation (`#01`–`#43`)

Programmatic verification confirmed `0` mismatches against [stage4_cls02_migration_sha256_manifest.json](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls02_migration_sha256_manifest.json) and Phase 1 manifest:

| Migration / Test File | Status | Selected Version | Verified SHA-256 | Reason |
|---|---|---|---|---|
| `#01`–`#38` | Tracked (`HEAD`) | `HEAD` | Unchanged | Verified in 43/43 PG 17.12 replay |
| `#39` `20261225120000_phase4_2_def03_def04_remediation.sql` | `A ` | Working Tree (`== staged`) | `9885E22F7A96CB8BE330A483F3B7CCC200998958632712D9DC14EA6AC62E29CD` | DEF-03/04 leases & lock ordering |
| `#40` `20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql` | `AM` | **Working Tree** | `5981C8BA4305F0FE1D90681659ABF17E0DCEAFA279C75F73C11C9505E3A7DEBA` | Replaces stale `42883` staged blob |
| `#41` `20261226140000_phase4_3_migration40_security_remediation.sql` | `AM` | **Working Tree** | `EBCC146F5A6BBEDC2443DD3487EBFA1DC495206546F49E98A90671CCCEF528B2` | Replaces stale `42883` staged blob |
| `#42` `20261226160000_phase4_3_r02_messages_allocation_alignment.sql` | `AM` | **Working Tree** | `90AB84F23CC8D3ECAB39052922BA8713E860FC3E0258FBE84713EB5F3B15B8AD` | Replaces stale `42883` staged blob |
| `#43` `20261226180000_phase4_3_cls02_utc_serialization.sql` | `??` | **Working Tree** | `3B364B44037E9FD6EC06891F1B6452E5DD1D31B845AA503BC4EB1547840B73CD` | Forward-only `TimeZone = 'UTC'` fix |
| `verify_stage4_cls02_part2_admin_user_reports.sql` | `AM` | **Working Tree** | `17DD7CA27C4F19A96D4B13544DEA78EB20809C782A216FB4550F4EF6C18C8185` | Milestone 1 fixture + Check 6b UTC/IST/EST |

---

## 4. Exact Logical Commit Groups (`5` Ordered Groups, `57` Target Files + `2` Phase 2 Docs)

### Group 1 — Phase 4.2 Remediation & Verification (`12` files)
- **Suggested Commit Message:** `feat(identity): complete Phase 4.2 DEF-03/04 account deletion remediation & verification`
- **Dependencies:** None (builds directly on `4af0fd1`, adding Migration `#39`).
- **Tests:** `verify_stage4_phase4_2_account_deletion.sql`, `verify_stage4_phase4_2_def03_def04.sql`, Deno `reconcile-account-deletions/handler_test.ts` (`5/5`), Flutter `account_deletion_test.dart`.
- **Files (`12`):**
  1. `.github/workflows/reconcile_account_deletions.yml` (`A `) — Scheduled `*/5 * * * *` reconciliation workflow (secrets external).
  2. `supabase/migrations/20261225120000_phase4_2_def03_def04_remediation.sql` (`A `) — Migration `#39`: canonical deletion lock order + worker leases.
  3. `supabase/functions/reconcile-account-deletions/index.ts` (`M `) — Edge entrypoint with constant-time service-role auth guard.
  4. `supabase/functions/reconcile-account-deletions/handler.ts` (`M `) — Lease-protected reconciliation + `pending_retention` processing.
  5. `supabase/functions/reconcile-account-deletions/handler_test.ts` (`M `) — Deno unit tests (`5/5` passed).
  6. `supabase/tests/verify_stage4_phase4_2_def03_def04.sql` (`A `) — SQL lock-order & worker-lease concurrency assertions.
  7. `lib/features/identity/presentation/account_deletion_provider.dart` (`M `) — Post-cancellation `refreshIdentity(silent: false)` fix.
  8. `lib/features/identity/presentation/delete_account_screen.dart` (`M `) — Pre-cancellation non-restoration artifact disclosures.
  9. `test/features/identity/account_deletion_test.dart` (`M `) — Cancellation recovery regression tests.
  10. `docs/stage4/stage4_phase4_2_deletion_lifecycle_and_retention_design.md` (`M `) — Updated Phase 4.2 architecture design.
  11. `docs/stage4/stage4_phase4_2_runtime_verification_report.md` (`A `) — Isolated PG 17 + GoTrue + Edge runtime report.
  12. `docs/stage4/stage4_phase4_2_runtime_execution_matrix.json` (`A `) — Phase 4.2 runtime execution matrix.

### Group 2 — `CLS-01` Moderator Onboarding & Live GoTrue MFA (`3` files)
- **Suggested Commit Message:** `test(moderation): add CLS-01 live GoTrue onboarding and TOTP AAL2 acceptance evidence`
- **Dependencies:** Depends on Group 1 (uses `39/39` schema including `#36` + `#39`).
- **Tests:** `verify_stage4_phase4_1_moderator_onboarding.sql`, `verify_stage4_phase4_1_gotrue_onboarding_mfa.ps1`, `flutter test test/features/moderation/moderator_phase4_1_onboarding_mfa_test.dart`.
- **Files (`3`):**
  1. `supabase/tests/verify_stage4_phase4_1_gotrue_onboarding_mfa.ps1` (`A `) — Real GoTrue TOTP AAL1/AAL2 + grant/revoke E2E script.
  2. `docs/stage4/stage4_phase4_1_live_gotrue_acceptance_report.md` (`A `) — CLS-01 live GoTrue acceptance report.
  3. `docs/stage4/stage4_phase4_1_live_gotrue_execution_matrix.json` (`A `) — CLS-01 acceptance execution matrix.

### Group 3 — `CLS-02` Part 2 Migrations (`#40`–`#43`), UTC Serialization & Database Tests (`7` files)
- **Suggested Commit Message:** `feat(moderation): add CLS-02 Part 2 admin user reports migrations #40-#43 and PG17/GoTrue suites`
- **Dependencies:** Depends on Groups 1 & 2 (`#36`, `#39` baseline).
- **Tests:** `43/43` PG 17.12 replay, `13/13` SQL suites (`verify_stage4_cls02_part2_admin_user_reports.sql`), `verify_stage4_cls02_part2_gotrue_aal2.ps1`, `verify_stage4_cls02_part2_concurrency.ps1`, `EXPLAIN (ANALYZE, BUFFERS)`.
- **Files (`7` — ALL staged from Working Tree):**
  1. `supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql` (`AM -> Working Tree`) — Migration `#40` (PG 17 `42883`-fixed).
  2. `supabase/migrations/20261226140000_phase4_3_migration40_security_remediation.sql` (`AM -> Working Tree`) — Migration `#41` (F-01..F-05 hardening, PG 17 `42883`-fixed).
  3. `supabase/migrations/20261226160000_phase4_3_r02_messages_allocation_alignment.sql` (`AM -> Working Tree`) — Migration `#42` (R-02 alignment, PG 17 `42883`-fixed).
  4. `supabase/migrations/20261226180000_phase4_3_cls02_utc_serialization.sql` (`??`) — Migration `#43` (`TimeZone = 'UTC'` pinning).
  5. `supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql` (`AM -> Working Tree`) — Comprehensive D1–D6 + UTC/IST/EST SQL suite.
  6. `supabase/tests/verify_stage4_cls02_part2_gotrue_aal2.ps1` (`??`) — Live GoTrue HTTP AAL2 & revocation E2E suite.
  7. `supabase/tests/verify_stage4_cls02_part2_concurrency.ps1` (`??`) — Two-session PG 17 concurrency, deadlock & fault-propagation suite.

### Group 4 — Flutter Admin / Moderation Implementation & Tests (`19` files)
- **Suggested Commit Message:** `feat(flutter): implement CLS-02 Part 2 admin user reports UI, routing, providers and tests`
- **Dependencies:** Depends on Group 3 (`#40`–`#43` RPC & UTC contract).
- **Tests:** `flutter analyze --no-pub` (`0` issues), `flutter test --no-pub -j 1 test/features/moderation/` (`53/53`), `flutter test --no-pub -j 1` (`237/237`, `0` skipped).
- **Files (`19` — ALL from Working Tree):**
  1. `lib/app/router/route_names.dart` (` M`) — `/moderation/reports` & `:reportId` route constants.
  2. `lib/app/router/app_router.dart` (` M`) — Admin-only sub-guard & routes.
  3. `lib/features/moderation/presentation/moderation_provider.dart` (` M`) — `isAdmin` router reactivity & `forbidden_admin_only` revocation.
  4. `lib/features/moderation/presentation/moderation_dashboard_screen.dart` (` M`) — Admin-gated User Reports triage card.
  5. `lib/features/moderation/data/admin_user_reports_repository.dart` (`??`) — Five-RPC repository & non-leaking error mapping.
  6. `lib/features/moderation/domain/admin_user_report_action.dart` (`??`) — Start-review/resolve models & note validation.
  7. `lib/features/moderation/domain/admin_user_report_detail.dart` (`??`) — Detail projection models.
  8. `lib/features/moderation/domain/admin_user_report_messages.dart` (`??`) — Scoped message models (`D2` deleted `bodyText = null`).
  9. `lib/features/moderation/domain/admin_user_report_queue.dart` (`??`) — Queue models (`D4` no `'appealed'`, `D5` server priority).
  10. `lib/features/moderation/domain/admin_user_reports_state.dart` (`??`) — Split capability vs. report access-denied state + busy state.
  11. `lib/features/moderation/presentation/admin_user_reports_provider.dart` (`??`) — Queue/detail notifiers with generation guards & key rotation.
  12. `lib/features/moderation/presentation/admin_user_reports_queue_screen.dart` (`??`) — Filter/sort/paginated queue UI.
  13. `lib/features/moderation/presentation/admin_user_report_detail_screen.dart` (`??`) — Detail UI (`D1`–`D6`, stale-detail guard, report-denied route fix).
  14. `lib/features/moderation/presentation/widgets/admin_user_report_card.dart` (`??`) — Queue card with UTC timestamps.
  15. `lib/features/moderation/presentation/widgets/admin_user_report_messages_card.dart` (`??`) — Redacted message view & `formatAdminReportUtcTimestamp`.
  16. `lib/features/moderation/presentation/widgets/admin_user_report_resolve_sheet.dart` (`??`) — Two-step confirmation resolution sheet.
  17. `test/features/moderation/admin_user_reports_models_and_repo_test.dart` (`??`) — Domain/repo/UTC tests (`7/7`).
  18. `test/features/moderation/admin_user_reports_provider_test.dart` (`??`) — Provider/idempotency/concurrency tests (`8/8`).
  19. `test/features/moderation/admin_user_reports_ui_and_routing_test.dart` (`??`) — UI/privacy/routing tests (`8/8`).

### Group 5 — Final Verification Evidence & `CLS-03` Documentation (`16` verified + `2` Phase 2 files)
- **Suggested Commit Message:** `docs(stage4): add CLS-02 final verification evidence, Milestone 3 acceptance, and CLS-03 staging plan`
- **Dependencies:** Depends on Groups 1–4.
- **Files (`16` pre-Phase 2 docs + `2` Phase 2 docs):**
  1. `docs/stage4/stage4_cls02_part2_admin_user_reports_implementation_plan.md` (`A `) — Final approved `D1`–`D6` plan.
  2. `docs/stage4/stage4_phase4_3_migration40_remediation_report.md` (`A `) — Migration `#41` remediation report.
  3. `docs/stage4/stage4_phase4_3_pre_runtime_hardening_report.md` (`A `) — Pre-runtime `R-02`/`R-03` report.
  4. `docs/stage4/stage4_phase4_3_migration42_independent_security_review.md` (`A `) — Migration `#42` pre-runtime review (`ACCEPT`).
  5. `docs/stage4/stage4_cls02_postgres_42883_remediation_report.md` (`??`) — In-place `42883` remediation record.
  6. `docs/stage4/stage4_cls02_migration_sha256_manifest.json` (`??`) — `43/43` migration SHA-256 baseline manifest.
  7. `docs/stage4/stage4_phase4_3_cls02_runtime_verification_report.md` (`??`) — Milestone 1 PG 17 + GoTrue runtime acceptance report.
  8. `docs/stage4/stage4_phase4_3_cls02_runtime_execution_matrix.json` (`??`) — Milestone 1 execution matrix.
  9. `docs/stage4/stage4_phase4_3_flutter_admin_moderation_architecture_audit.md` (`??`) — Milestone 2 Flutter architecture audit.
  10. `docs/stage4/stage4_phase4_3_flutter_admin_moderation_remediation_report.md` (`??`) — Milestone 2 `ADV-F01`–`F06` final remediation report.
  11. `docs/stage4/stage4_phase4_3_milestone3_git_integrity_report.md` (`??`) — Milestone 3 Gate A report.
  12. `docs/stage4/stage4_phase4_3_milestone3_security_regression_report.md` (`??`) — Milestone 3 Gate E report.
  13. `docs/stage4/stage4_phase4_3_milestone3_full_regression_report.md` (`??`) — Milestone 3 final regression report (`Option A`).
  14. `docs/stage4/stage4_phase4_3_milestone3_execution_matrix.json` (`??`) — Milestone 3 execution matrix.
  15. `docs/stage4/stage4_cls03_phase1_git_reconciliation_report.md` (`??`) — CLS-03 Phase 1 reconciliation report (`DEC-03`).
  16. `docs/stage4/stage4_cls03_proposed_baseline_manifest.json` (`??`) — CLS-03 Phase 1 proposed baseline manifest (`DEC-03`).
  *(And include in Group 5 when committing Phase 3 so `0` orphaned CLS-03 docs remain:)*
  17. `docs/stage4/stage4_cls03_phase2_staging_plan.md` (`??`)
  18. `docs/stage4/stage4_cls03_phase2_staging_manifest.json` (`??`)

---

## 5. Security, Integrity & Risk Summary (Step 5)

- **Secrets & Environment Isolation (`PASS`):** `0` hardcoded `service_role` keys, JWTs, DB passwords, PEM keys, or user-home paths (`C:\Users\nsyam`) across all `65` paths; `android/key.properties`, `env.*.local.json`, and `supabase/.temp/**` remain ignored (`11,574` ignored entries).
- **Conflict, Syntax & History Integrity (`PASS`):** `0` conflicts/renames; `0` modifications to historical `stage4_final_completion_matrix.json`; `git diff --check` exit `0`.
- **Unresolved External / Operational Risks (Unchanged by Baseline Commit):**
  1. Cloud staging `odfnltinkpjwsafvjbon` remains at prior migration state (`#31`–`#43` unpushed).
  2. `.github/workflows/reconcile_account_deletions.yml` will not run automatically until pushed to `main`, secrets provisioned, and Edge Function deployed.
  3. External push-notification worker for `public.notification_events` is tracked separately from CLS-02 Part 2.
  4. Indian DPDP legal sign-off and live Android APK walkthrough remain gated before public production release.
  5. Pre-existing `test/features/moderation/moderator_phase4_1_onboarding_mfa_test.dart:184` `50ms` delay requires `-j 1` for deterministic local execution.

---

## 6. Explicit Staging Authorization Requirement

Per mandatory safety rules, **no Git index or commit action has been performed**. Phase 3 execution requires explicit owner authorization covering:
1. Unstaging the existing `28` `.git/index` entries safely (`git reset HEAD -- ...`, leaving working tree byte-identical and `DEC-01` files untracked on disk).
2. Staging & committing **Groups 1 through 5** sequentially using explicit path lists (never `git add .` / `git add -A`), verifying `git status`, commit SHAs, and clean tree (`DEC-01` excluded files preserved on disk) after each commit.
3. Keeping `git push` and Cloud deployment separately gated unless explicitly authorized.
