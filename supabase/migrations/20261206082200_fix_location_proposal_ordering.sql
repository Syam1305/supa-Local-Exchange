-- Stage 4.9 Forward-Only Migration: Deterministic Location Proposal Ordering
--
-- Fixes non-deterministic ordering in `public._build_my_match_request_payload`
-- when multiple `location_proposals` for the same exchange session share an
-- identical `created_at` timestamp (for example within a single transaction).
-- Orders approved and open proposed venues ahead of terminal proposals, with
-- `lp.created_at DESC, lp.id DESC` tiebreakers, while preserving all existing
-- visibility, redaction, SECURITY DEFINER, search_path, and grant rules.

CREATE OR REPLACE FUNCTION public._build_my_match_request_payload(
    p_request_id UUID,
    p_viewer_user_id UUID
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $$
    SELECT pg_catalog.jsonb_build_object(
        'id', mr.id,
        'viewer_role', CASE
            WHEN mr.requester_user_id = p_viewer_user_id THEN 'requester'
            ELSE 'target'
        END,
        'requester_intent_id', mr.requester_intent_id,
        'target_intent_id', mr.target_intent_id,
        'proposed_amount_paise', mr.proposed_amount_paise,
        'status', mr.status,
        'expires_at', mr.expires_at,
        'responded_at', mr.responded_at,
        'created_at', mr.created_at,
        'updated_at', mr.updated_at,
        'requester_have_type', ri.have_type,
        'requester_need_type', ri.need_type,
        'requester_area_label', ri.area_label,
        'target_have_type', ti.have_type,
        'target_need_type', ti.need_type,
        'target_area_label', ti.area_label,
        'counterparty_public_id', cp_pu.public_id,
        'counterparty_display_name', cp_up.display_name,
        'counterparty_preferred_city', cp_up.preferred_city,
        'counterparty_reliability_tier', cp_up.reliability_tier,
        'counterparty_completed_exchanges', cp_up.completed_exchanges_count,
        'allocation', CASE
            WHEN ma.id IS NULL THEN NULL
            ELSE pg_catalog.jsonb_build_object(
                'id', ma.id,
                'allocated_amount_paise', ma.allocated_amount_paise,
                'status', ma.status,
                'cash_provider_intent_id', ma.cash_provider_intent_id,
                'upi_provider_intent_id', ma.upi_provider_intent_id,
                'viewer_is_cash_provider', (ma.cash_provider_user_id = p_viewer_user_id),
                'reserved_at', ma.reserved_at,
                'reservation_expires_at', ma.reservation_expires_at,
                'completed_at', ma.completed_at,
                'cancelled_at', ma.cancelled_at,
                'cancellation_reason', ma.cancellation_reason,
                'cash_provider_confirmed_at', ma.cash_provider_confirmed_at,
                'upi_provider_confirmed_at', ma.upi_provider_confirmed_at,
                'my_confirmed_at', CASE
                    WHEN ma.cash_provider_user_id = p_viewer_user_id THEN ma.cash_provider_confirmed_at
                    ELSE ma.upi_provider_confirmed_at
                END,
                'peer_confirmed_at', CASE
                    WHEN ma.cash_provider_user_id = p_viewer_user_id THEN ma.upi_provider_confirmed_at
                    ELSE ma.cash_provider_confirmed_at
                END,
                'viewer_has_confirmed', CASE
                    WHEN ma.cash_provider_user_id = p_viewer_user_id THEN (ma.cash_provider_confirmed_at IS NOT NULL)
                    ELSE (ma.upi_provider_confirmed_at IS NOT NULL)
                END,
                'peer_has_confirmed', CASE
                    WHEN ma.cash_provider_user_id = p_viewer_user_id THEN (ma.upi_provider_confirmed_at IS NOT NULL)
                    ELSE (ma.cash_provider_confirmed_at IS NOT NULL)
                END,
                'exchange_session', CASE
                    WHEN es.id IS NULL THEN NULL
                    ELSE pg_catalog.jsonb_build_object(
                        'id', es.id,
                        'status', es.status,
                        'agreed_location_proposal_id', es.agreed_location_proposal_id,
                        'scheduled_meet_at', es.scheduled_meet_at,
                        'created_at', es.created_at,
                        'updated_at', es.updated_at
                    )
                END,
                'location_proposals', CASE
                    WHEN es.id IS NULL THEN '[]'::jsonb
                    ELSE COALESCE(
                        (
                            SELECT pg_catalog.jsonb_agg(
                                pg_catalog.jsonb_build_object(
                                    'id', lp.id,
                                    'proposed_by_me', (lp.proposed_by_user_id = p_viewer_user_id),
                                    'place_name', lp.place_name,
                                    'place_address', CASE
                                        WHEN lp.status IN ('proposed', 'approved')
                                             AND ma.status IN (
                                                 'reserved', 'meeting_proposed', 'meeting_confirmed',
                                                 'in_progress', 'completed', 'resolved_completed', 'disputed'
                                             )
                                        THEN lp.place_address
                                        ELSE NULL
                                    END,
                                    'google_place_id', CASE
                                        WHEN lp.status IN ('proposed', 'approved')
                                             AND ma.status IN (
                                                 'reserved', 'meeting_proposed', 'meeting_confirmed',
                                                 'in_progress', 'completed', 'resolved_completed', 'disputed'
                                             )
                                        THEN lp.google_place_id
                                        ELSE NULL
                                    END,
                                    'exact_lat', CASE
                                        WHEN lp.status IN ('proposed', 'approved')
                                             AND ma.status IN (
                                                 'reserved', 'meeting_proposed', 'meeting_confirmed',
                                                 'in_progress', 'completed', 'resolved_completed', 'disputed'
                                             )
                                        THEN extensions.ST_Y(lp.exact_point::extensions.geometry)
                                        ELSE NULL
                                    END,
                                    'exact_lng', CASE
                                        WHEN lp.status IN ('proposed', 'approved')
                                             AND ma.status IN (
                                                 'reserved', 'meeting_proposed', 'meeting_confirmed',
                                                 'in_progress', 'completed', 'resolved_completed', 'disputed'
                                             )
                                        THEN extensions.ST_X(lp.exact_point::extensions.geometry)
                                        ELSE NULL
                                    END,
                                    'proposed_meet_at', lp.proposed_meet_at,
                                    'is_public_place_attested', lp.is_public_place_attested,
                                    'status', lp.status,
                                    'responded_by_me', CASE
                                        WHEN lp.responded_by_user_id IS NULL THEN NULL
                                        ELSE (lp.responded_by_user_id = p_viewer_user_id)
                                    END,
                                    'responded_at', lp.responded_at,
                                    'created_at', lp.created_at
                                )
                                ORDER BY
                                    CASE lp.status
                                        WHEN 'approved' THEN 0
                                        WHEN 'proposed' THEN 1
                                        WHEN 'rejected' THEN 2
                                        WHEN 'withdrawn' THEN 3
                                        WHEN 'superseded' THEN 4
                                        ELSE 5
                                    END,
                                    lp.created_at DESC,
                                    lp.id DESC
                            )
                            FROM public.location_proposals AS lp
                            WHERE lp.exchange_session_id = es.id
                        ),
                        '[]'::jsonb
                    )
                END
            )
        END,
        'events', COALESCE(
            (
                SELECT pg_catalog.jsonb_agg(
                    pg_catalog.jsonb_build_object(
                        'id', me.id,
                        'event_type', me.event_type,
                        'actor_is_me', (me.actor_user_id = p_viewer_user_id),
                        'payload', me.payload_jsonb,
                        'created_at', me.created_at
                    )
                    ORDER BY me.created_at DESC
                )
                FROM public.match_events AS me
                WHERE me.match_request_id = mr.id
                   OR (ma.id IS NOT NULL AND me.allocation_id = ma.id)
            ),
            '[]'::jsonb
        )
    )
    FROM public.match_requests AS mr
    JOIN public.liquidity_intents AS ri ON ri.id = mr.requester_intent_id
    JOIN public.liquidity_intents AS ti ON ti.id = mr.target_intent_id
    JOIN public.platform_users AS cp_pu ON cp_pu.id = CASE
        WHEN mr.requester_user_id = p_viewer_user_id THEN mr.target_user_id
        ELSE mr.requester_user_id
    END
    JOIN public.user_profiles AS cp_up ON cp_up.user_id = cp_pu.id
    LEFT JOIN public.match_allocations AS ma ON ma.match_request_id = mr.id
    LEFT JOIN public.exchange_sessions AS es ON es.allocation_id = ma.id
    WHERE mr.id = p_request_id
      AND p_viewer_user_id IN (mr.requester_user_id, mr.target_user_id);
$$;

REVOKE ALL ON FUNCTION public._build_my_match_request_payload(UUID, UUID)
    FROM PUBLIC, anon, authenticated;
