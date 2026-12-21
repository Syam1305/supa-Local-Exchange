# LocalExchange — Stage 4.12: Cloud Execution Safety Checklist

**Date:** 2026-12-20  
**Target Supabase Project:** `odfnltinkpjwsafvjbon` (`APP_ENV=staging`, PostgreSQL `17.12`)  
**Scope:** Mandatory pre-flight, runtime, privilege, and cleanup safety gates before Stage 4.13 execution.

---

## 1. Non-Negotiable Execution Rules

- [ ] **Owner Written Approval Confirmed:** Separate written approval obtained for each gated action class:
  1. Creating/using synthetic staging accounts (`SYNTH-FIX-A`, `SYNTH-FIX-B`, `SYNTH-FIX-C`).
  2. Executing Cloud workflow writes (intents, matches, proposals, `user_blocks`, disputes).
  3. Privileged SQL / `service_role` fixture seeding (`conversations`, `conversation_participants`, `temporary_location_shares`) and privileged cleanup.
  4. Temporary staging moderator/admin provisioning + MFA (`aal2`) + immediate post-test revocation (if Scenario F runs on Cloud instead of local PG 17).
- [ ] **Zero Touch on Existing & Production Data:** Confirm zero operations touch `LEX-MFD6BB`, `LEX-MEFAUF`, owner test accounts, or any production environment (`SUPABASE_URL` must match `https://odfnltinkpjwsafvjbon.supabase.co`, `APP_ENV=staging`).
- [ ] **Fresh Pre-Execution Cloud Backup:** Take and verify a custom-format PostgreSQL `17.12` backup (`pg_dump -Fc` + `pg_restore --list`) immediately before any authorized Stage 4.13 Cloud writes.
- [ ] **Never Put `service_role` or Privileged SQL in Flutter:** All privileged seeding/cleanup runs strictly in an isolated operator admin script/SQL session outside `lib/` and outside Git-tracked files.

---

## 2. Preflight Baseline Verification (Read-Only Before Any Write)

- [ ] Verify linked project ref = `odfnltinkpjwsafvjbon`, `30` applied migrations, `0` pending migrations, `26/26` RLS enabled.
- [ ] Verify `mods = 0` prior to test window (`SELECT count(*) FROM public.platform_users WHERE role IN ('moderator','admin')`).
- [ ] Snapshot baseline row counts for `platform_users`, `liquidity_intents`, `match_requests`, `match_allocations`, `disputes`, `dispute_assignment_history`, `conversations`, `messages`, `temporary_location_shares`, `user_blocks`, and `audit_logs`.
- [ ] Confirm Stage 4.12 local PostgreSQL `17.12` dry-run of the exact test fixture script passes cleanly inside `BEGIN ... ROLLBACK` first.

---

## 3. Data Privacy, Logging & Secret-Handling Gates

- [ ] Never print or store OTPs, passwords, Bearer JWTs, refresh tokens, `service_role` keys, or raw `auth.users` IDs in reports, logs, or JSON matrices.
- [ ] Never print actual latitude/longitude values from `location_proposals` or `temporary_location_shares`; log only redacted placeholders (`[SYNTHETIC_COORD]`) and boolean pass/fail visibility assertions.
- [ ] Mark all synthetic profiles clearly (`display_name` prefixed `[STG-FIX]`) and use dedicated non-personal synthetic coordinates in a designated staging test city/zone.

---

## 4. Cleanup, Immutability & Reversibility Checklist

- [ ] **Never attempt `DELETE`/`UPDATE`/`TRUNCATE` on `audit_logs` or `dispute_assignment_history`** (protected by `42501` immutability triggers).
- [ ] Execute `dispute_assignment_history` (`admin_reassign_*` / `admin_recover_*`) and destructive immutability tests **only in Local PostgreSQL 17.12** unless the owner explicitly approves permanent synthetic history rows in Cloud staging.
- [ ] After Scenario C (`user_blocks`), verify blocker `SYNTH-FIX-A` deletes the test block (`DELETE /rest/v1/user_blocks`) cleanly (`200 []` after unblock, `is_conversation_pair_unblocked` restored to `true`).
- [ ] After Scenarios B/D/E, remove privileged-seeded `temporary_location_shares` and non-disputed synthetic `conversations` (before/without creating `ON DELETE RESTRICT` report/dispute locks), and verify zero orphan shares remain active.
- [ ] Cancel remaining open synthetic intents (`cancel_my_liquidity_intent`) and non-disputed reservations (`cancel_allocation` while `reserved`/`meeting_proposed`), and set synthetic Auth users disabled / `account_status = 'deleted'` or `'suspended'` if accounts are not retained as a standing synthetic QA pool.
- [ ] If Scenario F ran with a temporary Cloud moderator canary, execute `moderator_provisioning_and_revocation_runbook.md` Section 6 immediately (`role = 'user'`, `account_status = 'suspended'`, revoke Auth sessions/TOTP factors) and verify `mods = 0` at closeout.

---

## 5. Post-Test Exit Criteria

- [ ] Re-verify `mods = 0` (zero active Cloud moderator/admin accounts remaining).
- [ ] Verify existing accounts (`LEX-MFD6BB`, `LEX-MEFAUF`, owner accounts) remain untouched (`0` extra intents, blocks, matches, or role changes).
- [ ] Verify zero active synthetic `liquidity_intents`, zero active synthetic `temporary_location_shares`, and zero active synthetic `conversations` remain discoverable.
- [ ] Confirm `flutter analyze` (`0` issues), `flutter test` (`170/170`), and `git --no-pager diff --check` (`exit 0`) remain green.
