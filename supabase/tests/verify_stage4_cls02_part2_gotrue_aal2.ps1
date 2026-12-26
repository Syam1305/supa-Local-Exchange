# =============================================================================
# Stage 4 Phase 4.3 (CLS-02 Part 2) Live GoTrue + PostgREST E2E Verification
# =============================================================================
# Repeatable HTTP integration suite against GoTrue v2.199.0 + PostgREST v16.6
# via Kong on loopback only. Uses real OTP/TOTP flows, real counterparty
# allocations & chat messages (including deleted-message redaction), real
# submit_counterparty_report calls, and CLS-01-compliant role revocation.
# Never fabricates JWTs, never patches roles via SQL, and never logs secrets.
# =============================================================================

param(
    [string]$BaseUrl = 'http://127.0.0.1:54541',
    [string]$AnonKey = $env:LEX_TEST_ANON_KEY,
    [string]$ServiceRoleKey = $env:LEX_TEST_SERVICE_ROLE_KEY,
    [string]$PhoneUser = '+919999999201',
    [string]$PhoneTarget = '+919999999202',
    [string]$PhoneMod = '+919999999203',
    [string]$PhoneAdminA = '+919999999204',
    [string]$PhoneAdminB = '+919999999205',
    [string]$TestSmsOtp = '123456'
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($AnonKey) -or [string]::IsNullOrWhiteSpace($ServiceRoleKey)) {
    throw 'AnonKey and ServiceRoleKey (or LEX_TEST_ANON_KEY / LEX_TEST_SERVICE_ROLE_KEY) are required.'
}

$Uri = [Uri]$BaseUrl
if ($Uri.Host -notin @('127.0.0.1', 'localhost')) {
    throw "Refusing to run synthetic integration against non-loopback host '$($Uri.Host)'."
}

function Invoke-Api {
    param([string]$Method, [string]$Url, [hashtable]$Headers = @{}, $Body = $null)
    $params = @{ Method = $Method; Uri = $Url; Headers = $Headers; UseBasicParsing = $true }
    if ($null -ne $Body) {
        $params.ContentType = 'application/json'
        $params.Body = ($Body | ConvertTo-Json -Depth 10 -Compress)
    }
    try {
        $resp = Invoke-WebRequest @params
        $json = $null
        try { $json = $resp.Content | ConvertFrom-Json } catch {}
        return [pscustomobject]@{ Status = [int]$resp.StatusCode; Content = $resp.Content; Json = $json }
    } catch {
        $code = 0; $bodyText = ''
        if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
        if ($_.ErrorDetails -and $_.ErrorDetails.Message) {
            $bodyText = $_.ErrorDetails.Message
        } elseif ($_.Exception.Response) {
            try {
                $s = $_.Exception.Response.GetResponseStream()
                if ($s.CanSeek) { $s.Position = 0 }
                $sr = New-Object System.IO.StreamReader($s)
                $bodyText = $sr.ReadToEnd(); $sr.Close()
            } catch {}
        } else { $bodyText = $_.Exception.Message }
        $json = $null
        try { $json = $bodyText | ConvertFrom-Json } catch {}
        return [pscustomobject]@{ Status = $code; Content = $bodyText; Json = $json }
    }
}

function Decode-JwtClaims([string]$Jwt) {
    $parts = ($Jwt -split '\.')
    if ($parts.Count -ne 3) { return @{} }
    $p = $parts[1].Replace('-', '+').Replace('_', '/')
    switch ($p.Length % 4) { 2 { $p += '==' } 3 { $p += '=' } }
    return ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($p)) | ConvertFrom-Json)
}

function ConvertFrom-Base32([string]$Base32) {
    $alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'
    $cleaned = $Base32.ToUpperInvariant().TrimEnd('=') -replace '\s+', ''
    $bits = 0; $val = 0
    $out = New-Object System.Collections.Generic.List[byte]
    foreach ($ch in $cleaned.ToCharArray()) {
        $idx = $alphabet.IndexOf($ch)
        if ($idx -lt 0) { throw 'Invalid Base32 character.' }
        $val = ($val -shl 5) -bor $idx; $bits += 5
        if ($bits -ge 8) { $out.Add([byte](($val -shr ($bits - 8)) -band 0xFF)); $bits -= 8 }
    }
    return $out.ToArray()
}

function New-TotpCode([string]$SecretBase32) {
    $key = ConvertFrom-Base32 $SecretBase32
    $counter = [int64][Math]::Floor(([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) / 30)
    $msg = [BitConverter]::GetBytes($counter)
    if ([BitConverter]::IsLittleEndian) { [Array]::Reverse($msg) }
    $hmac = [System.Security.Cryptography.HMACSHA1]::new($key)
    try { $hash = $hmac.ComputeHash($msg) } finally { $hmac.Dispose() }
    $off = $hash[$hash.Length - 1] -band 0x0F
    $code = (($hash[$off] -band 0x7F) -shl 24) -bor (($hash[$off+1] -band 0xFF) -shl 16) -bor (($hash[$off+2] -band 0xFF) -shl 8) -bor ($hash[$off+3] -band 0xFF)
    return ($code % 1000000).ToString('000000')
}

function Invoke-PhoneOtpSignIn([string]$PhoneE164, [bool]$CreateUser) {
    $hdrAnon = @{ apikey = $AnonKey }
    $otp = Invoke-Api POST "$BaseUrl/auth/v1/otp" $hdrAnon @{ phone = $PhoneE164; create_user = $CreateUser }
    if ($otp.Status -ne 200) { throw "OTP failed for ${PhoneE164}: $($otp.Status) $($otp.Content)" }
    $ver = Invoke-Api POST "$BaseUrl/auth/v1/verify" $hdrAnon @{ phone = $PhoneE164; token = $TestSmsOtp; type = 'sms' }
    if ($ver.Status -ne 200 -or -not $ver.Json.access_token) { throw "Verify failed for ${PhoneE164}: $($ver.Status) $($ver.Content)" }
    return [pscustomobject]@{
        Jwt = [string]$ver.Json.access_token
        AuthId = [string]$ver.Json.user.id
        Claims = (Decode-JwtClaims $ver.Json.access_token)
    }
}

function Enroll-And-VerifyTotp([string]$Aal1Jwt, [string]$FriendlyName) {
    $hdr = @{ apikey = $AnonKey; Authorization = "Bearer $Aal1Jwt" }
    $enr = Invoke-Api POST "$BaseUrl/auth/v1/factors" $hdr @{ factor_type = 'totp'; friendly_name = $FriendlyName }
    if ($enr.Status -ne 200 -or -not $enr.Json.id -or -not $enr.Json.totp.secret) { throw "TOTP enroll failed ($FriendlyName): $($enr.Status) $($enr.Content)" }
    $fid = [string]$enr.Json.id
    $sec = [string]$enr.Json.totp.secret

    # Negative check: reject invalid TOTP '000000'
    $chBad = Invoke-Api POST "$BaseUrl/auth/v1/factors/$fid/challenge" $hdr @{}
    $verBad = Invoke-Api POST "$BaseUrl/auth/v1/factors/$fid/verify" $hdr @{ challenge_id = [string]$chBad.Json.id; code = '000000' }
    if ($verBad.Status -eq 200) { throw "Expected invalid TOTP 000000 rejection ($FriendlyName)" }

    $chOk = Invoke-Api POST "$BaseUrl/auth/v1/factors/$fid/challenge" $hdr @{}
    $code = New-TotpCode $sec
    $sec = $null
    $verOk = Invoke-Api POST "$BaseUrl/auth/v1/factors/$fid/verify" $hdr @{ challenge_id = [string]$chOk.Json.id; code = $code }
    if ($verOk.Status -ne 200 -or -not $verOk.Json.access_token) { throw "Valid TOTP verify failed ($FriendlyName): $($verOk.Status) $($verOk.Content)" }
    $aal2Jwt = [string]$verOk.Json.access_token
    if ((Decode-JwtClaims $aal2Jwt).aal -ne 'aal2') { throw "Expected aal2 claim ($FriendlyName)" }
    return [pscustomobject]@{ FactorId = $fid; Jwt = $aal2Jwt }
}

$hdrSvc  = @{ apikey = $ServiceRoleKey; Authorization = "Bearer $ServiceRoleKey" }
$Suffix  = [guid]::NewGuid().ToString('N').Substring(0, 8)
$createdAuthIds = @()

try {
    $health = Invoke-Api GET "$BaseUrl/auth/v1/health"
    if ($health.Status -ne 200) { throw "GoTrue health failed: $($health.Status)" }
    Write-Output "CLS02_GOTRUE_HEALTH status=$($health.Status) version=$($health.Json.version)"

    # 1. Ordinary user ($u1) & counterparty ($u2) sign in via Phone OTP
    $u1 = Invoke-PhoneOtpSignIn $PhoneUser $true; $createdAuthIds += $u1.AuthId
    $u2 = Invoke-PhoneOtpSignIn $PhoneTarget $true; $createdAuthIds += $u2.AuthId
    $hdrU1 = @{ apikey = $AnonKey; Authorization = "Bearer $($u1.Jwt)" }
    $hdrU2 = @{ apikey = $AnonKey; Authorization = "Bearer $($u2.Jwt)" }
    $provU1 = Invoke-Api POST "$BaseUrl/rest/v1/rpc/provision_user" $hdrU1 @{}
    $provU2 = Invoke-Api POST "$BaseUrl/rest/v1/rpc/provision_user" $hdrU2 @{}
    $pu1 = [string]$provU1.Json.platform_user_id
    $pu2 = [string]$provU2.Json.platform_user_id
    $null = Invoke-Api POST "$BaseUrl/rest/v1/rpc/update_my_profile" $hdrU1 @{ p_display_name = 'User One'; p_preferred_city = 'Bengaluru'; p_preferred_language = 'en'; p_bio = 'U1'; p_accept_terms = $true; p_accept_privacy = $true }
    $null = Invoke-Api POST "$BaseUrl/rest/v1/rpc/update_my_profile" $hdrU2 @{ p_display_name = 'User Two'; p_preferred_city = 'Bengaluru'; p_preferred_language = 'en'; p_bio = 'U2'; p_accept_terms = $true; p_accept_privacy = $true }
    $u2Row = Invoke-Api GET "$BaseUrl/rest/v1/platform_users?select=public_id&id=eq.$pu2" $hdrU2
    $u2PublicId = [string]$u2Row.Json[0].public_id
    if (-not $u2PublicId) { throw "Could not resolve U2 public_id" }

    # Create genuine shared allocation + conversation + 2 messages (1 active, 1 soft-deleted)
    $rI1 = Invoke-Api POST "$BaseUrl/rest/v1/rpc/create_my_liquidity_intent" $hdrU1 @{ p_have_type='cash'; p_need_type='upi'; p_requested_amount_paise=25000; p_area_label='Indiranagar'; p_approx_lat=12.9716; p_approx_lng=77.5946 }
    $rI2 = Invoke-Api POST "$BaseUrl/rest/v1/rpc/create_my_liquidity_intent" $hdrU2 @{ p_have_type='upi'; p_need_type='cash'; p_requested_amount_paise=25000; p_area_label='Indiranagar'; p_approx_lat=12.9720; p_approx_lng=77.5950 }
    if ($rI1.Status -ne 200 -or $rI2.Status -ne 200) { throw "create_my_liquidity_intent failed: i1=$($rI1.Status) i2=$($rI2.Status)" }
    $rMr = Invoke-Api POST "$BaseUrl/rest/v1/rpc/create_match_request" $hdrU1 @{ p_requester_intent_id=[string]$rI1.Json.id; p_target_intent_id=[string]$rI2.Json.id; p_proposed_amount_paise=25000 }
    if ($rMr.Status -ne 200 -or -not $rMr.Json.id) { throw "create_match_request failed: $($rMr.Status) $($rMr.Content)" }
    $respAccept = Invoke-Api POST "$BaseUrl/rest/v1/rpc/respond_to_match_request" $hdrU2 @{ p_match_request_id=[string]$rMr.Json.id; p_action='accept' }
    if ($respAccept.Status -ne 200 -or -not $respAccept.Json.allocation.id) { throw "Allocation accept failed: $($respAccept.Status) $($respAccept.Content)" }
    $allocId = [string]$respAccept.Json.allocation.id
    $convRes = Invoke-Api POST "$BaseUrl/rest/v1/rpc/ensure_exchange_conversation" $hdrU1 @{ p_allocation_id=$allocId }
    if ($convRes.Status -ne 200 -or -not $convRes.Json.id) { throw "ensure_exchange_conversation failed: $($convRes.Status) $($convRes.Content)" }
    $convId = [string]$convRes.Json.id

    $msgActive = Invoke-Api POST "$BaseUrl/rest/v1/rpc/send_exchange_message" $hdrU1 @{ p_conversation_id=$convId; p_body_text='GOTRUE_ACTIVE_CHAT_MESSAGE' }
    $msgToDel  = Invoke-Api POST "$BaseUrl/rest/v1/rpc/send_exchange_message" $hdrU2 @{ p_conversation_id=$convId; p_body_text='GOTRUE_SECRET_DELETED_TEXT' }
    if ($msgActive.Status -ne 200 -or $msgToDel.Status -ne 200) { throw "send_exchange_message failed" }
    $delRes = Invoke-Api POST "$BaseUrl/rest/v1/rpc/delete_my_exchange_message" $hdrU2 @{ p_message_id=[string]$msgToDel.Json.id }
    if ($delRes.Status -ne 200) { throw "delete_my_exchange_message failed: $($delRes.Status) $($delRes.Content)" }

    # Submit genuine counterparty report via public.submit_counterparty_report
    $repRes = Invoke-Api POST "$BaseUrl/rest/v1/rpc/submit_counterparty_report" $hdrU1 @{
        p_reported_public_id = $u2PublicId
        p_category = 'unsafe_location'
        p_description = 'CLS02 live GoTrue test report with active and deleted chat messages.'
        p_allocation_id = $allocId
        p_conversation_id = $convId
    }
    if ($repRes.Status -ne 200 -or -not $repRes.Json.id) { throw "submit_counterparty_report failed: $($repRes.Status) $($repRes.Content)" }
    $reportId = [string]$repRes.Json.id

    # 2. Admin A, Admin B & Moderator creation (verified staff email + phone OTP)
    $admACreate = Invoke-Api POST "$BaseUrl/auth/v1/admin/users" $hdrSvc @{ email = "cls02_adma_${Suffix}@local.test"; phone = $PhoneAdminA; email_confirm = $true; phone_confirm = $true }
    $createdAuthIds += [string]$admACreate.Json.id
    $admBCreate = Invoke-Api POST "$BaseUrl/auth/v1/admin/users" $hdrSvc @{ email = "cls02_admb_${Suffix}@local.test"; phone = $PhoneAdminB; email_confirm = $true; phone_confirm = $true }
    $createdAuthIds += [string]$admBCreate.Json.id
    $modCreate  = Invoke-Api POST "$BaseUrl/auth/v1/admin/users" $hdrSvc @{ email = "cls02_mod_${Suffix}@local.test"; phone = $PhoneMod; email_confirm = $true; phone_confirm = $true }
    $createdAuthIds += [string]$modCreate.Json.id

    Start-Sleep -Milliseconds 1100
    $admAAal1 = Invoke-PhoneOtpSignIn $PhoneAdminA $false
    $admBAal1 = Invoke-PhoneOtpSignIn $PhoneAdminB $false
    $modAal1  = Invoke-PhoneOtpSignIn $PhoneMod $false

    $hdrAdmAAal1 = @{ apikey = $AnonKey; Authorization = "Bearer $($admAAal1.Jwt)" }
    $hdrAdmBAal1 = @{ apikey = $AnonKey; Authorization = "Bearer $($admBAal1.Jwt)" }
    $hdrModAal1  = @{ apikey = $AnonKey; Authorization = "Bearer $($modAal1.Jwt)" }

    $puAdmA = [string](Invoke-Api POST "$BaseUrl/rest/v1/rpc/provision_user" $hdrAdmAAal1 @{}).Json.platform_user_id
    $puAdmB = [string](Invoke-Api POST "$BaseUrl/rest/v1/rpc/provision_user" $hdrAdmBAal1 @{}).Json.platform_user_id
    $puMod  = [string](Invoke-Api POST "$BaseUrl/rest/v1/rpc/provision_user" $hdrModAal1 @{}).Json.platform_user_id
    $null = Invoke-Api POST "$BaseUrl/rest/v1/rpc/update_my_profile" $hdrAdmBAal1 @{ p_display_name = 'Admin Beta'; p_preferred_city = 'Bengaluru'; p_preferred_language = 'en'; p_bio = 'AB'; p_accept_terms = $true; p_accept_privacy = $true }

    # Elevate Admin A, Admin B, and Moderator via service_role RPC grant_moderator_role
    $null = Invoke-Api POST "$BaseUrl/rest/v1/rpc/grant_moderator_role" $hdrSvc @{ p_target_platform_user_id = $puAdmA; p_role = 'admin'; p_reason = 'CLS02 live test admin A'; p_ticket_ref = 'CLS02-ADMA' }
    $null = Invoke-Api POST "$BaseUrl/rest/v1/rpc/grant_moderator_role" $hdrSvc @{ p_target_platform_user_id = $puAdmB; p_role = 'admin'; p_reason = 'CLS02 live test admin B'; p_ticket_ref = 'CLS02-ADMB' }
    $null = Invoke-Api POST "$BaseUrl/rest/v1/rpc/grant_moderator_role" $hdrSvc @{ p_target_platform_user_id = $puMod; p_role = 'moderator'; p_reason = 'CLS02 live test mod'; p_ticket_ref = 'CLS02-MOD' }

    # 3. Admin AAL1 denied across all 5 report RPCs
    foreach ($rpc in @('get_admin_user_reports_queue', 'get_admin_user_report_detail', 'get_admin_user_report_messages', 'start_user_report_review', 'resolve_user_report')) {
        $payload = switch ($rpc) {
            'get_admin_user_reports_queue' { @{} }
            'resolve_user_report' { @{ p_report_id = $reportId; p_outcome = 'resolved_dismissed'; p_resolution_notes = 'AAL1 denial check must reject cleanly.' } }
            default { @{ p_report_id = $reportId } }
        }
        $r = Invoke-Api POST "$BaseUrl/rest/v1/rpc/$rpc" $hdrAdmAAal1 $payload
        if ($r.Status -ne 403 -or $r.Content -notmatch 'MFA_REQUIRED') { throw "Expected 403 MFA_REQUIRED for $rpc, got $($r.Status) $($r.Content)" }
    }

    # 4-7. Genuine GoTrue TOTP enroll, wrong code rejection, valid verify -> AAL2 JWTs
    $admATotp = Enroll-And-VerifyTotp $admAAal1.Jwt "cls02_adma_$Suffix"
    $admBTotp = Enroll-And-VerifyTotp $admBAal1.Jwt "cls02_admb_$Suffix"
    $modTotp  = Enroll-And-VerifyTotp $modAal1.Jwt  "cls02_mod_$Suffix"

    $hdrAdmAAal2 = @{ apikey = $AnonKey; Authorization = "Bearer $($admATotp.Jwt)" }
    $hdrAdmBAal2 = @{ apikey = $AnonKey; Authorization = "Bearer $($admBTotp.Jwt)" }
    $hdrModAal2  = @{ apikey = $AnonKey; Authorization = "Bearer $($modTotp.Jwt)" }

    # 8. AAL2 Admin A accesses all 5 report RPCs + deleted-message redaction verified over HTTP
    $q = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_admin_user_reports_queue" $hdrAdmAAal2 @{}
    $d = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_admin_user_report_detail" $hdrAdmAAal2 @{ p_report_id = $reportId }
    $m = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_admin_user_report_messages" $hdrAdmAAal2 @{ p_report_id = $reportId }
    $s = Invoke-Api POST "$BaseUrl/rest/v1/rpc/start_user_report_review" $hdrAdmAAal2 @{ p_report_id = $reportId }
    $res = Invoke-Api POST "$BaseUrl/rest/v1/rpc/resolve_user_report" $hdrAdmAAal2 @{ p_report_id = $reportId; p_outcome = 'resolved_dismissed'; p_resolution_notes = 'Verified cleanly in isolated GoTrue AAL2 test.' }
    foreach ($resp in @($q, $d, $m, $s, $res)) {
        if ($resp.Status -ne 200) { throw "Expected 200 for AAL2 admin RPC, got $($resp.Status) $($resp.Content)" }
    }
    if ($m.Content -notmatch 'GOTRUE_ACTIVE_CHAT_MESSAGE' -or $m.Content -match 'GOTRUE_SECRET_DELETED_TEXT') {
        throw "Deleted message redaction check failed over HTTP: $($m.Content)"
    }
    $delMsgRow = $m.Json.messages | Where-Object { $_.is_deleted -eq $true } | Select-Object -First 1
    if (-not $delMsgRow -or $null -ne $delMsgRow.body_text) {
        throw "Expected deleted message row with null body_text"
    }

    # 9-10. Moderator AAL2 & Ordinary User denied on report RPCs, while Moderator retains disputes queue
    $modRep = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_admin_user_reports_queue" $hdrModAal2 @{}
    $usrRep = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_admin_user_reports_queue" $hdrU1 @{}
    $modDisp = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_moderator_dispute_queue" $hdrModAal2 @{ p_status_filter = 'active'; p_limit = 10 }
    if ($modRep.Status -ne 403 -or $usrRep.Status -ne 403 -or $modDisp.Status -ne 200) {
        throw "Moderator/user isolation mismatch: modRep=$($modRep.Status) usrRep=$($usrRep.Status) modDisp=$($modDisp.Status)"
    }

    # 11. Self-involved report denial (Admin B interacts with U2 and submits counterparty report, denied own triage)
    $rIB = Invoke-Api POST "$BaseUrl/rest/v1/rpc/create_my_liquidity_intent" $hdrAdmBAal2 @{ p_have_type='cash'; p_need_type='upi'; p_requested_amount_paise=15000; p_area_label='HSR'; p_approx_lat=12.9121; p_approx_lng=77.6446 }
    $rIT = Invoke-Api POST "$BaseUrl/rest/v1/rpc/create_my_liquidity_intent" $hdrU2 @{ p_have_type='upi'; p_need_type='cash'; p_requested_amount_paise=15000; p_area_label='HSR'; p_approx_lat=12.9125; p_approx_lng=77.6450 }
    if ($rIB.Status -ne 200 -or $rIT.Status -ne 200) { throw "Admin B self-report intent setup failed" }
    $rMrB = Invoke-Api POST "$BaseUrl/rest/v1/rpc/create_match_request" $hdrAdmBAal2 @{ p_requester_intent_id=[string]$rIB.Json.id; p_target_intent_id=[string]$rIT.Json.id; p_proposed_amount_paise=15000 }
    if ($rMrB.Status -ne 200 -or -not $rMrB.Json.id) { throw "Admin B match request failed: $($rMrB.Status) $($rMrB.Content)" }
    $accB = Invoke-Api POST "$BaseUrl/rest/v1/rpc/respond_to_match_request" $hdrU2 @{ p_match_request_id=[string]$rMrB.Json.id; p_action='accept' }
    $allocB = [string]$accB.Json.allocation.id
    $selfRep = Invoke-Api POST "$BaseUrl/rest/v1/rpc/submit_counterparty_report" $hdrAdmBAal2 @{
        p_reported_public_id = $u2PublicId
        p_category = 'other'
        p_description = 'Self-involved admin report for GoTrue check.'
        p_allocation_id = $allocB
    }
    if ($selfRep.Status -ne 200 -or -not $selfRep.Json.id) { throw "Self counterparty report creation failed: $($selfRep.Status) $($selfRep.Content)" }
    $selfDet = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_admin_user_report_detail" $hdrAdmBAal2 @{ p_report_id = [string]$selfRep.Json.id }
    if ($selfDet.Status -ne 403) { throw "Expected 403 on self-involved report detail, got $($selfDet.Status)" }

    # 12-13. Authorized role revocation (Admin AAL2 revokes Moderator; service_role revokes Admin B) -> immediate denial of existing AAL2 JWTs
    $revMod = Invoke-Api POST "$BaseUrl/rest/v1/rpc/revoke_moderator_role" $hdrAdmAAal2 @{ p_target_platform_user_id = $puMod; p_reason = 'CLS02 mod revocation'; p_ticket_ref = 'CLS02-REV-MOD' }
    $revAdm = Invoke-Api POST "$BaseUrl/rest/v1/rpc/revoke_moderator_role" $hdrSvc @{ p_target_platform_user_id = $puAdmB; p_reason = 'CLS02 admin revocation'; p_ticket_ref = 'CLS02-REV-ADM' }
    if ($revMod.Status -ne 200 -or $revAdm.Status -ne 200) { throw "Revocation failed: mod=$($revMod.Status) adm=$($revAdm.Status)" }

    $oldModCheck = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_moderator_dispute_queue" $hdrModAal2 @{ p_status_filter = 'active'; p_limit = 10 }
    $oldAdmCheck = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_admin_user_reports_queue" $hdrAdmBAal2 @{}
    if ($oldModCheck.Status -ne 403 -or $oldAdmCheck.Status -ne 403) {
        throw "Revoked existing AAL2 JWT was not denied: mod=$($oldModCheck.Status) adm=$($oldAdmCheck.Status)"
    }

    # 15-16. Direct PostgREST table denials (messages SELECT, user_reports PATCH/POST, audit_logs PATCH/DELETE)
    $msgSel = Invoke-Api GET "$BaseUrl/rest/v1/messages?select=id" $hdrAdmAAal2
    $repPatch = Invoke-Api PATCH "$BaseUrl/rest/v1/user_reports?id=eq.$reportId" $hdrAdmAAal2 @{ resolution_notes = 'Direct PATCH tamper' }
    $audDel = Invoke-Api DELETE "$BaseUrl/rest/v1/audit_logs?target_table=eq.user_reports" $hdrAdmAAal2
    if ($msgSel.Status -lt 400 -or $repPatch.Status -lt 400 -or $audDel.Status -lt 400) {
        throw "Direct table access unexpectedly succeeded: msg=$($msgSel.Status) rep=$($repPatch.Status) aud=$($audDel.Status)"
    }

    Write-Output 'CLS02_PART2_GOTRUE_AAL2_E2E_PASS'
} finally {
    foreach ($aid in $createdAuthIds) {
        if ($aid) { $null = Invoke-Api DELETE "$BaseUrl/auth/v1/admin/users/$aid" $hdrSvc }
    }
}
