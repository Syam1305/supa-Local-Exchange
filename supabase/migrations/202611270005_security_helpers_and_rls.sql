-- Stage 2 Migration 0005: Hardened Security Helpers, Minimal Health Ping & 25-Table RLS
-- Authoritative baseline: docs/security/RLS_POLICIES.md & docs/security/SECURITY_ARCHITECTURE.md

-- ============================================================================
-- 1. Revoke default public/anon table access across all 25 domain tables
-- ============================================================================
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, anon;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC, anon;

-- ============================================================================
-- 2. Hardened SECURITY DEFINER helper functions
--    Rule: SET search_path = pg_catalog, public, extensions (NEVER pg_temp)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.current_platform_user_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT pu.id
    FROM public.platform_users AS pu
    WHERE pu.auth_user_id = auth.uid()
    LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.is_active_platform_user()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.platform_users AS pu
        WHERE pu.auth_user_id = auth.uid()
          AND pu.account_status = 'active'
    );
$$;

CREATE OR REPLACE FUNCTION public.is_moderator_or_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.platform_users AS pu
        WHERE pu.auth_user_id = auth.uid()
          AND pu.account_status = 'active'
          AND pu.role IN ('moderator', 'admin')
    );
$$;

CREATE OR REPLACE FUNCTION public.is_admin_user()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.platform_users AS pu
        WHERE pu.auth_user_id = auth.uid()
          AND pu.account_status = 'active'
          AND pu.role = 'admin'
    );
$$;

CREATE OR REPLACE FUNCTION public.is_blocked_pair(p_user_a UUID, p_user_b UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.user_blocks AS ub
        WHERE (ub.blocker_user_id = p_user_a AND ub.blocked_user_id = p_user_b)
           OR (ub.blocker_user_id = p_user_b AND ub.blocked_user_id = p_user_a)
    );
$$;

CREATE OR REPLACE FUNCTION public.is_allocation_participant(p_allocation_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.match_allocations AS ma
        WHERE ma.id = p_allocation_id
          AND public.current_platform_user_id() IN (
              ma.cash_provider_user_id,
              ma.upi_provider_user_id
          )
    );
$$;

CREATE OR REPLACE FUNCTION public.is_exchange_session_participant(p_session_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.exchange_sessions AS es
        JOIN public.match_allocations AS ma ON ma.id = es.allocation_id
        WHERE es.id = p_session_id
          AND public.current_platform_user_id() IN (
              ma.cash_provider_user_id,
              ma.upi_provider_user_id
          )
    );
$$;

CREATE OR REPLACE FUNCTION public.is_conversation_participant(p_conversation_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.conversation_participants AS cp
        WHERE cp.conversation_id = p_conversation_id
          AND cp.user_id = public.current_platform_user_id()
    );
$$;

REVOKE ALL ON FUNCTION public.current_platform_user_id() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_active_platform_user() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_moderator_or_admin() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_admin_user() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_blocked_pair(UUID, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_allocation_participant(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_exchange_session_participant(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_conversation_participant(UUID) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.current_platform_user_id() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_active_platform_user() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_moderator_or_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_admin_user() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_blocked_pair(UUID, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_allocation_participant(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_exchange_session_participant(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_conversation_participant(UUID) TO authenticated;

-- ============================================================================
-- 3. Minimal Stage 2 Backend Health Ping (no domain table access granted to anon)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.health_ping()
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog, public
AS $$
    SELECT pg_catalog.jsonb_build_object(
        'ok', true,
        'service', 'local_exchange',
        'postgis_available', EXISTS (
            SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'postgis'
        )
    );
$$;

REVOKE ALL ON FUNCTION public.health_ping() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.health_ping() TO anon, authenticated;

-- ============================================================================
-- 4. Enable Row Level Security on all 25 tables
-- ============================================================================
ALTER TABLE public.platform_users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.verification_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.liquidity_intents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.intent_status_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.match_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.match_allocations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.match_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exchange_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.location_proposals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.temporary_location_shares ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.conversations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.conversation_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.call_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.call_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reputation_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_blocks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.disputes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.appeals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.idempotency_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;

-- ============================================================================
-- 5. Least-Privilege Table & Column Grants for authenticated
-- ============================================================================
GRANT SELECT ON public.platform_users TO authenticated;
GRANT SELECT ON public.user_profiles TO authenticated;
GRANT SELECT ON public.verification_records TO authenticated;
GRANT SELECT ON public.liquidity_intents TO authenticated;
GRANT SELECT ON public.intent_status_history TO authenticated;
GRANT SELECT ON public.match_requests TO authenticated;
GRANT SELECT ON public.match_allocations TO authenticated;
GRANT SELECT ON public.match_events TO authenticated;
GRANT SELECT ON public.exchange_sessions TO authenticated;
GRANT SELECT ON public.location_proposals TO authenticated;
GRANT SELECT ON public.temporary_location_shares TO authenticated;
GRANT SELECT ON public.conversations TO authenticated;
GRANT SELECT ON public.conversation_participants TO authenticated;
GRANT UPDATE (last_read_at, is_muted) ON public.conversation_participants TO authenticated;
GRANT SELECT, INSERT ON public.messages TO authenticated;
GRANT UPDATE (deleted_at) ON public.messages TO authenticated;
GRANT SELECT ON public.call_sessions TO authenticated;
GRANT SELECT ON public.call_participants TO authenticated;
GRANT SELECT ON public.reputation_events TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.user_blocks TO authenticated;
GRANT SELECT, INSERT ON public.user_reports TO authenticated;
GRANT SELECT ON public.disputes TO authenticated;
GRANT SELECT ON public.appeals TO authenticated;
GRANT SELECT, DELETE ON public.device_tokens TO authenticated;
GRANT SELECT ON public.notification_events TO authenticated;
GRANT UPDATE (read_at) ON public.notification_events TO authenticated;
-- idempotency_keys: ZERO client privileges
GRANT SELECT ON public.audit_logs TO authenticated;

-- ============================================================================
-- 6. Concrete RLS Policies across all 25 tables
-- ============================================================================

-- 1. platform_users
CREATE POLICY platform_users_select_own_or_mod
    ON public.platform_users FOR SELECT TO authenticated
    USING (auth_user_id = auth.uid() OR public.is_moderator_or_admin());

-- 2. user_profiles (owner or mod/admin only; counterparty projection via RPCs)
CREATE POLICY user_profiles_select_own_or_mod
    ON public.user_profiles FOR SELECT TO authenticated
    USING (user_id = public.current_platform_user_id() OR public.is_moderator_or_admin());

-- 3. verification_records
CREATE POLICY verification_records_select_own_or_admin
    ON public.verification_records FOR SELECT TO authenticated
    USING (user_id = public.current_platform_user_id() OR public.is_admin_user());

-- 4. liquidity_intents (owner-only direct SELECT; discovery/counterparty via RPCs)
CREATE POLICY liquidity_intents_select_owner_or_mod
    ON public.liquidity_intents FOR SELECT TO authenticated
    USING (owner_user_id = public.current_platform_user_id() OR public.is_moderator_or_admin());

-- 5. intent_status_history
CREATE POLICY intent_status_history_select_owner_or_mod
    ON public.intent_status_history FOR SELECT TO authenticated
    USING (
        EXISTS (
            SELECT 1 FROM public.liquidity_intents AS li
            WHERE li.id = intent_status_history.intent_id
              AND li.owner_user_id = public.current_platform_user_id()
        )
        OR public.is_moderator_or_admin()
    );

-- 6. match_requests
CREATE POLICY match_requests_select_participants
    ON public.match_requests FOR SELECT TO authenticated
    USING (
        public.current_platform_user_id() IN (requester_user_id, target_user_id)
        OR public.is_moderator_or_admin()
    );

-- 7. match_allocations
CREATE POLICY match_allocations_select_participants_or_mod
    ON public.match_allocations FOR SELECT TO authenticated
    USING (
        public.current_platform_user_id() IN (cash_provider_user_id, upi_provider_user_id)
        OR public.is_moderator_or_admin()
    );

-- 8. match_events
CREATE POLICY match_events_select_participants_or_mod
    ON public.match_events FOR SELECT TO authenticated
    USING (
        (allocation_id IS NOT NULL AND public.is_allocation_participant(allocation_id))
        OR (
            match_request_id IS NOT NULL AND EXISTS (
                SELECT 1 FROM public.match_requests AS mr
                WHERE mr.id = match_events.match_request_id
                  AND public.current_platform_user_id() IN (mr.requester_user_id, mr.target_user_id)
            )
        )
        OR public.is_moderator_or_admin()
    );

-- 9. exchange_sessions
CREATE POLICY exchange_sessions_select_participants_or_mod
    ON public.exchange_sessions FOR SELECT TO authenticated
    USING (public.is_allocation_participant(allocation_id) OR public.is_moderator_or_admin());

-- 10. location_proposals
CREATE POLICY location_proposals_select_participants_or_mod
    ON public.location_proposals FOR SELECT TO authenticated
    USING (public.is_exchange_session_participant(exchange_session_id) OR public.is_moderator_or_admin());

-- 11. temporary_location_shares (recipient sees ONLY while active, unexpired, unrevoked)
CREATE POLICY temp_location_shares_select_scoped
    ON public.temporary_location_shares FOR SELECT TO authenticated
    USING (
        sharer_user_id = public.current_platform_user_id()
        OR (
            recipient_user_id = public.current_platform_user_id()
            AND status = 'active'
            AND expires_at > pg_catalog.now()
            AND revoked_at IS NULL
        )
    );

-- 12. conversations
CREATE POLICY conversations_select_participant_or_reported_mod
    ON public.conversations FOR SELECT TO authenticated
    USING (
        public.is_conversation_participant(id)
        OR (
            public.is_moderator_or_admin()
            AND (
                EXISTS (
                    SELECT 1 FROM public.disputes AS d
                    WHERE d.allocation_id = conversations.allocation_id
                      AND d.status IN ('open', 'under_review', 'appealed')
                )
                OR EXISTS (
                    SELECT 1 FROM public.user_reports AS ur
                    WHERE ur.conversation_id = conversations.id
                      AND ur.status IN ('submitted', 'under_review', 'appealed')
                )
            )
        )
    );

-- 13. conversation_participants
CREATE POLICY conversation_participants_select_members
    ON public.conversation_participants FOR SELECT TO authenticated
    USING (public.is_conversation_participant(conversation_id));

CREATE POLICY conversation_participants_update_own
    ON public.conversation_participants FOR UPDATE TO authenticated
    USING (user_id = public.current_platform_user_id())
    WITH CHECK (user_id = public.current_platform_user_id());

-- 14. messages
CREATE POLICY messages_select_participant
    ON public.messages FOR SELECT TO authenticated
    USING (public.is_conversation_participant(conversation_id));

CREATE POLICY messages_insert_active_non_blocked
    ON public.messages FOR INSERT TO authenticated
    WITH CHECK (
        sender_user_id = public.current_platform_user_id()
        AND public.is_active_platform_user()
        AND public.is_conversation_participant(conversation_id)
        AND EXISTS (
            SELECT 1
            FROM public.conversations AS c
            JOIN public.match_allocations AS ma ON ma.id = c.allocation_id
            WHERE c.id = messages.conversation_id
              AND c.status = 'active'
              AND NOT public.is_blocked_pair(ma.cash_provider_user_id, ma.upi_provider_user_id)
        )
    );

CREATE POLICY messages_update_soft_delete_own
    ON public.messages FOR UPDATE TO authenticated
    USING (sender_user_id = public.current_platform_user_id())
    WITH CHECK (sender_user_id = public.current_platform_user_id());

-- 15. call_sessions
CREATE POLICY call_sessions_select_participant
    ON public.call_sessions FOR SELECT TO authenticated
    USING (public.is_allocation_participant(allocation_id));

-- 16. call_participants
CREATE POLICY call_participants_select_session_member
    ON public.call_participants FOR SELECT TO authenticated
    USING (
        EXISTS (
            SELECT 1 FROM public.call_sessions AS cs
            WHERE cs.id = call_participants.call_session_id
              AND public.is_allocation_participant(cs.allocation_id)
        )
    );

-- 17. reputation_events
CREATE POLICY reputation_events_select_own_or_mod
    ON public.reputation_events FOR SELECT TO authenticated
    USING (user_id = public.current_platform_user_id() OR public.is_moderator_or_admin());

-- 18. user_blocks (blocked user NEVER sees block rows)
CREATE POLICY user_blocks_select_blocker
    ON public.user_blocks FOR SELECT TO authenticated
    USING (blocker_user_id = public.current_platform_user_id());

CREATE POLICY user_blocks_insert_blocker
    ON public.user_blocks FOR INSERT TO authenticated
    WITH CHECK (
        blocker_user_id = public.current_platform_user_id()
        AND blocker_user_id <> blocked_user_id
    );

CREATE POLICY user_blocks_delete_blocker
    ON public.user_blocks FOR DELETE TO authenticated
    USING (blocker_user_id = public.current_platform_user_id());

-- 19. user_reports (reported user CANNOT read report text or reporter identity)
CREATE POLICY user_reports_select_reporter_or_mod
    ON public.user_reports FOR SELECT TO authenticated
    USING (reporter_user_id = public.current_platform_user_id() OR public.is_moderator_or_admin());

CREATE POLICY user_reports_insert_reporter
    ON public.user_reports FOR INSERT TO authenticated
    WITH CHECK (
        reporter_user_id = public.current_platform_user_id()
        AND reporter_user_id <> reported_user_id
        AND public.is_active_platform_user()
    );

-- 20. disputes
CREATE POLICY disputes_select_participants_or_mod
    ON public.disputes FOR SELECT TO authenticated
    USING (public.is_allocation_participant(allocation_id) OR public.is_moderator_or_admin());

-- 21. appeals
CREATE POLICY appeals_select_appellant_or_mod
    ON public.appeals FOR SELECT TO authenticated
    USING (user_id = public.current_platform_user_id() OR public.is_moderator_or_admin());

-- 22. device_tokens
CREATE POLICY device_tokens_select_own
    ON public.device_tokens FOR SELECT TO authenticated
    USING (user_id = public.current_platform_user_id());

CREATE POLICY device_tokens_delete_own
    ON public.device_tokens FOR DELETE TO authenticated
    USING (user_id = public.current_platform_user_id());

-- 23. notification_events
CREATE POLICY notification_events_select_recipient
    ON public.notification_events FOR SELECT TO authenticated
    USING (recipient_user_id = public.current_platform_user_id());

CREATE POLICY notification_events_update_read_own
    ON public.notification_events FOR UPDATE TO authenticated
    USING (recipient_user_id = public.current_platform_user_id())
    WITH CHECK (recipient_user_id = public.current_platform_user_id());

-- 24. idempotency_keys (explicit deny-all policy + zero grants)
CREATE POLICY idempotency_keys_deny_all
    ON public.idempotency_keys FOR ALL TO authenticated
    USING (false)
    WITH CHECK (false);

-- 25. audit_logs
CREATE POLICY audit_logs_select_mod_or_admin
    ON public.audit_logs FOR SELECT TO authenticated
    USING (public.is_moderator_or_admin());
