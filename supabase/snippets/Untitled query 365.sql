SELECT
    postgis_full_version() AS postgis_version,
    ST_SRID(ST_SetSRID(ST_Point(78.4867, 17.3850), 4326)) AS srid,
    ST_GeometryType(ST_SetSRID(ST_Point(78.4867, 17.3850), 4326)) AS geometry_type,
    ST_Distance(
        ST_SetSRID(ST_Point(78.4867, 17.3850), 4326)::geography,
        ST_SetSRID(ST_Point(78.4870, 17.3850), 4326)::geography
    ) AS distance_meters;