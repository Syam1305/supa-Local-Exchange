# ADR-004: PostGIS Geospatial Matching (`GEOGRAPHY`, SRID 4326)

**Status:** Proposed (Confirmed Stack Baseline — Pending Stage 0.1 Audit)  
**Date:** 2026-11-26

## Context
Users discover nearby compatible liquidity intents within configurable radii (`500m–25,000m`) across Indian cities without incurring per-query external geospatial search API charges.

## Decision
Use **PostGIS** inside Supabase PostgreSQL with `GEOGRAPHY(POINT, 4326)` columns, `GiST` spatial indexes, and `ST_DWithin` / quantized distance-band calculations.

## Alternatives
- **PostGIS `GEOMETRY` (planar):** Introduces distance distortion across latitudes unless re-projected per city UTM zone.
- **External Geo-Search SaaS (Algolia Geo / Elastic):** Adds synchronization lag, extra cost, and splits RLS authorization away from PostgreSQL.

## Consequences
- Native transactional consistency between spatial filtering, `user_blocks`, `status`, and remaining paise filters.
- Accurate meter-based distance queries across India.

## Risks
- PostGIS is **not zero-cost**: consumes PostgreSQL CPU, RAM, and disk for GiST indexes; must monitor `EXPLAIN ANALYZE` query plans as intent volume grows.
