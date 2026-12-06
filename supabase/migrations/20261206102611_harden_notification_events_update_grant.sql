-- Stage 4.17 Forward-Only Migration: Harden notification_events UPDATE Privileges
--
-- Restricts `authenticated` UPDATE privilege on `public.notification_events`
-- strictly to the `read_at` column. Table-level UPDATE remained inherited from
-- default privileges because `202612020002` revoked only
-- INSERT, DELETE, TRUNCATE, REFERENCES, and TRIGGER.
--
-- Preserves existing SELECT permissions, RLS policies, service_role/postgres
-- privileges, and table ownership.

REVOKE UPDATE ON public.notification_events
    FROM authenticated;

GRANT UPDATE (read_at) ON public.notification_events
    TO authenticated;
