-- Stage 4 Phase 1 Security Fix: Revoke inherited Supabase default write,
-- TRUNCATE, REFERENCES, and TRIGGER privileges from `authenticated` on Phase 1
-- identity tables so only SELECT (RLS-scoped) and hardened SECURITY DEFINER
-- RPCs (`provision_user`, `update_my_profile`) remain usable.

REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.platform_users,
       public.user_profiles,
       public.verification_records
    FROM authenticated, anon, PUBLIC;
