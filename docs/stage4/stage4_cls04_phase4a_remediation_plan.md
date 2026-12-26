# LocalExchange — CLS-04 Phase 4A: Corrective Remediation Plan & Deployment Decision

**Date:** 2026-12-26  
**Workspace:** `C:\Projects\LocalExchange` (`main` @ `e4427f2e623907dcfd273b2d90879f8139680d5c`)  
**Cloud Project:** `odfnltinkpjwsafvjbon` (unmodified)

---

## 1. Corrective Migration Generated (Unapplied & Uncommitted)

Created via `npx supabase migration new phase4_4_provision_user_phone_verification_hardening` without inventing a timestamp or altering `#01`–`#43`:

- **File:** [20261226132352_phase4_4_provision_user_phone_verification_hardening.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261226132352_phase4_4_provision_user_phone_verification_hardening.sql) (`8,413` bytes, SHA-256 `9DFAD4EF35F23CA54F704260A2DE4BB221EDD5FEDC161717F957573FBC7ACAE4`)
- **Purpose:** Hardens `public.provision_user()` so:
  1. `v_phone_verified := (v_phone_confirmed_at IS NOT NULL AND NULLIF(pg_catalog.btrim(COALESCE(v_auth_phone, '')), '') IS NOT NULL);`
  2. `INSERT INTO public.user_profiles ... ON CONFLICT (user_id) DO UPDATE SET basic_verification_status = 'phone_verified' WHERE public.user_profiles.basic_verification_status = 'unverified' AND EXCLUDED.basic_verification_status = 'phone_verified'` promotes previously `'unverified'` users upon later OTP confirmation while **never downgrading** `'phone_verified'` or `'id_verified'`.
  3. Preserves Migration `#37` `ACCOUNT_DELETED`, `ACCOUNT_PENDING_DELETION`, and `ACCOUNT_SUSPENDED` checks and `REVOKE/GRANT` permissions.
  4. Never fabricates `verification_records` when unconfirmed (`verified_at` records true `v_phone_confirmed_at`).

### Timestamp Ordering Note (`20261226132352` vs `#41`–`#43`)
Because existing migrations `#41`–`#43` carry `20261226140000`–`20261226180000` timestamps while `supabase migration new` executed at real UTC time `13:23:52`, `20261226132352` sorts chronologically between `#40` (`20261226120000`) and `#41` (`20261226140000`).
- **Dependency Audit:** `#40`–`#43` never modify `provision_user()`, `user_profiles`, or `verification_records`, and `#44` (`20261226132352`) depends solely on `#37` (`20261224140000`) identity/deletion schema.
- **Verification:** Replaying all `44` files in exact CLI sort order (`#01`–`#40`, `20261226132352`, `#41`–`#43`) passed `44/44` cleanly in isolated PG 17.12. (If the owner prefers `provision_user` hardening to sort strictly as `#44` *after* `20261226180000`, simply move the SQL into a fresh `supabase migration new` executed after `2026-12-26 18:00:01 UTC`.)

---

## 2. Step 6 — Dependency & Deployment Decision Analysis

### Can `#31`–`#43` Deploy Independently of the Identified Defects?
- `#34` (`20261222180000`) closes live advisory **#37** (`submit_user_report(uuid,...)` exposure).
- `#37` (`20261224140000`) closes live `#06`'s `OR` phone-verification defect, **leaving only** the post-confirmation `'unverified' -> 'phone_verified'` profile-promotion gap closed by `20261226132352`.
- `#40`–`#43` have no functional conflict with `20261226132352`, and `auth_leaked_password_protection` + `auth_rls_initplan` are **non-blocking**.

### Formal Recommendation

**`Remediate first, then deploy all approved migrations`**

1. Review & approve corrective migration [20261226132352_phase4_4_provision_user_phone_verification_hardening.sql](file:///C:/Projects/LocalExchange/supabase/migrations/20261226132352_phase4_4_provision_user_phone_verification_hardening.sql) alongside `#31`–`#43` (total `14` pending local migrations) and commit the approved CLS-04 artifacts per Git governance.
2. When Cloud deployment is authorized:
   - Push all `14` migrations (`#31`–`#43` + `20261226132352`) in one controlled maintenance window per [stage4_cls04_phase2_cloud_deployment_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase2_cloud_deployment_runbook.md).
   - Enable **Leaked Password Protection** in Supabase Auth Dashboard (`odfnltinkpjwsafvjbon`).
   - Deploy the `3` Edge Functions + GitHub Actions secrets (`NBW-01` / `NBW-02`).
   - Track `auth_rls_initplan` (`platform_users_select_own`) and `R-05` as minor post-release optimizations.
