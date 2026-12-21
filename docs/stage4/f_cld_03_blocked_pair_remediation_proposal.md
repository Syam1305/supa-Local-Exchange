# LocalExchange — F-CLD-03 Remediation Proposal (`public.is_blocked_pair`)

**Finding ID:** `F-CLD-03` (`LOW`)  
**Workspace:** `C:\Projects\LocalExchange`  
**Target Function:** `public.is_blocked_pair(p_user_a uuid, p_user_b uuid)`  
**Status:** Proposed only — NOT applied locally or on Cloud (`odfnltinkpjwsafvjbon`). Existing migration files are untouched.

---

## 1. Current State Verified on Cloud (`odfnltinkpjwsafvjbon`) & Locally

- **Origin Migration:** `supabase/migrations/202611270005_security_helpers_and_rls.sql` (lines 75, 146, 155)
- **Live Cloud Definition (`pg_get_functiondef`):**
  - `LANGUAGE sql`, `STABLE`, **`SECURITY DEFINER`**
  - Owner: `postgres`
  - Search path: `SET search_path TO 'pg_catalog', 'public', 'extensions'`
  - Privileges (`phase_cf.json`): `anon = false`, `public = false`, **`authenticated = true`** (`GRANT EXECUTE ON FUNCTION public.is_blocked_pair(UUID, UUID) TO authenticated`)
  - Logic:
    ```sql
    SELECT EXISTS (
        SELECT 1
        FROM public.user_blocks AS ub
        WHERE (ub.blocker_user_id = p_user_a AND ub.blocked_user_id = p_user_b)
           OR (ub.blocker_user_id = p_user_b AND ub.blocked_user_id = p_user_a)
    );
    ```

### Vulnerability & Root Cause
Because `is_blocked_pair` runs as `SECURITY DEFINER` (bypassing `user_blocks_select_blocker`, which restricts direct table reads to `blocker_user_id = current_platform_user_id()`) and has `GRANT EXECUTE ... TO authenticated` with **no caller check**, any signed-in `authenticated` user calling `POST /rest/v1/rpc/is_blocked_pair` can supply:
1. Arbitrary unrelated pairs `(uuid_x, uuid_y)` to probe whether third parties have blocked one another.
2. Unsolicited `(caller_uuid, victim_uuid)` pairs to probe whether `victim` blocked `caller` outside any legitimate active match/conversation.

---

## 2. Complete Dependency Inventory (Verified on Cloud & Local Codebase)

### RLS Policy References (`pg_policies` on Cloud)
1. **`messages_insert_active_non_blocked`** (`messages`, `FOR INSERT TO authenticated`):
   ```sql
   WITH CHECK (
       sender_user_id = current_platform_user_id()
       AND is_active_platform_user()
       AND is_conversation_participant(conversation_id)
       AND EXISTS (
           SELECT 1
           FROM conversations c
           JOIN match_allocations ma ON ma.id = c.allocation_id
           WHERE c.id = messages.conversation_id
             AND c.status = 'active'
             AND NOT is_blocked_pair(ma.cash_provider_user_id, ma.upi_provider_user_id)
       )
   )
   ```
   - Evaluated in caller (`authenticated`) role context because `messages` `INSERT` is a direct table policy.
   - Caller (`sender_user_id = current_platform_user_id()`) is always one of `(ma.cash_provider_user_id, ma.upi_provider_user_id)`.

### Function Callers (`pg_proc` on Cloud `odfnltinkpjwsafvjbon`)
All 6 non-self-recursive callers are `SECURITY DEFINER` RPCs owned by `postgres`:
1. `discover_compatible_intents(...)` -> `NOT public.is_blocked_pair(v_platform_user_id, li.owner_user_id)`
2. `create_match_request(...)` -> `public.is_blocked_pair(v_caller_user_id, v_tgt_intent.owner_user_id)`
3. `respond_to_match_request(...)` -> `public.is_blocked_pair(v_req_intent.owner_user_id, v_tgt_intent.owner_user_id)` (caller = `v_tgt_intent.owner_user_id`)
4. `propose_meeting_point(...)` -> `public.is_blocked_pair(v_caller_user_id, v_counterparty_id)`
5. `respond_to_meeting_proposal(...)` -> `public.is_blocked_pair(v_caller_user_id, v_counterparty_id)`
6. `confirm_exchange_completion(...)` -> `public.is_blocked_pair(v_caller_user_id, v_counterparty_id)`

- **Flutter Client References (`lib/**/*.dart`):** `0` direct RPC calls (`is_blocked_pair` is never called directly from Flutter).
- **Legitimate Arbitrary-Pair Queries:** **None.** Every valid matching/messaging/session operation checks a pair where `current_platform_user_id()` is a direct participant.

---

## 3. Recommended Forward-Only SQL Remediation Options

### Option A (Recommended Defense-in-Depth — Eliminates All Direct PostgREST Probing)
1. Create a private internal helper `public._is_blocked_pair(p_user_a UUID, p_user_b UUID)` with `REVOKE ALL FROM PUBLIC, anon, authenticated`.
2. Replace direct `messages_insert_active_non_blocked` dependency on `(p_user_a, p_user_b)` with a narrow conversation-scoped RLS helper `public.is_conversation_pair_unblocked(p_conversation_id UUID)` (checks `is_conversation_participant(p_conversation_id)` first before calling `_is_blocked_pair`).
3. Update `public.is_blocked_pair(p_user_a UUID, p_user_b UUID)` (keeping signature for backwards SQL compatibility, or revoking `authenticated` after updating the 6 RPCs to call `_is_blocked_pair`) so any direct `authenticated` call fails closed unless the caller is a member of `(p_user_a, p_user_b)` AND shares an active/pending match or conversation (blocking third-party `(A, B)` probes AND unsolicited `(me, victim)` probes).

### Option B (Smallest Single-Function Forward Migration — Zero Policy/RPC Rewrite)
Keep all 6 RPCs and `messages_insert_active_non_blocked` untouched; replace only `public.is_blocked_pair(p_user_a UUID, p_user_b UUID)`:

```sql
-- Proposed forward-only migration (e.g., YYYYMMDDHHMMSS_harden_is_blocked_pair.sql)
CREATE OR REPLACE FUNCTION public.is_blocked_pair(
    p_user_a UUID,
    p_user_b UUID
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions
AS $function$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_caller_user_id UUID;
BEGIN
    IF p_user_a IS NULL OR p_user_b IS NULL THEN
        RETURN false;
    END IF;

    -- Restrict end-user PostgREST calls strictly to pairs containing the caller.
    -- Internal SQL / postgres / service_role calls with auth.uid() IS NULL remain supported
    -- only outside anon/authenticated contexts.
    IF v_auth_uid IS NOT NULL THEN
        v_caller_user_id := public.current_platform_user_id();
        IF v_caller_user_id IS NULL THEN
            RAISE EXCEPTION 'UNAUTHORIZED: Provisioned platform identity required'
                USING ERRCODE = '42501';
        END IF;

        IF v_caller_user_id NOT IN (p_user_a, p_user_b)
           AND NOT public.is_moderator_or_admin() THEN
            RAISE EXCEPTION 'FORBIDDEN: Caller cannot query block status for unrelated users'
                USING ERRCODE = '42501';
        END IF;
    ELSIF current_user IN ('anon', 'authenticated') THEN
        RAISE EXCEPTION 'UNAUTHORIZED: Authentication required'
            USING ERRCODE = '42501';
    END IF;

    RETURN EXISTS (
        SELECT 1
        FROM public.user_blocks AS ub
        WHERE (ub.blocker_user_id = p_user_a AND ub.blocked_user_id = p_user_b)
           OR (ub.blocker_user_id = p_user_b AND ub.blocked_user_id = p_user_a)
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.is_blocked_pair(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_blocked_pair(UUID, UUID) TO authenticated, service_role;
```

### Trade-Off Comparison
- **Option B** blocks all third-party `(user_a, user_b)` block-graph probing with a 1-function migration and zero changes to `discover_compatible_intents`, `create_match_request`, `respond_to_match_request`, `propose_meeting_point`, `respond_to_meeting_proposal`, `confirm_exchange_completion`, or `messages` RLS. However, an authenticated user who knows another user's `platform_users.id` UUID could still pass `(caller_id, target_id)` to check if `target_id` blocked them (note: discovery returns `public_id`, not internal `platform_users.id`).
- **Option A** additionally stops `(caller_id, target_id)` unsolicited probing by moving `is_blocked_pair` to `_is_blocked_pair` (`authenticated` revoked) and scoping `messages` RLS to `is_conversation_pair_unblocked(conversation_id)`.

---

## 4. Verification Status

- **Static Dependency Verification:** Completed on live Cloud (`odfnltinkpjwsafvjbon`) and local `supabase/migrations/` + `lib/**/*.dart`.
- **Isolated Local Execution:** **NOT EXECUTED** in this session (Docker Desktop daemon not running, `DOCKER_EXIT=1`); once approved and Docker/PG 17 is running locally, verify with rolled-back SQL tests confirming:
  1. Calling `is_blocked_pair(user_b, user_c)` as User A raises `42501`.
  2. Discovery, match creation/response, venue proposals, completion confirmation, and `messages` `INSERT` still enforce bilateral blocking cleanly.
  3. Blocker cannot send/receive messages or discover blocked peer intents.
