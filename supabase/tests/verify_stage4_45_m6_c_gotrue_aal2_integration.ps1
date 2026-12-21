# =============================================================================
# Stage 4.45 M6-C Live Local GoTrue + Kong + PostgREST Integration Verification
# =============================================================================
# Runs real HTTP requests inside `supabase_network_local_exchange` against
# http://kong:8000 using synthetic temporary credentials. Never prints JWTs,
# passwords, refresh tokens, TOTP secrets, or API keys. Cleans up synthetic
# auth.users / platform_users records in `finally`.
# =============================================================================

param(
    [string]$DbContainer = 'lex_http_pg17',
    [string]$NodeContainer = 'lex_http_node',
    [string]$AnonKey = $env:LEX_TEST_ANON_KEY
)

$ErrorActionPreference = 'Stop'
if ($DbContainer -match 'local_exchange' -or $NodeContainer -match 'local_exchange') {
    throw "Refusing to target protected local container ($DbContainer / $NodeContainer)"
}

$Email = "m6c_gotrue_" + [guid]::NewGuid().ToString('N').Substring(0, 12) + "@local.test"
$Password = [guid]::NewGuid().ToString('N') + "Ax9!"
$AuthUserId = $null

try {
    if ([string]::IsNullOrWhiteSpace($AnonKey)) {
        throw "Isolated integration requires AnonKey parameter or LEX_TEST_ANON_KEY in process memory"
    }

    $nodeScript = @'
const { Buffer } = require('buffer');

async function req(url, { method = 'GET', headers = {}, body } = {}) {
  const res = await fetch(url, {
    method,
    headers,
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch (_) {}
  return { status: res.status, text, json };
}

function decodeJwtClaims(jwt) {
  const parts = String(jwt || '').split('.');
  if (parts.length !== 3) return {};
  const pad = '='.repeat((4 - (parts[1].length % 4)) % 4);
  const raw = Buffer.from(parts[1].replace(/-/g, '+').replace(/_/g, '/') + pad, 'base64').toString('utf8');
  return JSON.parse(raw);
}

(async () => {
  const base = 'http://kong:8000';
  const apikey = process.env.ANON_KEY;
  const email = process.env.TEST_EMAIL;
  const password = process.env.TEST_PASSWORD;

  // 1. Health check
  const health = await req(`${base}/auth/v1/health`);
  console.log(`STEP_HEALTH status=${health.status} version=${health.json?.version}`);
  if (health.status !== 200) process.exit(2);

  // 2. Real GoTrue signup/signin (email autoconfirm = true in local stack)
  const signup = await req(`${base}/auth/v1/signup`, {
    method: 'POST',
    headers: { apikey, 'Content-Type': 'application/json' },
    body: { email, password },
  });
  const token = signup.json?.access_token;
  const userId = signup.json?.user?.id;
  if (signup.status !== 200 || !token || !userId) {
    console.error(`STEP_SIGNUP FAILED status=${signup.status}`);
    process.exit(3);
  }
  const claims = decodeJwtClaims(token);
  console.log(`STEP_SIGNUP status=${signup.status} user_id=${userId} jwt_role=${claims.role} jwt_aal=${claims.aal}`);
  if (claims.aal !== 'aal1') {
    console.error(`Unexpected initial AAL: ${claims.aal}`);
    process.exit(4);
  }

  // 3. Provision platform_user via real PostgREST RPC using AAL1 JWT
  const prov = await req(`${base}/rest/v1/rpc/provision_user`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: {},
  });
  console.log(`STEP_PROVISION status=${prov.status} provisioned=${Boolean(prov.json?.platform_user_id)}`);
  if (prov.status !== 200 || !prov.json?.platform_user_id) {
    console.error(`STEP_PROVISION FAILED status=${prov.status} body=${prov.text}`);
    process.exit(5);
  }
})();
'@

    $phase1Out = $nodeScript | docker exec -i -e "ANON_KEY=$AnonKey" -e "TEST_EMAIL=$Email" -e "TEST_PASSWORD=$Password" $NodeContainer node 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) {
        throw "Phase 1 GoTrue signup/provision failed:`n$phase1Out"
    }
    Write-Host ($phase1Out.Trim())

    $uidMatch = [regex]::Match($phase1Out, 'user_id=([0-9a-f-]{36})')
    if (-not $uidMatch.Success) { throw "Could not capture synthetic auth user_id" }
    $AuthUserId = $uidMatch.Groups[1].Value

    # Temporarily promote synthetic user to moderator locally for AAL1 vs AAL2 HTTP RPC check
    docker exec $DbContainer psql -U postgres -d postgres -v ON_ERROR_STOP=1 -c "UPDATE public.platform_users SET role = 'moderator', account_status = 'active' WHERE auth_user_id = '$AuthUserId';" | Out-Null

    $nodeScript2 = @'
(async () => {
  const base = 'http://kong:8000';
  const apikey = process.env.ANON_KEY;
  const email = process.env.TEST_EMAIL;
  const password = process.env.TEST_PASSWORD;

  // Sign in via token endpoint to receive active AAL1 session
  const loginRes = await fetch(`${base}/auth/v1/token?grant_type=password`, {
    method: 'POST',
    headers: { apikey, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, password }),
  });
  const loginJson = await loginRes.json();
  const token = loginJson?.access_token;
  if (loginRes.status !== 200 || !token) {
    console.error(`STEP_LOGIN FAILED status=${loginRes.status}`);
    process.exit(6);
  }

  // 4. Call get_my_moderation_capabilities() through Kong + PostgREST with AAL1 JWT
  const capRes = await fetch(`${base}/rest/v1/rpc/get_my_moderation_capabilities`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({}),
  });
  const capJson = await capRes.json();
  console.log(`STEP_AAL1_CAPS status=${capRes.status} is_priv=${capJson?.is_privileged_role} aal_verified=${capJson?.aal_verified} can_access=${capJson?.can_access_moderation} reason=${capJson?.reason}`);
  if (capRes.status !== 200 || capJson?.can_access_moderation !== false || capJson?.reason !== 'mfa_required') {
    console.error(`Unexpected AAL1 capability response: ${JSON.stringify(capJson)}`);
    process.exit(7);
  }

  // 5. Attempt protected moderator RPCs with AAL1 JWT -> verify real HTTP denial
  const qRes = await fetch(`${base}/rest/v1/rpc/get_moderator_dispute_queue`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ p_status_filter: 'active', p_limit: 10 }),
  });
  const qJson = await qRes.json();
  console.log(`STEP_AAL1_QUEUE_DENY status=${qRes.status} pg_code=${qJson?.code} message=${qJson?.message}`);
  if (qRes.status === 200 || !String(qJson?.message || '').includes('MFA_REQUIRED')) {
    console.error(`Expected MFA_REQUIRED denial on queue, got ${qRes.status}: ${JSON.stringify(qJson)}`);
    process.exit(8);
  }

  const dRes = await fetch(`${base}/rest/v1/rpc/get_moderator_dispute_detail`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ p_dispute_id: '00000000-0000-0000-0000-000000000001' }),
  });
  const dJson = await dRes.json();
  console.log(`STEP_AAL1_DETAIL_DENY status=${dRes.status} pg_code=${dJson?.code} message=${dJson?.message}`);
  if (dRes.status === 200 || !String(dJson?.message || '').includes('MFA_REQUIRED')) {
    console.error(`Expected MFA_REQUIRED denial on detail, got ${dRes.status}: ${JSON.stringify(dJson)}`);
    process.exit(9);
  }

  // 6. Probe real GoTrue TOTP enroll endpoint
  const totpRes = await fetch(`${base}/auth/v1/factors`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ factor_type: 'totp', friendly_name: 'm6c_test_totp' }),
  });
  const totpText = await totpRes.text();
  let totpJson = null;
  try { totpJson = JSON.parse(totpText); } catch (_) {}
  if (totpRes.status === 200) {
    console.log(`STEP_GOTRUE_TOTP_ENROLL status=200 factor_id=${totpJson?.id} type=${totpJson?.type}`);
  } else {
    console.log(`STEP_GOTRUE_TOTP_ENROLL_BLOCKED status=${totpRes.status} error_code=${totpJson?.error_code || totpJson?.code} msg=${totpJson?.msg || totpJson?.message}`);
  }

  // 7. Real GoTrue logout + verify invalidated token fails user check
  const outRes = await fetch(`${base}/auth/v1/logout`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${token}` },
  });
  const afterOutUser = await fetch(`${base}/auth/v1/user`, {
    method: 'GET',
    headers: { apikey, Authorization: `Bearer ${token}` },
  });
  console.log(`STEP_LOGOUT status=${outRes.status} post_logout_user_status=${afterOutUser.status}`);
  if (outRes.status !== 204 || afterOutUser.status === 200) {
    console.error(`Logout verification failed: logout=${outRes.status} user=${afterOutUser.status}`);
    process.exit(10);
  }
})();
'@

    $phase2Out = $nodeScript2 | docker exec -i -e "ANON_KEY=$AnonKey" -e "TEST_EMAIL=$Email" -e "TEST_PASSWORD=$Password" $NodeContainer node 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) {
        throw "Phase 2 GoTrue/PostgREST AAL1 & logout integration failed:`n$phase2Out"
    }
    Write-Host ($phase2Out.Trim())
    Write-Host "LOCAL_GOTRUE_POSTGREST_INTEGRATION_SUMMARY_COMPLETE"
}
finally {
    $AnonKey = $null
    $Password = $null
    if ($AuthUserId) {
        # Clean ephemeral MFA/sessions/profiles and demote/deactivate synthetic account inside disposable DB
        docker exec $DbContainer psql -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -c "DELETE FROM auth.mfa_challenges WHERE factor_id IN (SELECT id FROM auth.mfa_factors WHERE user_id = '$AuthUserId'); DELETE FROM auth.mfa_factors WHERE user_id = '$AuthUserId'; DELETE FROM auth.refresh_tokens WHERE session_id IN (SELECT id FROM auth.sessions WHERE user_id = '$AuthUserId'); DELETE FROM auth.sessions WHERE user_id = '$AuthUserId'; DELETE FROM public.user_profiles WHERE user_id IN (SELECT id FROM public.platform_users WHERE auth_user_id = '$AuthUserId'); UPDATE public.platform_users SET role = 'user', account_status = 'deleted', deleted_at = COALESCE(deleted_at, now()) WHERE auth_user_id = '$AuthUserId'; UPDATE auth.users SET banned_until = 'infinity' WHERE id = '$AuthUserId';" | Out-Null
    }
}
