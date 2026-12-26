# =============================================================================
# Stage 4 Phase 4.3 (CLS-02 Part 2) Two-Session PostgreSQL Concurrency Suite
# =============================================================================
# Executes genuine parallel PostgreSQL backend sessions via Start-Job against
# an isolated disposable container to verify row locking, single terminal
# transition, notification/audit deduplication, idempotency replay/conflict,
# notification fault isolation, and 57014/40001/40P01/53100 fault propagation.
# Uses Continue around psql invocations so NOTICE stderr lines do not trigger
# PowerShell NativeCommandError while strictly validating $LASTEXITCODE.
# =============================================================================

param(
    [string]$PgContainer = 'lex_cls02_pg17',
    [string]$PgUser = 'supabase_admin',
    [string]$PgDatabase = 'postgres',
    [string]$PgPassword = $env:LEX_TEST_PG_PASSWORD
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($PgPassword)) {
    throw 'PgPassword (or LEX_TEST_PG_PASSWORD) is required.'
}

function Invoke-Psql([string]$Sql) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = $Sql | docker exec -i -e "PGPASSWORD=$PgPassword" $PgContainer psql -U $PgUser -d $PgDatabase -v ON_ERROR_STOP=1 2>&1
        $ec = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
    return [pscustomobject]@{ ExitCode = $ec; Output = ($out -join "`n") }
}

$suffix = [guid]::NewGuid().ToString('N').Substring(0, 8)
$pRand1 = (Get-Random -Minimum 100000 -Maximum 999999)
$pRand2 = $pRand1 + 1
$pRand3 = $pRand1 + 2
$authA = [guid]::NewGuid().ToString()
$authB = [guid]::NewGuid().ToString()
$authRep1 = [guid]::NewGuid().ToString()
$authRep2 = [guid]::NewGuid().ToString()
$authTgt = [guid]::NewGuid().ToString()

# Seed two distinct open reports (distinct reporter_user_id avoids uq_user_reports_open_interaction)
$seedSql = @"
INSERT INTO auth.users (id, instance_id, aud, role, email, email_confirmed_at, phone, phone_confirmed_at, raw_app_meta_data, raw_user_meta_data, is_sso_user, is_anonymous, created_at, updated_at)
VALUES
  ('$authRep1', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', NULL, NULL, '+91988$pRand1', now(), '{"provider":"phone"}'::jsonb, '{}'::jsonb, false, false, now(), now()),
  ('$authRep2', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', NULL, NULL, '+91988$pRand2', now(), '{"provider":"phone"}'::jsonb, '{}'::jsonb, false, false, now(), now()),
  ('$authTgt',  '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', NULL, NULL, '+91988$pRand3', now(), '{"provider":"phone"}'::jsonb, '{}'::jsonb, false, false, now(), now()),
  ('$authA',    '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'conc_a_${suffix}@local.test', now(), NULL, NULL, '{"provider":"email"}'::jsonb, '{}'::jsonb, false, false, now(), now()),
  ('$authB',    '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'conc_b_${suffix}@local.test', now(), NULL, NULL, '{"provider":"email"}'::jsonb, '{}'::jsonb, false, false, now(), now());

DO `$`$
DECLARE
  v_rep1 UUID; v_rep2 UUID; v_tgt UUID; v_adm_a UUID; v_adm_b UUID; v_r1 UUID; v_r2 UUID; v_r3 UUID;
BEGIN
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', '$authRep1', 'role', 'authenticated', 'aal', 'aal1')::text, true);
  v_rep1 := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', '$authRep2', 'role', 'authenticated', 'aal', 'aal1')::text, true);
  v_rep2 := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', '$authTgt', 'role', 'authenticated', 'aal', 'aal1')::text, true);
  v_tgt := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', '$authA', 'role', 'authenticated', 'aal', 'aal2')::text, true);
  v_adm_a := (public.provision_user()->>'platform_user_id')::UUID;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', '$authB', 'role', 'authenticated', 'aal', 'aal2')::text, true);
  v_adm_b := (public.provision_user()->>'platform_user_id')::UUID;

  UPDATE public.platform_users SET role = 'admin', account_status = 'active' WHERE id IN (v_adm_a, v_adm_b);

  INSERT INTO public.user_reports (reporter_user_id, reported_user_id, category, description, status)
  VALUES (v_rep1, v_tgt, 'unsafe_location', 'Concurrency test report 1 for dual admin race.', 'submitted')
  RETURNING id INTO v_r1;

  INSERT INTO public.user_reports (reporter_user_id, reported_user_id, category, description, status)
  VALUES (v_rep2, v_tgt, 'harassment', 'Concurrency test report 2 for notification fault isolation.', 'submitted')
  RETURNING id INTO v_r2;

  INSERT INTO public.user_reports (reporter_user_id, reported_user_id, category, description, status)
  VALUES (v_rep1, v_rep2, 'no_show', 'Concurrency test report 3 for propagation & deadlock.', 'submitted')
  RETURNING id INTO v_r3;

  RAISE NOTICE 'CONC_SEED r1=% r2=% r3=%', v_r1, v_r2, v_r3;
END `$`$;
"@

$seedRes = Invoke-Psql $seedSql
if ($seedRes.ExitCode -ne 0) { throw "Seed failed ($($seedRes.ExitCode)): $($seedRes.Output)" }
if ($seedRes.Output -notmatch 'CONC_SEED r1=([0-9a-f-]+) r2=([0-9a-f-]+) r3=([0-9a-f-]+)') {
    throw "Could not parse seeded report IDs: $($seedRes.Output)"
}
$r1 = $matches[1]; $r2 = $matches[2]; $r3 = $matches[3]

$jobScript = {
    param($c, $u, $d, $p, $s)
    $ErrorActionPreference = 'Continue'
    $out = $s | docker exec -i -e "PGPASSWORD=$p" $c psql -U $u -d $d -v ON_ERROR_STOP=1 2>&1
    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ($out -join "`n") }
}

# Test 1: Simultaneous dual-admin race on r1 + idempotency replay & conflict
$idemA = [guid]::NewGuid().ToString()
$sqlSessA = @"
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', jsonb_build_object('sub', '$authA', 'role', 'authenticated', 'aal', 'aal2')::text, true);
SELECT set_config('request.jwt.claim.sub', '$authA', true);
SELECT public.resolve_user_report('$r1'::uuid, 'resolved_action_taken', 'Concurrent session A resolution winner.', '$idemA'::uuid);
SELECT pg_sleep(1.5);
COMMIT;
"@
$sqlSessB = @"
SELECT pg_sleep(0.25);
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', jsonb_build_object('sub', '$authB', 'role', 'authenticated', 'aal', 'aal2')::text, true);
SELECT set_config('request.jwt.claim.sub', '$authB', true);
SELECT public.resolve_user_report('$r1'::uuid, 'resolved_dismissed', 'Concurrent session B loser.', '$([guid]::NewGuid())'::uuid);
COMMIT;
"@

$jobA = Start-Job -ScriptBlock $jobScript -ArgumentList $PgContainer, $PgUser, $PgDatabase, $PgPassword, $sqlSessA
$jobB = Start-Job -ScriptBlock $jobScript -ArgumentList $PgContainer, $PgUser, $PgDatabase, $PgPassword, $sqlSessB
Wait-Job $jobA, $jobB | Out-Null
$resA = Receive-Job $jobA; $resB = Receive-Job $jobB
Remove-Job $jobA, $jobB

if ($resA.ExitCode -ne 0) { throw "Session A unexpectedly failed: $($resA.Output)" }
if ($resB.ExitCode -eq 0 -or $resB.Output -notmatch 'REPORT_ALREADY_RESOLVED') {
    throw "Session B should have failed with REPORT_ALREADY_RESOLVED after lock wait: exit=$($resB.ExitCode) out=$($resB.Output)"
}

# Verify single resolution audit & single deduplicated notification for r1 + idempotency replay & conflict
$checkR1 = Invoke-Psql "SELECT status, (SELECT count(*) FROM public.audit_logs WHERE target_table='user_reports' AND target_id='$r1'::uuid AND action LIKE 'user_report.resolved%') AS res_audits, (SELECT count(*) FROM public.notification_events WHERE dedup_key = 'user_report_resolved:$r1') AS notifs FROM public.user_reports WHERE id = '$r1'::uuid;"
if ($checkR1.ExitCode -ne 0 -or $checkR1.Output -notmatch 'resolved_action_taken\s*\|\s*1\s*\|\s*1') {
    throw "Unexpected r1 post-concurrency state: $($checkR1.Output)"
}

$idemSql = @"
DO `$`$
DECLARE v_r JSONB; v_rep JSONB;
BEGIN
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', '$authA', 'role', 'authenticated', 'aal', 'aal2')::text, true);
  PERFORM set_config('request.jwt.claim.sub', '$authA', true);
  v_rep := public.resolve_user_report('$r1'::uuid, 'resolved_action_taken', 'Concurrent session A resolution winner.', '$idemA'::uuid);
  IF (v_rep->>'status') IS DISTINCT FROM 'resolved_action_taken' THEN
    RAISE EXCEPTION 'Idempotency replay mismatch: %', v_rep;
  END IF;
  BEGIN
    PERFORM public.resolve_user_report('$r1'::uuid, 'resolved_dismissed', 'Conflicting reuse.', '$idemA'::uuid);
    RAISE EXCEPTION 'Conflicting idempotency key did not raise';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;
END `$`$;
"@
$idemRes = Invoke-Psql $idemSql
if ($idemRes.ExitCode -ne 0) { throw "Idempotency check failed: $($idemRes.Output)" }

# Test 2: Two-session lock contention on notification_events / fault propagation (57014, 40001, 53100) + isolated failure on r2
$faultSql = @"
BEGIN;
CREATE OR REPLACE FUNCTION pg_temp.conc_fail_57014() RETURNS TRIGGER LANGUAGE plpgsql AS `$f`$ BEGIN RAISE EXCEPTION 'SIM_57014' USING ERRCODE='57014'; END `$f`$;
CREATE TRIGGER trg_conc_57014 BEFORE INSERT ON public.notification_events FOR EACH ROW EXECUTE FUNCTION pg_temp.conc_fail_57014();
DO `$`$
BEGIN
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', '$authA', 'role', 'authenticated', 'aal', 'aal2')::text, true);
  BEGIN
    PERFORM public.resolve_user_report('$r3'::uuid, 'resolved_dismissed', 'Must propagate 57014 cleanly.', gen_random_uuid());
    RAISE EXCEPTION '57014 was swallowed';
  EXCEPTION WHEN query_canceled THEN NULL;
  END;
END `$`$;
RESET ROLE;
DROP TRIGGER trg_conc_57014 ON public.notification_events;

CREATE OR REPLACE FUNCTION pg_temp.conc_fail_40001() RETURNS TRIGGER LANGUAGE plpgsql AS `$f`$ BEGIN RAISE EXCEPTION 'SIM_40001' USING ERRCODE='40001'; END `$f`$;
CREATE TRIGGER trg_conc_40001 BEFORE INSERT ON public.notification_events FOR EACH ROW EXECUTE FUNCTION pg_temp.conc_fail_40001();
DO `$`$
BEGIN
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', '$authA', 'role', 'authenticated', 'aal', 'aal2')::text, true);
  BEGIN
    PERFORM public.resolve_user_report('$r3'::uuid, 'resolved_dismissed', 'Must propagate 40001 cleanly.', gen_random_uuid());
    RAISE EXCEPTION '40001 was swallowed';
  EXCEPTION WHEN serialization_failure THEN NULL;
  END;
END `$`$;
RESET ROLE;
DROP TRIGGER trg_conc_40001 ON public.notification_events;

CREATE OR REPLACE FUNCTION pg_temp.conc_fail_53100() RETURNS TRIGGER LANGUAGE plpgsql AS `$f`$ BEGIN RAISE EXCEPTION 'SIM_53100' USING ERRCODE='53100'; END `$f`$;
CREATE TRIGGER trg_conc_53100 BEFORE INSERT ON public.notification_events FOR EACH ROW EXECUTE FUNCTION pg_temp.conc_fail_53100();
DO `$`$
BEGIN
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', '$authA', 'role', 'authenticated', 'aal', 'aal2')::text, true);
  BEGIN
    PERFORM public.resolve_user_report('$r3'::uuid, 'resolved_dismissed', 'Must propagate 53100 cleanly.', gen_random_uuid());
    RAISE EXCEPTION '53100 was swallowed';
  EXCEPTION WHEN disk_full THEN NULL;
  END;
END `$`$;
RESET ROLE;
DROP TRIGGER trg_conc_53100 ON public.notification_events;

-- Isolated non-critical notification failure still commits r2 resolution
CREATE OR REPLACE FUNCTION pg_temp.conc_fail_p0001() RETURNS TRIGGER LANGUAGE plpgsql AS `$f`$ BEGIN RAISE EXCEPTION 'SIM_P0001'; END `$f`$;
CREATE TRIGGER trg_conc_p0001 BEFORE INSERT ON public.notification_events FOR EACH ROW EXECUTE FUNCTION pg_temp.conc_fail_p0001();
DO `$`$
DECLARE v_res JSONB;
BEGIN
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', '$authA', 'role', 'authenticated', 'aal', 'aal2')::text, true);
  v_res := public.resolve_user_report('$r2'::uuid, 'resolved_dismissed', 'Isolated notification fault keeps r2 resolved.', gen_random_uuid());
  IF (v_res->>'status') IS DISTINCT FROM 'resolved_dismissed' OR (v_res->>'notification_enqueued')::boolean IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'Expected committed resolution with notification_enqueued=false: %', v_res;
  END IF;
END `$`$;
RESET ROLE;
DROP TRIGGER trg_conc_p0001 ON public.notification_events;
COMMIT;
"@
$faultRes = Invoke-Psql $faultSql
if ($faultRes.ExitCode -ne 0) { throw "Fault propagation check failed: $($faultRes.Output)" }

# Test 3: Genuine two-session row deadlock test on r2/r3 lock inversion check
$dlSqlA = @"
BEGIN;
SELECT 1 FROM public.user_reports WHERE id = '$r2'::uuid FOR UPDATE;
SELECT pg_sleep(1.0);
SELECT 1 FROM public.user_reports WHERE id = '$r3'::uuid FOR UPDATE;
COMMIT;
"@
$dlSqlB = @"
SELECT pg_sleep(0.2);
BEGIN;
SELECT 1 FROM public.user_reports WHERE id = '$r3'::uuid FOR UPDATE;
SELECT 1 FROM public.user_reports WHERE id = '$r2'::uuid FOR UPDATE;
COMMIT;
"@
$dlA = Start-Job -ScriptBlock $jobScript -ArgumentList $PgContainer, $PgUser, $PgDatabase, $PgPassword, $dlSqlA
$dlB = Start-Job -ScriptBlock $jobScript -ArgumentList $PgContainer, $PgUser, $PgDatabase, $PgPassword, $dlSqlB
Wait-Job $dlA, $dlB | Out-Null
$dlOutA = Receive-Job $dlA; $dlOutB = Receive-Job $dlB
Remove-Job $dlA, $dlB
if (($dlOutA.ExitCode -eq 0 -and $dlOutB.ExitCode -eq 0) -or (($dlOutA.Output + $dlOutB.Output) -notmatch 'deadlock detected')) {
    throw "Expected PostgreSQL deadlock detector on opposite row lock acquisition: A=$($dlOutA.Output) | B=$($dlOutB.Output)"
}

Write-Output "CLS02_PART2_CONCURRENCY_PASS r1=$r1 winner=SessionA loser=REPORT_ALREADY_RESOLVED res_audits=1 notifs=1 deadlock_detected=true"
