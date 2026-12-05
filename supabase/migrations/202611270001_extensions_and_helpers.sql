-- Stage 2 Migration 0001: Extensions & Generic Updated-At Helper
-- Authoritative baseline: docs/architecture/DATABASE_DESIGN.md (25 Tables)

CREATE SCHEMA IF NOT EXISTS extensions;

-- Enable cryptographic UUID / hash utilities and PostGIS (SRID 4326)
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS postgis WITH SCHEMA extensions;

-- Generic updated_at trigger function with hardened search_path (no pg_temp)
CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
    NEW.updated_at := pg_catalog.now();
    RETURN NEW;
END;
$$;
