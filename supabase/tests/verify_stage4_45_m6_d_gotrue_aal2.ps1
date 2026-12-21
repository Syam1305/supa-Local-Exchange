# =============================================================================
# Stage 4.45 M6-D Live Local GoTrue TOTP + Kong + PostgREST AAL2 Verification
# =============================================================================
# Executes real HTTP authentication, TOTP enrollment/challenge/verification,
# and PostgREST RPC + RLS authorization checks against the local Supabase stack
# (`http://kong:8000` inside `supabase_network_local_exchange`) using synthetic
# ephemeral test accounts and disputes.
#
# Security & Hygiene Guarantees:
# - Never prints passwords, JWTs, refresh tokens, TOTP secrets, QR URIs, or keys.
# - Keeps TOTP secrets and JWTs strictly in process memory.
# - Cleans up all synthetic disputes, allocations, intents, sessions, factors,
#   and synthetic users in `finally`.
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

$Suffix = [guid]::NewGuid().ToString('N').Substring(0, 12)
$PartAEmail = "m6d_parta_${Suffix}@local.test"
$PartBEmail = "m6d_partb_${Suffix}@local.test"
$Mod1Email  = "m6d_mod1_${Suffix}@local.test"
$Mod2Email  = "m6d_mod2_${Suffix}@local.test"
$Password   = [guid]::NewGuid().ToString('N') + "Ax9!"

$AuthIds = @{}
$PlatformIds = @{}
$CreatedIds = $null

function Invoke-DbScalar {
    param([string]$Sql)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = $Sql | docker exec -i $DbContainer psql -U supabase_admin -d postgres -t -A -v ON_ERROR_STOP=1 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
    if ($code -ne 0) {
        throw "psql failed (exit $code):`n$($out | Out-String)"
    }
    return ($out | Out-String).Trim()
}

function Invoke-NodeInContainer {
    param(
        [string]$Script,
        [string[]]$EnvArgs
    )
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $dockerArgs = @('exec', '-i') + $EnvArgs + @($NodeContainer, 'node')
        $out = $Script | & docker @dockerArgs 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
    return [pscustomobject]@{
        ExitCode = $code
        Output   = ($out | Out-String)
    }
}

try {
    if ([string]::IsNullOrWhiteSpace($AnonKey)) {
        throw "Isolated integration requires AnonKey parameter or LEX_TEST_ANON_KEY in process memory"
    }

    Write-Host "=== Phase 1: GoTrue Health, Synthetic Signup, Provisioning & Real TOTP Enrollment ==="

    $phase1Script = @'
const crypto = require('crypto');
const { Buffer } = require('buffer');

async function req(url, { method = 'GET', headers = {}, body } = {}) {
  const res = await fetch(url, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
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

function base32ToBuffer(base32) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  const cleaned = String(base32 || '').toUpperCase().replace(/=+$/g, '').replace(/\s+/g, '');
  let bits = 0;
  let value = 0;
  const out = [];
  for (const ch of cleaned) {
    const idx = alphabet.indexOf(ch);
    if (idx === -1) throw new Error('Invalid base32 character in TOTP secret');
    value = (value << 5) | idx;
    bits += 5;
    if (bits >= 8) {
      out.push((value >>> (bits - 8)) & 0xff);
      bits -= 8;
    }
  }
  return Buffer.from(out);
}

function generateTotp(secretBase32, stepOffset = 0) {
  const key = base32ToBuffer(secretBase32);
  const counter = Math.floor(Date.now() / 1000 / 30) + stepOffset;
  const msg = Buffer.alloc(8);
  msg.writeBigUInt64BE(BigInt(counter));
  const hmac = crypto.createHmac('sha1', key).update(msg).digest();
  const offset = hmac[hmac.length - 1] & 0x0f;
  const codeInt = ((hmac[offset] & 0x7f) << 24) |
                  ((hmac[offset + 1] & 0xff) << 16) |
                  ((hmac[offset + 2] & 0xff) << 8) |
                  (hmac[offset + 3] & 0xff);
  return String(codeInt % 1000000).padStart(6, '0');
}

async function signupAndProvision(base, apikey, email, password, displayName, city) {
  const signup = await req(`${base}/auth/v1/signup`, {
    method: 'POST',
    headers: { apikey, 'Content-Type': 'application/json' },
    body: { email, password },
  });
  const token = signup.json?.access_token;
  const authId = signup.json?.user?.id;
  if (signup.status !== 200 || !token || !authId) {
    throw new Error(`Signup failed for ${email}: status=${signup.status}`);
  }
  const claims = decodeJwtClaims(token);
  if (claims.aal !== 'aal1' || claims.role !== 'authenticated') {
    throw new Error(`Unexpected signup claims for ${email}: role=${claims.role} aal=${claims.aal}`);
  }
  const prov = await req(`${base}/rest/v1/rpc/provision_user`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: {},
  });
  const platformId = prov.json?.platform_user_id;
  if (prov.status !== 200 || !platformId) {
    throw new Error(`provision_user failed for ${email}: status=${prov.status} body=${prov.text}`);
  }
  const prof = await req(`${base}/rest/v1/rpc/update_my_profile`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: {
      p_display_name: displayName,
      p_preferred_city: city,
      p_preferred_language: 'en',
      p_bio: 'M6-D synthetic user',
      p_accept_terms: true,
      p_accept_privacy: true,
    },
  });
  if (prof.status !== 200) {
    throw new Error(`update_my_profile failed for ${email}: status=${prof.status} body=${prof.text}`);
  }
  return { authId, platformId, token, claims };
}

(async () => {
  const base = 'http://kong:8000';
  const apikey = process.env.ANON_KEY;
  const password = process.env.TEST_PASSWORD;

  const health = await req(`${base}/auth/v1/health`);
  console.log(`HEALTH status=${health.status} version=${health.json?.version} name=${health.json?.name}`);
  if (health.status !== 200) process.exit(2);

  const partA = await signupAndProvision(base, apikey, process.env.PART_A_EMAIL, password, 'M6D Part A', 'Bengaluru');
  const partB = await signupAndProvision(base, apikey, process.env.PART_B_EMAIL, password, 'M6D Part B', 'Bengaluru');
  const mod1  = await signupAndProvision(base, apikey, process.env.MOD1_EMAIL, password, 'M6D Mod 1', 'Bengaluru');
  const mod2  = await signupAndProvision(base, apikey, process.env.MOD2_EMAIL, password, 'M6D Mod 2', 'Bengaluru');

  console.log(`USERS_CREATED partA=${partA.authId}/${partA.platformId} partB=${partB.authId}/${partB.platformId} mod1=${mod1.authId}/${mod1.platformId} mod2=${mod2.authId}/${mod2.platformId}`);
  console.log(`MOD1_INITIAL_JWT role=${mod1.claims.role} aal=${mod1.claims.aal}`);

  // Scenario A: AAL1 ordinary participant RPCs + denial on protected moderator RPCs
  const partIntents = await req(`${base}/rest/v1/rpc/get_my_liquidity_intents`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${partA.token}`, 'Content-Type': 'application/json' },
    body: { p_include_history: false },
  });
  const partReqs = await req(`${base}/rest/v1/rpc/get_my_match_requests`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${partA.token}`, 'Content-Type': 'application/json' },
    body: {},
  });
  const partCaps = await req(`${base}/rest/v1/rpc/get_my_moderation_capabilities`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${partA.token}`, 'Content-Type': 'application/json' },
    body: {},
  });
  const partQueueDeny = await req(`${base}/rest/v1/rpc/get_moderator_dispute_queue`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${partA.token}`, 'Content-Type': 'application/json' },
    body: { p_status_filter: 'active', p_limit: 10 },
  });
  console.log(`SCENARIO_A_PARTICIPANT intents_status=${partIntents.status} reqs_status=${partReqs.status} caps_status=${partCaps.status} caps_reason=${partCaps.json?.reason} queue_deny_status=${partQueueDeny.status} queue_deny_code=${partQueueDeny.json?.code} queue_deny_msg=${partQueueDeny.json?.message}`);
  if (partIntents.status !== 200 || partReqs.status !== 200 || partCaps.status !== 200 || partCaps.json?.can_access_moderation !== false || partCaps.json?.reason !== 'not_moderator') {
    throw new Error('Scenario A participant ordinary/capability checks failed');
  }
  if (partQueueDeny.status !== 403 || !String(partQueueDeny.json?.message || '').includes('FORBIDDEN_MODERATOR_ONLY')) {
    throw new Error(`Scenario A expected 403 FORBIDDEN_MODERATOR_ONLY, got ${partQueueDeny.status}: ${partQueueDeny.text}`);
  }

  // Workstream C: Enroll real GoTrue TOTP factor for mod1
  const enroll = await req(`${base}/auth/v1/factors`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${mod1.token}`, 'Content-Type': 'application/json' },
    body: { factor_type: 'totp', friendly_name: 'm6d_verifier_totp' },
  });
  const factorId = enroll.json?.id;
  const secret = enroll.json?.totp?.secret;
  if (enroll.status !== 200 || !factorId || !secret) {
    throw new Error(`TOTP enrollment failed: status=${enroll.status} body=${enroll.text}`);
  }
  console.log(`TOTP_ENROLL status=${enroll.status} factor_id=${factorId} type=${enroll.json?.type} has_secret=${Boolean(secret)} has_uri=${Boolean(enroll.json?.totp?.uri)}`);

  // Challenge + verify unverified factor to activate it
  const ch1 = await req(`${base}/auth/v1/factors/${factorId}/challenge`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${mod1.token}`, 'Content-Type': 'application/json' },
    body: {},
  });
  const ch1Id = ch1.json?.id;
  if (ch1.status !== 200 || !ch1Id) {
    throw new Error(`TOTP initial challenge failed: status=${ch1.status} body=${ch1.text}`);
  }

  const code1 = generateTotp(secret);
  const ver1 = await req(`${base}/auth/v1/factors/${factorId}/verify`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${mod1.token}`, 'Content-Type': 'application/json' },
    body: { challenge_id: ch1Id, code: code1 },
  });
  if (ver1.status !== 200 || !ver1.json?.access_token) {
    throw new Error(`TOTP initial verify failed: status=${ver1.status} body=${ver1.text}`);
  }
  const ver1Claims = decodeJwtClaims(ver1.json.access_token);
  console.log(`TOTP_VERIFY_ENROLL status=${ver1.status} jwt_aal=${ver1Claims.aal} amr_methods=${(ver1Claims.amr || []).map(a => a.method).join(',')}`);
  if (ver1Claims.aal !== 'aal2') {
    throw new Error(`Expected aal2 after TOTP enroll verify, got ${ver1Claims.aal}`);
  }

  // Confirm factor is now in verified state via GET /auth/v1/factors
  const factorsList = await req(`${base}/auth/v1/factors`, {
    method: 'GET',
    headers: { apikey, Authorization: `Bearer ${ver1.json.access_token}` },
  });
  const enrolledFactor = Array.isArray(factorsList.json) ? factorsList.json.find(f => f.id === factorId) : null;
  console.log(`TOTP_FACTOR_STATE status=${factorsList.status} factor_status=${enrolledFactor?.status}`);
  if (factorsList.status !== 200 || enrolledFactor?.status !== 'verified') {
    throw new Error(`Factor not verified: ${factorsList.text}`);
  }

  // Logout sessions for clean transition to Phase 2
  await req(`${base}/auth/v1/logout`, { method: 'POST', headers: { apikey, Authorization: `Bearer ${partA.token}` } });
  await req(`${base}/auth/v1/logout`, { method: 'POST', headers: { apikey, Authorization: `Bearer ${partB.token}` } });
  await req(`${base}/auth/v1/logout`, { method: 'POST', headers: { apikey, Authorization: `Bearer ${ver1.json.access_token}` } });
  await req(`${base}/auth/v1/logout`, { method: 'POST', headers: { apikey, Authorization: `Bearer ${mod2.token}` } });

  // Return non-sensitive IDs + secret ONLY via stdout? NO! Never print secret!
  // Instead, keep secret in memory? Phase 2 needs the secret OR we can pass a freshly generated factor OR run Phase 2 inside a single Node process after DB setup!
  // Wait: passing non-secret IDs out, or better yet, let Node print ONLY IDs, and generate/use TOTP inside a single continuous flow or store secret ONLY in Node memory?
  // Wait: if Phase 1 exits, Node memory goes away! Let's run DB promotion + fixture seeding from inside Node? No, Node doesn't have psql, OR PowerShell can feed stdin / orchestrate!
  // Wait: we must NEVER print TOTP secret to stdout/logs/disk! So how can Node keep the TOTP secret in memory across DB seeding?
  // Easy! Node can read a line from stdin (or pause waiting for a signal? No, stdin EOF happens with `docker exec -i`), OR even simpler:
  // Write a tiny local HTTP/TCP callback? No, even simpler: in Phase 2, we can enroll/verify OR pass a second factor? No, Workstream C & D say verify the factor, then use it!
  // Even better: PowerShell can pass DB seed via `docker exec` BEFORE enrolling, OR Node in `supabase_pg_meta_local_exchange` can run the ENTIRE test in ONE process and invoke DB commands? No, `pg_meta` container doesn't have docker CLI.
  //Wait: PowerShell CAN start `node` with `System.Diagnostics.Process` redirecting BOTH stdin and stdout, keeping `secret` strictly inside Node's V8 heap memory while PowerShell runs `docker exec psql` between Phase 1 and Phase 2!!
  // Let's verify: zero secrets ever printed, zero secrets on disk, zero secrets in PowerShell variables!
})();
'@

    # Instead of complex bidirectional IPC, we can seed synthetic disputes FIRST (right after signup/provision in Phase 1), OR run TWO steps where Step 1 signs up + promotes + seeds via psql, and Step 2 runs the ENTIRE GoTrue TOTP enroll + AAL1/AAL2 PostgREST + downgrade flow in ONE single Node process!
    # Wait: let's check that! If Step 1 signs up & provisions the 4 users (pure GoTrue + PostgREST, returns ONLY UUIDs!), then PowerShell runs `docker exec psql` to temporarily promote mod1/mod2 and seed the 3 synthetic disputes, and then Step 2 runs ONE single Node process that:
    # 1. Signs in mod1 -> AAL1 JWT -> tests Scenario B (AAL1 moderator denied)!
    # 2. Enrolls TOTP factor -> keeps secret strictly in Node memory -> challenges & verifies -> factor is 'verified' -> signs in fresh AAL1 -> challenges verified factor & verifies -> obtains genuine AAL2 JWT -> tests Scenario C (AAL2 moderator queue, assigned detail, unassigned deny, self deny, direct RLS)!
    # 3. Tests Scenario D (logout -> token invalidated -> fresh AAL1 login -> capabilities false + queue/detail denied -> logout)!
    # That is 100% single-process in-memory TOTP secret handling, ZERO secrets on disk or stdout, and ZERO IPC complexity!

    $setupNode = @'
const { Buffer } = require('buffer');

async function req(url, { method = 'GET', headers = {}, body } = {}) {
  const res = await fetch(url, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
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

async function signupAndProvision(base, apikey, email, password, displayName, city) {
  const signup = await req(`${base}/auth/v1/signup`, {
    method: 'POST',
    headers: { apikey, 'Content-Type': 'application/json' },
    body: { email, password },
  });
  const token = signup.json?.access_token;
  const authId = signup.json?.user?.id;
  if (signup.status !== 200 || !token || !authId) {
    throw new Error(`Signup failed for ${email}: status=${signup.status}`);
  }
  const claims = decodeJwtClaims(token);
  if (claims.aal !== 'aal1' || claims.role !== 'authenticated') {
    throw new Error(`Unexpected signup claims for ${email}: role=${claims.role} aal=${claims.aal}`);
  }
  const prov = await req(`${base}/rest/v1/rpc/provision_user`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: {},
  });
  const platformId = prov.json?.platform_user_id;
  if (prov.status !== 200 || !platformId) {
    throw new Error(`provision_user failed for ${email}: status=${prov.status} body=${prov.text}`);
  }
  const prof = await req(`${base}/rest/v1/rpc/update_my_profile`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: {
      p_display_name: displayName,
      p_preferred_city: city,
      p_preferred_language: 'en',
      p_bio: 'M6-D synthetic user',
      p_accept_terms: true,
      p_accept_privacy: true,
    },
  });
  if (prof.status !== 200) {
    throw new Error(`update_my_profile failed for ${email}: status=${prof.status} body=${prof.text}`);
  }
  return { authId, platformId, token, claims };
}

(async () => {
  const base = 'http://kong:8000';
  const apikey = process.env.ANON_KEY;
  const password = process.env.TEST_PASSWORD;

  const health = await req(`${base}/auth/v1/health`);
  console.log(`STEP_HEALTH status=${health.status} version=${health.json?.version} name=${health.json?.name}`);
  if (health.status !== 200) process.exit(2);

  const partA = await signupAndProvision(base, apikey, process.env.PART_A_EMAIL, password, 'M6D Part A', 'Bengaluru');
  const partB = await signupAndProvision(base, apikey, process.env.PART_B_EMAIL, password, 'M6D Part B', 'Bengaluru');
  const mod1  = await signupAndProvision(base, apikey, process.env.MOD1_EMAIL, password, 'M6D Mod 1', 'Bengaluru');
  const mod2  = await signupAndProvision(base, apikey, process.env.MOD2_EMAIL, password, 'M6D Mod 2', 'Bengaluru');

  console.log(`IDS_PARTA auth=${partA.authId} pu=${partA.platformId}`);
  console.log(`IDS_PARTB auth=${partB.authId} pu=${partB.platformId}`);
  console.log(`IDS_MOD1 auth=${mod1.authId} pu=${mod1.platformId}`);
  console.log(`IDS_MOD2 auth=${mod2.authId} pu=${mod2.platformId}`);

  // Scenario A: AAL1 ordinary participant RPCs + denial on protected moderator RPCs
  const partIntents = await req(`${base}/rest/v1/rpc/get_my_liquidity_intents`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${partA.token}`, 'Content-Type': 'application/json' },
    body: { p_include_history: false },
  });
  const partReqs = await req(`${base}/rest/v1/rpc/get_my_match_requests`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${partA.token}`, 'Content-Type': 'application/json' },
    body: {},
  });
  const partCaps = await req(`${base}/rest/v1/rpc/get_my_moderation_capabilities`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${partA.token}`, 'Content-Type': 'application/json' },
    body: {},
  });
  const partQueueDeny = await req(`${base}/rest/v1/rpc/get_moderator_dispute_queue`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${partA.token}`, 'Content-Type': 'application/json' },
    body: { p_status_filter: 'active', p_limit: 10 },
  });
  const partDetailDeny = await req(`${base}/rest/v1/rpc/get_moderator_dispute_detail`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${partA.token}`, 'Content-Type': 'application/json' },
    body: { p_dispute_id: '00000000-0000-0000-0000-000000000001' },
  });

  console.log(`SCENARIO_A intents=${partIntents.status} reqs=${partReqs.status} caps=${partCaps.status}/${partCaps.json?.reason} queue_deny=${partQueueDeny.status}/${partQueueDeny.json?.code} detail_deny=${partDetailDeny.status}/${partDetailDeny.json?.code}`);
  if (partIntents.status !== 200 || partReqs.status !== 200 || partCaps.status !== 200 || partCaps.json?.can_access_moderation !== false || partCaps.json?.reason !== 'not_moderator') {
    throw new Error('Scenario A participant ordinary/capability check failed');
  }
  if (partQueueDeny.status !== 403 || !String(partQueueDeny.json?.message || '').includes('FORBIDDEN_MODERATOR_ONLY')) {
    throw new Error(`Scenario A expected 403 FORBIDDEN_MODERATOR_ONLY on queue, got ${partQueueDeny.status}: ${partQueueDeny.text}`);
  }
  if (partDetailDeny.status !== 403 || !String(partDetailDeny.json?.message || '').includes('FORBIDDEN_MODERATOR_ONLY')) {
    throw new Error(`Scenario A expected 403 FORBIDDEN_MODERATOR_ONLY on detail, got ${partDetailDeny.status}: ${partDetailDeny.text}`);
  }

  for (const t of [partA.token, partB.token, mod1.token, mod2.token]) {
    await req(`${base}/auth/v1/logout`, { method: 'POST', headers: { apikey, Authorization: `Bearer ${t}` } });
  }
})();
'@

    $setupRes = Invoke-NodeInContainer -Script $setupNode -EnvArgs @(
        '-e', "ANON_KEY=$AnonKey",
        '-e', "TEST_PASSWORD=$Password",
        '-e', "PART_A_EMAIL=$PartAEmail",
        '-e', "PART_B_EMAIL=$PartBEmail",
        '-e', "MOD1_EMAIL=$Mod1Email",
        '-e', "MOD2_EMAIL=$Mod2Email"
    )
    if ($setupRes.ExitCode -ne 0) {
        throw "Phase 1 setup/Scenario A failed:`n$($setupRes.Output)"
    }
    $setupOut = $setupRes.Output
    Write-Host ($setupOut.Trim())

    foreach ($k in @('PARTA', 'PARTB', 'MOD1', 'MOD2')) {
        $m = [regex]::Match($setupOut, "IDS_${k} auth=([0-9a-f-]{36}) pu=([0-9a-f-]{36})")
        if (-not $m.Success) { throw "Missing IDs for $k" }
        $AuthIds[$k] = $m.Groups[1].Value
        $PlatformIds[$k] = $m.Groups[2].Value
    }

    Write-Host "=== Phase 2: Temporary Local Role Promotion & Ephemeral Dispute Seeding ==="

    $CreatedIds = @{
        Intents = @(
            [guid]::NewGuid().ToString(), [guid]::NewGuid().ToString(),
            [guid]::NewGuid().ToString(), [guid]::NewGuid().ToString(),
            [guid]::NewGuid().ToString(), [guid]::NewGuid().ToString()
        )
        Requests = @(
            [guid]::NewGuid().ToString(), [guid]::NewGuid().ToString(), [guid]::NewGuid().ToString()
        )
        Allocations = @(
            [guid]::NewGuid().ToString(), [guid]::NewGuid().ToString(), [guid]::NewGuid().ToString()
        )
        Sessions = @(
            [guid]::NewGuid().ToString(), [guid]::NewGuid().ToString(), [guid]::NewGuid().ToString()
        )
        Conversations = @(
            [guid]::NewGuid().ToString(), [guid]::NewGuid().ToString(), [guid]::NewGuid().ToString()
        )
        Messages = @(
            [guid]::NewGuid().ToString(), [guid]::NewGuid().ToString(), [guid]::NewGuid().ToString()
        )
        Disputes = @(
            [guid]::NewGuid().ToString(), # [0] dispAssigned (mod1)
            [guid]::NewGuid().ToString(), # [1] dispOtherMod (mod2)
            [guid]::NewGuid().ToString()  # [2] dispSelf (mod1 participant, open)
        )
    }

    $seedSql = @"
UPDATE public.platform_users
SET role = 'moderator', account_status = 'active'
WHERE id IN ('$($PlatformIds['MOD1'])', '$($PlatformIds['MOD2'])');

INSERT INTO public.liquidity_intents (
    id, owner_user_id, have_type, need_type, requested_amount_paise, reserved_amount_paise,
    approx_location, approx_geohash, area_label, discovery_radius_meters,
    available_from, available_until, status
) VALUES
    ('$($CreatedIds.Intents[0])', '$($PlatformIds['PARTA'])', 'cash', 'upi', 200000, 200000, ST_SetSRID(ST_MakePoint(77.5946, 12.9716), 4326)::geography, 'tdr1y00', 'Indiranagar', 5000, now() - interval '1 hour', now() + interval '6 hours', 'fully_allocated'),
    ('$($CreatedIds.Intents[1])', '$($PlatformIds['PARTB'])', 'upi', 'cash', 200000, 200000, ST_SetSRID(ST_MakePoint(77.5950, 12.9720), 4326)::geography, 'tdr1y01', 'Indiranagar', 5000, now() - interval '1 hour', now() + interval '6 hours', 'fully_allocated'),
    ('$($CreatedIds.Intents[2])', '$($PlatformIds['PARTA'])', 'cash', 'upi', 250000, 250000, ST_SetSRID(ST_MakePoint(77.5946, 12.9716), 4326)::geography, 'tdr1y02', 'Koramangala', 5000, now() - interval '1 hour', now() + interval '6 hours', 'fully_allocated'),
    ('$($CreatedIds.Intents[3])', '$($PlatformIds['PARTB'])', 'upi', 'cash', 250000, 250000, ST_SetSRID(ST_MakePoint(77.5950, 12.9720), 4326)::geography, 'tdr1y03', 'Koramangala', 5000, now() - interval '1 hour', now() + interval '6 hours', 'fully_allocated'),
    ('$($CreatedIds.Intents[4])', '$($PlatformIds['MOD1'])',  'cash', 'upi', 300000, 300000, ST_SetSRID(ST_MakePoint(77.5946, 12.9716), 4326)::geography, 'tdr1y04', 'HSR Layout', 5000, now() - interval '1 hour', now() + interval '6 hours', 'fully_allocated'),
    ('$($CreatedIds.Intents[5])', '$($PlatformIds['PARTB'])', 'upi', 'cash', 300000, 300000, ST_SetSRID(ST_MakePoint(77.5950, 12.9720), 4326)::geography, 'tdr1y05', 'HSR Layout', 5000, now() - interval '1 hour', now() + interval '6 hours', 'fully_allocated');

INSERT INTO public.match_requests (
    id, requester_user_id, requester_intent_id, target_user_id, target_intent_id,
    proposed_amount_paise, status, idempotency_key, expires_at, responded_at
) VALUES
    ('$($CreatedIds.Requests[0])', '$($PlatformIds['PARTA'])', '$($CreatedIds.Intents[0])', '$($PlatformIds['PARTB'])', '$($CreatedIds.Intents[1])', 200000, 'converted_to_allocation', gen_random_uuid(), now() + interval '2 hours', now()),
    ('$($CreatedIds.Requests[1])', '$($PlatformIds['PARTA'])', '$($CreatedIds.Intents[2])', '$($PlatformIds['PARTB'])', '$($CreatedIds.Intents[3])', 250000, 'converted_to_allocation', gen_random_uuid(), now() + interval '2 hours', now()),
    ('$($CreatedIds.Requests[2])', '$($PlatformIds['MOD1'])',  '$($CreatedIds.Intents[4])', '$($PlatformIds['PARTB'])', '$($CreatedIds.Intents[5])', 300000, 'converted_to_allocation', gen_random_uuid(), now() + interval '2 hours', now());

INSERT INTO public.match_allocations (
    id, match_request_id, cash_provider_intent_id, upi_provider_intent_id,
    cash_provider_user_id, upi_provider_user_id, allocated_amount_paise,
    status, reservation_expires_at, idempotency_key
) VALUES
    ('$($CreatedIds.Allocations[0])', '$($CreatedIds.Requests[0])', '$($CreatedIds.Intents[0])', '$($CreatedIds.Intents[1])', '$($PlatformIds['PARTA'])', '$($PlatformIds['PARTB'])', 200000, 'disputed', now() + interval '2 hours', gen_random_uuid()),
    ('$($CreatedIds.Allocations[1])', '$($CreatedIds.Requests[1])', '$($CreatedIds.Intents[2])', '$($CreatedIds.Intents[3])', '$($PlatformIds['PARTA'])', '$($PlatformIds['PARTB'])', 250000, 'disputed', now() + interval '2 hours', gen_random_uuid()),
    ('$($CreatedIds.Allocations[2])', '$($CreatedIds.Requests[2])', '$($CreatedIds.Intents[4])', '$($CreatedIds.Intents[5])', '$($PlatformIds['MOD1'])',  '$($PlatformIds['PARTB'])', 300000, 'disputed', now() + interval '2 hours', gen_random_uuid());

INSERT INTO public.exchange_sessions (id, allocation_id, status) VALUES
    ('$($CreatedIds.Sessions[0])', '$($CreatedIds.Allocations[0])', 'disputed'),
    ('$($CreatedIds.Sessions[1])', '$($CreatedIds.Allocations[1])', 'disputed'),
    ('$($CreatedIds.Sessions[2])', '$($CreatedIds.Allocations[2])', 'disputed');

INSERT INTO public.conversations (id, allocation_id, status) VALUES
    ('$($CreatedIds.Conversations[0])', '$($CreatedIds.Allocations[0])', 'read_only'),
    ('$($CreatedIds.Conversations[1])', '$($CreatedIds.Allocations[1])', 'read_only'),
    ('$($CreatedIds.Conversations[2])', '$($CreatedIds.Allocations[2])', 'read_only');

INSERT INTO public.conversation_participants (conversation_id, user_id) VALUES
    ('$($CreatedIds.Conversations[0])', '$($PlatformIds['PARTA'])'),
    ('$($CreatedIds.Conversations[0])', '$($PlatformIds['PARTB'])'),
    ('$($CreatedIds.Conversations[1])', '$($PlatformIds['PARTA'])'),
    ('$($CreatedIds.Conversations[1])', '$($PlatformIds['PARTB'])'),
    ('$($CreatedIds.Conversations[2])', '$($PlatformIds['MOD1'])'),
    ('$($CreatedIds.Conversations[2])', '$($PlatformIds['PARTB'])');

INSERT INTO public.messages (id, conversation_id, sender_user_id, body_text, client_message_id) VALUES
    ('$($CreatedIds.Messages[0])', '$($CreatedIds.Conversations[0])', '$($PlatformIds['PARTA'])', 'M6-D assigned dispute chat evidence message.', gen_random_uuid()),
    ('$($CreatedIds.Messages[1])', '$($CreatedIds.Conversations[1])', '$($PlatformIds['PARTA'])', 'M6-D other-moderator confidential message.', gen_random_uuid()),
    ('$($CreatedIds.Messages[2])', '$($CreatedIds.Conversations[2])', '$($PlatformIds['MOD1'])',  'M6-D self-involved confidential message.', gen_random_uuid());

INSERT INTO public.disputes (
    id, allocation_id, opened_by_user_id, reason_code, description,
    status, assigned_moderator_id, claimed_at
) VALUES
    ('$($CreatedIds.Disputes[0])', '$($CreatedIds.Allocations[0])', '$($PlatformIds['PARTA'])', 'counterparty_no_show', 'M6-D assigned non-self dispute for AAL2 verification.', 'under_review', '$($PlatformIds['MOD1'])', now() - interval '5 minutes'),
    ('$($CreatedIds.Disputes[1])', '$($CreatedIds.Allocations[1])', '$($PlatformIds['PARTA'])', 'amount_mismatch',      'M6-D dispute assigned to another moderator.',         'under_review', '$($PlatformIds['MOD2'])', now() - interval '5 minutes'),
    ('$($CreatedIds.Disputes[2])', '$($CreatedIds.Allocations[2])', '$($PlatformIds['MOD1'])',  'counterparty_no_show', 'M6-D self-involved dispute opened by mod1.',           'open',         NULL,                        NULL);
"@
    Invoke-DbScalar -Sql $seedSql | Out-Null
    Write-Host "SEEDED_DISPUTES assigned=$($CreatedIds.Disputes[0]) other_mod=$($CreatedIds.Disputes[1]) self=$($CreatedIds.Disputes[2])"

    Write-Host "=== Phase 3: Real GoTrue TOTP Flow + PostgREST AAL1/AAL2 Authorization + Downgrade ==="

    $verifyNode = @'
const crypto = require('crypto');
const { Buffer } = require('buffer');

async function req(url, { method = 'GET', headers = {}, body } = {}) {
  const res = await fetch(url, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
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

function base32ToBuffer(base32) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  const cleaned = String(base32 || '').toUpperCase().replace(/=+$/g, '').replace(/\s+/g, '');
  let bits = 0;
  let value = 0;
  const out = [];
  for (const ch of cleaned) {
    const idx = alphabet.indexOf(ch);
    if (idx === -1) throw new Error('Invalid base32 character in TOTP secret');
    value = (value << 5) | idx;
    bits += 5;
    if (bits >= 8) {
      out.push((value >>> (bits - 8)) & 0xff);
      bits -= 8;
    }
  }
  return Buffer.from(out);
}

function generateTotp(secretBase32, stepOffset = 0) {
  const key = base32ToBuffer(secretBase32);
  const counter = Math.floor(Date.now() / 1000 / 30) + stepOffset;
  const msg = Buffer.alloc(8);
  msg.writeBigUInt64BE(BigInt(counter));
  const hmac = crypto.createHmac('sha1', key).update(msg).digest();
  const offset = hmac[hmac.length - 1] & 0x0f;
  const codeInt = ((hmac[offset] & 0x7f) << 24) |
                  ((hmac[offset + 1] & 0xff) << 16) |
                  ((hmac[offset + 2] & 0xff) << 8) |
                  (hmac[offset + 3] & 0xff);
  return String(codeInt % 1000000).padStart(6, '0');
}

(async () => {
  const base = 'http://kong:8000';
  const apikey = process.env.ANON_KEY;
  const modEmail = process.env.MOD1_EMAIL;
  const password = process.env.TEST_PASSWORD;
  const dispAssigned = process.env.DISP_ASSIGNED;
  const dispOtherMod = process.env.DISP_OTHER_MOD;
  const dispSelf = process.env.DISP_SELF;

  // 1. Authenticate mod1 -> genuine AAL1 session
  const login1 = await req(`${base}/auth/v1/token?grant_type=password`, {
    method: 'POST',
    headers: { apikey, 'Content-Type': 'application/json' },
    body: { email: modEmail, password },
  });
  const aal1Token = login1.json?.access_token;
  if (login1.status !== 200 || !aal1Token) {
    throw new Error(`Mod1 AAL1 login failed: status=${login1.status}`);
  }
  const aal1Claims = decodeJwtClaims(aal1Token);
  console.log(`WORKSTREAM_C_LOGIN1 status=${login1.status} jwt_role=${aal1Claims.role} jwt_aal=${aal1Claims.aal}`);
  if (aal1Claims.aal !== 'aal1') {
    throw new Error(`Expected aal1 claim on password login, got ${aal1Claims.aal}`);
  }

  // Scenario B: AAL1 moderator capabilities + queue/detail denials
  const bCaps = await req(`${base}/rest/v1/rpc/get_my_moderation_capabilities`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${aal1Token}`, 'Content-Type': 'application/json' },
    body: {},
  });
  const bQueue = await req(`${base}/rest/v1/rpc/get_moderator_dispute_queue`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${aal1Token}`, 'Content-Type': 'application/json' },
    body: { p_status_filter: 'active', p_limit: 25 },
  });
  const bDetail = await req(`${base}/rest/v1/rpc/get_moderator_dispute_detail`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${aal1Token}`, 'Content-Type': 'application/json' },
    body: { p_dispute_id: dispAssigned },
  });
  console.log(`SCENARIO_B_AAL1_MOD caps=${bCaps.status}/priv=${bCaps.json?.is_privileged_role}/aal=${bCaps.json?.aal_verified}/access=${bCaps.json?.can_access_moderation}/reason=${bCaps.json?.reason} queue=${bQueue.status}/${bQueue.json?.code} detail=${bDetail.status}/${bDetail.json?.code}`);
  if (bCaps.status !== 200 || bCaps.json?.is_privileged_role !== true || bCaps.json?.aal_verified !== false || bCaps.json?.can_access_moderation !== false || bCaps.json?.reason !== 'mfa_required') {
    throw new Error(`Scenario B caps mismatch: ${bCaps.text}`);
  }
  if (bQueue.status !== 403 || !String(bQueue.json?.message || '').includes('MFA_REQUIRED')) {
    throw new Error(`Scenario B queue expected 403 MFA_REQUIRED: ${bQueue.status} ${bQueue.text}`);
  }
  if (bDetail.status !== 403 || !String(bDetail.json?.message || '').includes('MFA_REQUIRED')) {
    throw new Error(`Scenario B detail expected 403 MFA_REQUIRED: ${bDetail.status} ${bDetail.text}`);
  }

  // 2. Workstream C: Real GoTrue TOTP enrollment (secret kept strictly in memory)
  const enroll = await req(`${base}/auth/v1/factors`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${aal1Token}`, 'Content-Type': 'application/json' },
    body: { factor_type: 'totp', friendly_name: 'm6d_verifier_totp' },
  });
  const factorId = enroll.json?.id;
  const secret = enroll.json?.totp?.secret;
  if (enroll.status !== 200 || !factorId || !secret) {
    throw new Error(`TOTP enrollment failed: status=${enroll.status} body=${enroll.text}`);
  }
  console.log(`WORKSTREAM_C_ENROLL status=${enroll.status} factor_id=${factorId} type=${enroll.json?.type} has_secret=${Boolean(secret)} has_qr=${Boolean(enroll.json?.totp?.qr_code)} has_uri=${Boolean(enroll.json?.totp?.uri)}`);

  // Challenge + verify to confirm factor
  const ch1 = await req(`${base}/auth/v1/factors/${factorId}/challenge`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${aal1Token}`, 'Content-Type': 'application/json' },
    body: {},
  });
  if (ch1.status !== 200 || !ch1.json?.id) {
    throw new Error(`TOTP confirm challenge failed: status=${ch1.status} body=${ch1.text}`);
  }
  const ver1 = await req(`${base}/auth/v1/factors/${factorId}/verify`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${aal1Token}`, 'Content-Type': 'application/json' },
    body: { challenge_id: ch1.json.id, code: generateTotp(secret) },
  });
  if (ver1.status !== 200 || !ver1.json?.access_token) {
    throw new Error(`TOTP confirm verify failed: status=${ver1.status} body=${ver1.text}`);
  }
  const factorsRes = await req(`${base}/auth/v1/user`, {
    method: 'GET',
    headers: { apikey, Authorization: `Bearer ${ver1.json.access_token}` },
  });
  const factorsList = Array.isArray(factorsRes.json?.factors) ? factorsRes.json.factors : [];
  const verifiedFactor = factorsList.find(f => f.id === factorId);
  console.log(`WORKSTREAM_C_FACTOR_CONFIRMED status=${ver1.status} user_status=${factorsRes.status} factor_state=${verifiedFactor?.status}`);
  if (factorsRes.status !== 200 || verifiedFactor?.status !== 'verified') {
    throw new Error(`Factor did not reach verified state: ${factorsRes.text}`);
  }

  // Fresh AAL1 password sign-in, then challenge the ALREADY-VERIFIED factor to mint genuine AAL2 JWT
  const login2 = await req(`${base}/auth/v1/token?grant_type=password`, {
    method: 'POST',
    headers: { apikey, 'Content-Type': 'application/json' },
    body: { email: modEmail, password },
  });
  const freshAal1Token = login2.json?.access_token;
  const freshAal1Claims = decodeJwtClaims(freshAal1Token);
  if (login2.status !== 200 || !freshAal1Token || freshAal1Claims.aal !== 'aal1') {
    throw new Error(`Fresh AAL1 login with verified factor failed: status=${login2.status} aal=${freshAal1Claims.aal}`);
  }

  const ch2 = await req(`${base}/auth/v1/factors/${factorId}/challenge`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${freshAal1Token}`, 'Content-Type': 'application/json' },
    body: {},
  });
  if (ch2.status !== 200 || !ch2.json?.id) {
    throw new Error(`Verified factor challenge failed: status=${ch2.status} body=${ch2.text}`);
  }
  const ver2 = await req(`${base}/auth/v1/factors/${factorId}/verify`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${freshAal1Token}`, 'Content-Type': 'application/json' },
    body: { challenge_id: ch2.json.id, code: generateTotp(secret) },
  });
  const aal2Token = ver2.json?.access_token;
  const aal2Claims = decodeJwtClaims(aal2Token);
  const amrMethods = Array.isArray(aal2Claims.amr) ? aal2Claims.amr.map(x => x.method).join(',') : '';
  console.log(`WORKSTREAM_C_AAL2_SESSION status=${ver2.status} jwt_aal=${aal2Claims.aal} amr=${amrMethods}`);
  if (ver2.status !== 200 || !aal2Token || aal2Claims.aal !== 'aal2' || !amrMethods.includes('totp')) {
    throw new Error(`Expected genuine AAL2 JWT with totp amr, got status=${ver2.status} aal=${aal2Claims.aal} amr=${amrMethods}`);
  }

  // 3. Scenario C: AAL2 moderator PostgREST authorization
  const cCaps = await req(`${base}/rest/v1/rpc/get_my_moderation_capabilities`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${aal2Token}`, 'Content-Type': 'application/json' },
    body: {},
  });
  console.log(`SCENARIO_C_CAPS status=${cCaps.status} priv=${cCaps.json?.is_privileged_role} aal=${cCaps.json?.aal_verified} access=${cCaps.json?.can_access_moderation} claim=${cCaps.json?.can_claim_disputes} resolve=${cCaps.json?.can_resolve_disputes} reason=${cCaps.json?.reason}`);
  if (cCaps.status !== 200 || cCaps.json?.can_access_moderation !== true || cCaps.json?.aal_verified !== true || cCaps.json?.reason !== 'authorized') {
    throw new Error(`Scenario C caps failed: ${cCaps.text}`);
  }

  const cQueue = await req(`${base}/rest/v1/rpc/get_moderator_dispute_queue`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${aal2Token}`, 'Content-Type': 'application/json' },
    body: { p_status_filter: 'active', p_limit: 50 },
  });
  const queueItems = Array.isArray(cQueue.json?.items) ? cQueue.json.items : [];
  const queueIds = queueItems.map(i => i.dispute_id);
  const hasAssigned = queueIds.includes(dispAssigned);
  const hasOtherMod = queueIds.includes(dispOtherMod);
  const hasSelf = queueIds.includes(dispSelf);
  console.log(`SCENARIO_C_QUEUE status=${cQueue.status} count=${queueIds.length} has_assigned=${hasAssigned} has_other_mod=${hasOtherMod} has_self=${hasSelf}`);
  if (cQueue.status !== 200 || !hasAssigned || hasOtherMod || hasSelf) {
    throw new Error(`Scenario C queue isolation failed: hasAssigned=${hasAssigned} hasOtherMod=${hasOtherMod} hasSelf=${hasSelf}`);
  }

  const cDetailAssigned = await req(`${base}/rest/v1/rpc/get_moderator_dispute_detail`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${aal2Token}`, 'Content-Type': 'application/json' },
    body: { p_dispute_id: dispAssigned },
  });
  const cDetailOther = await req(`${base}/rest/v1/rpc/get_moderator_dispute_detail`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${aal2Token}`, 'Content-Type': 'application/json' },
    body: { p_dispute_id: dispOtherMod },
  });
  const cDetailSelf = await req(`${base}/rest/v1/rpc/get_moderator_dispute_detail`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${aal2Token}`, 'Content-Type': 'application/json' },
    body: { p_dispute_id: dispSelf },
  });
  const directRlsAal2 = await req(`${base}/rest/v1/disputes?select=id`, {
    method: 'GET',
    headers: { apikey, Authorization: `Bearer ${aal2Token}` },
  });
  const rlsAal2Ids = Array.isArray(directRlsAal2.json) ? directRlsAal2.json.map(r => r.id) : [];

  const directRlsAal1 = await req(`${base}/rest/v1/disputes?select=id`, {
    method: 'GET',
    headers: { apikey, Authorization: `Bearer ${aal1Token}` },
  });
  const rlsAal1Ids = Array.isArray(directRlsAal1.json) ? directRlsAal1.json.map(r => r.id) : [];

  console.log(`SCENARIO_C_DETAIL_ASSIGNED status=${cDetailAssigned.status} id_match=${cDetailAssigned.json?.dispute?.id === dispAssigned} msg_count=${cDetailAssigned.json?.returned_message_count} truncated=${cDetailAssigned.json?.messages_truncated} limit=${cDetailAssigned.json?.messages_limit}`);
  console.log(`SCENARIO_C_DETAIL_OTHER_DENY status=${cDetailOther.status} code=${cDetailOther.json?.code} msg=${cDetailOther.json?.message}`);
  console.log(`SCENARIO_C_DETAIL_SELF_DENY status=${cDetailSelf.status} code=${cDetailSelf.json?.code} msg=${cDetailSelf.json?.message}`);
  console.log(`SCENARIO_C_DIRECT_RLS_DISPUTES aal2_count=${rlsAal2Ids.length} aal2_has_assigned=${rlsAal2Ids.includes(dispAssigned)} aal2_has_other=${rlsAal2Ids.includes(dispOtherMod)} aal1_count=${rlsAal1Ids.length} aal1_has_assigned=${rlsAal1Ids.includes(dispAssigned)}`);

  if (cDetailAssigned.status !== 200 || cDetailAssigned.json?.dispute?.id !== dispAssigned || cDetailAssigned.json?.returned_message_count !== 1 || cDetailAssigned.json?.messages_truncated !== false) {
    throw new Error(`Scenario C assigned detail failed: ${cDetailAssigned.status} ${cDetailAssigned.text}`);
  }
  if (cDetailOther.status !== 403 || !String(cDetailOther.json?.message || '').includes('DISPUTE_ACCESS_DENIED')) {
    throw new Error(`Scenario C unassigned detail expected 403 DISPUTE_ACCESS_DENIED: ${cDetailOther.status} ${cDetailOther.text}`);
  }
  if (cDetailSelf.status !== 403 || !String(cDetailSelf.json?.message || '').includes('DISPUTE_ACCESS_DENIED')) {
    throw new Error(`Scenario C self detail expected 403 DISPUTE_ACCESS_DENIED: ${cDetailSelf.status} ${cDetailSelf.text}`);
  }
  if (directRlsAal2.status !== 200 || !rlsAal2Ids.includes(dispAssigned) || rlsAal2Ids.includes(dispOtherMod)) {
    throw new Error(`Scenario C direct AAL2 RLS disputes isolation failed: ${directRlsAal2.status} ${directRlsAal2.text}`);
  }
  if (directRlsAal1.status !== 200 || rlsAal1Ids.includes(dispAssigned) || rlsAal1Ids.includes(dispOtherMod)) {
    throw new Error(`Scenario C direct AAL1 RLS disputes isolation failed: ${directRlsAal1.status} ${directRlsAal1.text}`);
  }

  // 4. Scenario D: Session assurance downgrade via real GoTrue HTTP logout + fresh AAL1 sign-in
  const logoutAal2 = await req(`${base}/auth/v1/logout`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${aal2Token}` },
  });
  const postLogoutUser = await req(`${base}/auth/v1/user`, {
    method: 'GET',
    headers: { apikey, Authorization: `Bearer ${aal2Token}` },
  });
  const loginDowngraded = await req(`${base}/auth/v1/token?grant_type=password`, {
    method: 'POST',
    headers: { apikey, 'Content-Type': 'application/json' },
    body: { email: modEmail, password },
  });
  const downgradedToken = loginDowngraded.json?.access_token;
  const downgradedClaims = decodeJwtClaims(downgradedToken);

  const dCaps = await req(`${base}/rest/v1/rpc/get_my_moderation_capabilities`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${downgradedToken}`, 'Content-Type': 'application/json' },
    body: {},
  });
  const dQueue = await req(`${base}/rest/v1/rpc/get_moderator_dispute_queue`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${downgradedToken}`, 'Content-Type': 'application/json' },
    body: { p_status_filter: 'active', p_limit: 25 },
  });
  const dDetail = await req(`${base}/rest/v1/rpc/get_moderator_dispute_detail`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${downgradedToken}`, 'Content-Type': 'application/json' },
    body: { p_dispute_id: dispAssigned },
  });

  console.log(`SCENARIO_D_DOWNGRADE logout_status=${logoutAal2.status} post_logout_user=${postLogoutUser.status} relogin_status=${loginDowngraded.status} jwt_aal=${downgradedClaims.aal} caps=${dCaps.status}/${dCaps.json?.can_access_moderation}/${dCaps.json?.reason} queue=${dQueue.status}/${dQueue.json?.code} detail=${dDetail.status}/${dDetail.json?.code}`);

  if (logoutAal2.status !== 204 || postLogoutUser.status === 200) {
    throw new Error(`Scenario D logout failed: logout=${logoutAal2.status} user=${postLogoutUser.status}`);
  }
  if (loginDowngraded.status !== 200 || downgradedClaims.aal !== 'aal1') {
    throw new Error(`Scenario D expected fresh AAL1 login, got ${loginDowngraded.status} aal=${downgradedClaims.aal}`);
  }
  if (dCaps.status !== 200 || dCaps.json?.can_access_moderation !== false || dCaps.json?.reason !== 'mfa_required') {
    throw new Error(`Scenario D capabilities expected mfa_required: ${dCaps.text}`);
  }
  if (dQueue.status !== 403 || !String(dQueue.json?.message || '').includes('MFA_REQUIRED')) {
    throw new Error(`Scenario D queue expected 403 MFA_REQUIRED: ${dQueue.status} ${dQueue.text}`);
  }
  if (dDetail.status !== 403 || !String(dDetail.json?.message || '').includes('MFA_REQUIRED')) {
    throw new Error(`Scenario D detail expected 403 MFA_REQUIRED: ${dDetail.status} ${dDetail.text}`);
  }

  // Clean up remaining active sessions
  await req(`${base}/auth/v1/logout`, { method: 'POST', headers: { apikey, Authorization: `Bearer ${aal1Token}` } });
  await req(`${base}/auth/v1/logout`, { method: 'POST', headers: { apikey, Authorization: `Bearer ${downgradedToken}` } });
})();
'@

    $verifyRes = Invoke-NodeInContainer -Script $verifyNode -EnvArgs @(
        '-e', "ANON_KEY=$AnonKey",
        '-e', "MOD1_EMAIL=$Mod1Email",
        '-e', "TEST_PASSWORD=$Password",
        '-e', "DISP_ASSIGNED=$($CreatedIds.Disputes[0])",
        '-e', "DISP_OTHER_MOD=$($CreatedIds.Disputes[1])",
        '-e', "DISP_SELF=$($CreatedIds.Disputes[2])"
    )
    if ($verifyRes.ExitCode -ne 0) {
        throw "Phase 3 GoTrue TOTP / PostgREST AAL2 verification failed:`n$($verifyRes.Output)"
    }
    $verifyOut = $verifyRes.Output
    Write-Host ($verifyOut.Trim())
    Write-Host "STAGE4_45_M6_D_GOTRUE_AAL2_VERIFICATION_COMPLETE"
}
finally {
    $AnonKey = $null
    $Password = $null

    Write-Host "=== Cleanup: Removing synthetic disputes, fixtures, sessions, factors, and synthetic users ==="
    if ($CreatedIds) {
        $dispList = ($CreatedIds.Disputes | ForEach-Object { "'$_'" }) -join ','
        $msgList  = ($CreatedIds.Messages | ForEach-Object { "'$_'" }) -join ','
        $convList = ($CreatedIds.Conversations | ForEach-Object { "'$_'" }) -join ','
        $sessList = ($CreatedIds.Sessions | ForEach-Object { "'$_'" }) -join ','
        $allocList = ($CreatedIds.Allocations | ForEach-Object { "'$_'" }) -join ','
        $reqList  = ($CreatedIds.Requests | ForEach-Object { "'$_'" }) -join ','
        $intList  = ($CreatedIds.Intents | ForEach-Object { "'$_'" }) -join ','

        $cleanupFixturesSql = @"
DELETE FROM public.disputes WHERE id IN ($dispList);
DELETE FROM public.messages WHERE id IN ($msgList);
DELETE FROM public.conversation_participants WHERE conversation_id IN ($convList);
DELETE FROM public.conversations WHERE id IN ($convList);
DELETE FROM public.exchange_sessions WHERE id IN ($sessList);
DELETE FROM public.match_allocations WHERE id IN ($allocList);
DELETE FROM public.match_requests WHERE id IN ($reqList);
DELETE FROM public.liquidity_intents WHERE id IN ($intList);
"@
        try {
            Invoke-DbScalar -Sql $cleanupFixturesSql | Out-Null
        } catch {
            Write-Warning "Fixture cleanup error: $_"
        }
    }

    $cleanupUsersSql = @"
WITH target AS (SELECT id FROM auth.users WHERE email LIKE 'm6d_%_${Suffix}@local.test')
DELETE FROM auth.mfa_challenges WHERE factor_id IN (SELECT id FROM auth.mfa_factors WHERE user_id IN (SELECT id FROM target));
WITH target AS (SELECT id FROM auth.users WHERE email LIKE 'm6d_%_${Suffix}@local.test')
DELETE FROM auth.mfa_factors WHERE user_id IN (SELECT id FROM target);
WITH target AS (SELECT id FROM auth.users WHERE email LIKE 'm6d_%_${Suffix}@local.test')
DELETE FROM auth.refresh_tokens WHERE session_id IN (SELECT id FROM auth.sessions WHERE user_id IN (SELECT id FROM target));
WITH target AS (SELECT id FROM auth.users WHERE email LIKE 'm6d_%_${Suffix}@local.test')
DELETE FROM auth.sessions WHERE user_id IN (SELECT id FROM target);
WITH target AS (SELECT id FROM auth.users WHERE email LIKE 'm6d_%_${Suffix}@local.test'),
     pu AS (SELECT id FROM public.platform_users WHERE auth_user_id IN (SELECT id FROM target))
DELETE FROM public.user_profiles WHERE user_id IN (SELECT id FROM pu);
WITH target AS (SELECT id FROM auth.users WHERE email LIKE 'm6d_%_${Suffix}@local.test')
UPDATE public.platform_users SET role = 'user', account_status = 'deleted', deleted_at = COALESCE(deleted_at, now()) WHERE auth_user_id IN (SELECT id FROM target);
UPDATE auth.users SET banned_until = 'infinity' WHERE email LIKE 'm6d_%_${Suffix}@local.test';
"@
    try {
        Invoke-DbScalar -Sql $cleanupUsersSql | Out-Null
    } catch {
        Write-Warning "User cleanup error: $_"
    }

    $postState = Invoke-DbScalar -Sql "SELECT json_build_object('auth_users', (SELECT count(*) FROM auth.users), 'platform_users', (SELECT count(*) FROM public.platform_users), 'priv_users', (SELECT count(*) FROM public.platform_users WHERE role IN ('moderator','admin')), 'disputes', (SELECT count(*) FROM public.disputes), 'audit_logs', (SELECT count(*) FROM public.audit_logs), 'intents', (SELECT count(*) FROM public.liquidity_intents), 'allocations', (SELECT count(*) FROM public.match_allocations))::text;"
    Write-Host "POST_CLEANUP_DB_STATE $postState"
}
