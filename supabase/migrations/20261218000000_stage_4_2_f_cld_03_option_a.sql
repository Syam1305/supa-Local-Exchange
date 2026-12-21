-- =============================================================================
-- REVIEW DRAFT ONLY — DO NOT PLACE IN supabase/migrations/ OR DEPLOY YET
-- Proposal: F-CLD-03 Remediation (Recommended Option A)
-- Target:   Harden public.is_blocked_pair(UUID, UUID) & messages RLS policy
-- =============================================================================
-- Security Properties:
-- 1. Revokes direct EXECUTE on public.is_blocked_pair(UUID, UUID) from PUBLIC,
--    anon, and authenticated, eliminating both third-party (B, C) probing and
--    unsolicited (caller, victim) probing over PostgREST (/rest/v1/rpc/...).
-- 2. Moves underlying user_blocks pair lookup into non-exposed schema
--    `private.is_blocked_pair(UUID, UUID)` (outside PostgREST PGRST_DB_SCHEMAS).
-- 3. Replaces direct RLS dependency in `messages_insert_active_non_blocked`
--    with participant-scoped `public.is_conversation_pair_unblocked(UUID)`,
--    which fails closed (`false`) unless caller is a member of an active
--    conversation.
-- 4. Preserves all 6 postgres-owned SECURITY DEFINER workflow RPCs cleanly
--    without rewriting idempotency/locking/PostGIS logic.
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS private;

REVOKE ALL ON SCHEMA private FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA private TO postgres, service_role;

CREATE OR REPLACE FUNCTION private.is_blocked_pair(
    p_user_a UUID,
    p_user_b UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $function$
    SELECT CASE
        WHEN p_user_a IS NULL OR p_user_b IS NULL THEN false
        ELSE EXISTS (
            SELECT 1
            FROM public.user_blocks AS ub
            WHERE (ub.blocker_user_id = p_user_a AND ub.blocked_user_id = p_user_b)
               OR (ub.blocker_user_id = p_user_b AND ub.blocked_user_id = p_user_a)
        )
    END;
$function$;

REVOKE ALL ON FUNCTION private.is_blocked_pair(UUID, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.is_blocked_pair(UUID, UUID) TO postgres, service_role;

CREATE OR REPLACE FUNCTION public.is_blocked_pair(
    p_user_a UUID,
    p_user_b UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, private, public, extensions
AS $function$
    SELECT private.is_blocked_pair(p_user_a, p_user_b);
$function$;

REVOKE ALL ON FUNCTION public.is_blocked_pair(UUID, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.is_blocked_pair(UUID, UUID) TO service_role;

CREATE OR REPLACE FUNCTION public.is_conversation_pair_unblocked(
    p_conversation_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, private, public, extensions
AS $function$
    SELECT CASE
        WHEN p_conversation_id IS NULL THEN false
        WHEN NOT public.is_active_platform_user() THEN false
        ELSE EXISTS (
            SELECT 1
            FROM public.conversation_participants AS cp
            JOIN public.conversations AS c
              ON c.id = cp.conversation_id
            JOIN public.match_allocations AS ma
              ON ma.id = c.allocation_id
            WHERE cp.conversation_id = p_conversation_id
              AND cp.user_id = public.current_platform_user_id()
              AND c.status = 'active'
              AND NOT private.is_blocked_pair(
                  ma.cash_provider_user_id,
                  ma.upi_provider_user_id
              )
        )
    END;
$function$;

REVOKE ALL ON FUNCTION public.is_conversation_pair_unblocked(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_conversation_pair_unblocked(UUID) TO authenticated, service_role;

DROP POLICY IF EXISTS messages_insert_active_non_blocked ON public.messages;

CREATE POLICY messages_insert_active_non_blocked
    ON public.messages FOR INSERT TO authenticated
    WITH CHECK (
        sender_user_id = public.current_platform_user_id()
        AND public.is_active_platform_user()
        AND public.is_conversation_participant(conversation_id)
        AND public.is_conversation_pair_unblocked(conversation_id)
    );
