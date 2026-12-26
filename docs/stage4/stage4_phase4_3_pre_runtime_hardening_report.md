# LocalExchange — Stage 4 Phase 4.3: CLS-02 Part 2 Pre-Runtime Hardening Report (`R-02` & `R-03`)

**Date:** 2026-12-26  
**Workspace:** `C:\Projects\LocalExchange`  
**Git Baseline Verified:** Branch `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a` (`0` staged files)  
**Target Reference:** [stage4_phase4_3_migration41_independent_security_review.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_phase4_3_migration41_independent_security_review.md)  
**Forward-Only Migration Created:** Migration `#42` ([20261226160000_phase4_3_r02_messages_allocation_alignment.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261226160000_phase4_3_r02_messages_allocation_alignment.sql))  
**Execution Boundary:** Static verification only (no SQL executed against any database, no Docker operations, no Cloud access, no Flutter edits, no Git staging/commits/pushes).

---

## 1. Summary of Pre-Runtime Hardening (`R-02` & `R-03`)

| Finding | Action Taken | Exact Target File | Static Status |
| :--- | :--- | :--- | :--- |
| **R-02** — Allocation alignment parity | Created forward-only Migration `#42` replacing ONLY `public.get_admin_user_report_messages(UUID, INT, TIMESTAMPTZ, UUID)` to match `get_admin_user_report_detail` allocation-to-conversation verification and audit-metadata isolation. | `supabase/migrations/20261226160000_phase4_3_r02_messages_allocation_alignment.sql` (`363` lines) | Completed (Static Verified) |
| **R-03** — Missing negative SQL test cases | Extended `verify_stage4_cls02_part2_admin_user_reports.sql` (`1,066` -> `1,286` lines) with all 6 required behavioral tests (`40P01`, `53100`, `Admin + AAL1` `audit_logs`, `UPDATE public.audit_logs`, allocation/conversation `prior_reports_count` exclusion, and mismatched report/allocation/conversation checks). | `supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql` (`1,286` lines) | Completed (Static Verified) |

---

## 2. Exact Technical Changes

### 2.1 Migration `#42` — `R-02` Allocation Alignment (`20261226160000_phase4_3_r02_messages_allocation_alignment.sql`)

- **Unchanged Earlier Migrations:** Migrations `#01`–`#39`, `#40` (`8DBFEF0FD574AA055564B7227AAA7F7736C419936A4B78AC52804E5C0C401513`), and `#41` (`FB9163A0104D44F9FA0959629BAAC77CE62291D2BFE55D09ACEEE5D30DDF6245`) were **not modified**.
- **Consistent Verification Across `get_admin_user_report_detail` & `get_admin_user_report_messages` (`L103-L148`):**
  1. Resolves optional `v_conv` and `v_alloc` across `v_report.conversation_id`, `v_report.allocation_id`, and `v_conv.allocation_id` identically to `get_admin_user_report_detail` in Migration `#41`.
  2. Verifies **both** `v_report.reporter_user_id` and `v_report.reported_user_id` exist in `public.conversation_participants` for `v_conv.id`.
  3. Enforces allocation-to-conversation alignment when `v_report.allocation_id` is present (`v_report.allocation_id IS NULL OR v_conv.allocation_id IS NULL OR v_conv.allocation_id = v_report.allocation_id`), setting `v_has_verified_conv := false` on mismatch (`public.conversations.allocation_id` is schema-`NOT NULL UNIQUE`).
  4. Preserves entry `private._is_user_report_self_involved(v_caller_user_id, v_report)` denial (`42501 REPORT_ACCESS_DENIED`), D2 deleted-message `body_text = NULL` redaction, D3/D6 UTC windowing, and audit privacy.
  5. Hardens `audit_logs` `'allocation_id'` (`L276-L279`) to `CASE WHEN v_has_verified_conv THEN COALESCE(v_report.allocation_id, v_conv.allocation_id) ELSE v_report.allocation_id END`, preventing an unverified/mismatched conversation's `allocation_id` from entering `audit_logs`.
- **Grants & Post-Conditions:** `SECURITY DEFINER`, `SET search_path = pg_catalog, private, public, extensions`, `REVOKE ALL ... FROM PUBLIC, anon`, `GRANT EXECUTE ... TO authenticated`, plus post-condition `DO $$` block verifying function metadata, grants, and unchanged `public.messages` lockdown (`L328-L362`).

### 2.2 `R-03` SQL Regression Additions (`verify_stage4_cls02_part2_admin_user_reports.sql`)

Added all 6 test scenarios inside the existing rolled-back verification suite:
1. **`deadlock_detected` (`40P01`) propagation (`L860-L883`):** Injects `pg_temp.fail_notif_deadlock()` `BEFORE INSERT ON public.notification_events` and asserts `resolve_user_report` re-raises `deadlock_detected` rather than committing partial success.
2. **Class `53*` resource exhaustion (`53100 disk_full`) propagation (`L885-L908`):** Injects `pg_temp.fail_notif_disk_full()` raising `ERRCODE = '53100'` and asserts `resolve_user_report` aborts with `disk_full`.
3. **Admin + `AAL1` direct `audit_logs` `SELECT` denial (`L1010-L1016`):** Sets Admin A (`auth_admin_a`) to `'aal': 'aal1'` under `SET LOCAL ROLE authenticated` and asserts `0` visible rows across `user_reports` and `disputes`.
4. **Direct `UPDATE public.audit_logs` denial (`L395-L399`, `L421-L425`):** Verifies runtime `UPDATE public.audit_logs` fails with `insufficient_privilege` (`42501`) for both `AAL2` Admin and Ordinary User.
5. **Allocation/conversation-level self-exclusion (`L658-L710`):** Creates real allocation `v_alloc_adm_self` + conversation `v_conv_adm_self` between `Admin A` and `user_third`, seeds report `v_rep_alloc_self` with third-party reporter `mod_a`, verifies `Admin A` is denied direct `detail`/`messages`, and verifies `Admin A` sees `prior_reports_count = 0` on peer report `v_rep_no_conv` while non-self `Admin B` sees `prior_reports_count = 1`.
6. **Mismatched report/allocation/conversation denial (`L712-L775`):** Creates second allocation `v_alloc_pair_2` + conversation `v_conv_pair_2` between the **same** two users (`user_rep`, `user_tgt`) containing `MSG_WRONG_ALLOCATION_SHOULD_NOT_LEAK`, seeds `v_rep_mismatch` pointing `allocation_id = ctx.alloc_1` at `conversation_id = v_conv_pair_2`, and verifies:
   - `get_admin_user_report_detail(v_rep_mismatch)` returns `conversation_summary IS NULL`.
   - `get_admin_user_report_messages(v_rep_mismatch)` returns `has_conversation = false`, `conversation_id IS NULL`, empty `messages = []`, zero leaked text, and `audit_logs` logs `conversation_id IS NULL` + `allocation_id = ctx.alloc_1`.

---

## 3. Static Verification Results & File Checksums

| Check / Artifact | Result / Value |
| :--- | :--- |
| Migration sequence (`42` total) | `20261226120000` (`#40`) -> `20261226140000` (`#41`) -> `20261226160000` (`#42`) |
| `20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql` (`#40`) | Untouched (`SHA-256: 8DBFEF0FD574AA055564B7227AAA7F7736C419936A4B78AC52804E5C0C401513`) |
| `20261226140000_phase4_3_migration40_security_remediation.sql` (`#41`) | Untouched (`SHA-256: FB9163A0104D44F9FA0959629BAAC77CE62291D2BFE55D09ACEEE5D30DDF6245`) |
| `20261226160000_phase4_3_r02_messages_allocation_alignment.sql` (`#42`) | `363` lines, `0` trailing whitespace, balanced `$$=0, $function$=0`, `SHA-256: 25952094B6A8D816A2F0A707191F00C248E1BC8C0E6CC7F02678FF563A3B21C9` |
| `verify_stage4_cls02_part2_admin_user_reports.sql` | `1,286` lines, `0` trailing whitespace, balanced `$$=0, $tf$=0`, `SHA-256: 93ECD1CAC760C93E41632500BE34CD8E15017732CD500D9EAA88B95DF5E138A1` |
| Security markers in `#42` | `SECURITY DEFINER`, `SET search_path = pg_catalog, private, public, extensions`, `REVOKE ALL ... FROM PUBLIC, anon`, `GRANT EXECUTE ... TO authenticated` verified |
| `git diff --check` | Exit code `0` |

---

## 4. Remaining Risks & Next Gate

- **Runtime Execution Pending (`R-01`):** Static hardening only. PostgreSQL `17.12` full `42/42` migration replay, SQL suite execution (`verify_stage4_cls02_part2_admin_user_reports.sql`, `verify_stage4_45_m6_a_authorization_remediation.sql`, `verify_stage4_45_m1_moderator_hardening.sql`), `EXPLAIN (ANALYZE, BUFFERS)` queue plans, two-session concurrency tests, and live GoTrue HTTP OTP/TOTP AAL2 + PostgREST tests remain required in the isolated runtime verification phase.
- **Unmodified Informational Observations:** Legacy `M6-A` `user_reports_select_reporter_or_mod` direct RLS (`20261216150000:L296-L303`, `reported_user_id <> caller` without allocation/conversation check) remains outside CLS-02 Part 2 RPC scope.

---

## 5. Git State

- **Branch / HEAD:** `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a`, `0` staged files.
- **All pre-existing 7 modified tracked Phase 4.2 files and prior untracked files remain preserved.**
- **Only changes in this hardening step:** Created `supabase/migrations/20261226160000_phase4_3_r02_messages_allocation_alignment.sql`, extended `supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql`, and created `docs/stage4/stage4_phase4_3_pre_runtime_hardening_report.md`.
