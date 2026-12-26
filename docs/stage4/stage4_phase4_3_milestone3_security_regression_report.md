# LocalExchange — Milestone 3, Gate E: Cross-Feature Security & Regression Report

**Date (UTC):** 2026-12-26  
**Workspace:** `C:\Projects\LocalExchange` (`main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a`)  
**Scope:** Static source inspection across PostgreSQL migrations `#01`–`#43`, Supabase Edge Functions, Flutter codebase (`lib/`, `test/`), and cross-referenced Milestone 1 / Phase 4.2 runtime evidence.

---

## 1. Executive Summary

All cross-feature security boundaries and privacy guarantees hold with **`0` `CRITICAL`, `0` `HIGH`, and `0` `MEDIUM` findings** discovered during Milestone 3 independent audit:

| Security Domain | Verdict | Verified Technical Evidence |
|---|---|---|
| `SECURITY DEFINER` + `search_path` Hygiene | **PASS** | `159 / 159` `SECURITY DEFINER` function definitions across `#01`–`#43` pin explicit `search_path` (`Missing search_path=0`); `#43` adds `TimeZone = 'UTC'` on all 5 CLS-02 Part 2 RPCs. |
| `public.messages` Lockdown & Realtime | **PASS** | Direct `SELECT`/`INSERT`/`UPDATE` remains revoked from `anon`/`authenticated`; `public.messages` dropped from `supabase_realtime` in `#32` (`supabase_realtime` retains `public.conversations`); `chat_repository.dart:296` subscribes strictly to `table: 'conversations'`; `0` `.from(...)` calls across `lib/` and `test/`. |
| Admin-Only CLS-02 Authorization (`D1`) | **PASS** | `private._require_cls02_admin_caller()` enforces `auth.uid()`, active status, `role = 'admin'`, `_current_jwt_aal() = 'aal2'`, and `is_admin_user()`; router & Flutter providers mirror `caps.isAdmin` and clear caches synchronously on revocation/downgrade; moderators denied across all 5 RPCs and `/moderation/reports*`. |
| Moderator Dispute Isolation | **PASS** | Zero changes to `get_moderator_dispute_*`, `claim_exchange_dispute`, `resolve_exchange_dispute`, or `disputes_select_participants_or_mod` across `#37`–`#43`; `audit_logs_select_mod_or_admin` (`#41:L96`) preserves moderator dispute audits while scoping `user_reports` audits to non-self AAL2 admins. |
| Deleted Message Privacy (`D2`) | **PASS** | `get_admin_user_report_messages` (`#42`) returns `NULL` `body_text` for deleted messages; `AdminUserReportMessage.fromJson` forces `bodyText = isDeleted ? null : ...`; `AdminUserReportMessagesCard` renders placeholder; zero recovery paths exist. |
| Lookback & Resolution Window (`D3` + `D6`) | **PASS** | Enforces inclusive UTC bounds `[created_at - 30d, COALESCE(resolved_at, now())]` (`#42` + `#43`); single verified conversation + matching allocation check (`#42:L126-146`); zero arbitrary date-range inputs in DB or Flutter. |
| Generic Notifications & No Appeals (`D4`) | **PASS** | Fault-isolated subtransaction enqueues generic `user_report_resolved` notifications with `dedup_key`; `query_canceled` (`57014`), `serialization_failure` (`40001`), `deadlock_detected` (`40P01`), and resource exhaustion (`53*`) propagate; `'appealed'` excluded everywhere in UI/queue/RPCs. |
| Computed Priority & Reputation Stability (`D5`) | **PASS** | `_user_report_priority_rank` (`#40`) is `IMMUTABLE`; no persisted `priority` column exists; resolving a user report does not mutate `reliability_tier`, `account_status`, or disputes. |

---

## 2. Eight Mandatory Threat Scenarios Matrix

| # | Cross-Feature Scenario | Enforced Control & Observed Verification | Status |
|---|---|---|---|
| 1 | **Moderator AAL2 accesses User Reports or `audit_logs` for `user_reports`** | Server `_require_cls02_admin_caller()` throws `42501 FORBIDDEN_ADMIN_ONLY`; `audit_logs_select_mod_or_admin` excludes `target_table = 'user_reports'` for non-admins; `AppRouter` redirects `/moderation/reports*` to `/moderation`; `ModerationDashboardScreen` hides card. | **PASS** |
| 2 | **Admin AAL1 deep-links to `/moderation/reports` or calls report RPCs** | Router redirects `/moderation/reports*` to `/moderation` (`ModeratorMfaGateView`); queue/detail providers make `0` report RPC calls; PG returns `403 MFA_REQUIRED`. | **PASS** |
| 3 | **Revoked Admin reuses still-unexpired AAL2 JWT** | Server checks live `platform_users.role = 'admin'` & `account_status = 'active'` per RPC call (`403 FORBIDDEN_ADMIN_ONLY` verified in `verify_stage4_cls02_part2_gotrue_aal2.ps1`); Flutter `ModerationRouterListenable` & notifiers clear cached detail/messages/queue immediately on revocation or auth switch. | **PASS** |
| 4 | **Admin inspects deleted messages or out-of-window / mismatched-allocation chat** | Direct `public.messages` PostgREST query returns error (`REVOKE ALL`); `get_admin_user_report_messages` (`#42`) verifies both parties + allocation alignment, clamps `[created_at - 30d, COALESCE(resolved_at, now())]`, pins `TimeZone=UTC` (`#43`), returns `body_text = NULL` when `deleted_at IS NOT NULL`, and Flutter discards any tampered `body_text`. | **PASS** |
| 5 | **Self-involved Admin tries to view or audit a report involving themselves** | `private._is_user_report_self_involved` (`#40`) checks reporter, reported user, allocation providers, and conversation participants; `get_admin_user_report_detail` (`#41`) excludes self-involved rows from `prior_reports_count`; Flutter displays `'Report Access Denied'` (not `'Administrator Access Only'`) and routes back to `/moderation/reports`. | **PASS** |
| 6 | **Participant with pending/open `user_report` attempts account deletion; or anonymized/deleted user appears in Admin Detail** | `get_account_deletion_blockers` (`#37:L235`) blocks deletion while `user_reports.status IN ('submitted','under_review','appealed')`; `cancelPendingRequest()` (`account_deletion_provider.dart:262`) refreshes identity state (`silent: false`); `AdminReportParticipantSummary.fromJson` safely handles empty/anonymized `display_name`/`preferred_city` and `AccountStatus.deleted`/`pendingDeletion`. | **PASS** |
| 7 | **Notification failure or concurrent admin race during `resolve_user_report`** | `#41` acquires `FOR UPDATE` on report -> `FOR SHARE` on optional allocation, deduplicates `notification_events` by `'user_report_resolved:' || id`, isolates notification exceptions cleanly without rolling back committed resolution while propagating `57014`/`40001`/`40P01`/`53*`. Dual-session concurrency verified in PG 17 (`verify_stage4_cls02_part2_concurrency.ps1`). | **PASS** |
| 8 | **Log & PII leakage across Dart repositories and DB audit/warning logs** | `SupabaseAdminUserReportsRepository` logs error codes/`runtimeType` only (never notes or bodies); `audit_logs` records metadata lengths/categories only; GoTrue & Postgres container log audits reported `0` leaked JWTs, keys, TOTP secrets, or raw emails. | **PASS** |

---

## 3. Residual Unverified Boundaries (Explicit Disclosure)

1. **Supabase Cloud Staging (`odfnltinkpjwsafvjbon`):** Migrations `#31`–`#43` are intentionally not pushed; Cloud GoTrue TOTP configuration and Cloud pg_cron/Vault setup are not verified on Cloud until approved deployment.
2. **GitHub Actions Scheduled Reconciliation:** `.github/workflows/reconcile_account_deletions.yml` is statically verified locally; live GitHub Actions execution awaits CLS-03 push, secret provisioning, and Edge Function deploy.
3. **External Push Dispatcher:** Enqueueing generic rows into `public.notification_events` works immediately; external push notification delivery requires a separately tracked push-dispatcher Edge Function.
4. **Live Android Device E2E:** Verified against real GoTrue `v2.199.0` via `.ps1` HTTP suites and Flutter widget/provider tests using fakes rather than a physical APK connected to Cloud staging.
