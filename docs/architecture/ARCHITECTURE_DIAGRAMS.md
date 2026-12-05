# Architecture & Workflow Diagrams — LocalExchange

**Document Version:** 1.1 (Stage 0.1 Audited Baseline)  
All diagrams below match the authoritative 25-table schema, API specification, and user workflows.

---

## 1. System Architecture Diagram

```mermaid
flowchart TB
    subgraph Client["Flutter Mobile App (Android / iOS)"]
        UI["Riverpod + GoRouter UI"]
        Repo["Repositories & Services"]
        MapsSDK["Google Maps SDK"]
        LKClient["LiveKit Flutter SDK (Audio)"]
        FCMClient["FCM Client"]
        UI --> Repo
        UI --> MapsSDK
        UI --> LKClient
        UI --> FCMClient
    end

    subgraph Supabase["Supabase Platform"]
        Auth["Supabase Auth (Phone OTP)"]
        PostgREST["PostgREST & PL/pgSQL RPCs"]
        Realtime["Supabase Realtime (WSS)"]
        Edge["Supabase Edge Functions"]
        PG[("PostgreSQL 15 + PostGIS\n25 Tables + RLS")]
        Auth --> Edge
        PostgREST --> PG
        Realtime --> PG
        Edge --> PG
    end

    subgraph External["External Services"]
        DLT["India DLT SMS Provider (MSG91)"]
        LKCloud["LiveKit Cloud (WebRTC SFU)"]
        FCM["Firebase Cloud Messaging"]
        GPlaces["Google Places API"]
    end

    Repo -- "HTTPS + JWT" --> Auth
    Repo -- "HTTPS + JWT" --> PostgREST
    Repo -- "WSS + JWT" --> Realtime
    Repo -- "HTTPS + JWT" --> Edge
    Edge -- "Send SMS Hook" --> DLT
    Edge -- "Mint 5m Audio JWT" --> LKCloud
    Edge -- "FCM HTTP v1" --> FCM
    MapsSDK --> GPlaces
    LKClient -- "WebRTC Audio" --> LKCloud
    FCM -- "Push" --> FCMClient
```

---

## 2. Database Entity-Relationship Diagram (25 Tables)

```mermaid
erDiagram
    platform_users ||--|| user_profiles : "has profile"
    platform_users ||--o{ verification_records : "has verifications"
    platform_users ||--o{ liquidity_intents : "owns intents"
    platform_users ||--o{ device_tokens : "registers devices"
    platform_users ||--o{ notification_events : "receives notifications"
    platform_users ||--o{ idempotency_keys : "tracks idempotency"
    platform_users ||--o{ reputation_events : "accrues objective events"
    platform_users ||--o{ user_blocks : "blocks"
    platform_users ||--o{ user_reports : "submits/receives reports"
    platform_users ||--o{ appeals : "submits appeals"
    platform_users ||--o{ audit_logs : "audited actions"

    liquidity_intents ||--o{ intent_status_history : "logs status"
    liquidity_intents ||--o{ match_requests : "requests/targets"
    liquidity_intents ||--o{ match_allocations : "cash or upi intent"

    match_requests ||--o| match_allocations : "converts to"
    match_requests ||--o{ match_events : "logs events"
    match_allocations ||--o{ match_events : "logs events"

    match_allocations ||--|| exchange_sessions : "coordinates"
    match_allocations ||--|| conversations : "opens chat"
    match_allocations ||--o{ call_sessions : "hosts calls"
    match_allocations ||--o| disputes : "may enter dispute"

    exchange_sessions ||--o{ location_proposals : "proposes public venue"
    exchange_sessions ||--o{ temporary_location_shares : "consented live share"

    conversations ||--|{ conversation_participants : "has 2 participants"
    conversations ||--o{ messages : "contains text messages"

    call_sessions ||--|{ call_participants : "authorizes participants"

    platform_users {
        uuid id PK
        uuid auth_user_id UK
        varchar public_id UK
        text role
        text account_status
    }
    user_profiles {
        uuid user_id PK,FK
        varchar display_name
        boolean profile_completed
        int completed_exchanges_count
        text reliability_tier
    }
    verification_records {
        uuid id PK
        uuid user_id FK
        text verification_type
        text status
    }
    liquidity_intents {
        uuid id PK
        uuid owner_user_id FK
        text have_type
        text need_type
        bigint requested_amount_paise
        bigint reserved_amount_paise
        bigint completed_amount_paise
        bigint remaining_amount_paise
        geography approx_location
        text status
    }
    intent_status_history {
        uuid id PK
        uuid intent_id FK
        text new_status
    }
    match_requests {
        uuid id PK
        uuid requester_intent_id FK
        uuid target_intent_id FK
        bigint proposed_amount_paise
        text status
        uuid idempotency_key
    }
    match_allocations {
        uuid id PK
        uuid match_request_id UK,FK
        uuid cash_provider_intent_id FK
        uuid upi_provider_intent_id FK
        bigint allocated_amount_paise
        text status
    }
    match_events {
        uuid id PK
        uuid match_request_id FK
        uuid allocation_id FK
        text event_type
    }
    exchange_sessions {
        uuid id PK
        uuid allocation_id UK,FK
        uuid agreed_location_proposal_id FK
        text status
    }
    location_proposals {
        uuid id PK
        uuid exchange_session_id FK
        geography exact_point
        text status
    }
    temporary_location_shares {
        uuid id PK
        uuid exchange_session_id FK
        uuid sharer_user_id FK
        geography current_point
        timestamptz expires_at
        text status
    }
    conversations {
        uuid id PK
        uuid allocation_id UK,FK
        text status
    }
    conversation_participants {
        uuid conversation_id PK,FK
        uuid user_id PK,FK
    }
    messages {
        uuid id PK
        uuid conversation_id FK
        uuid sender_user_id FK
        text body_text
    }
    call_sessions {
        uuid id PK
        uuid allocation_id FK
        varchar livekit_room_name UK
        text status
    }
    call_participants {
        uuid id PK
        uuid call_session_id FK
        uuid user_id FK
        varchar livekit_identity
    }
    reputation_events {
        uuid id PK
        uuid user_id FK
        uuid allocation_id FK
        text event_type
    }
    user_blocks {
        uuid id PK
        uuid blocker_user_id FK
        uuid blocked_user_id FK
    }
    user_reports {
        uuid id PK
        uuid reporter_user_id FK
        uuid reported_user_id FK
        text status
    }
    disputes {
        uuid id PK
        uuid allocation_id UK,FK
        text status
    }
    appeals {
        uuid id PK
        uuid user_id FK
        text target_type
        uuid target_id
        text status
    }
    device_tokens {
        uuid id PK
        uuid user_id FK
        text fcm_token UK
    }
    notification_events {
        uuid id PK
        uuid recipient_user_id FK
        text delivery_status
    }
    idempotency_keys {
        uuid user_id PK,FK
        text operation_name PK
        uuid idempotency_key PK
        text status
    }
    audit_logs {
        uuid id PK
        uuid actor_user_id FK
        text action
    }
```

---

## 3. Workflow A: Registration & Three-Tier Identity Provisioning

```mermaid
sequenceDiagram
    actor U as User (Flutter)
    participant Auth as Supabase Auth
    participant Hook as Edge Function (Send SMS)
    participant DLT as India DLT SMS Gateway
    participant RPC as PostgreSQL (provision_user)

    U->>Auth: signInWithOtp(+91...)
    Auth->>Hook: Trigger OTP delivery
    Hook->>DLT: Send DLT-approved template SMS
    DLT-->>U: SMS OTP
    U->>Auth: verifyOtp(+91..., otp)
    Auth-->>U: Access JWT (sub = auth_user_id)
    U->>RPC: Call provision_user()
    RPC->>RPC: Create platform_users (id, auth_user_id, LEX-XXXXXX)
    RPC->>RPC: Create user_profiles + verification_records
    RPC-->>U: Return public_id + profile_completed=false
    U->>RPC: update_my_profile(display_name, city, consents)
    RPC-->>U: profile_completed=true
```

---

## 4. Workflow B: Liquidity Intent Creation

```mermaid
sequenceDiagram
    actor U as Authenticated User
    participant App as Flutter App
    participant RPC as PostgreSQL RPC (create_liquidity_intent)
    participant DB as liquidity_intents & history

    U->>App: Enter cash/upi, amount (₹), area, radius, window
    App->>App: Convert to integer paise + local area fuzzing
    App->>RPC: create_liquidity_intent(paise, approx_lat/lng, ...)
    RPC->>RPC: Validate active user, profile_completed, bounds, window
    RPC->>RPC: Snap coordinate to privacy grid + compute approx_geohash
    RPC->>DB: INSERT liquidity_intents + intent_status_history + audit_logs
    DB-->>RPC: New intent_id
    RPC-->>App: Intent created (status = active)
```

---

## 5. Workflow C & E: Discovery & Mutual Match Acceptance

```mermaid
sequenceDiagram
    actor B as User B (Needs ₹2,000 Cash)
    actor A as User A (Has ₹5,000 Cash)
    participant RPC as PostgreSQL RPC

    B->>RPC: discover_compatible_intents(my_intent_B)
    RPC-->>B: Fuzzed list (User A LEX-8F29K7, remaining 500000 paise, ~1km)
    B->>RPC: create_match_request(B->A, 200000 paise, idempotency_key)
    RPC-->>B: match_request (status = pending, no reservation yet)
    RPC-->>A: Realtime + FCM push: Match request for ₹2,000
    A->>RPC: respond_to_match_request(request_id, 'accept', key)
    Note over RPC: BEGIN TX -> SELECT intents ORDER BY id ASC FOR UPDATE
    RPC->>RPC: Verify remaining >= 200000 on both intents
    RPC->>RPC: Increment reserved_amount_paise += 200000 on both
    RPC->>RPC: Create match_allocations + exchange_sessions + conversations
    RPC-->>A: Allocation reserved (₹3,000 remaining on A)
    RPC-->>B: Realtime: Allocation reserved
```

---

## 6. Workflow D: Partial Allocation Concurrency Protection

```mermaid
sequenceDiagram
    actor B as User B (Requests ₹3,000)
    actor C as User C (Requests ₹3,000)
    participant DB as PostgreSQL TX (User A has ₹3,000 remaining)

    par Concurrent Acceptances on User A's Intent
        B->>DB: respond_to_match_request(accept ₹3,000)
        C->>DB: respond_to_match_request(accept ₹3,000)
    end
    Note over DB: TX-1 acquires FOR UPDATE lock on Intent A (remaining=300000)
    DB->>DB: TX-1 updates reserved += 300000 (remaining becomes 0)
    DB-->>B: COMMIT OK (Allocation created)
    Note over DB: TX-2 unblocks, re-reads Intent A (remaining=0)
    DB->>DB: Check 0 >= 300000 FAILS
    DB-->>C: ROLLBACK (409 INSUFFICIENT_REMAINING_LIQUIDITY)
```

---

## 7. Reservation & Allocation Lifecycle State Diagram

```mermaid
stateDiagram-v2
    [*] --> reserved : Mutual accept (atomic lock)
    reserved --> meeting_proposed : Location proposed
    meeting_proposed --> meeting_confirmed : Other party approves venue
    reserved --> expired : TTL expires
    meeting_proposed --> expired : TTL expires
    meeting_confirmed --> expired : Post-meetup TTL expires
    reserved --> cancelled_by_cash_provider : Pre-completion cancel
    reserved --> cancelled_by_upi_provider : Pre-completion cancel
    reserved --> cancelled_by_system : Account suspended
    meeting_proposed --> cancelled_by_cash_provider : Pre-completion cancel
    meeting_proposed --> cancelled_by_upi_provider : Pre-completion cancel
    meeting_proposed --> cancelled_by_system : Account suspended
    meeting_confirmed --> cancelled_by_cash_provider : Pre-completion cancel
    meeting_confirmed --> cancelled_by_upi_provider : Pre-completion cancel
    meeting_confirmed --> cancelled_by_system : Account suspended
    meeting_confirmed --> in_progress : First party confirms
    in_progress --> completed : Second party confirms
    in_progress --> disputed : Timeout or conflict
    meeting_confirmed --> disputed : Safety/mismatch dispute
    disputed --> resolved_completed : Moderator resolution
    disputed --> resolved_cancelled : Moderator release
```

---

## 8. Workflow F & G: Private Text Chat & LiveKit Voice Calling

```mermaid
sequenceDiagram
    actor U1 as Participant 1 (LEX-8F29K7)
    actor U2 as Participant 2 (LEX-3M91P4)
    participant Supa as Supabase Realtime / Postgres
    participant Edge as Edge Function (create-call-token)
    participant LK as LiveKit Cloud

    U1->>Supa: INSERT messages (RLS checks conversation_participants & not blocked)
    Supa-->>U2: Realtime event (message body)
    U1->>Edge: POST /create-call-token (allocation_id)
    Edge->>Supa: Verify active allocation, participant, non-blocked, rate limit
    Edge->>Supa: Create call_sessions + call_participants
    Edge-->>U1: Short-lived LiveKit JWT (5 min TTL, identity=LEX-8F29K7, audio-only)
    Edge-->>U2: FCM/Realtime incoming call signal
    U2->>Edge: POST /create-call-token (allocation_id)
    Edge-->>U2: Short-lived LiveKit JWT (identity=LEX-3M91P4)
    U1->>LK: Connect WebRTC Audio
    U2->>LK: Connect WebRTC Audio
```

---

## 9. Workflow H: Public Meeting Coordination & Temporary Live Location

```mermaid
sequenceDiagram
    actor U1 as Participant 1
    actor U2 as Participant 2
    participant GMaps as Google Places
    participant RPC as PostgreSQL RPC

    U1->>GMaps: Search public landmark (e.g. Metro Station)
    U1->>RPC: propose_meeting_point(allocation_id, place_id, exact_point, attested=true)
    RPC-->>U2: Proposal notification
    U2->>RPC: respond_to_meeting_proposal(proposal_id, 'approve')
    RPC->>RPC: Set agreed_location_proposal_id + status = meeting_confirmed
    opt Optional Explicit Consent
        U1->>RPC: start_temporary_location_share(ttl=15m, consent=true)
        RPC-->>U2: Live share active (expires in 15m; revocable anytime)
        U1->>RPC: revoke_temporary_location_share()
        RPC->>RPC: Set revoked_at=now(), current_point=NULL
    end
```

---

## 10. Workflow I: Dual-Confirmation Exchange Completion

```mermaid
sequenceDiagram
    actor Cash as Cash Provider
    actor UPI as UPI Provider
    participant RPC as PostgreSQL RPC

    Note over Cash,UPI: Parties meet offline & independently complete cash/UPI swap
    Cash->>RPC: confirm_exchange_completion(allocation_id, key1)
    RPC->>RPC: Record cash_provider_confirmed_at, status='in_progress'
    Note over RPC: Capacity stays in reserved_amount_paise until dual confirmation
    UPI->>RPC: confirm_exchange_completion(allocation_id, key2)
    RPC->>RPC: Lock allocation + both intents (ORDER BY id ASC)
    RPC->>RPC: reserved -= amount; completed += amount
    RPC->>RPC: Set status='completed', append reputation_events
    RPC-->>Cash: Exchange completed
    RPC-->>UPI: Exchange completed
```

---

## 11. Workflow J: Cancellation & Dispute Resolution

```mermaid
sequenceDiagram
    actor U1 as Participant 1
    actor Mod as Moderator
    participant RPC as PostgreSQL RPC / Edge Function

    alt Pre-Completion Cancel
        U1->>RPC: cancel_allocation(allocation_id, reason)
        RPC->>RPC: Lock intents -> reserved_amount_paise -= allocated_amount_paise
        RPC-->>U1: Capacity released back to remaining_amount_paise
    else One-Sided Confirmation / Conflict Dispute
        U1->>RPC: open_dispute(allocation_id, reason_code, description)
        RPC->>RPC: Set allocation status='disputed' (reservation frozen)
        Mod->>RPC: admin_moderate_action(dispute_id, decision, audit_notes)
        RPC->>RPC: Update to resolved_completed OR resolved_cancelled + audit_logs
    end
```
