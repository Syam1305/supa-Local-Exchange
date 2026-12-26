# =============================================================================
# Stage 4 Phase 4.1 (CLS-01) Live GoTrue + PostgREST Onboarding & MFA E2E Test
# =============================================================================
# Executes real HTTP calls against GoTrue v2.199.0 and PostgREST using
# synthetic identities (phone OTP + verified/unverified staff emails) and real
# TOTP factor enrollment/challenge/verification. Never performs direct SQL
# role mutations, never fabricates JWT claims, and never prints secrets/tokens.
# =============================================================================

param(
    [string]$BaseUrl = 'http://127.0.0.1:54531',
    [string]$AnonKey = $env:LEX_TEST_ANON_KEY,
    [string]$ServiceRoleKey = $env:LEX_TEST_SERVICE_ROLE_KEY,
    [string]$PhoneOtpOrdinary = '+919999999101',
    [string]$PhoneOtpStaff = '+919999999102',
    [string]$PhoneOtpUnverified = '+919999999103',
    [string]$TestSmsOtp = '123456'
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($AnonKey) -or [string]::IsNullOrWhiteSpace($ServiceRoleKey)) {
    throw "AnonKey and ServiceRoleKey (or LEX_TEST_ANON_KEY / LEX_TEST_SERVICE_ROLE_KEY) are required."
}

$Uri = [Uri]$BaseUrl
if ($Uri.Host -notin @('127.0.0.1', 'localhost')) {
    throw "Refusing to run synthetic CLS-01 integration against non-loopback host '$($Uri.Host)'."
}

function Invoke-Api {
    param(
        [string]$Method,
        [string]$Url,
        [hashtable]$Headers = @{},
        $Body = $null
    )
    $params = @{
        Method          = $Method
        Uri             = $Url
        Headers         = $Headers
        UseBasicParsing = $true
    }
    if ($null -ne $Body) {
        $params.ContentType = 'application/json'
        $params.Body = ($Body | ConvertTo-Json -Depth 10 -Compress)
    }
    try {
        $resp = Invoke-WebRequest @params
        $json = $null
        try { $json = $resp.Content | ConvertFrom-Json } catch {}
        return [pscustomobject]@{
            Status  = [int]$resp.StatusCode
            Content = $resp.Content
            Json    = $json
        }
    } catch {
        $code = 0
        $bodyText = ''
        if ($_.Exception.Response) {
            $code = [int]$_.Exception.Response.StatusCode
        }
        if ($_.ErrorDetails -and $_.ErrorDetails.Message) {
            $bodyText = $_.ErrorDetails.Message
        } elseif ($_.Exception.Response) {
            try {
                $stream = $_.Exception.Response.GetResponseStream()
                if ($stream.CanSeek) { $stream.Position = 0 }
                $sr = New-Object System.IO.StreamReader($stream)
                $bodyText = $sr.ReadToEnd()
                $sr.Close()
            } catch {}
        } else {
            $bodyText = $_.Exception.Message
        }
        $json = $null
        try { $json = $bodyText | ConvertFrom-Json } catch {}
        return [pscustomobject]@{
            Status  = $code
            Content = $bodyText
            Json    = $json
        }
    }
}

function Decode-JwtClaims {
    param([string]$Jwt)
    $parts = ($Jwt -split '\.')
    if ($parts.Count -ne 3) { return @{} }
    $payload = $parts[1].Replace('-', '+').Replace('_', '/')
    switch ($payload.Length % 4) {
        2 { $payload += '==' }
        3 { $payload += '=' }
    }
    $bytes = [Convert]::FromBase64String($payload)
    return ([Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json)
}

function ConvertFrom-Base32 {
    param([string]$Base32)
    $alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'
    $cleaned = $Base32.ToUpperInvariant().TrimEnd('=') -replace '\s+', ''
    $bits = 0
    $val = 0
    $out = New-Object System.Collections.Generic.List[byte]
    foreach ($ch in $cleaned.ToCharArray()) {
        $idx = $alphabet.IndexOf($ch)
        if ($idx -lt 0) { throw "Invalid Base32 character in TOTP secret." }
        $val = ($val -shl 5) -bor $idx
        $bits += 5
        if ($bits -ge 8) {
            $out.Add([byte](($val -shr ($bits - 8)) -band 0xFF))
            $bits -= 8
        }
    }
    return $out.ToArray()
}

function New-TotpCode {
    param([string]$SecretBase32, [int]$StepOffset = 0)
    $key = ConvertFrom-Base32 $SecretBase32
    $counter = [int64][Math]::Floor(([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) / 30) + $StepOffset
    $msg = [BitConverter]::GetBytes([int64]$counter)
    if ([BitConverter]::IsLittleEndian) { [Array]::Reverse($msg) }
    $hmac = [System.Security.Cryptography.HMACSHA1]::new($key)
    try {
        $hash = $hmac.ComputeHash($msg)
    } finally {
        $hmac.Dispose()
    }
    $offset = $hash[$hash.Length - 1] -band 0x0F
    $binCode = (($hash[$offset] -band 0x7F) -shl 24) -bor
               (($hash[$offset + 1] -band 0xFF) -shl 16) -bor
               (($hash[$offset + 2] -band 0xFF) -shl 8) -bor
               ($hash[$offset + 3] -band 0xFF)
    return ($binCode % 1000000).ToString('000000')
}

function Invoke-PhoneOtpSignIn {
    param([string]$PhoneE164, [bool]$CreateUser)
    $hdrAnon = @{ apikey = $AnonKey }
    $otp = Invoke-Api POST "$BaseUrl/auth/v1/otp" $hdrAnon @{ phone = $PhoneE164; create_user = $CreateUser }
    if ($otp.Status -ne 200) {
        throw "GoTrue /auth/v1/otp failed for ${PhoneE164}: $($otp.Status) $($otp.Content)"
    }
    $ver = Invoke-Api POST "$BaseUrl/auth/v1/verify" $hdrAnon @{ phone = $PhoneE164; token = $TestSmsOtp; type = 'sms' }
    if ($ver.Status -ne 200 -or -not $ver.Json.access_token) {
        throw "GoTrue /auth/v1/verify failed for ${PhoneE164}: $($ver.Status) $($ver.Content)"
    }
    return [pscustomobject]@{
        Jwt    = [string]$ver.Json.access_token
        AuthId = [string]$ver.Json.user.id
        Claims = (Decode-JwtClaims $ver.Json.access_token)
    }
}

$hdrAnon = @{ apikey = $AnonKey }
$hdrSvc  = @{ apikey = $ServiceRoleKey; Authorization = "Bearer $ServiceRoleKey" }
$Suffix  = [guid]::NewGuid().ToString('N').Substring(0, 10)

$PhoneUser = $null
$UnvUser   = $null
$AdminUser = $null
$StaffUser = $null
$AdminTotpFactorId = $null
$StaffTotpFactorId = $null
$AdminTotpSecret   = $null
$StaffTotpSecret   = $null
$AdminAal2Jwt      = $null
$StaffAal2Jwt      = $null

try {
    $health = Invoke-Api GET "$BaseUrl/auth/v1/health"
    if ($health.Status -ne 200) { throw "GoTrue health failed: $($health.Status)" }
    Write-Output "CLS01_GOTRUE_HEALTH status=$($health.Status) version=$($health.Json.version) name=$($health.Json.name)"

    # =========================================================================
    # Phase 3: Moderator Onboarding & Authorization Rules
    # =========================================================================
    # 1. Ordinary phone-OTP user (no email) signs in cleanly and remains 'user'
    $PhoneUser = Invoke-PhoneOtpSignIn $PhoneOtpOrdinary $true
    $hdrPhone = @{ apikey = $AnonKey; Authorization = "Bearer $($PhoneUser.Jwt)" }
    $provPhone = Invoke-Api POST "$BaseUrl/rest/v1/rpc/provision_user" $hdrPhone @{}
    if ($provPhone.Status -ne 200 -or -not $provPhone.Json.platform_user_id) {
        throw "Ordinary phone user provisioning failed: $($provPhone.Status) $($provPhone.Content)"
    }
    $phonePuId = [string]$provPhone.Json.platform_user_id

    $capsPhone = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_my_moderation_capabilities" $hdrPhone @{}
    $queuePhone = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_moderator_dispute_queue" $hdrPhone @{ p_status_filter = 'active'; p_limit = 10 }
    $intentsPhone = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_my_liquidity_intents" $hdrPhone @{ p_include_history = $false }
    if ($capsPhone.Status -ne 200 -or $capsPhone.Json.role -ne 'user' -or $capsPhone.Json.reason -ne 'not_moderator') {
        throw "Ordinary phone user capabilities mismatch: $($capsPhone.Content)"
    }
    if ($queuePhone.Status -ne 403 -or $queuePhone.Content -notmatch 'FORBIDDEN_MODERATOR_ONLY' -or $intentsPhone.Status -ne 200) {
        throw "Ordinary phone user isolation check failed: queue=$($queuePhone.Status) intents=$($intentsPhone.Status)"
    }
    Write-Output "STEP_P3_1_ORDINARY_USER caps_reason=$($capsPhone.Json.reason) role=$($capsPhone.Json.role) queue_status=$($queuePhone.Status) intents_status=$($intentsPhone.Status)"

    # 2. Phone-only user (no email) cannot be elevated via grant_moderator_role (STAFF_EMAIL_REQUIRED)
    $grantNoEmail = Invoke-Api POST "$BaseUrl/rest/v1/rpc/grant_moderator_role" $hdrSvc @{
        p_target_platform_user_id = $phonePuId
        p_role = 'moderator'
        p_reason = 'CLS01 missing email negative test'
        p_ticket_ref = 'CLS01-TEST-001'
    }
    if ($grantNoEmail.Status -eq 200 -or $grantNoEmail.Content -notmatch 'STAFF_EMAIL_REQUIRED') {
        throw "Expected STAFF_EMAIL_REQUIRED, got $($grantNoEmail.Status) $($grantNoEmail.Content)"
    }
    Write-Output "STEP_P3_2_NO_EMAIL_REJECTED status=$($grantNoEmail.Status) code=STAFF_EMAIL_REQUIRED"

    # 3. Account with unverified email (email_confirm=false) + confirmed phone -> STAFF_EMAIL_UNVERIFIED
    $unvEmail = "cls01_unv_${Suffix}@local.test"
    $admUnv = Invoke-Api POST "$BaseUrl/auth/v1/admin/users" $hdrSvc @{
        email = $unvEmail
        phone = $PhoneOtpUnverified
        email_confirm = $false
        phone_confirm = $true
    }
    if ($admUnv.Status -ne 200 -or -not $admUnv.Json.id) {
        throw "Failed to create unverified-email test user: $($admUnv.Status) $($admUnv.Content)"
    }
    Start-Sleep -Milliseconds 1100
    $UnvUser = Invoke-PhoneOtpSignIn $PhoneOtpUnverified $false
    $provUnv = Invoke-Api POST "$BaseUrl/rest/v1/rpc/provision_user" @{ apikey = $AnonKey; Authorization = "Bearer $($UnvUser.Jwt)" } @{}
    if ($provUnv.Status -ne 200 -or -not $provUnv.Json.platform_user_id) {
        throw "Provisioning unverified-email user failed: $($provUnv.Status) $($provUnv.Content)"
    }
    $unvPuId = [string]$provUnv.Json.platform_user_id

    $grantUnvEmail = Invoke-Api POST "$BaseUrl/rest/v1/rpc/grant_moderator_role" $hdrSvc @{
        p_target_platform_user_id = $unvPuId
        p_role = 'moderator'
        p_reason = 'CLS01 unverified email negative test'
        p_ticket_ref = 'CLS01-TEST-002'
    }
    if ($grantUnvEmail.Status -eq 200 -or $grantUnvEmail.Content -notmatch 'STAFF_EMAIL_UNVERIFIED') {
        throw "Expected STAFF_EMAIL_UNVERIFIED, got $($grantUnvEmail.Status) $($grantUnvEmail.Content)"
    }
    Write-Output "STEP_P3_3_UNVERIFIED_EMAIL_REJECTED status=$($grantUnvEmail.Status) code=STAFF_EMAIL_UNVERIFIED"

    # Provision synthetic admin & staff accounts through GoTrue Admin API (zero SQL UPDATE!)
    $adminEmail = "cls01_adm_${Suffix}@local.test"
    $adminPass  = [guid]::NewGuid().ToString('N') + 'Ax9!'
    $admCreate = Invoke-Api POST "$BaseUrl/auth/v1/admin/users" $hdrSvc @{
        email = $adminEmail
        password = $adminPass
        email_confirm = $true
    }
    if ($admCreate.Status -ne 200 -or -not $admCreate.Json.id) {
        throw "Failed to create synthetic admin user: $($admCreate.Status) $($admCreate.Content)"
    }
    $admLogin = Invoke-Api POST "$BaseUrl/auth/v1/token?grant_type=password" $hdrAnon @{ email = $adminEmail; password = $adminPass }
    if ($admLogin.Status -ne 200 -or -not $admLogin.Json.access_token) {
        throw "Admin password login failed: $($admLogin.Status)"
    }
    $AdminUser = [pscustomobject]@{ Jwt = [string]$admLogin.Json.access_token; AuthId = [string]$admCreate.Json.id }
    $hdrAdmAal1 = @{ apikey = $AnonKey; Authorization = "Bearer $($AdminUser.Jwt)" }
    $provAdm = Invoke-Api POST "$BaseUrl/rest/v1/rpc/provision_user" $hdrAdmAal1 @{}
    if ($provAdm.Status -ne 200 -or -not $provAdm.Json.platform_user_id) { throw "Admin provision failed" }
    $adminPuId = [string]$provAdm.Json.platform_user_id

    # Elevate synthetic admin ONLY via service_role RPC grant_moderator_role(..., 'admin')
    $grantAdm = Invoke-Api POST "$BaseUrl/rest/v1/rpc/grant_moderator_role" $hdrSvc @{
        p_target_platform_user_id = $adminPuId
        p_role = 'admin'
        p_reason = 'CLS01 isolated test admin setup'
        p_ticket_ref = 'CLS01-ADM-001'
    }
    if ($grantAdm.Status -ne 200 -or $grantAdm.Json.new_role -ne 'admin') {
        throw "service_role admin elevation failed: $($grantAdm.Status) $($grantAdm.Content)"
    }

    # Create eligible staff user with verified staff email + verified phone
    $staffEmail = "cls01_stf_${Suffix}@local.test"
    $stfCreate = Invoke-Api POST "$BaseUrl/auth/v1/admin/users" $hdrSvc @{
        email = $staffEmail
        phone = $PhoneOtpStaff
        email_confirm = $true
        phone_confirm = $true
    }
    if ($stfCreate.Status -ne 200 -or -not $stfCreate.Json.id) {
        throw "Failed to create synthetic staff user: $($stfCreate.Status) $($stfCreate.Content)"
    }
    Start-Sleep -Milliseconds 1100
    $StaffUser = Invoke-PhoneOtpSignIn $PhoneOtpStaff $false
    $provStf = Invoke-Api POST "$BaseUrl/rest/v1/rpc/provision_user" @{ apikey = $AnonKey; Authorization = "Bearer $($StaffUser.Jwt)" } @{}
    if ($provStf.Status -ne 200 -or -not $provStf.Json.platform_user_id) { throw "Staff provision failed" }
    $staffPuId = [string]$provStf.Json.platform_user_id

    # 4 & 5. Unauthorized operator checks (ordinary user & AAL1 admin rejected)
    $unauthUserGrant = Invoke-Api POST "$BaseUrl/rest/v1/rpc/grant_moderator_role" $hdrPhone @{
        p_target_platform_user_id = $staffPuId
        p_role = 'moderator'
        p_reason = 'Unauthorized ordinary caller'
        p_ticket_ref = 'CLS01-SEC-403'
    }
    $unauthAal1AdminGrant = Invoke-Api POST "$BaseUrl/rest/v1/rpc/grant_moderator_role" $hdrAdmAal1 @{
        p_target_platform_user_id = $staffPuId
        p_role = 'moderator'
        p_reason = 'Admin AAL1 caller without MFA'
        p_ticket_ref = 'CLS01-SEC-402'
    }
    if ($unauthUserGrant.Status -ne 403 -or $unauthUserGrant.Content -notmatch 'FORBIDDEN_ADMIN_ONLY') {
        throw "Expected FORBIDDEN_ADMIN_ONLY for ordinary user, got $($unauthUserGrant.Status) $($unauthUserGrant.Content)"
    }
    if ($unauthAal1AdminGrant.Status -ne 403 -or $unauthAal1AdminGrant.Content -notmatch 'MFA_REQUIRED') {
        throw "Expected MFA_REQUIRED for AAL1 admin, got $($unauthAal1AdminGrant.Status) $($unauthAal1AdminGrant.Content)"
    }
    Write-Output "STEP_P3_4_UNAUTH_OPERATORS user_status=$($unauthUserGrant.Status) aal1_admin_status=$($unauthAal1AdminGrant.Status)"

    # Enroll & verify TOTP for synthetic admin so admin holds real GoTrue AAL2 JWT
    $admEnroll = Invoke-Api POST "$BaseUrl/auth/v1/factors" $hdrAdmAal1 @{ factor_type = 'totp'; friendly_name = 'cls01_adm_totp' }
    if ($admEnroll.Status -ne 200 -or -not $admEnroll.Json.id -or -not $admEnroll.Json.totp.secret) {
        throw "Admin TOTP enroll failed: $($admEnroll.Status) $($admEnroll.Content)"
    }
    $AdminTotpFactorId = [string]$admEnroll.Json.id
    $AdminTotpSecret   = [string]$admEnroll.Json.totp.secret
    $admCh = Invoke-Api POST "$BaseUrl/auth/v1/factors/$AdminTotpFactorId/challenge" $hdrAdmAal1 @{}
    $admVer = Invoke-Api POST "$BaseUrl/auth/v1/factors/$AdminTotpFactorId/verify" $hdrAdmAal1 @{
        challenge_id = [string]$admCh.Json.id
        code         = (New-TotpCode $AdminTotpSecret)
    }
    if ($admVer.Status -ne 200 -or -not $admVer.Json.access_token) { throw "Admin TOTP verify failed: $($admVer.Status)" }
    $AdminAal2Jwt = [string]$admVer.Json.access_token
    $AdminTotpSecret = $null
    $hdrAdmAal2 = @{ apikey = $AnonKey; Authorization = "Bearer $AdminAal2Jwt" }

    # Self-elevation & admin escalation checks via real AAL2 admin
    $selfElev = Invoke-Api POST "$BaseUrl/rest/v1/rpc/grant_moderator_role" $hdrAdmAal2 @{
        p_target_platform_user_id = $adminPuId
        p_role = 'moderator'
        p_reason = 'CLS01 self elevation check'
        p_ticket_ref = 'CLS01-SEC-404'
    }
    $admEsc = Invoke-Api POST "$BaseUrl/rest/v1/rpc/grant_moderator_role" $hdrAdmAal2 @{
        p_target_platform_user_id = $staffPuId
        p_role = 'admin'
        p_reason = 'CLS01 admin escalation check'
        p_ticket_ref = 'CLS01-SEC-405'
    }
    if ($selfElev.Status -ne 403 -or $selfElev.Content -notmatch 'SELF_ELEVATION_FORBIDDEN') {
        throw "Expected SELF_ELEVATION_FORBIDDEN, got $($selfElev.Status) $($selfElev.Content)"
    }
    if ($admEsc.Status -ne 403 -or $admEsc.Content -notmatch 'ADMIN_ROLE_ELEVATION_REQUIRES_SERVICE_ROLE') {
        throw "Expected ADMIN_ROLE_ELEVATION_REQUIRES_SERVICE_ROLE, got $($admEsc.Status) $($admEsc.Content)"
    }
    Write-Output "STEP_P3_5_SELF_AND_ADMIN_ESCALATION self_status=$($selfElev.Status) admin_esc_status=$($admEsc.Status)"

    # 6. Eligible staff account elevated to moderator via real AAL2 admin
    $grantStf = Invoke-Api POST "$BaseUrl/rest/v1/rpc/grant_moderator_role" $hdrAdmAal2 @{
        p_target_platform_user_id = $staffPuId
        p_role = 'moderator'
        p_reason = 'Approved CLS01 live verification moderator'
        p_ticket_ref = 'CLS01-LIVE-001'
    }
    if ($grantStf.Status -ne 200 -or $grantStf.Json.new_role -ne 'moderator' -or $grantStf.Json.staff_email_verified -ne $true) {
        throw "Eligible staff grant_moderator_role failed: $($grantStf.Status) $($grantStf.Content)"
    }
    Write-Output "STEP_P3_6_STAFF_ELEVATED status=$($grantStf.Status) new_role=$($grantStf.Json.new_role) staff_email_verified=$($grantStf.Json.staff_email_verified) has_totp=$($grantStf.Json.has_verified_totp)"

    # 7. Audit record written without raw email PII
    $auditGrant = Invoke-Api GET "$BaseUrl/rest/v1/audit_logs?select=action,target_table,target_id,metadata_jsonb&action=eq.role.granted&target_id=eq.$staffPuId&order=created_at.desc&limit=1" $hdrSvc
    if ($auditGrant.Status -ne 200 -or -not $auditGrant.Json -or $auditGrant.Json.Count -lt 1) {
        throw "Failed to read role.granted audit log: $($auditGrant.Status) $($auditGrant.Content)"
    }
    $metaGrant = $auditGrant.Json[0].metadata_jsonb
    if ($metaGrant.ticket_ref -ne 'CLS01-LIVE-001' -or $metaGrant.staff_email_domain -ne 'local.test' -or $auditGrant.Content.Contains($staffEmail)) {
        throw "role.granted audit validation/PII check failed: $($auditGrant.Content)"
    }
    Write-Output "STEP_P3_7_GRANT_AUDIT_OK action=role.granted ticket=$($metaGrant.ticket_ref) domain=$($metaGrant.staff_email_domain) raw_email_leaked=false"

    # =========================================================================
    # Phase 4: Real GoTrue TOTP Enrollment, Challenge, Verify & AAL1/AAL2 Gating
    # =========================================================================
    # Fresh AAL1 Phone OTP session for newly elevated moderator
    Start-Sleep -Milliseconds 1100
    $staffAal1 = Invoke-PhoneOtpSignIn $PhoneOtpStaff $false
    $hdrStfAal1 = @{ apikey = $AnonKey; Authorization = "Bearer $($staffAal1.Jwt)" }
    if ($staffAal1.Claims.aal -ne 'aal1') { throw "Expected initial staff login aal1, got $($staffAal1.Claims.aal)" }

    $capsAal1 = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_my_moderation_capabilities" $hdrStfAal1 @{}
    $queueAal1 = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_moderator_dispute_queue" $hdrStfAal1 @{ p_status_filter = 'active'; p_limit = 10 }
    if ($capsAal1.Status -ne 200 -or $capsAal1.Json.aal_verified -ne $false -or $capsAal1.Json.has_verified_staff_email -ne $true -or $capsAal1.Json.reason -ne 'mfa_required') {
        throw "AAL1 moderator capabilities mismatch: $($capsAal1.Content)"
    }
    if ($queueAal1.Status -ne 403 -or $queueAal1.Content -notmatch 'MFA_REQUIRED') {
        throw "Expected AAL1 queue denial 403 MFA_REQUIRED, got $($queueAal1.Status) $($queueAal1.Content)"
    }
    Write-Output "STEP_P4_1_AAL1_GATED jwt_aal=$($staffAal1.Claims.aal) caps_reason=$($capsAal1.Json.reason) email_ok=$($capsAal1.Json.has_verified_staff_email) totp=$($capsAal1.Json.has_verified_totp) queue_status=$($queueAal1.Status)"

    # 1 & 2. Enroll real GoTrue TOTP factor (secret kept strictly in memory)
    $stfEnroll = Invoke-Api POST "$BaseUrl/auth/v1/factors" $hdrStfAal1 @{ factor_type = 'totp'; friendly_name = 'cls01_staff_totp' }
    if ($stfEnroll.Status -ne 200 -or -not $stfEnroll.Json.id -or -not $stfEnroll.Json.totp.secret) {
        throw "Staff GoTrue TOTP enroll failed: $($stfEnroll.Status) $($stfEnroll.Content)"
    }
    $StaffTotpFactorId = [string]$stfEnroll.Json.id
    $StaffTotpSecret   = [string]$stfEnroll.Json.totp.secret
    Write-Output "STEP_P4_2_TOTP_ENROLLED status=$($stfEnroll.Status) factor_id=$StaffTotpFactorId type=$($stfEnroll.Json.type)"

    # Wrong TOTP code rejected
    $stfChBad = Invoke-Api POST "$BaseUrl/auth/v1/factors/$StaffTotpFactorId/challenge" $hdrStfAal1 @{}
    if ($stfChBad.Status -ne 200 -or -not $stfChBad.Json.id) { throw "Challenge creation failed" }
    $stfVerBad = Invoke-Api POST "$BaseUrl/auth/v1/factors/$StaffTotpFactorId/verify" $hdrStfAal1 @{
        challenge_id = [string]$stfChBad.Json.id
        code         = '000000'
    }
    if ($stfVerBad.Status -eq 200) { throw "Expected invalid TOTP 000000 rejection" }
    Write-Output "STEP_P4_3_WRONG_TOTP_REJECTED verify_status=$($stfVerBad.Status)"

    # 3, 4 & 5. Valid RFC 6238 TOTP -> challenge & verify -> verified factor + real AAL2 session
    $stfChGood = Invoke-Api POST "$BaseUrl/auth/v1/factors/$StaffTotpFactorId/challenge" $hdrStfAal1 @{}
    $validCode = New-TotpCode $StaffTotpSecret
    $stfVerGood = Invoke-Api POST "$BaseUrl/auth/v1/factors/$StaffTotpFactorId/verify" $hdrStfAal1 @{
        challenge_id = [string]$stfChGood.Json.id
        code         = $validCode
    }
    if ($stfVerGood.Status -ne 200 -or -not $stfVerGood.Json.access_token) {
        throw "Valid TOTP verify failed: $($stfVerGood.Status) $($stfVerGood.Content)"
    }
    $StaffAal2Jwt = [string]$stfVerGood.Json.access_token
    $aal2Claims = Decode-JwtClaims $StaffAal2Jwt
    $hdrStfAal2 = @{ apikey = $AnonKey; Authorization = "Bearer $StaffAal2Jwt" }

    $userAfter = Invoke-Api GET "$BaseUrl/auth/v1/user" $hdrStfAal2
    $verifiedRow = $userAfter.Json.factors | Where-Object { $_.id -eq $StaffTotpFactorId } | Select-Object -First 1
    if ($aal2Claims.aal -ne 'aal2' -or $userAfter.Status -ne 200 -or $verifiedRow.status -ne 'verified') {
        throw "AAL2 claims or verified factor check failed: aal=$($aal2Claims.aal) user_status=$($userAfter.Status) factor_status=$($verifiedRow.status)"
    }
    $StaffTotpSecret = $null
    Write-Output "STEP_P4_4_AAL2_VERIFIED jwt_aal=$($aal2Claims.aal) factor_status=$($verifiedRow.status)"

    # 6 & 7. Check AAL2 capabilities + queue access succeeds (200)
    $capsAal2 = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_my_moderation_capabilities" $hdrStfAal2 @{}
    $queueAal2 = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_moderator_dispute_queue" $hdrStfAal2 @{ p_status_filter = 'active'; p_limit = 10 }
    if ($capsAal2.Status -ne 200 -or $capsAal2.Json.aal_verified -ne $true -or $capsAal2.Json.has_verified_totp -ne $true -or $capsAal2.Json.can_access_moderation -ne $true -or $capsAal2.Json.reason -ne 'authorized') {
        throw "AAL2 moderator capabilities mismatch: $($capsAal2.Content)"
    }
    if ($queueAal2.Status -ne 200) {
        throw "Expected AAL2 queue access 200, got $($queueAal2.Status) $($queueAal2.Content)"
    }
    Write-Output "STEP_P4_5_AAL2_ALLOWED caps_reason=$($capsAal2.Json.reason) can_access=$($capsAal2.Json.can_access_moderation) totp=$($capsAal2.Json.has_verified_totp) queue_status=$($queueAal2.Status)"

    # =========================================================================
    # Phase 5: Moderator Revocation & Immediate AAL2 Session Denial
    # =========================================================================
    # 1. Revoke via real AAL2 admin calling revoke_moderator_role
    $revokeRes = Invoke-Api POST "$BaseUrl/rest/v1/rpc/revoke_moderator_role" $hdrAdmAal2 @{
        p_target_platform_user_id = $staffPuId
        p_reason = 'CLS01 live revocation verification'
        p_ticket_ref = 'CLS01-LIVE-002'
    }
    if ($revokeRes.Status -ne 200 -or $revokeRes.Json.new_role -ne 'user' -or $revokeRes.Json.previous_role -ne 'moderator') {
        throw "revoke_moderator_role failed: $($revokeRes.Status) $($revokeRes.Content)"
    }
    Write-Output "STEP_P5_1_REVOKED status=$($revokeRes.Status) prev=$($revokeRes.Json.previous_role) new=$($revokeRes.Json.new_role)"

    # 2 & 3. Confirm role.revoked audit log
    $auditRev = Invoke-Api GET "$BaseUrl/rest/v1/audit_logs?select=action,target_id,metadata_jsonb&action=eq.role.revoked&target_id=eq.$staffPuId&order=created_at.desc&limit=1" $hdrSvc
    if ($auditRev.Status -ne 200 -or $auditRev.Json.Count -lt 1 -or $auditRev.Json[0].metadata_jsonb.ticket_ref -ne 'CLS01-LIVE-002') {
        throw "role.revoked audit log missing: $($auditRev.Status) $($auditRev.Content)"
    }
    Write-Output "STEP_P5_2_REVOKE_AUDIT_OK action=role.revoked ticket=$($auditRev.Json[0].metadata_jsonb.ticket_ref)"

    # 4 & 5. Previously AAL2-authenticated JWT is immediately denied!
    $capsRevoked = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_my_moderation_capabilities" $hdrStfAal2 @{}
    $queueRevoked = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_moderator_dispute_queue" $hdrStfAal2 @{ p_status_filter = 'active'; p_limit = 10 }
    if ($capsRevoked.Status -ne 200 -or $capsRevoked.Json.role -ne 'user' -or $capsRevoked.Json.reason -ne 'not_moderator' -or $capsRevoked.Json.can_access_moderation -ne $false) {
        throw "Expected immediate not_moderator capabilities after revocation: $($capsRevoked.Content)"
    }
    if ($queueRevoked.Status -ne 403 -or $queueRevoked.Content -notmatch 'FORBIDDEN_MODERATOR_ONLY') {
        throw "Expected immediate 403 FORBIDDEN_MODERATOR_ONLY on old AAL2 JWT, got $($queueRevoked.Status) $($queueRevoked.Content)"
    }
    Write-Output "STEP_P5_3_OLD_AAL2_DENIED caps_reason=$($capsRevoked.Json.reason) role=$($capsRevoked.Json.role) queue_status=$($queueRevoked.Status)"

    # 6. Normal user still retains ordinary Phone OTP sign-in & ordinary RPCs cleanly
    Start-Sleep -Milliseconds 1100
    $phoneReSignIn = Invoke-PhoneOtpSignIn $PhoneOtpOrdinary $false
    $reIntents = Invoke-Api POST "$BaseUrl/rest/v1/rpc/get_my_liquidity_intents" @{ apikey = $AnonKey; Authorization = "Bearer $($phoneReSignIn.Jwt)" } @{ p_include_history = $false }
    if ($reIntents.Status -ne 200) {
        throw "Ordinary phone user re-login/RPC failed after moderator revocation: $($reIntents.Status)"
    }
    Write-Output "STEP_P5_4_ORDINARY_PHONE_OTP_OK verify_aal=$($phoneReSignIn.Claims.aal) intents_status=$($reIntents.Status)"
    Write-Output "CLS01_LIVE_GOTRUE_ONBOARDING_MFA_E2E_PASSED=true"
}
finally {
    $AdminTotpSecret = $null
    $StaffTotpSecret = $null
    $hdrSvcClean = @{ apikey = $ServiceRoleKey; Authorization = "Bearer $ServiceRoleKey" }
    if ($StaffTotpFactorId -and $StaffUser) {
        try { Invoke-Api DELETE "$BaseUrl/auth/v1/admin/users/$($StaffUser.AuthId)/factors/$StaffTotpFactorId" $hdrSvcClean | Out-Null } catch {}
    }
    if ($AdminTotpFactorId -and $AdminUser) {
        try { Invoke-Api DELETE "$BaseUrl/auth/v1/admin/users/$($AdminUser.AuthId)/factors/$AdminTotpFactorId" $hdrSvcClean | Out-Null } catch {}
    }
    if ($StaffAal2Jwt) {
        try { Invoke-Api POST "$BaseUrl/auth/v1/logout?scope=global" @{ apikey = $AnonKey; Authorization = "Bearer $StaffAal2Jwt" } | Out-Null } catch {}
    }
    if ($AdminAal2Jwt) {
        try { Invoke-Api POST "$BaseUrl/auth/v1/logout?scope=global" @{ apikey = $AnonKey; Authorization = "Bearer $AdminAal2Jwt" } | Out-Null } catch {}
    }
    foreach ($uObj in @($PhoneUser, $UnvUser, $AdminUser, $StaffUser)) {
        if ($uObj -and $uObj.AuthId) {
            try { Invoke-Api DELETE "$BaseUrl/auth/v1/admin/users/$($uObj.AuthId)" $hdrSvcClean | Out-Null } catch {}
        }
    }
}
