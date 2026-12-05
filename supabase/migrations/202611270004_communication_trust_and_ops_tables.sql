-- Stage 2 Migration 0004: Domain 5 (Communication), Domain 6 (Trust & Safety),
-- Domain 7 (Notifications, Idempotency & Auditing), and updated_at Triggers
-- Tables 12-25 of 25

-- ============================================================================
-- 12. conversations
-- ============================================================================
CREATE TABLE public.conversations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    allocation_id UUID NOT NULL UNIQUE REFERENCES public.match_allocations(id) ON DELETE CASCADE,
    status TEXT NOT NULL DEFAULT 'active' CHECK (
        status IN ('active', 'read_only', 'closed', 'blocked')
    ),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================================================
-- 13. conversation_participants
-- ============================================================================
CREATE TABLE public.conversation_participants (
    conversation_id UUID NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    joined_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_read_at TIMESTAMPTZ NULL,
    is_muted BOOLEAN NOT NULL DEFAULT false,
    PRIMARY KEY (conversation_id, user_id)
);

CREATE INDEX idx_conversation_participants_user
    ON public.conversation_participants (user_id);

-- ============================================================================
-- 14. messages
-- ============================================================================
CREATE TABLE public.messages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    conversation_id UUID NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
    sender_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    body_text TEXT NOT NULL CHECK (char_length(body_text) BETWEEN 1 AND 2000),
    client_message_id UUID NOT NULL,
    deleted_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT uq_messages_idempotent UNIQUE (conversation_id, sender_user_id, client_message_id)
);

CREATE INDEX idx_messages_conversation_created
    ON public.messages (conversation_id, created_at DESC);

-- ============================================================================
-- 15. call_sessions
-- ============================================================================
CREATE TABLE public.call_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    allocation_id UUID NOT NULL REFERENCES public.match_allocations(id) ON DELETE CASCADE,
    conversation_id UUID NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
    livekit_room_name VARCHAR(128) NOT NULL UNIQUE,
    initiated_by_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    status TEXT NOT NULL DEFAULT 'initiated' CHECK (
        status IN ('initiated', 'ringing', 'active', 'ended', 'failed', 'terminated_by_system')
    ),
    started_at TIMESTAMPTZ NULL,
    ended_at TIMESTAMPTZ NULL,
    duration_seconds INT NULL CHECK (duration_seconds IS NULL OR duration_seconds >= 0),
    end_reason TEXT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_call_sessions_allocation_created
    ON public.call_sessions (allocation_id, created_at DESC);

-- ============================================================================
-- 16. call_participants
-- ============================================================================
CREATE TABLE public.call_participants (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    call_session_id UUID NOT NULL REFERENCES public.call_sessions(id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    livekit_identity VARCHAR(64) NOT NULL,
    token_issued_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    token_expires_at TIMESTAMPTZ NOT NULL,
    joined_at TIMESTAMPTZ NULL,
    left_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT uq_call_participants_session_user UNIQUE (call_session_id, user_id)
);

-- ============================================================================
-- 17. reputation_events
-- ============================================================================
CREATE TABLE public.reputation_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    allocation_id UUID NULL REFERENCES public.match_allocations(id) ON DELETE SET NULL,
    event_type TEXT NOT NULL CHECK (
        event_type IN (
            'exchange_completed',
            'post_reservation_cancellation',
            'late_cancellation',
            'moderation_confirmed_violation',
            'appeal_reversal'
        )
    ),
    is_verified_platform_event BOOLEAN NOT NULL DEFAULT true,
    delta_completed INT NOT NULL DEFAULT 0,
    delta_cancelled INT NOT NULL DEFAULT 0,
    delta_disputed INT NOT NULL DEFAULT 0,
    reversed_by_event_id UUID NULL REFERENCES public.reputation_events(id) ON DELETE SET NULL,
    notes TEXT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_reputation_events_user_created
    ON public.reputation_events (user_id, created_at DESC);

-- ============================================================================
-- 18. user_blocks
-- ============================================================================
CREATE TABLE public.user_blocks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    blocker_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    blocked_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    reason VARCHAR(200) NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_user_blocks_distinct CHECK (blocker_user_id <> blocked_user_id),
    CONSTRAINT uq_user_blocks_pair UNIQUE (blocker_user_id, blocked_user_id)
);

-- ============================================================================
-- 19. user_reports
-- ============================================================================
CREATE TABLE public.user_reports (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    reporter_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    reported_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    allocation_id UUID NULL REFERENCES public.match_allocations(id) ON DELETE SET NULL,
    conversation_id UUID NULL REFERENCES public.conversations(id) ON DELETE SET NULL,
    category TEXT NOT NULL CHECK (
        category IN (
            'no_show',
            'harassment',
            'suspected_fraud',
            'unsafe_location',
            'off_platform_solicitation',
            'other'
        )
    ),
    description TEXT NOT NULL CHECK (char_length(description) BETWEEN 10 AND 2000),
    evidence_refs_jsonb JSONB NOT NULL DEFAULT '{}'::jsonb,
    status TEXT NOT NULL DEFAULT 'submitted' CHECK (
        status IN (
            'submitted',
            'under_review',
            'resolved_action_taken',
            'resolved_dismissed',
            'appealed'
        )
    ),
    reviewed_by_admin_id UUID NULL REFERENCES public.platform_users(id) ON DELETE SET NULL,
    resolution_notes TEXT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_user_reports_distinct CHECK (reporter_user_id <> reported_user_id)
);

-- ============================================================================
-- 20. disputes
-- ============================================================================
CREATE TABLE public.disputes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    allocation_id UUID NOT NULL UNIQUE REFERENCES public.match_allocations(id) ON DELETE RESTRICT,
    opened_by_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    reason_code TEXT NOT NULL CHECK (
        reason_code IN (
            'counterparty_unresponsive_after_confirmation',
            'amount_mismatch',
            'counterparty_no_show',
            'safety_incident',
            'other'
        )
    ),
    description TEXT NOT NULL CHECK (char_length(description) BETWEEN 10 AND 2000),
    status TEXT NOT NULL DEFAULT 'open' CHECK (
        status IN (
            'open',
            'under_review',
            'resolved_completed',
            'resolved_cancelled',
            'appealed',
            'closed'
        )
    ),
    resolution_summary TEXT NULL,
    resolved_by_admin_id UUID NULL REFERENCES public.platform_users(id) ON DELETE SET NULL,
    resolved_at TIMESTAMPTZ NULL,
    appeal_notes TEXT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================================================
-- 21. appeals
-- ============================================================================
CREATE TABLE public.appeals (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    target_type TEXT NOT NULL CHECK (
        target_type IN ('suspension', 'user_report', 'dispute', 'reputation_event')
    ),
    target_id UUID NOT NULL,
    reason TEXT NOT NULL CHECK (char_length(trim(reason)) BETWEEN 10 AND 2000),
    status TEXT NOT NULL DEFAULT 'submitted' CHECK (
        status IN ('submitted', 'under_review', 'upheld', 'overturned')
    ),
    reviewed_by_admin_id UUID NULL REFERENCES public.platform_users(id) ON DELETE SET NULL,
    decision_notes TEXT NULL,
    reviewed_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_appeals_user_created
    ON public.appeals (user_id, created_at DESC);

CREATE INDEX idx_appeals_status_created
    ON public.appeals (status, created_at ASC);

-- ============================================================================
-- 22. device_tokens
-- ============================================================================
CREATE TABLE public.device_tokens (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    fcm_token TEXT NOT NULL UNIQUE,
    platform TEXT NOT NULL CHECK (platform IN ('android', 'ios')),
    device_label VARCHAR(80) NULL,
    is_active BOOLEAN NOT NULL DEFAULT true,
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_device_tokens_user_active
    ON public.device_tokens (user_id)
    WHERE is_active = true;

-- ============================================================================
-- 23. notification_events
-- ============================================================================
CREATE TABLE public.notification_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    recipient_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    event_type TEXT NOT NULL,
    title VARCHAR(120) NOT NULL,
    body VARCHAR(240) NOT NULL,
    payload_jsonb JSONB NOT NULL DEFAULT '{}'::jsonb,
    dedup_key TEXT NULL UNIQUE,
    delivery_status TEXT NOT NULL DEFAULT 'pending' CHECK (
        delivery_status IN ('pending', 'sent', 'failed', 'skipped_no_token')
    ),
    read_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_notification_events_recipient_created
    ON public.notification_events (recipient_user_id, created_at DESC);

-- ============================================================================
-- 24. idempotency_keys
-- ============================================================================
CREATE TABLE public.idempotency_keys (
    user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    operation_name TEXT NOT NULL,
    idempotency_key UUID NOT NULL,
    request_hash TEXT NOT NULL,
    response_payload JSONB NULL,
    status TEXT NOT NULL DEFAULT 'in_progress' CHECK (
        status IN ('in_progress', 'completed', 'failed')
    ),
    expires_at TIMESTAMPTZ NOT NULL DEFAULT (now() + interval '24 hours'),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, operation_name, idempotency_key)
);

CREATE INDEX idx_idempotency_keys_expires_at
    ON public.idempotency_keys (expires_at);

-- ============================================================================
-- 25. audit_logs
-- ============================================================================
CREATE TABLE public.audit_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    actor_user_id UUID NULL REFERENCES public.platform_users(id) ON DELETE SET NULL,
    actor_role TEXT NOT NULL,
    action TEXT NOT NULL,
    target_table TEXT NOT NULL,
    target_id UUID NULL,
    request_id UUID NULL,
    metadata_jsonb JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_audit_logs_target
    ON public.audit_logs (target_table, target_id);

CREATE INDEX idx_audit_logs_actor_created
    ON public.audit_logs (actor_user_id, created_at DESC);

-- ============================================================================
-- updated_at triggers (only on mutable tables carrying updated_at)
-- ============================================================================
CREATE TRIGGER trg_platform_users_updated_at
    BEFORE UPDATE ON public.platform_users
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_user_profiles_updated_at
    BEFORE UPDATE ON public.user_profiles
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_verification_records_updated_at
    BEFORE UPDATE ON public.verification_records
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_liquidity_intents_updated_at
    BEFORE UPDATE ON public.liquidity_intents
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_match_requests_updated_at
    BEFORE UPDATE ON public.match_requests
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_match_allocations_updated_at
    BEFORE UPDATE ON public.match_allocations
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_exchange_sessions_updated_at
    BEFORE UPDATE ON public.exchange_sessions
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_temporary_location_shares_updated_at
    BEFORE UPDATE ON public.temporary_location_shares
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_conversations_updated_at
    BEFORE UPDATE ON public.conversations
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_user_reports_updated_at
    BEFORE UPDATE ON public.user_reports
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_disputes_updated_at
    BEFORE UPDATE ON public.disputes
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_appeals_updated_at
    BEFORE UPDATE ON public.appeals
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER trg_device_tokens_updated_at
    BEFORE UPDATE ON public.device_tokens
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
