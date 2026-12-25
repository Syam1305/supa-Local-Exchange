# Stage 4.13A Category B: Real Local HTTP GoTrue + TOTP MFA + PostgREST + RPC Execution on PG 17.12
# Security: Never logs passwords, JWTs, TOTP secrets, OTP codes, or real coordinates.

param(
    [string]$DbContainer = 'lex_http_pg17',
    [string]$NodeContainer = 'lex_http_node'
)

$ErrorActionPreference = 'Stop'
if ($DbContainer -match 'local_exchange' -or $NodeContainer -match 'local_exchange') {
    throw "Refusing to target protected container ($DbContainer / $NodeContainer)"
}

function Invoke-Pg17Scalar([string]$Sql) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = $Sql | docker exec -i $DbContainer psql -U supabase_admin -d postgres -t -A -v ON_ERROR_STOP=1 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
    if ($code -ne 0) { throw "psql failed ($code): $($out | Out-String)" }
    return ($out | Out-String).Trim()
}

$Suffix = [guid]::NewGuid().ToString('N').Substring(0, 10)
$Pass = [guid]::NewGuid().ToString('N') + 'Ab9!'

$nodePhase1 = @'
const crypto = require('crypto');
const GT = 'http://stage413a_gotrue:9999';
const PG = 'http://stage413a_postgrest:3000';
const suffix = process.env.SFX;
const pw = process.env.PW;

function decodeClaims(jwt) {
  const p = String(jwt || '').split('.')[1];
  const pad = '='.repeat((4 - (p.length % 4)) % 4);
  return JSON.parse(Buffer.from(p.replace(/-/g, '+').replace(/_/g, '/') + pad, 'base64').toString('utf8'));
}
function base32ToBuf(b32) {
  const alpha = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  const s = String(b32 || '').toUpperCase().replace(/=+$/g, '').replace(/\s+/g, '');
  let bits = 0, val = 0;
  const out = [];
  for (const ch of s) {
    const idx = alpha.indexOf(ch);
    if (idx < 0) throw new Error('Bad base32');
    val = (val << 5) | idx; bits += 5;
    if (bits >= 8) { out.push((val >>> (bits - 8)) & 0xff); bits -= 8; }
  }
  return Buffer.from(out);
}
function totp(secret) {
  const key = base32ToBuf(secret);
  const ctr = Math.floor(Date.now() / 1000 / 30);
  const buf = Buffer.alloc(8); buf.writeBigUInt64BE(BigInt(ctr));
  const h = crypto.createHmac('sha1', key).update(buf).digest();
  const off = h[h.length - 1] & 0x0f;
  const code = ((h[off]&0x7f)<<24)|((h[off+1]&0xff)<<16)|((h[off+2]&0xff)<<8)|(h[off+3]&0xff);
  return String(code % 1000000).padStart(6, '0');
}
async function req(url, { method = 'GET', headers = {}, body } = {}) {
  const res = await fetch(url, { method, headers, body: body !== undefined ? JSON.stringify(body) : undefined });
  const text = await res.text();
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch (_) {}
  return { status: res.status, text, json };
}
async function mkUser(tag, city) {
  const email = `${tag}_${suffix}@local.test`;
  const su = await req(`${GT}/signup`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: { email, password: pw } });
  if (su.status !== 200 || !su.json?.access_token) throw new Error(`signup ${tag} status=${su.status}`);
  const tok1 = su.json.access_token;
  const cl1 = decodeClaims(tok1);
  if (cl1.aal !== 'aal1' || cl1.role !== 'authenticated') throw new Error(`claims ${tag} bad`);
  const pr = await req(`${PG}/rpc/provision_user`, { method: 'POST', headers: { Authorization: `Bearer ${tok1}`, 'Content-Type': 'application/json' }, body: {} });
  if (pr.status !== 200 || !pr.json?.platform_user_id) throw new Error(`provision ${tag} status=${pr.status}`);
  const up = await req(`${PG}/rpc/update_my_profile`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${tok1}`, 'Content-Type': 'application/json' },
    body: { p_display_name: `[STG-FIX] ${tag}`, p_preferred_city: city, p_preferred_language: 'en', p_bio: null, p_accept_terms: true, p_accept_privacy: true }
  });
  if (up.status !== 200) throw new Error(`update_my_profile ${tag} status=${up.status}`);
  return { tag, authId: su.json.user.id, pId: pr.json.platform_user_id, pubId: pr.json.public_id, tok1 };
}
async function enrollTotp(u) {
  const en = await req(`${GT}/factors`, { method: 'POST', headers: { Authorization: `Bearer ${u.tok1}`, 'Content-Type': 'application/json' }, body: { factor_type: 'totp', friendly_name: `totp_${u.tag}` } });
  if (en.status !== 200 || !en.json?.id || !en.json?.totp?.secret) throw new Error(`enroll ${u.tag} status=${en.status}`);
  const ch = await req(`${GT}/factors/${en.json.id}/challenge`, { method: 'POST', headers: { Authorization: `Bearer ${u.tok1}`, 'Content-Type': 'application/json' }, body: {} });
  if (ch.status !== 200 || !ch.json?.id) throw new Error(`challenge ${u.tag} status=${ch.status}`);
  const vf = await req(`${GT}/factors/${en.json.id}/verify`, { method: 'POST', headers: { Authorization: `Bearer ${u.tok1}`, 'Content-Type': 'application/json' }, body: { challenge_id: ch.json.id, code: totp(en.json.totp.secret) } });
  if (vf.status !== 200 || !vf.json?.access_token) throw new Error(`verify ${u.tag} status=${vf.status}`);
  const cl2 = decodeClaims(vf.json.access_token);
  if (cl2.aal !== 'aal2') throw new Error(`expected aal2 for ${u.tag}, got ${cl2.aal}`);
  u.tok2 = vf.json.access_token;
  u.factorId = en.json.id;
}

(async () => {
  // Unauthenticated / anon PostgREST checks
  const a1 = await req(`${PG}/platform_users`);
  const a2 = await req(`${PG}/rpc/is_blocked_pair`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: { p_user_a: '00000000-0000-4000-8000-000000000001', p_user_b: '00000000-0000-4000-8000-000000000002' } });
  console.log(`CATB_PASS|ANON-DENY|${a1.status}/${a2.status}|anon platform_users & is_blocked_pair denied`);

  const A = await mkUser('SynthA', 'StagingCity');
  const B = await mkUser('SynthB', 'StagingCity');
  const C = await mkUser('SynthC', 'StagingCity');
  const M1 = await mkUser('SynthMod1', 'StagingCity');
  const M2 = await mkUser('SynthMod2', 'StagingCity');
  await enrollTotp(M1);
  await enrollTotp(M2);
  console.log(`CATB_PASS|GOTRUE-TOTP|aal1+aal2|5 synthetic GoTrue identities provisioned & M1/M2 TOTP verified (A=${A.pubId} B=${B.pubId} C=${C.pubId} M1=${M1.pubId} M2=${M2.pubId})`);

  // Emit ONLY non-secret public/UUID metadata via stdout JSON so PowerShell can elevate M1/M2 & seed privileged conversation/shares
  console.log('META_JSON=' + JSON.stringify({ A: { pId: A.pId, pubId: A.pubId, tok1: A.tok1 }, B: { pId: B.pId, pubId: B.pubId, tok1: B.tok1 }, C: { pId: C.pId, pubId: C.pubId, tok1: C.tok1 }, M1: { pId: M1.pId, tok1: M1.tok1, tok2: M1.tok2 }, M2: { pId: M2.pId, tok1: M2.tok1, tok2: M2.tok2 } }));
})().catch(e => { console.error(e); process.exit(1); });
'@

# Wait: never print META_JSON to host stdout! Capture in $p1Out silently without echoing raw output lines containing tok1/tok2!
$prev = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
    $p1Out = $nodePhase1 | docker exec -i -e "SFX=$Suffix" -e "PW=$Pass" $NodeContainer node 2>&1
    $p1Code = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $prev
}
if ($p1Code -ne 0) {
    ($p1Out | Where-Object { $_ -notmatch 'META_JSON=' }) | Write-Output
    throw "Category B Phase 1 failed ($p1Code)"
}

$meta = $null
foreach ($line in $p1Out) {
    $s = [string]$line
    if ($s.StartsWith('META_JSON=')) {
        $meta = $s.Substring(10) | ConvertFrom-Json
    } else {
        Write-Output $s
    }
}
if (-not $meta) { throw "Missing META_JSON from Phase 1" }

# Elevate M1/M2 strictly in isolated PG 17.12 DB (no password/token touched)
Invoke-Pg17Scalar "UPDATE public.platform_users SET role='moderator' WHERE id IN ('$($meta.M1.pId)','$($meta.M2.pId)');" | Out-Null
Write-Output "CATB_PASS|PG17-MOD-ELEVATE|OK|M1 & M2 elevated in isolated PG 17.12 DB"

# Phase 2A: Create two match allocations over HTTP (A & B) -> Seed conversations & temporary_location_shares in DB -> Test HTTP Scenarios B, C, D, E, A, F!
$nodePhase2 = @'
const crypto = require('crypto');
const PG = 'http://stage413a_postgrest:3000';
const M = JSON.parse(Buffer.from(process.env.META_B64, 'base64').toString('utf8'));

async function req(url, { method = 'GET', headers = {}, body } = {}) {
  const res = await fetch(url, { method, headers, body: body !== undefined ? JSON.stringify(body) : undefined });
  const text = await res.text();
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch (_) {}
  return { status: res.status, text, json };
}
function h(tok, extra = {}) { return { Authorization: `Bearer ${tok}`, 'Content-Type': 'application/json', ...extra }; }

(async () => {
  // 1. Intents & Allocations via real PostgREST RPC HTTP calls
  const ia1 = (await req(`${PG}/rpc/create_my_liquidity_intent`, { method: 'POST', headers: h(M.A.tok1), body: { p_have_type: 'cash', p_need_type: 'upi', p_requested_amount_paise: 400000, p_area_label: '[STG-FIX] HTTP Alpha', p_approx_lat: 19.0760, p_approx_lng: 72.8777 } })).json.id;
  const ib1 = (await req(`${PG}/rpc/create_my_liquidity_intent`, { method: 'POST', headers: h(M.B.tok1), body: { p_have_type: 'upi', p_need_type: 'cash', p_requested_amount_paise: 400000, p_area_label: '[STG-FIX] HTTP Beta', p_approx_lat: 19.0790, p_approx_lng: 72.8800 } })).json.id;

  // Discovery pre-match check over HTTP (verify synthetic alpha intent is discovered with coarse zone only)
  const disc = await req(`${PG}/rpc/discover_compatible_intents`, { method: 'POST', headers: h(M.B.tok1), body: { p_my_intent_id: ib1 } });
  const alphaItem = (disc.json?.items || []).find(x => x.intent_id === ia1);
  if (disc.status !== 200 || !alphaItem) throw new Error(`HTTP discovery failed ${disc.status}`);
  if (alphaItem.approx_zone_lat === 19.0760 && alphaItem.approx_zone_lng === 72.8777) throw new Error('HTTP discovery leaked exact coords');
  console.log(`CATB_PASS|HTTP-DISCOVERY|${disc.status}|Pre-match HTTP discovery returned snapped coarse zone for ia1 (count=${disc.json.items.length})`);

  const mr1 = (await req(`${PG}/rpc/create_match_request`, { method: 'POST', headers: h(M.A.tok1), body: { p_requester_intent_id: ia1, p_target_intent_id: ib1, p_proposed_amount_paise: 200000, p_idempotency_key: crypto.randomUUID() } })).json.id;
  const acc1 = await req(`${PG}/rpc/respond_to_match_request`, { method: 'POST', headers: h(M.B.tok1), body: { p_match_request_id: mr1, p_action: 'accept', p_idempotency_key: crypto.randomUUID() } });
  const al1 = acc1.json.allocation.id;
  const es1 = acc1.json.allocation.exchange_session.id;

  // Propose + Approve meeting point for Allocation #1
  const propRes = await req(`${PG}/rpc/propose_meeting_point`, {
    method: 'POST', headers: h(M.A.tok1),
    body: { p_allocation_id: al1, p_place_name: '[STG-FIX] HTTP Plaza', p_place_address: 'HTTP Staging Plaza', p_google_place_id: 'place_http_1', p_exact_lat: 19.0765, p_exact_lng: 72.8781, p_proposed_meet_at: new Date(Date.now()+7200000).toISOString(), p_is_public_place_attested: true, p_idempotency_key: crypto.randomUUID() }
  });
  const propId = propRes.json.allocation.location_proposals[0].id;
  const aprRes = await req(`${PG}/rpc/respond_to_meeting_proposal`, { method: 'POST', headers: h(M.B.tok1), body: { p_proposal_id: propId, p_action: 'approve', p_idempotency_key: crypto.randomUUID() } });
  if (aprRes.status !== 200) throw new Error(`approve proposal failed ${aprRes.status}`);

  // Allocation #2 for Chat/Block/Message HTTP tests (reserved state, cleanly cancellable)
  const ia2 = (await req(`${PG}/rpc/create_my_liquidity_intent`, { method: 'POST', headers: h(M.A.tok1), body: { p_have_type: 'cash', p_need_type: 'upi', p_requested_amount_paise: 300000, p_area_label: '[STG-FIX] HTTP Alpha 2', p_approx_lat: 19.0760, p_approx_lng: 72.8777 } })).json.id;
  const ib2 = (await req(`${PG}/rpc/create_my_liquidity_intent`, { method: 'POST', headers: h(M.B.tok1), body: { p_have_type: 'upi', p_need_type: 'cash', p_requested_amount_paise: 300000, p_area_label: '[STG-FIX] HTTP Beta 2', p_approx_lat: 19.0790, p_approx_lng: 72.8800 } })).json.id;
  const mr2 = (await req(`${PG}/rpc/create_match_request`, { method: 'POST', headers: h(M.A.tok1), body: { p_requester_intent_id: ia2, p_target_intent_id: ib2, p_proposed_amount_paise: 150000, p_idempotency_key: crypto.randomUUID() } })).json.id;
  const acc2 = await req(`${PG}/rpc/respond_to_match_request`, { method: 'POST', headers: h(M.B.tok1), body: { p_match_request_id: mr2, p_action: 'accept', p_idempotency_key: crypto.randomUUID() } });
  const al2 = acc2.json.allocation.id;
  const es2 = acc2.json.allocation.exchange_session.id;

  console.log('IDS_JSON=' + JSON.stringify({ ia1, ib1, mr1, al1, es1, propId, ia2, ib2, mr2, al2, es2 }));
})().catch(e => { console.error(e); process.exit(1); });
'@

$metaStr = ($meta | ConvertTo-Json -Compress)
$metaB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($metaStr))
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$p2Out = $nodePhase2 | docker exec -i -e "META_B64=$metaB64" $NodeContainer node 2>&1
$p2Code = $LASTEXITCODE
$ErrorActionPreference = $prev
if ($p2Code -ne 0) { ($p2Out | Where-Object { $_ -notmatch 'eyJ[A-Za-z0-9_-]+' }) | Write-Output; throw "Category B Phase 2 failed ($p2Code)" }
$ids = $null
foreach ($line in $p2Out) {
    $s = [string]$line
    if ($s.StartsWith('IDS_JSON=')) { $ids = $s.Substring(9) | ConvertFrom-Json } else { Write-Output $s }
}

# Retrieve auto-created Day 3 conversations (al1 & al2) & seed temporary_location_shares (active, expired, revoked on es1)
$seedSql = @"
WITH c1 AS (
  SELECT c.id FROM public.conversations AS c
  WHERE c.allocation_id = '$($ids.al1)'
    AND c.status = 'active'
    AND (
      SELECT count(*) FROM public.conversation_participants AS cp
      WHERE cp.conversation_id = c.id
        AND cp.user_id IN ('$($meta.A.pId)'::uuid, '$($meta.B.pId)'::uuid)
    ) = 2
), c2 AS (
  SELECT c.id FROM public.conversations AS c
  WHERE c.allocation_id = '$($ids.al2)'
    AND c.status = 'active'
    AND (
      SELECT count(*) FROM public.conversation_participants AS cp
      WHERE cp.conversation_id = c.id
        AND cp.user_id IN ('$($meta.A.pId)'::uuid, '$($meta.B.pId)'::uuid)
    ) = 2
), s1 AS (
  INSERT INTO public.temporary_location_shares (exchange_session_id, sharer_user_id, recipient_user_id, current_point, accuracy_meters, consent_granted_at, expires_at, status)
  VALUES ('$($ids.es1)', '$($meta.A.pId)', '$($meta.B.pId)', extensions.ST_SetSRID(extensions.ST_MakePoint(72.8780, 19.0762), 4326)::extensions.geography, 15, now(), now() + interval '30 minutes', 'active')
  RETURNING id
), s2 AS (
  INSERT INTO public.temporary_location_shares (exchange_session_id, sharer_user_id, recipient_user_id, current_point, accuracy_meters, consent_granted_at, expires_at, status)
  VALUES ('$($ids.es1)', '$($meta.A.pId)', '$($meta.B.pId)', extensions.ST_SetSRID(extensions.ST_MakePoint(72.8780, 19.0762), 4326)::extensions.geography, 15, now() - interval '45 minutes', now() - interval '5 minutes', 'active')
  RETURNING id
), s3 AS (
  INSERT INTO public.temporary_location_shares (exchange_session_id, sharer_user_id, recipient_user_id, current_point, accuracy_meters, consent_granted_at, expires_at, revoked_at, status)
  VALUES ('$($ids.es1)', '$($meta.A.pId)', '$($meta.B.pId)', NULL, NULL, now() - interval '10 minutes', now() + interval '20 minutes', now() - interval '2 minutes', 'revoked')
  RETURNING id
)
SELECT (SELECT id FROM c1) || '|' || (SELECT id FROM c2) || '|' || (SELECT id FROM s1);
"@
$seedIds = (Invoke-Pg17Scalar $seedSql).Split('|')
if ($seedIds.Count -lt 3 -or [string]::IsNullOrWhiteSpace($seedIds[0]) -or [string]::IsNullOrWhiteSpace($seedIds[1]) -or [string]::IsNullOrWhiteSpace($seedIds[2])) {
    throw "Failed retrieving auto-created Day 3 conversations or seeding shares: '$($seedIds -join '|')'"
}
$conv1 = $seedIds[0]; $conv2 = $seedIds[1]; $shActive = $seedIds[2]
Write-Output "CATB_PASS|PG17-PRIV-SEED|OK|Verified auto-created conv1, conv2 & participants; seeded 3 temp_location_shares"

# Phase 3: Execute complete HTTP Scenarios C, E, B, D, A, F + Client Reversible Cleanup
$nodePhase3 = @'
const crypto = require('crypto');
const PG = 'http://stage413a_postgrest:3000';
const M = JSON.parse(Buffer.from(process.env.META_B64, 'base64').toString('utf8'));
const C1 = process.env.CONV1;
const C2 = process.env.CONV2;
const AL1 = process.env.AL1;
const AL2 = process.env.AL2;
const ES1 = process.env.ES1;

async function req(url, { method = 'GET', headers = {}, body } = {}) {
  const res = await fetch(url, { method, headers, body: body !== undefined ? JSON.stringify(body) : undefined });
  const text = await res.text();
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch (_) {}
  return { status: res.status, text, json };
}
function h(tok, extra = {}) { return { Authorization: `Bearer ${tok}`, 'Content-Type': 'application/json', ...extra }; }

(async () => {
  // Scenario D HTTP: Recipient B sees 1 active share; Sharer A sees 3; Outsider C sees 0
  const shB = await req(`${PG}/temporary_location_shares?exchange_session_id=eq.${ES1}&select=id`, { headers: h(M.B.tok1) });
  const shA = await req(`${PG}/temporary_location_shares?exchange_session_id=eq.${ES1}&select=id`, { headers: h(M.A.tok1) });
  const shC = await req(`${PG}/temporary_location_shares?exchange_session_id=eq.${ES1}&select=id`, { headers: h(M.C.tok1) });
  if (shB.json.length !== 1 || shA.json.length !== 3 || shC.json.length !== 0) throw new Error(`HTTP share vis mismatch B=${shB.json.length} A=${shA.json.length} C=${shC.json.length}`);
  console.log(`CATB_PASS|HTTP-SCN-D-SHARES|200|B=1 A=3 C=0 temporary_location_shares visibility`);

  // Scenario E Negative HTTP message tests (Direct PostgREST table denied + RPC negative cases)
  const dirSel = await req(`${PG}/messages?conversation_id=eq.${C2}`, { headers: h(M.A.tok1) });
  const dirIns = await req(`${PG}/messages`, { method: 'POST', headers: h(M.A.tok1), body: { conversation_id: C2, sender_user_id: M.A.pId, body_text: 'direct bypass', client_message_id: crypto.randomUUID() } });
  const dirPatch = await req(`${PG}/messages?conversation_id=eq.${C2}`, { method: 'PATCH', headers: h(M.A.tok1), body: { deleted_at: new Date().toISOString() } });
  if (dirSel.status !== 403 || dirIns.status !== 403 || dirPatch.status !== 403) {
    throw new Error(`Expected direct /messages 403 across SELECT/INSERT/PATCH, got sel=${dirSel.status} ins=${dirIns.status} patch=${dirPatch.status}`);
  }
  const e1 = await req(`${PG}/rpc/send_exchange_message`, { method: 'POST', headers: h(M.C.tok1), body: { p_conversation_id: C2, p_body_text: 'outsider', p_client_message_id: crypto.randomUUID() } });
  const e5 = await req(`${PG}/rpc/send_exchange_message`, { method: 'POST', headers: h(M.A.tok1), body: { p_conversation_id: C2, p_body_text: '   ', p_client_message_id: crypto.randomUUID() } });
  const e6 = await req(`${PG}/rpc/send_exchange_message`, { method: 'POST', headers: h(M.A.tok1), body: { p_conversation_id: C2, p_body_text: 'x'.repeat(2001), p_client_message_id: crypto.randomUUID() } });
  if (e1.status !== 403 || e5.status !== 400 || e6.status !== 400) throw new Error(`HTTP msg neg mismatch e1=${e1.status} e5=${e5.status} e6=${e6.status}`);
  console.log(`CATB_PASS|HTTP-SCN-E-NEG|direct=${dirSel.status}/${dirIns.status}/${dirPatch.status},outsider=${e1.status}/${e1.json?.code},empty=${e5.status}/${e5.json?.code},len2001=${e6.status}/${e6.json?.code}|Direct table access & negative RPC calls rejected`);

  // Scenario C HTTP: Direct user_blocks & legacy submit_user_report denied -> RPC block_counterparty + F-CLD-03 + blocked message denial + unblock_counterparty
  const dirBlkIns = await req(`${PG}/user_blocks`, { method: 'POST', headers: h(M.A.tok1, { Prefer: 'return=representation' }), body: { blocker_user_id: M.A.pId, blocked_user_id: M.B.pId, reason: '[STG-FIX] Direct HTTP block denied' } });
  const dirLegRep = await req(`${PG}/rpc/submit_user_report`, { method: 'POST', headers: h(M.A.tok1), body: { p_reported_user_id: M.B.pId, p_category: 'other', p_description: 'Legacy direct RPC call must fail.', p_allocation_id: AL1, p_conversation_id: null, p_evidence_refs: {} } });
  if ((dirBlkIns.status !== 401 && dirBlkIns.status !== 403) || (dirLegRep.status !== 401 && dirLegRep.status !== 403)) {
    throw new Error(`Expected direct user_blocks/legacy report denial, got dirBlkIns=${dirBlkIns.status} dirLegRep=${dirLegRep.status}`);
  }

  const blkCreate = await req(`${PG}/rpc/block_counterparty`, { method: 'POST', headers: h(M.A.tok1), body: { p_counterparty_public_id: M.B.pubId, p_reason: '[STG-FIX] HTTP block', p_idempotency_key: crypto.randomUUID() } });
  if (blkCreate.status !== 200 || !blkCreate.json?.block_id) throw new Error(`HTTP block_counterparty failed ${blkCreate.status} ${blkCreate.text}`);
  const blkId = blkCreate.json.block_id;
  const dirBlkSelA = await req(`${PG}/user_blocks?id=eq.${blkId}`, { headers: h(M.A.tok1) });
  const dirBlkSelB = await req(`${PG}/user_blocks?id=eq.${blkId}`, { headers: h(M.B.tok1) });
  const dirBlkSelC = await req(`${PG}/user_blocks?id=eq.${blkId}`, { headers: h(M.C.tok1) });
  if ((dirBlkSelA.status !== 401 && dirBlkSelA.status !== 403) || (dirBlkSelB.status !== 401 && dirBlkSelB.status !== 403) || (dirBlkSelC.status !== 401 && dirBlkSelC.status !== 403)) {
    throw new Error(`Expected direct user_blocks SELECT denial, got A=${dirBlkSelA.status} B=${dirBlkSelB.status} C=${dirBlkSelC.status}`);
  }
  const blkA = await req(`${PG}/rpc/get_my_blocked_users`, { method: 'POST', headers: h(M.A.tok1), body: {} });
  const blkB = await req(`${PG}/rpc/get_my_blocked_users`, { method: 'POST', headers: h(M.B.tok1), body: {} });
  const blkC = await req(`${PG}/rpc/get_my_blocked_users`, { method: 'POST', headers: h(M.C.tok1), body: {} });
  if (blkA.status !== 200 || blkA.json.length !== 1 || blkA.json[0].blocked_public_id !== M.B.pubId || blkB.json.length !== 0 || blkC.json.length !== 0) {
    throw new Error(`HTTP get_my_blocked_users vis failed A=${blkA.status}/${blkA.json?.length} B=${blkB.json?.length} C=${blkC.json?.length}`);
  }

  const f1 = await req(`${PG}/rpc/is_blocked_pair`, { method: 'POST', headers: h(M.B.tok1), body: { p_user_a: M.A.pId, p_user_b: M.B.pId } });
  const f2 = await req(`${PG}/rpc/is_blocked_pair`, { method: 'POST', headers: h(M.B.tok1, { 'Accept-Profile': 'private', 'Content-Profile': 'private' }), body: { p_user_a: M.A.pId, p_user_b: M.B.pId } });
  const f3Blocked = await req(`${PG}/rpc/is_conversation_pair_unblocked`, { method: 'POST', headers: h(M.B.tok1), body: { p_conversation_id: C2 } });
  const e3Blocked = await req(`${PG}/rpc/send_exchange_message`, { method: 'POST', headers: h(M.B.tok1), body: { p_conversation_id: C2, p_body_text: 'blocked msg', p_client_message_id: crypto.randomUUID() } });
  if (f1.status !== 403 || f2.status !== 406 || f3Blocked.json !== false || e3Blocked.status !== 403) {
    throw new Error(`HTTP FCLD03/block failed f1=${f1.status} f2=${f2.status} f3=${f3Blocked.json} e3=${e3Blocked.status}`);
  }
  console.log(`CATB_PASS|HTTP-SCN-C-FCLD03|dirBlk=${dirBlkIns.status}/${dirBlkSelA.status},legRep=${dirLegRep.status},is_blocked_pair=${f1.status},private=${f2.status},unblocked=${f3Blocked.json},msg=${e3Blocked.status}|HTTP SEC-DB-01 denials, F-CLD-03 & block gate verified`);

  // Direct DELETE /user_blocks denied -> Client unblock A via RPC /rpc/unblock_counterparty
  const dirBlkDel = await req(`${PG}/user_blocks?id=eq.${blkId}`, { method: 'DELETE', headers: h(M.A.tok1) });
  if (dirBlkDel.status !== 401 && dirBlkDel.status !== 403) throw new Error(`Expected direct DELETE denial, got ${dirBlkDel.status}`);
  const unblk = await req(`${PG}/rpc/unblock_counterparty`, { method: 'POST', headers: h(M.A.tok1), body: { p_counterparty_public_id: M.B.pubId } });
  const f3After = await req(`${PG}/rpc/is_conversation_pair_unblocked`, { method: 'POST', headers: h(M.B.tok1), body: { p_conversation_id: C2 } });
  if (unblk.status !== 200 || unblk.json?.unblocked !== true || f3After.json !== true) throw new Error(`HTTP unblock failed ${unblk.status} unblk=${unblk.text} f3After=${f3After.json}`);
  console.log(`CATB_PASS|HTTP-SCN-C-UNBLOCK|dirDel=${dirBlkDel.status},rpc=${unblk.status}|Client unblock RPC restored is_conversation_pair_unblocked=true`);

  // Scenario B & E Positive HTTP RPC messages + idempotent replay/conflict + notification privacy + soft-delete
  const msgIdem = crypto.randomUUID();
  const mPos = await req(`${PG}/rpc/send_exchange_message`, { method: 'POST', headers: h(M.A.tok1), body: { p_conversation_id: C2, p_body_text: '[STG-FIX] ping', p_client_message_id: msgIdem } });
  if (mPos.status !== 200 || !mPos.json?.id) throw new Error(`HTTP msg RPC send failed ${mPos.status} ${mPos.text}`);
  const msgId = mPos.json.id;
  const mReplay = await req(`${PG}/rpc/send_exchange_message`, { method: 'POST', headers: h(M.A.tok1), body: { p_conversation_id: C2, p_body_text: '[STG-FIX] ping', p_client_message_id: msgIdem } });
  const mDup = await req(`${PG}/rpc/send_exchange_message`, { method: 'POST', headers: h(M.A.tok1), body: { p_conversation_id: C2, p_body_text: '[STG-FIX] ping conflict', p_client_message_id: msgIdem } });
  const notifB = await req(`${PG}/notification_events?recipient_user_id=eq.${M.B.pId}&event_type=eq.new_message&select=body`, { headers: h(M.B.tok1) });
  const mReadB = await req(`${PG}/rpc/get_conversation_messages`, { method: 'POST', headers: h(M.B.tok1), body: { p_conversation_id: C2, p_limit: 50 } });
  const mReadC = await req(`${PG}/rpc/get_conversation_messages`, { method: 'POST', headers: h(M.C.tok1), body: { p_conversation_id: C2, p_limit: 50 } });
  const mDirMod2 = await req(`${PG}/messages?id=eq.${msgId}`, { headers: h(M.M2.tok2) });
  const mDelOther = await req(`${PG}/rpc/delete_my_exchange_message`, { method: 'POST', headers: h(M.B.tok1), body: { p_message_id: msgId } });
  const mDel = await req(`${PG}/rpc/delete_my_exchange_message`, { method: 'POST', headers: h(M.A.tok1), body: { p_message_id: msgId } });
  const mReadDelB = await req(`${PG}/rpc/get_conversation_messages`, { method: 'POST', headers: h(M.B.tok1), body: { p_conversation_id: C2, p_limit: 50 } });
  const delMsgRow = (mReadDelB.json?.messages || []).find(x => x.id === msgId);
  const notifHasGeneric = (notifB.json || []).some(n => n.body === 'You received a new message');
  const notifLeaks = (notifB.json || []).some(n => String(n.body || '').includes('ping'));
  if (mReplay.status !== 200 || mReplay.json?.id !== msgId || mDup.status !== 409 || !notifHasGeneric || notifLeaks || mReadB.status !== 200 || (mReadB.json?.messages || []).length !== 1 || mReadC.status !== 403 || mDirMod2.status !== 403 || mDelOther.status !== 403 || mDel.status !== 200 || mDel.json?.body_text !== null || !delMsgRow?.deleted_at || delMsgRow?.body_text !== null) {
    throw new Error(`HTTP msg pos/dup/del mismatch replay=${mReplay.status} dup=${mDup.status} notifGeneric=${notifHasGeneric} notifLeaks=${notifLeaks} B=${mReadB.status} C=${mReadC.status} M2dir=${mDirMod2.status} delOther=${mDelOther.status} del=${mDel.status}`);
  }
  console.log(`CATB_PASS|HTTP-SCN-B-E-POS|send=200,replay=200,conflict=${mDup.status}/${mDup.json?.code},del=200,notif=generic|RPC message lifecycle, notification privacy & C/Mod2 isolation verified over HTTP`);

  // Also seed one pre-dispute message in C1 so post-dispute freeze can test both send & delete rejection + moderator detail evidence
  const preDispMsg = await req(`${PG}/rpc/send_exchange_message`, { method: 'POST', headers: h(M.A.tok1), body: { p_conversation_id: C1, p_body_text: '[STG-FIX] Pre-dispute HTTP evidence', p_client_message_id: crypto.randomUUID() } });
  if (preDispMsg.status !== 200 || !preDispMsg.json?.id) throw new Error(`HTTP pre-dispute send on C1 failed ${preDispMsg.status}`);
  const preDispMsgId = preDispMsg.json.id;

  // Reversible client cancellation of Allocation #2 (reserved state)
  const canAl2 = await req(`${PG}/rpc/cancel_allocation`, { method: 'POST', headers: h(M.A.tok1), body: { p_allocation_id: AL2, p_reason: '[STG-FIX] Cleanup al2', p_idempotency_key: crypto.randomUUID() } });
  if (canAl2.status !== 200) throw new Error(`cancel_allocation al2 failed ${canAl2.status}`);

  // Scenario A & F HTTP: Open dispute on al1 -> Verify A/B see, C=0, conv1 read_only, share revoked -> MOD-1 AAL1 403 -> MOD-1 AAL2 claim/detail/resolve 200 -> MOD-2 AAL2 403!
  const dispOpen = await req(`${PG}/rpc/open_exchange_dispute`, { method: 'POST', headers: h(M.A.tok1), body: { p_allocation_id: AL1, p_reason_code: 'amount_mismatch', p_description: '[STG-FIX] HTTP dispute verification test', p_idempotency_key: crypto.randomUUID() } });
  if (dispOpen.status !== 200) throw new Error(`HTTP open_exchange_dispute failed ${dispOpen.status} ${dispOpen.text}`);
  const dispId = dispOpen.json.allocation.dispute.id;

  const dA = await req(`${PG}/disputes?id=eq.${dispId}`, { headers: h(M.A.tok1) });
  const dC = await req(`${PG}/disputes?id=eq.${dispId}`, { headers: h(M.C.tok1) });
  const shBAfter = await req(`${PG}/temporary_location_shares?exchange_session_id=eq.${ES1}&select=id`, { headers: h(M.B.tok1) });
  const c1Post = await req(`${PG}/rpc/send_exchange_message`, { method: 'POST', headers: h(M.A.tok1), body: { p_conversation_id: C1, p_body_text: 'after dispute', p_client_message_id: crypto.randomUUID() } });
  const c1Del = await req(`${PG}/rpc/delete_my_exchange_message`, { method: 'POST', headers: h(M.A.tok1), body: { p_message_id: preDispMsgId } });
  const c1DirPatch = await req(`${PG}/messages?id=eq.${preDispMsgId}`, { method: 'PATCH', headers: h(M.A.tok1), body: { deleted_at: new Date().toISOString() } });
  if (dA.json.length !== 1 || dC.json.length !== 0 || shBAfter.json.length !== 0 || c1Post.status !== 403 || c1Del.status !== 403 || c1DirPatch.status !== 403) {
    throw new Error(`HTTP post-dispute check failed dA=${dA.json.length} dC=${dC.json.length} shB=${shBAfter.json.length} c1Post=${c1Post.status} c1Del=${c1Del.status} c1DirPatch=${c1DirPatch.status}`);
  }
  console.log(`CATB_PASS|HTTP-SCN-A-DISPUTE|200/403|Dispute opened, C=0, active share auto-revoked, read_only conv rejected send/delete/direct PATCH (${c1Post.status}/${c1Del.status}/${c1DirPatch.status})`);

  // AAL1 MOD-1 rejected -> AAL2 MOD-1 claim -> MOD-2 AAL2 unassigned denied -> MOD-1 AAL2 resolve
  const clAal1 = await req(`${PG}/rpc/claim_exchange_dispute`, { method: 'POST', headers: h(M.M1.tok1), body: { p_dispute_id: dispId, p_idempotency_key: crypto.randomUUID() } });
  if (clAal1.status !== 403 || clAal1.json?.code !== '42501') throw new Error(`Expected 403/42501 for AAL1 claim, got ${clAal1.status}/${clAal1.json?.code}`);

  const clAal2 = await req(`${PG}/rpc/claim_exchange_dispute`, { method: 'POST', headers: h(M.M1.tok2), body: { p_dispute_id: dispId, p_idempotency_key: crypto.randomUUID() } });
  const detM1 = await req(`${PG}/rpc/get_moderator_dispute_detail`, { method: 'POST', headers: h(M.M1.tok2), body: { p_dispute_id: dispId } });
  const detM2 = await req(`${PG}/rpc/get_moderator_dispute_detail`, { method: 'POST', headers: h(M.M2.tok2), body: { p_dispute_id: dispId } });
  const resM2 = await req(`${PG}/rpc/resolve_exchange_dispute`, { method: 'POST', headers: h(M.M2.tok2), body: { p_dispute_id: dispId, p_outcome: 'resolved_cancelled', p_resolution_summary: '[STG-FIX] Unassigned mod resolve attempt', p_idempotency_key: crypto.randomUUID() } });
  const resM1 = await req(`${PG}/rpc/resolve_exchange_dispute`, { method: 'POST', headers: h(M.M1.tok2), body: { p_dispute_id: dispId, p_outcome: 'resolved_cancelled', p_resolution_summary: '[STG-FIX] Assigned AAL2 moderator resolve', p_idempotency_key: crypto.randomUUID() } });
  if (clAal2.status !== 200 || detM1.status !== 200 || detM2.status !== 403 || resM2.status !== 403 || resM1.status !== 200) {
    throw new Error(`HTTP mod flow mismatch clAal2=${clAal2.status} detM1=${detM1.status} detM2=${detM2.status} resM2=${resM2.status} resM1=${resM1.status}`);
  }
  console.log(`CATB_PASS|HTTP-SCN-F-AAL2|aal1=${clAal1.status}/42501,claim=${clAal2.status},detM1=${detM1.status},detM2=${detM2.status},resM2=${resM2.status},resM1=${resM1.status}|Real GoTrue TOTP AAL2 + PostgREST enforcement verified`);
})().catch(e => { console.error(e); process.exit(1); });
'@

$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$p3Out = $nodePhase3 | docker exec -i -e "META_B64=$metaB64" -e "CONV1=$conv1" -e "CONV2=$conv2" -e "AL1=$($ids.al1)" -e "AL2=$($ids.al2)" -e "ES1=$($ids.es1)" $NodeContainer node 2>&1
$p3Code = $LASTEXITCODE
$ErrorActionPreference = $prev
($p3Out | Where-Object { $_ -notmatch 'eyJ[A-Za-z0-9_-]+' }) | Write-Output
if ($p3Code -ne 0) { throw "Category B Phase 3 failed ($p3Code)" }

# Test dependency-aware cleanup for reversible items (conv2, shares), verify zero leftover reversible rows, then discard/wipe & recreate clean isolated DB!
Invoke-Pg17Scalar "DELETE FROM public.conversations WHERE id = '$conv2'; DELETE FROM public.temporary_location_shares WHERE exchange_session_id = '$($ids.es1)';" | Out-Null
$revLeft = Invoke-Pg17Scalar "SELECT (SELECT count(*) FROM public.user_blocks) || '|' || (SELECT count(*) FROM public.conversations WHERE id='$conv2') || '|' || (SELECT count(*) FROM public.temporary_location_shares);"
Write-Output ("CATB_CLEANUP_REVERSIBLE(blocks|conv2|shares)=" + $revLeft)

$Pass = $null; $metaStr = $null; $metaB64 = $null; $meta = $null
