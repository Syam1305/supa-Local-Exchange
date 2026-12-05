-- Stage 2 Migration 0002: Domain 1 (Identity) & Domain 2 (Liquidity)
-- Tables 1-5 of 25

-- ============================================================================
-- 1. platform_users
-- ============================================================================
CREATE TABLE public.platform_users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    auth_user_id UUID NOT NULL UNIQUE REFERENCES auth.users(id) ON DELETE RESTRICT,
    public_id VARCHAR(12) NOT NULL UNIQUE CHECK (public_id ~ '^LEX-[A-Z2-9]{6}$'),
    role TEXT NOT NULL DEFAULT 'user' CHECK (role IN ('user', 'moderator', 'admin')),
    account_status TEXT NOT NULL DEFAULT 'active' CHECK (
        account_status IN ('active', 'suspended', 'banned', 'pending_deletion', 'deleted')
    ),
    suspension_reason TEXT NULL,
    suspended_until TIMESTAMPTZ NULL,
    deleted_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_platform_users_account_status
    ON public.platform_users (account_status);

-- ============================================================================
-- 2. user_profiles
-- ============================================================================
CREATE TABLE public.user_profiles (
    user_id UUID PRIMARY KEY REFERENCES public.platform_users(id) ON DELETE CASCADE,
    display_name VARCHAR(40) NOT NULL DEFAULT '',
    preferred_city VARCHAR(80) NOT NULL DEFAULT '',
    preferred_language VARCHAR(16) NOT NULL DEFAULT 'en',
    bio VARCHAR(200) NULL,
    profile_completed BOOLEAN NOT NULL DEFAULT false,
    basic_verification_status TEXT NOT NULL DEFAULT 'phone_verified' CHECK (
        basic_verification_status IN ('unverified', 'phone_verified')
    ),
    completed_exchanges_count INT NOT NULL DEFAULT 0 CHECK (completed_exchanges_count >= 0),
    cancelled_allocations_count INT NOT NULL DEFAULT 0 CHECK (cancelled_allocations_count >= 0),
    disputed_allocations_count INT NOT NULL DEFAULT 0 CHECK (disputed_allocations_count >= 0),
    reliability_tier TEXT NOT NULL DEFAULT 'new' CHECK (
        reliability_tier IN ('new', 'established', 'trusted', 'restricted')
    ),
    terms_accepted_at TIMESTAMPTZ NULL,
    privacy_accepted_at TIMESTAMPTZ NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_user_profiles_city_completed
    ON public.user_profiles (preferred_city)
    WHERE profile_completed = true;

-- ============================================================================
-- 3. verification_records
-- ============================================================================
CREATE TABLE public.verification_records (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE CASCADE,
    verification_type TEXT NOT NULL CHECK (verification_type IN ('phone_otp')),
    status TEXT NOT NULL CHECK (status IN ('pending', 'verified', 'expired', 'revoked')),
    provider TEXT NOT NULL,
    verified_at TIMESTAMPTZ NULL,
    expires_at TIMESTAMPTZ NULL,
    metadata_jsonb JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_verification_records_user_type
    ON public.verification_records (user_id, verification_type);

-- ============================================================================
-- 4. liquidity_intents
-- ============================================================================
CREATE TABLE public.liquidity_intents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_user_id UUID NOT NULL REFERENCES public.platform_users(id) ON DELETE RESTRICT,
    have_type TEXT NOT NULL CHECK (have_type IN ('cash', 'upi')),
    need_type TEXT NOT NULL CHECK (need_type IN ('cash', 'upi')),
    requested_amount_paise BIGINT NOT NULL CHECK (requested_amount_paise >= 10000),
    reserved_amount_paise BIGINT NOT NULL DEFAULT 0 CHECK (reserved_amount_paise >= 0),
    completed_amount_paise BIGINT NOT NULL DEFAULT 0 CHECK (completed_amount_paise >= 0),
    remaining_amount_paise BIGINT GENERATED ALWAYS AS (
        requested_amount_paise - reserved_amount_paise - completed_amount_paise
    ) STORED,
    approx_location extensions.geography(Point, 4326) NOT NULL,
    approx_geohash VARCHAR(12) NOT NULL,
    area_label VARCHAR(120) NOT NULL,
    discovery_radius_meters INT NOT NULL CHECK (discovery_radius_meters BETWEEN 500 AND 25000),
    available_from TIMESTAMPTZ NOT NULL,
    available_until TIMESTAMPTZ NOT NULL,
    notes VARCHAR(280) NULL,
    status TEXT NOT NULL DEFAULT 'active' CHECK (
        status IN (
            'draft',
            'active',
            'paused',
            'partially_allocated',
            'fully_allocated',
            'completed',
            'cancelled',
            'expired'
        )
    ),
    version INT NOT NULL DEFAULT 1,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_liquidity_intents_opposite_types CHECK (have_type <> need_type),
    CONSTRAINT chk_liquidity_intents_capacity_invariant CHECK (
        reserved_amount_paise + completed_amount_paise <= requested_amount_paise
    ),
    CONSTRAINT chk_liquidity_intents_window CHECK (available_until > available_from)
);

CREATE INDEX idx_liquidity_intents_approx_location_gist
    ON public.liquidity_intents USING GIST (approx_location)
    WHERE status IN ('active', 'partially_allocated');

CREATE INDEX idx_liquidity_intents_owner_status
    ON public.liquidity_intents (owner_user_id, status);

CREATE INDEX idx_liquidity_intents_discoverable
    ON public.liquidity_intents (have_type, status, available_until)
    WHERE remaining_amount_paise > 0;

-- ============================================================================
-- 5. intent_status_history
-- ============================================================================
CREATE TABLE public.intent_status_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    intent_id UUID NOT NULL REFERENCES public.liquidity_intents(id) ON DELETE CASCADE,
    previous_status TEXT NULL,
    new_status TEXT NOT NULL,
    changed_by_user_id UUID NULL REFERENCES public.platform_users(id) ON DELETE SET NULL,
    reason TEXT NULL,
    snapshot_requested_paise BIGINT NOT NULL,
    snapshot_reserved_paise BIGINT NOT NULL,
    snapshot_completed_paise BIGINT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_intent_status_history_intent_created
    ON public.intent_status_history (intent_id, created_at DESC);
