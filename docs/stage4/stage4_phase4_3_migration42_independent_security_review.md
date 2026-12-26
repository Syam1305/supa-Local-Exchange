# LocalExchange — Independent Security Review: Migration #42 & Pre-Runtime Hardening

**Review Type:** Strictly Read-Only Independent PostgreSQL Security & Correctness Audit  
**Workspace:** `C:\Projects\LocalExchange`  
**Git Baseline Verified:** Branch `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a` (`0` staged files; all pre-existing tracked and untracked files preserved)  
**Final Verdict:** **`ACCEPT FOR ISOLATED RUNTIME VERIFICATION`**

---

## 1. Inspected Artifacts & Cryptographic Baseline

| Artifact | Lines | SHA-256 |
| :--- | ---: | :--- |
| [20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql) (Migration `#40`) | 1,579 | `8DBFEF0FD574AA055564B7227AAA7F7736C419936A4B78AC52804E5C0C401513` |
| [20261226140000_phase4_3_migration40_security_remediation.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261226140000_phase4_3_migration40_security_remediation.sql) (Migration `#41`) | 1,035 | `FB9163A0104D44F9FA0959629BAAC77CE62291D2BFE55D09ACEEE5D30DDF6245` |
| [20261226160000_phase4_3_r02_messages_allocation_alignment.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261226160000_phase4_3_r02_messages_allocation_alignment.sql) (Migration `#42`) | 363 | `25952094B6A8D816A2F0A707191F00C248E1BC8C0E6CC7F02678FF563A3B21C9` |
| [verify_stage4_cls02_part2_admin_user_reports.sql](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql) | 1,286 | `93ECD1CAC760C93E41632500BE34CD8E15017732CD500D9EAA88B95DF5E138A1` |
| [stage4_phase4_3_pre_runtime_hardening_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_phase4_3_pre_runtime_hardening_report.md) | 73 | `E839B46415CC981A5442D964866057E4E19782AD5C622E06A71C3EF1711EEB12` |

> **Verification Boundary:** Strictly read-only static inspection. Zero SQL statements, migrations, Docker containers, or Cloud operations were executed.

---

## 2. Verification Checklist

| Verification Item | Result | Evidence & Technical Verification |
| :--- | :--- | :--- |
| **Migration `#42` scope (intended RPC only)** | **PASS** | Replaces solely `public.get_admin_user_report_messages(UUID, INT, TIMESTAMPTZ, UUID)` ([L38-L326](file:///C:/Projects/LocalExchange/supabase/migrations/20261226160000_phase4_3_r02_messages_allocation_alignment.sql#L38-L326)) plus precondition/post-condition verification blocks. Migrations `#40` and `#41` SHA-256 digests match prior baseline verbatim. |
| **Report / conversation / allocation alignment** | **PASS** | Resolution logic ([L103-L148](file:///C:/Projects/LocalExchange/supabase/migrations/20261226160000_phase4_3_r02_messages_allocation_alignment.sql#L103-L148)) matches `get_admin_user_report_detail` ([Migration #41:L474-L527](file:///C:/Projects/LocalExchange/supabase/migrations/20261226140000_phase4_3_migration40_security_remediation.sql#L474-L527)): loads `v_conv` from `v_report.conversation_id`, loads `v_alloc` from `v_report.allocation_id` (or fallback `v_conv.allocation_id`), derives `v_conv` by `v_alloc.id` if `v_conv` was missing, and enforces `v_report.allocation_id IS NULL OR v_conv.allocation_id IS NULL OR v_conv.allocation_id = v_report.allocation_id`. |
| **Both conversation participants verified** | **PASS** | Requires `EXISTS` in `public.conversation_participants` for both `v_report.reporter_user_id` and `v_report.reported_user_id` (`L132-L142`). |
| **Null allocation cases safe** | **PASS** | Both `allocation_id` & `conversation_id` `NULL` -> `v_has_verified_conv = false` (`messages = []`, `conversation_id = NULL`, audit `'conversation_id': NULL, 'allocation_id': NULL`). `allocation_id IS NULL` + valid `conversation_id` derives `v_alloc` safely while still checking both participants and self-involvement. |
| **Mismatched allocations blocked cleanly** | **PASS** | When `v_report.allocation_id` disagrees with `v_conv.allocation_id` (`NOT NULL UNIQUE` per `202611270004:L10`), `v_has_verified_conv` becomes `false`: returns `has_conversation = false`, `conversation_id = NULL`, `conversation_status = NULL`, `messages = []`, suppresses pre/post-window flags (`L159-L171`), and logs `conversation_id = NULL` and `allocation_id = v_report.allocation_id` (`L275-L279`). |
| **Self-involved reports denied** | **PASS** | Enforces `private._is_user_report_self_involved(v_caller_user_id, v_report)` at entry (`L94-L98`) with uniform `42501 REPORT_ACCESS_DENIED`. |
| **D1–D6 invariants & redacted deleted bodies** | **PASS** | Calls `private._require_cls02_admin_caller()` (active admin + `aal2`, rejects `appealed`); `body_text` becomes `NULL` when `pm.deleted_at IS NOT NULL` (`L231-L234`); UTC boundaries `[created_at - 30 days, COALESCE(resolved_at, now())]` (`L151-L152`) unchanged; `p_limit` clamped `1..100` (`L87`). |
| **Function owner, `SECURITY DEFINER`, `search_path`, grants** | **PASS** | `VOLATILE SECURITY DEFINER`, `SET search_path = pg_catalog, private, public, extensions` (`L46-L48`), `REVOKE ALL ... FROM PUBLIC, anon`, `GRANT EXECUTE ... TO authenticated` (`L328-L331`), runner-owned per repo convention (`#01`–`#41`). |
| **`public.messages` & `disputes` safety** | **PASS** | Zero client privileges on `public.messages` verified in post-conditions (`L355-L361`); `public.disputes` and `audit_logs` policies/triggers untouched. |
| **SQL assertions test genuine behavior** | **PASS** | `R-02`/`R-03` tests ([verify_stage4_cls02_part2_admin_user_reports.sql:L395-L429](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql#L395-L429), [L658-L775](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql#L658-L775), [L860-L908](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql#L860-L908), [L1010-L1016](file:///C:/Projects/LocalExchange/supabase/tests/verify_stage4_cls02_part2_admin_user_reports.sql#L1010-L1016)) genuinely exercise the target paths (mismatched allocation uses the same two users across two distinct allocations so only allocation alignment catches it; allocation-self test uses third-party reporter `mod_a`). |

---

## 3. Remaining Findings, Gaps & Assumptions

1. **`R-01` (`MEDIUM` — Required Runtime Gate):** All 42 migrations and `verify_stage4_cls02_part2_admin_user_reports.sql` remain statically reviewed only (`set_config` JWT GUCs inside a single transaction). Isolated PostgreSQL `17.12` full `42/42` migration replay, SQL test execution (including `M6-A` and `M1` regressions), real `EXPLAIN (ANALYZE, BUFFERS)` queue plans, two-connection lock contention, and live GoTrue HTTP OTP/TOTP AAL2 + PostgREST tests remain mandatory before Cloud promotion.
2. **Design Semantics Note (`INFORMATIONAL` — Soft Denial vs Hard Error on Mismatched Metadata):** When a report references mismatched `allocation_id` vs `conversation_id`, both `get_admin_user_report_detail` and `get_admin_user_report_messages` return the non-conversational report record while hiding all conversation data (`conversation_summary = NULL` / `has_conversation = false, messages = []`). An alternative is raising `42501`/`22023`, though hiding unverified conversation access preserves consistency across missing vs mismatched conversations without breaking triage of the report itself.
3. **Minor Test Environment Assumption (`INFORMATIONAL`):** `R-03 #5` (`L660-L685`) invokes `public.create_my_liquidity_intent` / `create_match_request` as synthetic user `ctx.admin_a` (`update_my_profile` + `active` status), which relies on liquidity intent RPCs allowing admin-role test accounts when active and within the 10-intent cap. Runtime execution will confirm this path cleanly.
4. **Legacy Carry-Forward (`INFORMATIONAL`):** Pre-existing `M6-A` direct `public.user_reports` `SELECT` policy (`20261216150000:L296-L303`, `reported_user_id <> caller` without allocation/conversation checks) remains outside CLS-02 Part 2 RPC scope.

---

## 4. Final Verdict & Git Integrity Confirmation

### Verdict: **`ACCEPT FOR ISOLATED RUNTIME VERIFICATION`**

Migration `#42` cleanly closes **R-02**, the updated SQL test suite satisfies **R-03** without breaking prior assertions, and zero blocking defects remain in static inspection across Migrations `#40`–`#42`. Proceed next to isolated PostgreSQL `17.12` + GoTrue `v2.199.0` runtime verification.

**Git State Confirmed:**
- Branch: `main` @ `4af0fd1fd4b3a0241996b355450af9be72f5443a`, `0` staged files.
- **No existing files were modified during this review;** only [stage4_phase4_3_migration42_independent_security_review.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_phase4_3_migration42_independent_security_review.md) was created, and all existing Phase 4.2, CLS-01, and Phase 4.3 (`#40`–`#42`) files remain preserved intact.
