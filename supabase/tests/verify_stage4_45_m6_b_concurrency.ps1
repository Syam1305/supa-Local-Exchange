# =============================================================================
# Stage 4.45 M6-B Genuine Multi-Connection Concurrency Verification
# =============================================================================
# Spins up an ephemeral database inside `supabase_db_local_exchange` cloned from
# local `postgres` schema/objects, runs genuine separate-connection concurrent
# transactions (`docker exec ... psql` parallel background jobs) racing on:
#   - Race 1: Two admins calling admin_reassign_exchange_dispute (same target)
#   - Race 2: Two admins calling admin_reassign_exchange_dispute (different targets)
#   - Race 3: Two admins calling admin_recover_stale_exchange_dispute simultaneously
# Verifies row-locking serialization, clean conflict errors, and unbroken
# assignment history invariants, then drops the temporary scratch database so
# local `postgres` remains untouched.
# =============================================================================

param(
    [string]$Container = 'lex_http_pg17',
    [string]$ScratchDb = 'lex_m6b_conc_verify'
)

$ErrorActionPreference = 'Stop'
if ($Container -match 'local_exchange') {
    throw "Refusing to run concurrency test against protected container '$Container'"
}

function Invoke-DbSql {
    param(
        [string]$Database,
        [string]$Sql
    )
    $out = $Sql | docker exec -i $Container psql -U supabase_admin -d $Database -v ON_ERROR_STOP=1 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "psql failed against '$Database' (exit $LASTEXITCODE):`n$out"
    }
    return ($out | Out-String)
}

try {
    Write-Host "=== Preparing isolated scratch database '$ScratchDb' in $Container ==="
    docker exec $Container psql -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS $ScratchDb;" | Out-Null
    docker exec $Container psql -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -c "CREATE DATABASE $ScratchDb;" | Out-Null

    # Clone exact schema + definitions from local postgres into $ScratchDb (excluding pg_cron which PG restricts to postgres db)
    docker exec $Container sh -c "pg_dump -U supabase_admin -d postgres --schema-only --exclude-schema=cron | sed -E '/CREATE EXTENSION IF NOT EXISTS pg_cron/d;/COMMENT ON EXTENSION pg_cron/d;/GRANT USAGE ON SCHEMA cron/d;/^(REVOKE|GRANT|COMMENT) .* cron\./d;/^CREATE EVENT TRIGGER issue_pg_cron_access/,/^ALTER EVENT TRIGGER issue_pg_cron_access/d' | psql -U supabase_admin -d $ScratchDb -v ON_ERROR_STOP=1 > /dev/null"
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to clone schema into $ScratchDb"
    }

    Write-Host "=== Seeding synthetic M6-B concurrency fixtures in '$ScratchDb' ==="
    $seedSql = @'
CREATE TABLE public._conc_ctx (
    admin1_auth UUID,
    admin2_auth UUID,
    mod_a_id UUID,
    mod_a_auth UUID,
    mod_b_id UUID,
    mod_c_id UUID,
    mod_stale_id UUID,
    mod_stale_auth UUID,
    disp1 UUID,
    disp2 UUID
);

DO $$
DECLARE
    v_auth_u1 UUID := gen_random_uuid();
    v_auth_u2 UUID := gen_random_uuid();
    v_auth_u3 UUID := gen_random_uuid();
    v_auth_u4 UUID := gen_random_uuid();
    v_auth_mod_a UUID := gen_random_uuid();
    v_auth_mod_b UUID := gen_random_uuid();
    v_auth_mod_c UUID := gen_random_uuid();
    v_auth_mod_s UUID := gen_random_uuid();
    v_auth_adm1 UUID := gen_random_uuid();
    v_auth_adm2 UUID := gen_random_uuid();

    v_u1 UUID; v_u2 UUID; v_u3 UUID; v_u4 UUID;
    v_mod_a UUID; v_mod_b UUID; v_mod_c UUID; v_mod_s UUID;
    v_adm1 UUID; v_adm2 UUID;

    v_i1 UUID; v_i2 UUID; v_i3 UUID; v_i4 UUID;
    v_r1 UUID; v_r2 UUID;
    v_a1 UUID; v_a2 UUID;
    v_p1 UUID; v_p2 UUID;
    v_d1 UUID; v_d2 UUID;
    v_j JSONB;
BEGIN
    INSERT INTO auth.users (id, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, aud, role)
    VALUES
        (v_auth_u1, 'c_u1@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
        (v_auth_u2, 'c_u2@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
        (v_auth_u3, 'c_u3@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
        (v_auth_u4, 'c_u4@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
        (v_auth_mod_a, 'c_ma@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
        (v_auth_mod_b, 'c_mb@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
        (v_auth_mod_c, 'c_mc@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
        (v_auth_mod_s, 'c_ms@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
        (v_auth_adm1, 'c_a1@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated'),
        (v_auth_adm2, 'c_a2@local.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, 'authenticated', 'authenticated');

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_u1, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_u1::text, true);
    v_u1 := (public.provision_user()->>'platform_user_id')::UUID;
    PERFORM public.update_my_profile('Conc U1', 'Bengaluru', 'en', 'U1', true, true);

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_u2, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_u2::text, true);
    v_u2 := (public.provision_user()->>'platform_user_id')::UUID;
    PERFORM public.update_my_profile('Conc U2', 'Bengaluru', 'en', 'U2', true, true);

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_u3, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_u3::text, true);
    v_u3 := (public.provision_user()->>'platform_user_id')::UUID;
    PERFORM public.update_my_profile('Conc U3', 'Bengaluru', 'en', 'U3', true, true);

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_u4, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_u4::text, true);
    v_u4 := (public.provision_user()->>'platform_user_id')::UUID;
    PERFORM public.update_my_profile('Conc U4', 'Bengaluru', 'en', 'U4', true, true);

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_mod_a::text, true);
    v_mod_a := (public.provision_user()->>'platform_user_id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_b, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_mod_b::text, true);
    v_mod_b := (public.provision_user()->>'platform_user_id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_c, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_mod_c::text, true);
    v_mod_c := (public.provision_user()->>'platform_user_id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_s, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_mod_s::text, true);
    v_mod_s := (public.provision_user()->>'platform_user_id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_adm1, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_adm1::text, true);
    v_adm1 := (public.provision_user()->>'platform_user_id')::UUID;

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_adm2, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_adm2::text, true);
    v_adm2 := (public.provision_user()->>'platform_user_id')::UUID;

    UPDATE public.platform_users SET role = 'moderator', account_status = 'active' WHERE id IN (v_mod_a, v_mod_b, v_mod_c, v_mod_s);
    UPDATE public.platform_users SET role = 'admin', account_status = 'active' WHERE id IN (v_adm1, v_adm2);

    -- Dispute 1
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_u1, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_u1::text, true);
    v_i1 := (public.create_my_liquidity_intent('cash', 'upi', 30000, 'Indiranagar', 12.9716, 77.5946)->>'id')::UUID;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_u2, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_u2::text, true);
    v_i2 := (public.create_my_liquidity_intent('upi', 'cash', 30000, 'Indiranagar', 12.9720, 77.5950)->>'id')::UUID;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_u1, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_u1::text, true);
    v_r1 := (public.create_match_request(v_i1, v_i2, 30000)->>'id')::UUID;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_u2, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_u2::text, true);
    v_j := public.respond_to_match_request(v_r1, 'accept');
    v_a1 := (v_j->'allocation'->>'id')::UUID;
    v_p1 := (public.propose_meeting_point(v_a1, 'Metro Gate', '100ft Rd', NULL, 12.9784, 77.6408, now() + interval '2 hours', true)->'allocation'->'location_proposals'->0->>'id')::UUID;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_u1, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_u1::text, true);
    PERFORM public.respond_to_meeting_proposal(v_p1, 'approve');
    v_d1 := (public.open_exchange_dispute(v_a1, 'counterparty_no_show', 'No show at scheduled spot.', gen_random_uuid())->'allocation'->'dispute'->>'id')::UUID;

    -- Dispute 2
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_u3, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_u3::text, true);
    v_i3 := (public.create_my_liquidity_intent('cash', 'upi', 20000, 'Koramangala', 12.9352, 77.6245)->>'id')::UUID;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_u4, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_u4::text, true);
    v_i4 := (public.create_my_liquidity_intent('upi', 'cash', 20000, 'Koramangala', 12.9355, 77.6248)->>'id')::UUID;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_u3, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_u3::text, true);
    v_r2 := (public.create_match_request(v_i3, v_i4, 20000)->>'id')::UUID;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_u4, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_u4::text, true);
    v_j := public.respond_to_match_request(v_r2, 'accept');
    v_a2 := (v_j->'allocation'->>'id')::UUID;
    v_p2 := (public.propose_meeting_point(v_a2, 'BDA Complex', 'Koramangala', NULL, 12.9345, 77.6113, now() + interval '2 hours', true)->'allocation'->'location_proposals'->0->>'id')::UUID;
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_u3, 'role', 'authenticated', 'aal', 'aal1')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_u3::text, true);
    PERFORM public.respond_to_meeting_proposal(v_p2, 'approve');
    v_d2 := (public.open_exchange_dispute(v_a2, 'other', 'Exchange issue reported.', gen_random_uuid())->'allocation'->'dispute'->>'id')::UUID;

    -- Claim d1 as Mod A; claim d2 as Mod Stale and then suspend Mod Stale
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_a, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_mod_a::text, true);
    PERFORM public.claim_exchange_dispute(v_d1, gen_random_uuid());

    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_auth_mod_s, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    PERFORM set_config('request.jwt.claim.sub', v_auth_mod_s::text, true);
    PERFORM public.claim_exchange_dispute(v_d2, gen_random_uuid());

    UPDATE public.platform_users SET account_status = 'suspended' WHERE id = v_mod_s;

    INSERT INTO public._conc_ctx VALUES (
        v_auth_adm1, v_auth_adm2, v_mod_a, v_auth_mod_a, v_mod_b, v_mod_c, v_mod_s, v_auth_mod_s, v_d1, v_d2
    );
END $$;
'@
    Invoke-DbSql -Database $ScratchDb -Sql $seedSql | Out-Null

    $ctxRaw = Invoke-DbSql -Database $ScratchDb -Sql "SELECT admin1_auth || '|' || admin2_auth || '|' || mod_b_id || '|' || mod_c_id || '|' || disp1 || '|' || disp2 FROM public._conc_ctx;"
    $ctxMatch = [regex]::Match($ctxRaw, '([0-9a-f-]{36}\|[0-9a-f-]{36}\|[0-9a-f-]{36}\|[0-9a-f-]{36}\|[0-9a-f-]{36}\|[0-9a-f-]{36})')
    if (-not $ctxMatch.Success) { throw "Failed to extract concurrency fixture IDs from:`n$ctxRaw" }
    $parts = $ctxMatch.Value.Split('|')
    $admin1 = $parts[0]; $admin2 = $parts[1]; $modB = $parts[2]; $modC = $parts[3]; $disp1 = $parts[4]; $disp2 = $parts[5]

    function Run-ParallelRace {
        param([string]$Sql1, [string]$Sql2)
        $j1 = Start-Job -ScriptBlock {
            param($c, $db, $s)
            $r = $s | docker exec -i $c psql -U supabase_admin -d $db -v ON_ERROR_STOP=1 2>&1
            [pscustomobject]@{ Exit = $LASTEXITCODE; Out = ($r | Out-String) }
        } -ArgumentList $Container, $ScratchDb, $Sql1

        Start-Sleep -Milliseconds 250

        $j2 = Start-Job -ScriptBlock {
            param($c, $db, $s)
            $r = $s | docker exec -i $c psql -U supabase_admin -d $db -v ON_ERROR_STOP=1 2>&1
            [pscustomobject]@{ Exit = $LASTEXITCODE; Out = ($r | Out-String) }
        } -ArgumentList $Container, $ScratchDb, $Sql2

        Wait-Job $j1, $j2 | Out-Null
        $r1 = Receive-Job $j1
        $r2 = Receive-Job $j2
        Remove-Job $j1, $j2
        return @($r1, $r2)
    }

    # --- Race 1: Same target (Mod B) by two separate connections ---
    Write-Host "=== Race 1: Two concurrent connections reassigning disp1 -> Mod B ==="
    $race1Sql1 = @"
BEGIN;
SELECT pg_backend_pid() AS conn1_pid;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', jsonb_build_object('sub', '$admin1', 'role', 'authenticated', 'aal', 'aal2')::text, true);
SELECT set_config('request.jwt.claim.sub', '$admin1', true);
SELECT public.admin_reassign_exchange_dispute('$disp1', '$modB', 'Admin 1 concurrent race to Mod B', gen_random_uuid());
SELECT pg_sleep(0.8);
COMMIT;
"@
    $race1Sql2 = @"
BEGIN;
SELECT pg_backend_pid() AS conn2_pid;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', jsonb_build_object('sub', '$admin2', 'role', 'authenticated', 'aal', 'aal2')::text, true);
SELECT set_config('request.jwt.claim.sub', '$admin2', true);
SELECT public.admin_reassign_exchange_dispute('$disp1', '$modB', 'Admin 2 concurrent race to Mod B', gen_random_uuid());
COMMIT;
"@
    $res1 = Run-ParallelRace -Sql1 $race1Sql1 -Sql2 $race1Sql2
    if ($res1[0].Exit -ne 0) { throw "Race 1 Conn 1 failed unexpectedly: $($res1[0].Out)" }
    if ($res1[1].Exit -eq 0 -or ($res1[1].Out -notmatch 'SAME_ASSIGNED_MODERATOR')) {
        throw "Race 1 Conn 2 should have blocked and rejected with SAME_ASSIGNED_MODERATOR, got exit=$($res1[1].Exit): $($res1[1].Out)"
    }
    $verifyRace1 = @"
DO `$`$
DECLARE
    v_assigned UUID;
    v_hist_cnt INT;
    v_audit_cnt INT;
BEGIN
    SELECT assigned_moderator_id INTO v_assigned FROM public.disputes WHERE id = '$disp1';
    SELECT count(*) INTO v_hist_cnt FROM public.dispute_assignment_history WHERE dispute_id = '$disp1';
    SELECT count(*) INTO v_audit_cnt FROM public.audit_logs WHERE target_id = '$disp1' AND action = 'dispute.reassigned';
    IF v_assigned IS DISTINCT FROM '$modB' OR v_hist_cnt <> 1 OR v_audit_cnt <> 1 THEN
        RAISE EXCEPTION 'Race 1 invariant mismatch: assigned=%, hist=%, audit=%', v_assigned, v_hist_cnt, v_audit_cnt;
    END IF;
END `$`$;
"@
    Invoke-DbSql -Database $ScratchDb -Sql $verifyRace1 | Out-Null
    $p1 = ([regex]::Match($res1[0].Out, 'conn1_pid\s*\r?\n[-\s]+\r?\n\s*(\d+)')).Groups[1].Value
    $p2 = ([regex]::Match($res1[1].Out, 'conn2_pid\s*\r?\n[-\s]+\r?\n\s*(\d+)')).Groups[1].Value
    Write-Host "Race 1 PASSED (PIDs: $p1 vs $p2): Conn 1 succeeded, Conn 2 serialized across separate connections and rejected with SAME_ASSIGNED_MODERATOR (1 history + 1 audit record)."

    # --- Race 2: Two concurrent connections reassigning disp1 -> different targets (Mod C then Mod B) ---
    Write-Host "=== Race 2: Two concurrent connections reassigning disp1 -> Mod C and Mod B ==="
    $race2Sql1 = @"
BEGIN;
SELECT pg_backend_pid() AS conn1_pid;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', jsonb_build_object('sub', '$admin1', 'role', 'authenticated', 'aal', 'aal2')::text, true);
SELECT set_config('request.jwt.claim.sub', '$admin1', true);
SELECT public.admin_reassign_exchange_dispute('$disp1', '$modC', 'Admin 1 race transfer to Mod C', gen_random_uuid());
SELECT pg_sleep(0.8);
COMMIT;
"@
    $race2Sql2 = @"
BEGIN;
SELECT pg_backend_pid() AS conn2_pid;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', jsonb_build_object('sub', '$admin2', 'role', 'authenticated', 'aal', 'aal2')::text, true);
SELECT set_config('request.jwt.claim.sub', '$admin2', true);
SELECT public.admin_reassign_exchange_dispute('$disp1', '$modB', 'Admin 2 race transfer back to Mod B', gen_random_uuid());
COMMIT;
"@
    $res2 = Run-ParallelRace -Sql1 $race2Sql1 -Sql2 $race2Sql2
    if ($res2[0].Exit -ne 0 -or $res2[1].Exit -ne 0) {
        throw "Race 2 serialized handoff failed: c1=$($res2[0].Out) c2=$($res2[1].Out)"
    }

    $verifyRace2 = @"
DO `$`$
DECLARE
    v_assigned UUID;
    v_last_new UUID;
    v_cnt INT;
BEGIN
    SELECT assigned_moderator_id INTO v_assigned FROM public.disputes WHERE id = '$disp1';
    SELECT count(*), (array_agg(new_moderator_id ORDER BY created_at DESC, id DESC))[1]
      INTO v_cnt, v_last_new
      FROM public.dispute_assignment_history WHERE dispute_id = '$disp1';
    IF v_cnt <> 3 OR v_assigned IS DISTINCT FROM '$modB' OR v_last_new IS DISTINCT FROM v_assigned THEN
        RAISE EXCEPTION 'Race 2 invariant mismatch: cnt=%, assigned=%, last_new=%', v_cnt, v_assigned, v_last_new;
    END IF;
END `$`$;
"@
    Invoke-DbSql -Database $ScratchDb -Sql $verifyRace2 | Out-Null
    $r2p1 = ([regex]::Match($res2[0].Out, 'conn1_pid\s*\r?\n[-\s]+\r?\n\s*(\d+)')).Groups[1].Value
    $r2p2 = ([regex]::Match($res2[1].Out, 'conn2_pid\s*\r?\n[-\s]+\r?\n\s*(\d+)')).Groups[1].Value
    Write-Host "Race 2 PASSED (PIDs: $r2p1 vs $r2p2): Both serialized cleanly (3 continuous history records; disputes.assigned_moderator_id == last new_moderator_id)."

    # --- Race 3: Two concurrent connections recovering stale disp2 ---
    Write-Host "=== Race 3: Two concurrent connections recovering stale disp2 ==="
    $race3Sql1 = @"
BEGIN;
SELECT pg_backend_pid() AS conn1_pid;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', jsonb_build_object('sub', '$admin1', 'role', 'authenticated', 'aal', 'aal2')::text, true);
SELECT set_config('request.jwt.claim.sub', '$admin1', true);
SELECT public.admin_recover_stale_exchange_dispute('$disp2', NULL, 'Admin 1 concurrent stale requeue', gen_random_uuid());
SELECT pg_sleep(0.8);
COMMIT;
"@
    $race3Sql2 = @"
BEGIN;
SELECT pg_backend_pid() AS conn2_pid;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', jsonb_build_object('sub', '$admin2', 'role', 'authenticated', 'aal', 'aal2')::text, true);
SELECT set_config('request.jwt.claim.sub', '$admin2', true);
SELECT public.admin_recover_stale_exchange_dispute('$disp2', '$modB', 'Admin 2 concurrent stale transfer', gen_random_uuid());
COMMIT;
"@
    $res3 = Run-ParallelRace -Sql1 $race3Sql1 -Sql2 $race3Sql2
    if ($res3[0].Exit -ne 0) { throw "Race 3 Conn 1 failed unexpectedly: $($res3[0].Out)" }
    if ($res3[1].Exit -eq 0 -or ($res3[1].Out -notmatch 'DISPUTE_NOT_ASSIGNED')) {
        throw "Race 3 Conn 2 should have blocked and rejected with DISPUTE_NOT_ASSIGNED, got exit=$($res3[1].Exit): $($res3[1].Out)"
    }

    $verifyRace3 = @"
DO `$`$
DECLARE
    v_status TEXT;
    v_assigned UUID;
    v_cnt INT;
BEGIN
    SELECT status, assigned_moderator_id INTO v_status, v_assigned FROM public.disputes WHERE id = '$disp2';
    SELECT count(*) INTO v_cnt FROM public.dispute_assignment_history WHERE dispute_id = '$disp2';
    IF v_status IS DISTINCT FROM 'open' OR v_assigned IS NOT NULL OR v_cnt <> 1 THEN
        RAISE EXCEPTION 'Race 3 invariant mismatch: status=%, assigned=%, hist_cnt=%', v_status, v_assigned, v_cnt;
    END IF;
END `$`$;
"@
    Invoke-DbSql -Database $ScratchDb -Sql $verifyRace3 | Out-Null
    $r3p1 = ([regex]::Match($res3[0].Out, 'conn1_pid\s*\r?\n[-\s]+\r?\n\s*(\d+)')).Groups[1].Value
    $r3p2 = ([regex]::Match($res3[1].Out, 'conn2_pid\s*\r?\n[-\s]+\r?\n\s*(\d+)')).Groups[1].Value
    Write-Host "Race 3 PASSED (PIDs: $r3p1 vs $r3p2): Conn 1 recovered stale dispute to open; Conn 2 serialized and rejected with DISPUTE_NOT_ASSIGNED (1 history record)."
    Write-Host "ALL 3 MULTI-CONNECTION CONCURRENCY RACES PASSED"
}
finally {
    Write-Host "=== Cleaning up ephemeral scratch database '$ScratchDb' ==="
    docker exec $Container psql -U supabase_admin -d postgres -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$ScratchDb' AND pid <> pg_backend_pid();" | Out-Null
    docker exec $Container psql -U supabase_admin -d postgres -c "DROP DATABASE IF EXISTS $ScratchDb;" | Out-Null
}
