# LocalExchange — CLS-02 PostgreSQL `SQLSTATE 42883` Remediation Report

**Date (Local / UTC):** 2026-12-25 19:20 +05:30 (`2026-12-25T13:50Z`)
**Workspace:** `C:\Projects\LocalExchange` (`https://github.com/Syam1305/supa-Local-Exchange.git`)
**Branch / HEAD:** `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a`
**Execution Boundary:** Static remediation & verification only. Zero SQL executed against any database, zero Docker operations, zero migrations run, zero Cloud access, zero Flutter edits, and zero Git index/commit mutations (`.git/index` untouched).

---

## 1. Executive Summary & In-Place Remediation Rationale

During isolated PostgreSQL `17.12` replay (`stage4_phase4_3_cls02_runtime_verification_report.md`), **Migration `#40`** failed with `SQLSTATE 42883`:

> `function pg_catalog.greatest(timestamp with time zone, timestamp with time zone) does not exist`

In PostgreSQL, `GREATEST(...)` and `LEAST(...)` are SQL grammar `MinMaxExpr` nodes, not callable `pg_catalog` `pg_proc` functions, so schema-qualifying them as `pg_catalog.greatest(...)` or `pg_catalog.least(...)` fails at parse time (`ParseFuncOrColumn`).

**Why in-place source correction is appropriate:**
- Migration `#40` itself fails immediately on line `104` during `ON_ERROR_STOP=1` replay, preventing `#40`–`#42` from ever applying cleanly.
- None of `#40`–`#42` have been applied to any protected environment: local `supabase_db_local_exchange` remains at `29` migrations, Cloud (`odfnltinkpjwsafvjbon`) is untouched, and the disposable `lex_cls02_*` stack was torn down.
- Correcting all `7` occurrences in place across `#40`–`#42` restores valid PostgreSQL syntax while keeping migrations `#01`–`#39` completely untouched.

---

## 2. Exact Seven Corrections Applied

All `7` occurrences of `pg_catalog.greatest(...)` and `pg_catalog.least(...)` across Migrations `#40`–`#42` were replaced with `GREATEST(...)` and `LEAST(...)` preserving identical arguments, types, and runtime semantics:

| # | Migration File | Line | Scope / Block | Before | After |
| ---: | :--- | ---: | :--- | :--- | :--- |
| 1 | `20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql` (`#40`) | 104 | `DO $$` backfill block on `public.user_reports` | `SET resolved_at = pg_catalog.greatest(created_at, COALESCE(updated_at, created_at))` | `SET resolved_at = GREATEST(created_at, COALESCE(updated_at, created_at))` |
| 2 | `20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql` (`#40`) | 361 | `public.get_admin_user_reports_queue` | `v_limit := pg_catalog.least(COALESCE(p_limit, 25), 50);` | `v_limit := LEAST(COALESCE(p_limit, 25), 50);` |
| 3 | `20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql` (`#40`) | 915 | `public.get_admin_user_report_messages` | `v_limit := pg_catalog.least(COALESCE(p_limit, 100), 100);` | `v_limit := LEAST(COALESCE(p_limit, 100), 100);` |
| 4 | `20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql` (`#40`) | 1392 | `public.resolve_user_report` | `v_resolved_at := pg_catalog.greatest(v_now, v_report.created_at);` | `v_resolved_at := GREATEST(v_now, v_report.created_at);` |
| 5 | `20261226140000_phase4_3_migration40_security_remediation.sql` (`#41`) | 209 | `public.get_admin_user_reports_queue` | `v_limit := pg_catalog.least(COALESCE(p_limit, 25), 50);` | `v_limit := LEAST(COALESCE(p_limit, 25), 50);` |
| 6 | `20261226140000_phase4_3_migration40_security_remediation.sql` (`#41`) | 851 | `public.resolve_user_report` | `v_resolved_at := pg_catalog.greatest(v_now, v_report.created_at);` | `v_resolved_at := GREATEST(v_now, v_report.created_at);` |
| 7 | `20261226160000_phase4_3_r02_messages_allocation_alignment.sql` (`#42`) | 91 | `public.get_admin_user_report_messages` | `v_limit := pg_catalog.least(COALESCE(p_limit, 100), 100);` | `v_limit := LEAST(COALESCE(p_limit, 100), 100);` |

---

## 3. Before & After SHA-256 Hashes

| Migration | File | Before SHA-256 | After SHA-256 |
| :--- | :--- | :--- | :--- |
| `#39` *(untouched)* | `supabase/migrations/20261225120000_phase4_2_def03_def04_remediation.sql` | `9885E22F7A96CB8BE330A483F3B7CCC200998958632712D9DC14EA6AC62E29CD` | `9885E22F7A96CB8BE330A483F3B7CCC200998958632712D9DC14EA6AC62E29CD` |
| `#40` | `supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql` | `8DBFEF0FD574AA055564B7227AAA7F7736C419936A4B78AC52804E5C0C401513` | `5981C8BA4305F0FE1D90681659ABF17E0DCEAFA279C75F73C11C9505E3A7DEBA` |
| `#41` | `supabase/migrations/20261226140000_phase4_3_migration40_security_remediation.sql` | `FB9163A0104D44F9FA0959629BAAC77CE62291D2BFE55D09ACEEE5D30DDF6245` | `EBCC146F5A6BBEDC2443DD3487EBFA1DC495206546F49E98A90671CCCEF528B2` |
| `#42` | `supabase/migrations/20261226160000_phase4_3_r02_messages_allocation_alignment.sql` | `25952094B6A8D816A2F0A707191F00C248E1BC8C0E6CC7F02678FF563A3B21C9` | `90AB84F23CC8D3ECAB39052922BA8713E860FC3E0258FBE84713EB5F3B15B8AD` |

---

## 4. Static Verification & Scope Isolation Confirmation

| Static Check | Result | Verified Details |
| :--- | :--- | :--- |
| **Remaining `pg_catalog.greatest` / `pg_catalog.least`** | **PASS (`0` remaining)** | Searched `supabase/migrations/*.sql` and `supabase/tests/*.sql`; `0` matches remain. |
| **Other `pg_catalog.*` symbols in `#40`–`#42`** | **PASS** | Remaining `20` distinct `pg_catalog.*` symbols (`btrim`, `char_length`, `count`, `current_setting`, `format`, `has_function_privilege`, `has_table_privilege`, `jsonb_agg`, `jsonb_build_array`, `jsonb_build_object`, `left`, `lower`, `max`, `min`, `now`, `pg_attribute`, `pg_get_expr`, `pg_policy`, `pg_proc`, `regexp_replace`) are all valid `pg_catalog` relations or `pg_proc` functions. |
| **SQL delimiter balance** | **PASS** | `#40` (`1,579` lines), `#41` (`1,035` lines), `#42` (`363` lines): `$$` count mod 2 = `0` and `$function$` count mod 2 = `0` in all three files. |
| **Migration ordering & `#01`–`#39` integrity** | **PASS** | `42` total migrations, chronologically ordered with `42` unique timestamp prefixes; `0` changes in `#01`–`#38`, and `#39` SHA-256 unchanged. |
| **Only intended expressions changed** | **PASS** | `git diff --stat` (working tree vs staged pre-remediation blobs): `3 files changed, 7 insertions(+), 7 deletions(-)`. |
| **Signatures, grants, search paths, RLS, indexes & D1–D6** | **PASS** | Before/after regex extraction confirmed identical function signatures (`8` in `#40`, `4` in `#41`, `1` in `#42`), identical `REVOKE`/`GRANT EXECUTE` statements, identical `SECURITY DEFINER` and `SET search_path` headers, identical `audit_logs_select_mod_or_admin` policy (`#41:L96`), and identical `idx_user_reports_*` / `idx_notification_events_outbox_pending` indexes (`#40:L136-L153`). D1–D6 logic untouched. |
| **`git diff --check`** | **PASS (`exit 0`)** | Working-tree diff introduces `0` whitespace or conflict-marker errors. *(Note: `git diff --cached --check` exits `2` only due to intentional Markdown line-break trailing spaces in previously staged `docs/stage4/*.md` files.)* |

---

## 5. Git Staging Investigation Summary & Full Staged Path Inventory

Full read-only investigation results are recorded in [stage4_cls02_unexpected_git_staging_investigation.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls02_unexpected_git_staging_investigation.md).

- **Summary Verdict:** All `28` staged entries (`7` `M`, `21` `A`; `28 files changed, 9103 insertions(+), 103 deletions(-)`) match previously verified working-tree files across **Phase 4.2** (`14`), **CLS-01** (`3`), **Stage 4 Final Evidence Review** (`1`), and **CLS-02 Part 2** (`10`).
- **Timing & Safety:** `.git/index` was written at `2026-12-25 19:09:36` (`13:39:36 UTC`) — between completion of the Migration `#42` security review (`19:03:21`) and creation of the `4` runtime verification output files (`19:12:07`–`19:13:14`). Staged blobs match prior immutable SHA-256 digests verbatim, with zero unrelated files or secrets staged.
- **Post-remediation `git status --short`:** `.git/index` remains untouched (`28` staged entries); `#40`, `#41`, and `#42` now show `AM` (pre-remediation `A` in index + remediated `M` in working tree), while the `25` other staged entries remain `A` or `M`.

### Full Inventory of All `28` Staged Paths

| # | Index Status | Path | Scope |
| ---: | :---: | :--- | :--- |
| 1 | `A` | `.github/workflows/reconcile_account_deletions.yml` | Phase 4.2 |
| 2 | `A` | `docs/stage4/stage4_cls02_part2_admin_user_reports_implementation_plan.md` | CLS-02 Part 2 |
| 3 | `A` | `docs/stage4/stage4_final_evidence_and_working_tree_review.md` | Stage 4 Review |
| 4 | `A` | `docs/stage4/stage4_phase4_1_live_gotrue_acceptance_report.md` | CLS-01 |
| 5 | `A` | `docs/stage4/stage4_phase4_1_live_gotrue_execution_matrix.json` | CLS-01 |
| 6 | `A` | `docs/stage4/stage4_phase4_2_def03_def04_execution_matrix.json` | Phase 4.2 |
| 7 | `A` | `docs/stage4/stage4_phase4_2_def03_def04_remediation_report.md` | Phase 4.2 |
| 8 | `M` | `docs/stage4/stage4_phase4_2_deletion_lifecycle_and_retention_design.md` | Phase 4.2 |
| 9 | `A` | `docs/stage4/stage4_phase4_2_runtime_execution_matrix.json` | Phase 4.2 |
| 10 | `A` | `docs/stage4/stage4_phase4_2_runtime_verification_report.md` | Phase 4.2 |
| 11 | `A` | `docs/stage4/stage4_phase4_3_migration40_independent_security_review.md` | CLS-02 Part 2 |
| 12 | `A` | `docs/stage4/stage4_phase4_3_migration40_remediation_report.md` | CLS-02 Part 2 |
| 13 | `A` | `docs/stage4/stage4_phase4_3_migration41_independent_security_review.md` | CLS-02 Part 2 |
| 14 | `A` | `docs/stage4/stage4_phase4_3_migration42_independent_security_review.md` | CLS-02 Part 2 |
| 15 | `A` | `docs/stage4/stage4_phase4_3_pre_runtime_hardening_report.md` | CLS-02 Part 2 |
| 16 | `M` | `lib/features/identity/presentation/account_deletion_provider.dart` | Phase 4.2 |
| 17 | `M` | `lib/features/identity/presentation/delete_account_screen.dart` | Phase 4.2 |
| 18 | `M` | `supabase/functions/reconcile-account-deletions/handler.ts` | Phase 4.2 |
| 19 | `M` | `supabase/functions/reconcile-account-deletions/handler_test.ts` | Phase 4.2 |
| 20 | `M` | `supabase/functions/reconcile-account-deletions/index.ts` | Phase 4.2 |
| 21 | `A` | `supabase/migrations/20261225120000_phase4_2_def03_def04_remediation.sql` | Phase 4.2 (`#39`) |
| 22 | `AM` | `supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql` | CLS-02 Part 2 (`#40`, remediated in working tree) |
| 23 | `AM` | `supabase/migrations/20261226140000_phase4_3_migration40_security_remediation.sql` | CLS-02 Part 2 (`#41`, remediated in working tree) |
| 24 | `AM` | `supabase/migrations/20261226160000_phase4_3_r02_messages_allocation_alignment.sql` | CLS-02 Part 2 (`#42`, remediated in working tree) |
| 25 | `A` | `supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql` | CLS-02 Part 2 |
| 26 | `A` | `supabase/tests/verify_stage4_phase4_1_gotrue_onboarding_mfa.ps1` | CLS-01 |
| 27 | `A` | `supabase/tests/verify_stage4_phase4_2_def03_def04.sql` | Phase 4.2 |
| 28 | `M` | `test/features/identity/account_deletion_test.dart` | Phase 4.2 |

---

## 6. Existing Working-Tree Preservation

- **Preserved untouched:** All `7` pre-existing tracked Phase 4.2 modifications, all `21` previously untracked/staged files (except the `7` surgical lines in `#40`–`#42`), and all `4` runtime-verification untracked files (`stage4_phase4_3_cls02_runtime_verification_report.md`, `stage4_phase4_3_cls02_runtime_execution_matrix.json`, `verify_stage4_cls02_part2_gotrue_aal2.ps1`, `verify_stage4_cls02_part2_concurrency.ps1`).
- **New untracked deliverables added by this remediation:**
  - [stage4_cls02_unexpected_git_staging_investigation.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls02_unexpected_git_staging_investigation.md)
  - [stage4_cls02_postgres_42883_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls02_postgres_42883_remediation_report.md)
- **Zero Flutter files modified.**

---

## 7. Remaining Runtime Verification Requirements

Per remediation instructions, runtime verification was **not** restarted yet. Once authorized, re-run the full isolated `lex_cls02_*` runtime suite (`PostgreSQL 17.12` + `GoTrue v2.199.0` + `PostgREST v16.6` + `Kong 2.8.1`):

1. **Full `42 / 42` chronological migration replay** with `psql -v ON_ERROR_STOP=1` (`#01`–`#42`).
2. **CLS-02 Part 2 SQL suite (`D1–D6`)** via `supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql`.
3. **Live GoTrue HTTP `AAL1`/`AAL2` & revocation E2E** via `supabase/tests/verify_stage4_cls02_part2_gotrue_aal2.ps1`.
4. **Two-session PostgreSQL 17.12 concurrency suite** via `supabase/tests/verify_stage4_cls02_part2_concurrency.ps1`.
5. **Queue `EXPLAIN (ANALYZE, BUFFERS)` verification** across `priority_desc`, `newest`, `oldest`, category filters, and cursor pagination.
6. **Regression sweeps** (`CLS-01`, `M1`/`M2`/`M6`, Day 6–7, Phase 4.2 SQL & Deno suites), followed by container log secret audit and full `lex_cls02_*` cleanup.
7. **Git index hygiene (owner decision at `CLS-03`):** Because `.git/index` currently holds pre-remediation blobs for `#40`–`#42` alongside the `25` other staged paths, review and re-stage/unstage deliberately before any `CLS-03` commit.
