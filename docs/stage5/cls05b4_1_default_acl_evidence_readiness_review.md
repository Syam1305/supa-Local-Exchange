# LocalExchange — CLS-05B.4.1: Default ACL Evidence Readiness Review

- **Review ID:** `CLS-05B.4.1`
- **Review Date (Local / UTC):** `2026-12-27T21:35:00+05:30` / `2026-12-27T16:05:00Z`
- **Repository:** `C:\Projects\LocalExchange` (`main` @ `98e7b43a7a789e769518ad2cc9f96d971b970c2c`)
- **Primary Blocker Under Review:** `$Post44DefaultAclEvidenceVerified = $false` ([cls05b2_isolated_restore_drill_plan.md#L2573](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2573)) -> `DEFAULT_ACL_ACCEPTANCE_BLOCKED` ([L2575](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L2575))
- **Final Verdict:** **`EVIDENCE REQUIREMENTS DEFINED — READY FOR EVIDENCE COLLECTION PLANNING`**

> **Read-Only Scope & Authorization Boundary:** This review is strictly read-only. Zero backups in `C:\LocalExchangeBackups` were accessed or decrypted, zero Docker or PostgreSQL commands were executed, zero Supabase Cloud queries were run, zero source files (including `$Post44DefaultAclEvidenceVerified`) were modified, and no Git mutations occurred. Defining these evidence requirements does **not** clear the Default ACL gate, claim runtime verification, or authorize running the `CLS-05B.2` restore drill.

---

## 1. Executive Summary of the Blocker

In [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) (`## 0` `L18–L21`, `## 4` `L124–L128`, `## 5` `L149–L154`, `9.8` `L1965–L2036`, `L2573–L2576`, `## 8` `L2661–L2662`), the post-`#44` Default ACL acceptance gate intentionally fails closed (`$Post44DefaultAclEvidenceVerified = $false`) because the plan's `48`-privilege `pg_default_acl` acceptance matrix (`9.8`) and `6`-statement pre-restore reset (`02_acl_reset.sql` `L1661–L1668`) are currently anchored only on:

1. **Older `#30` (`pre_cls04`) Cloud DDL** (`schema.sql` `L11848–L11871`, captured prior to migrations `#31–#44`), which explicitly **omits `REVOKE ALL ON FUNCTIONS FROM PUBLIC;`**, and
2. **Static source-code inspection** confirming zero `ALTER DEFAULT PRIVILEGES` DDL statements exist across all `44` repository SQL migrations (`#01–#44`).

What is missing cannot be fabricated or inferred offline: **(a)** decoded post-`#44` `DEFAULT ACL` statements from the encrypted backup archive, **(b)** authoritative post-`#44` live Cloud `pg_catalog.pg_default_acl` state, and **(c)** isolated PostgreSQL `17.12.0.002` lifecycle captures across `initdb`, `TEMPLATE template0`, `02_acl_reset.sql`, and `-Fc` `pg_restore`.

---

## 2. Technical Answers to Review Questions (`1`–`7`)

### Q1. Which PostgreSQL `pg_default_acl` records must be verified?

Both catalog row states and capture stages must be covered without dropping empty ACL arrays:

1. **Required Catalog Query Semantics (`02a_capture_defacl.sql` `L1671–L1698`):**
   - Must join `pg_catalog.pg_default_acl d` with `pg_catalog.pg_roles cr ON cr.oid = d.defaclrole` and `LEFT JOIN LATERAL pg_catalog.aclexplode(d.defaclacl) AS acl ON true` so rows with `NULL` (`NULL_DEFAULT`) or empty `{}` (`EMPTY_ACL`, `pg_catalog.cardinality(d.defaclacl) = 0`) remain explicitly visible alongside `NON_EMPTY` entries.
   - **Important Capture-Scope Limitation Identified:** Both `02a_capture_defacl.sql` (`L1692`, `L1696`) and Section `9.8` (`L1970`, `L1978`, `L1989`, `L2025`) use `JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace WHERE n.nspname = 'public'`. By contrast, `04_row_sig.sql` (`L2427–L2429`) hashes `n.nspname IN ('public','private')`. Because `INNER JOIN pg_namespace` omits schema-global defaults (`defaclnamespace = 0`, created by `ALTER DEFAULT PRIVILEGES FOR ROLE ...` without `IN SCHEMA`) and `WHERE n.nspname = 'public'` omits `private` (created/locked in `#32`, `#37`, `#40`), authoritative pre-acceptance evidence must inspect **all** `pg_catalog.pg_default_acl` rows via `LEFT JOIN pg_namespace` (distinguishing `public`, `private`, `defaclnamespace = 0` global defaults, and managed schemas).
2. **Required Capture Sources / Stages (`6` record sets):**
   - **Cloud Post-`#44` Catalog Snapshot (`odfnltinkpjwsafvjbon`):** Read-only `pg_catalog.pg_default_acl` capture from live Cloud post-`#44`.
   - **Decoded Post-`#44` Archive `DEFAULT ACL` Statements (`localexchange_cloud_post_cls04_20261227.dump.enc`):** Every `DEFAULT ACL` entry in `pg_restore --list` plus its decoded DDL SQL (`ALTER DEFAULT PRIVILEGES ...`).
   - **Isolated PG `17.12` Stage 1 (`defacl_postgres_initdb.log`):** `postgres` database immediately after container boot (`L1707`).
   - **Isolated PG `17.12` Stage 2 (`defacl_template0_pre_reset.log`):** Clean `lex_cls05b2_restore_db` (`TEMPLATE template0`) after `roles_filtered.sql` and before `02_acl_reset.sql` (`L1708`).
   - **Isolated PG `17.12` Stage 3 (`defacl_post_reset.log`):** `lex_cls05b2_restore_db` immediately after `02_acl_reset.sql` (`6` `REVOKE ALL` statements) and before `pg_restore` (`L1711`).
   - **Isolated PG `17.12` Stage 4 (`defacl_post_restore.log` + twin `lex_cls05b2_test_db`):** Immediately after `pg_restore --exit-on-error` completes (`L1738`), evaluated against `03_assert_invariants.sql` Section `9.8`.

---

### Q2. Which owners, schemas, object types, and privileges must be covered?

| Dimension | Required Coverage & Exact Rules (`9.8` `L1965–L2036` + Extended Check) |
|---|---|
| **Owners (`defaclrole`)** | Allowlist strictly **`postgres`** and **`supabase_admin`** (`L1974–L1982`). Reject **any** row owned by `rdsadmin`, `supabase_realtime_admin`, `authenticator`, `anon`, `authenticated`, `service_role`, `supabase_auth_admin`, `supabase_storage_admin`, or any custom role. |
| **Schemas (`defaclnamespace`)** | **Primary (`02_acl_reset.sql` & `9.8`):** `public`. **Recommended corroboration before clearing gate:** `private` (must grant `0` privileges to `PUBLIC`/`anon`/`authenticated`) and `defaclnamespace = 0` (database-wide defaults without `IN SCHEMA`: expect `0` unexpected non-owner grants). |
| **Object Types (`defaclobjtype`)** | **`'r'`** (`TABLES`), **`'S'`** (`SEQUENCES`), and **`'f'`** (`FUNCTIONS`) explicitly checked in `02_acl_reset.sql` and `9.8`. Notice `9.8`'s `FULL OUTER JOIN` (`L2000–L2036`) and `supabase_admin` filter (`L1983–L1999`) do not whitelist-ignore **`'T'`** (`TYPES`) or **`'n'`** (`SCHEMAS`)—any unexpected `'T'` or `'n'` grant in `public` automatically fails `9.8`. |
| **Prohibited Grantees** | **`PUBLIC` (`acl.grantee = 0`)** must be `0` across every object type in `public` (`L1966–L1973`) and `private`. Any `WITH GRANT OPTION` (`acl.is_grantable = true`) must be `0` (`L1995`, `L2033`). |
| **Provisional `postgres` Matrix (`48` rows in `9.8` `L2001–L2012`)** | - `('postgres', 'r')`: `SELECT`, `INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`, `MAINTAIN` (PG `17`), `REFERENCES`, `TRIGGER` (`8` privs × `4` grantees `postgres, anon, authenticated, service_role` = **`32` rows**, `is_grantable = false`).<br>- `('postgres', 'S')`: `SELECT`, `UPDATE`, `USAGE` (`3` privs × `4` grantees = **`12` rows**, `is_grantable = false`).<br>- `('postgres', 'f')`: `EXECUTE` (`1` priv × `4` grantees = **`4` rows**, `is_grantable = false`). |
| **`supabase_admin` Rule (`L1983–L1999`)** | **`0` rows** permitted for `'r'`, `'S'`, `'T'`, or `'n'`. For `'f'` (`FUNCTIONS`), permit **at most** empty `{}` (`acl_cardinality = 0` / absent) OR owner-only `('supabase_admin', 'f', 'supabase_admin', 'EXECUTE', false)` (resulting from PostgreSQL `17.12` `acldefault(OBJECT_FUNCTION)` after `02_acl_reset.sql` revokes `PUBLIC`). |
| **Critical Caveat (`#30` `PUBLIC` on `FUNCTIONS`)** | `#30` Cloud `schema.sql` omitted `REVOKE ALL ON FUNCTIONS FROM PUBLIC;` (`L19`, `L150`). Independent review must compare live Cloud post-`#44` `('postgres', 'f')` + decoded post-`#44` `.dump.enc` `DEFAULT ACL` SQL against `9.8`: if Cloud itself still retains `{=X/postgres}` (`PUBLIC` `OID 0`) on `FUNCTIONS`, `02_acl_reset.sql` deliberately strips `PUBLIC` prior to `pg_restore`, creating an intentional security tightening relative to `#30` `schema.sql` that must be verified cleanly without failing `9.8` unexpectedly (e.g., if `pg_dump -Fc` omits `REVOKE ALL ON FUNCTIONS FROM PUBLIC` and only adds `GRANT ALL ...`). |

---

### Q3. What evidence proves that the captured backup represents the post-`#44` state?

- **Repository Deployment Proof Already Present:** [stage4_cls04_phase5_production_deployment_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase5_production_deployment_report.md) proves migrations `#31–#44` (`20261220150000`–`20261226180000`, incl. `#41` `20261226132352`) pushed to `odfnltinkpjwsafvjbon` on `2026-12-26T14:34Z` (`exit 0`), and `q1–q11` passed.
- **Capture Script Constraints Inspected ([cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1#L798-L920)):** `baseline.sql` (`L799–L809`) verified `db = postgres`, `server_version = 17.x`, `migrations_total = 44`, `migrations_max = 20261226180000`, `public_tables = 29`, `cron_jobs`, and `realtime_publications = ["public.conversations"]`, then ran `pg_dump -Fc` and recorded SHA-256 checksums (`backup_manifest.json` + `SHA256SUMS.txt`). Operator `-DecryptOnly` + `pg_restore --list` later confirmed `1,907` TOC lines (`1,892` entries, `exit 0`).
- **Why That Alone Does NOT Prove Backup-Internal Post-`#44` / Default ACL Fidelity:** `baseline.sql` queried live Cloud *separately* from `pg_dump -Fc`, did **not** query `pg_catalog.pg_default_acl` or `20261226132352` specifically, and the transient `1,907`-line `pg_restore --list` output was not preserved. Therefore, proving the encrypted backup represents post-`#44` state requires:
  1. **Artifact Integrity Gate (`T15` / `Assert-BackupHashesIntact`):** Unmodified `4/4` SHA-256 parity on `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227` (`dump.enc = DA7A3507...`, `roles.sql.enc = B0D46359...`, `backup_manifest.json = 3DFB0A10...`, `SHA256SUMS.txt = 8FA6B0A1...`).
  2. **Preserved Non-Secret TOC Extract (`pg_restore --list`):** Saved non-PII TOC inventory from the decrypted `.dump` verifying **`DEFAULT ACL`** entries, the `3` new post-`#30` tables added in `#37–#39` (`account_deletion_requests`, `account_deletion_reauth_challenges`, `account_deletion_worker_leases`), `private` schema & `11` `private.*` functions (`#32`, `#37–#40`), `public.conversations` publication (`#32`), and `supabase_migrations.schema_migrations`.
  3. **Decoded `DEFAULT ACL` DDL Statements:** Exact DDL extracted from those `DEFAULT ACL` TOC entries (`pg_restore --list` filtered to `DEFAULT ACL` -> `pg_restore -L ... -f -`) confirming zero unauthorized creators/grantees/options.
  4. **In-Archive Database Replay Proof (`03_assert_invariants.sql`):** After authorized isolated `pg_restore`, restored database catalog confirms `44/44` `schema_migrations` (`min=202611270001`, `max=20261226180000`, `20261226132352` present), `29/29` public tables + RLS, `97/97` `SECURITY DEFINER` (`86` `public`, `11` `private`), `14/14` Edge/Lifecycle RPCs, and `5/5` CLS-02 UTC RPCs (`#44`).

---

### Q4. What evidence is required from an isolated PostgreSQL `17.12` lifecycle?

Inside an isolated `--internal` `public.ecr.aws/supabase/postgres:17.12.0.002` container (`lex_cls05b2_drill_pg17`), the following **non-secret** lifecycle outputs are required (`cls05b2_isolated_restore_drill_plan.md#L1701-L1739`):

1. **`defacl_postgres_initdb.log`:** Captures `pg_default_acl` in the image's pre-initialized `postgres` DB, establishing the exact `initdb` pollution baseline (previously observed on `schema.sql` `initdb` in [stage4_cls04_phase4b_deployment_rehearsal.md#L73-L78](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_deployment_rehearsal.md#L73-L78)).
2. **`defacl_template0_pre_reset.log`:** Captures `pg_default_acl` in fresh `lex_cls05b2_restore_db` (`TEMPLATE template0` + `roles_filtered.sql`) *before* `02_acl_reset.sql`, proving empirically whether `template0` is clean or carries container `initdb` defaults.
3. **`defacl_post_reset.log`:** Captures `pg_default_acl` immediately *after* the `6` `ALTER DEFAULT PRIVILEGES ... REVOKE ALL` statements in `02_acl_reset.sql`, proving:
   - `EMPTY_ACL` (`{}`) vs `NULL_DEFAULT` vs `<NO_ROW>` states are accurately reported (not silently dropped).
   - Zero `PUBLIC (OID 0)`, `anon`, `authenticated`, or `service_role` entries remain on `TABLES`, `FUNCTIONS`, or `SEQUENCES` for either `postgres` or `supabase_admin`.
   - `supabase_admin` retains at most `{}` or `{supabase_admin=X/supabase_admin}` on `'f'`.
4. **`defacl_post_restore.log` (and twin `lex_cls05b2_test_db` parity):** Captures `pg_default_acl` immediately *after* `pg_restore --exit-on-error` (which replays the archive's `DEFAULT ACL` statements on top of post-reset state), accompanied by passing `03_assert_invariants.sql`:
   - **Section `9.8` (`L1965–L2036`):** Exact catalog parity against the reconciled post-`#44` Cloud matrix (`0` `PUBLIC OID 0`, `('postgres','supabase_admin')` creators only, `supabase_admin` `'f'` self-only, `FULL OUTER JOIN` diff = `0`).
   - **Sections `9.5` & `9.9` (`L1890–L1937`, `L2038–L2218`):** Object-level proof that restored tables (`public.messages`, `public.user_reports`, `public.user_blocks`, `public.account_deletion_*`, all `29/29` tables), columns, sequences, and `97` `SECURITY DEFINER` + non-extension functions did **not** inherit stray default `anon`/`authenticated`/`PUBLIC (OID 0)`/`MAINTAIN` grants.

---

### Q5. Can any requirements be satisfied using existing reports or captured metadata?

**Only background/static prerequisites can be satisfied today; zero post-`#44` Default ACL or PG `17.12` lifecycle acceptance criteria are satisfied yet.**

#### Existing Evidence Inspected & Its Exact Limitations

| Existing Artifact / Evidence | What It Establishes Today | Exact Limitations / Why Insufficient for Gate Acceptance |
|---|---|---|
| Migrations `supabase/migrations/*.sql` (`#01–#44`) + `Select-String` scan | Exhaustively proves **`0`** `ALTER DEFAULT PRIVILEGES`, `pg_default_acl`, or `acldefault` statements exist across all `44` SQL files (`#31–#44` created `private` schema in `#32`/`#37`/`#40` and `account_deletion_*` tables in `#37–#39` with explicit `REVOKE ALL` / `GRANT`). | Proves repo SQL migrations did not add `ALTER DEFAULT PRIVILEGES`, **not** what Cloud `pg_default_acl` or the encrypted `.dump.enc` actually holds (out-of-band Dashboard/platform defaults remain unverified). |
| [stage4_cls04_phase4b_deployment_rehearsal.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_deployment_rehearsal.md) & [checklist](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_release_authorization_checklist.md#L108-L117) | Explains why raw `postgres:17.12.0.002` `initdb` pollutes CLI `schema.sql` restores and prescribes the `6`-statement `REVOKE ALL` reset. | Rehearsal replayed CLI `schema.sql` onto `#30`, did not archive `pg_catalog.pg_default_acl` query logs for the post-`#44` `-Fc` archive, and relied on `#30` `schema.sql` (`L11848–L11871`). |
| [stage4_cls04_phase5_production_deployment_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase5_production_deployment_report.md) & [validation SQL](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_post_deployment_validation.sql) | Proves `#31–#44` deployed cleanly to `odfnltinkpjwsafvjbon` (`44/44`, `29/29` RLS, `97` SecDef, `public.messages` & `public.user_reports` object ACLs). | Does **not** query `pg_catalog.pg_default_acl` anywhere in Queries `#1–#11`. |
| `#30` (`pre_cls04`) Cloud `schema.sql` reference (cited in [cls05b3_5](file:///C:/Projects/LocalExchange/docs/stage5/cls05b3_5_independent_review_corrections_report.md#L54-L58) & [plan L19](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md#L19)) | Establishes the provisional `12`-statement / `48`-privilege `postgres` reference baseline and reveals omission of `REVOKE ALL ON FUNCTIONS FROM PUBLIC;`. | Pre-dates `#31–#44` (`2026-12-26T09:13Z`), reflects CLI `--schema-only` output rather than post-`#44` `-Fc`, and omits `PUBLIC` revoke on `FUNCTIONS`. |
| [cls05b2_independent_backup_verification.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_independent_backup_verification.md), [cls05b2_restore_readiness_report.json](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_restore_readiness_report.json), [cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) | Confirms `44` migrations, `29` tables, `20261226180000`, `LEXENCv1` framing, and `pg_restore --list` count (`1,907` lines / `1,892` TOC entries). | Neither `backup_manifest.json` nor readiness reports preserved `pg_default_acl` rows or `DEFAULT ACL` TOC statements; `T15` backup hashes were not executed in `CLS-05B.3.8`/`CLS-05B.3.9`/`CLS-05B.4.1` per restrictions. |
| [cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) & `T03`/`T17` | Confirms fail-closed SQL (`02_acl_reset.sql`, `02a_capture_defacl.sql`, `9.8`, `$Post44DefaultAclEvidenceVerified = $false`) is syntactically valid and preserves `EMPTY_ACL` in SQL syntax. | Static & mocked checks only; zero real PostgreSQL `17.12` execution occurred. |

---

### Q6. Which requirements remain impossible to verify without an authorized runtime operation?

Every item below is currently **`NOT PERFORMED`** and **impossible** to prove strictly offline/read-only without accessing `C:\LocalExchangeBackups`, decrypting backups, querying Cloud read-only, or running Docker/PostgreSQL:

1. **`NOT PERFORMED` — `T15` Real-Backup Hash Verification:** Executing `Assert-BackupHashesIntact` directly against `C:\LocalExchangeBackups\localexchange_cloud_post_cls04_20261227` and `localexchange_cloud_pre_cls04_20261226_091350`.
2. **`NOT PERFORMED` — Post-`#44` Encrypted Backup `DEFAULT ACL` Inspection:** Operator `-DecryptOnly` extraction in ACL-locked `$drillTmp` + `pg_restore --list` filtering for `DEFAULT ACL` (and `#31–#44` object TOC entries) + decoded `ALTER DEFAULT PRIVILEGES` SQL output (`pg_restore -L ... -f -`).
3. **`NOT PERFORMED` — Live Cloud (`odfnltinkpjwsafvjbon`) `pg_default_acl` Snapshot:** Read-only Cloud query returning all `pg_catalog.pg_default_acl` rows (`public`, `private`, and `defaclnamespace = 0`) for ground-truth parity against the backup and `9.8`.
4. **`NOT PERFORMED` — Isolated PostgreSQL `17.12.0.002` 4-Stage Lifecycle Captures:** Executing `02a_capture_defacl.sql` inside `lex_cls05b2_drill_pg17` to produce `defacl_postgres_initdb.log`, `defacl_template0_pre_reset.log`, `defacl_post_reset.log`, and `defacl_post_restore.log` (plus `$TestDb` parity).
5. **`NOT PERFORMED` — Live `-Fc` `pg_restore` & Fail-Closed `03_assert_invariants.sql` Execution:** Executing `02_acl_reset.sql` -> `pg_restore --no-tablespaces --exit-on-error` -> Sections `9.5`, `9.8`, `9.9` against real PG `17.12.0.002` catalogs.

---

### Q7. Exact Evidence & Proposed Acceptance Criteria for Independent Reviewer Sign-Off

Wait-free sign-off requires splitting execution cleanly into **(Step A) Authorized Evidence Collection Run** (with `$Post44DefaultAclEvidenceVerified` still kept **`$false`** so `DEFAULT_ACL_ACCEPTANCE_BLOCKED` still fires after preserving the diagnostic logs in `$defAclDiagDir`) and **(Step B) Independent Gate Evaluation** against the criteria below.

#### Missing Evidence Checklist (Required Before Flipping `$Post44DefaultAclEvidenceVerified`)

- **EVID-01 (Backup Integrity):** Live passing `T15` / `Assert-BackupHashesIntact` output (`0` failures across all `4 + 4` backup files).
- **EVID-02 (Post-`#44` Archive Proof & `DEFAULT ACL` SQL):** Preserved non-secret `pg_restore --list` extract listing all `DEFAULT ACL` TOC entries + key `#31–#44` objects (`account_deletion_*`, `private.*` functions, `public.conversations` publication), **plus** the exact decoded `ALTER DEFAULT PRIVILEGES` DDL statements emitted by those `DEFAULT ACL` TOC items (plaintext `.dump` scrubbed immediately after extraction).
- **EVID-03 (Live Post-`#44` Cloud `pg_default_acl` Ground Truth):** Non-secret read-only query output from `odfnltinkpjwsafvjbon` covering `public`, `private`, and `defaclnamespace = 0` rows in `pg_catalog.pg_default_acl` (including `{}` / `NULL` `acl_state`).
- **EVID-04 (Isolated PG `17.12` Lifecycle Logs):** All `4` non-secret ACL-locked logs preserved in `%TEMP%\lex_cls05b2_defacl_evidence_<stamp>\` (`defacl_postgres_initdb.log`, `defacl_template0_pre_reset.log`, `defacl_post_reset.log`, `defacl_post_restore.log`), plus non-secret `pg_default_acl` capture for `private` and `defaclnamespace = 0` and twin `$TestDb` verification.
- **EVID-05 (Live Invariant Proof):** Recorded `psql -v ON_ERROR_STOP=1` pass for `03_assert_invariants.sql` Sections `9.5`, `9.8`, and `9.9` (`exit 0`, zero exceptions).

#### Proposed Reviewer Acceptance Checklist

| Check ID | Gate Area | Concrete Pass Criterion | Mandatory Status |
|---|---|---|---|
| **AC-01** | Post-`#44` Archive Authenticity | `4/4` + `4/4` SHA-256 unchanged; TOC confirms `#31–#44` tables/functions/`public.conversations`; restored DB reports `44/44` `schema_migrations` (`202611270001`–`20261226180000`, incl. `20261226132352`). | Required |
| **AC-02** | Archive vs Cloud Default ACL Parity | Every decoded `DEFAULT ACL` statement in `EVID-02` reconciles 1:1 with live Cloud `EVID-03` (`public`, `private`, `defaclnamespace = 0`). Any `PUBLIC` (`OID 0`) difference on `('postgres', 'f')` between Cloud and `#30` `schema.sql` is explicitly verified and documented (`02_acl_reset.sql` strips `PUBLIC`). | Required |
| **AC-03** | Isolated `initdb` vs `template0` Baseline | `defacl_postgres_initdb.log` and `defacl_template0_pre_reset.log` empirically establish container baseline without dropping `{}`/`NULL` rows. | Required |
| **AC-04** | Post-Reset Clean Slate (`02_acl_reset.sql`) | `defacl_post_reset.log` proves **0** `PUBLIC (OID 0)`, `anon`, `authenticated`, and `service_role` entries remain across `r`, `S`, `f` for `postgres` and `supabase_admin`; `supabase_admin` `'f'` holds `{}` or `{supabase_admin=X/supabase_admin}` only. | Required |
| **AC-05** | Post-Restore `pg_default_acl` Parity | `defacl_post_restore.log` (and `$TestDb`) shows **0** `PUBLIC (OID 0)` entries, **only** `('postgres', 'supabase_admin')` creators in `public`, `supabase_admin` `'f'` self-only/`{}`, `0` `'T'`/`'n'`/`is_grantable = true` entries, `0` stray `private` or global `0` client/PUBLIC defaults, and exact `9.8` `FULL OUTER JOIN` diff = `0` (after updating `9.8` first if `EVID-02/03` reveals an authorized `#44` delta vs `#30`). | Required |
| **AC-06** | Effective Object ACL Corroboration | Section `9.5` and `9.9` pass live on PG `17.12.0.002`: `0` `PUBLIC`/`anon` grants on `29/29` tables & columns & sequences; `public.messages` revoked from clients; `public.user_reports` `authenticated` `SELECT`-only; `0` client `MAINTAIN` privs; `97/97` `SECURITY DEFINER` non-`NULL` `proacl` & `0` `PUBLIC`/`anon`/`private` client access. | Required |
| **AC-07** | Two-Step Flip Rule for `$Post44DefaultAclEvidenceVerified` | Reviewer verifies `AC-01`–`AC-06` and offline artifacts **before** approving a controlled edit flipping `$Post44DefaultAclEvidenceVerified = $true` (and re-running static/re-review checks prior to drill sign-off). | Required |

---

## 3. Read-Only Git Status

Executed read-only `git -C C:\Projects\LocalExchange status --short --untracked-files=all` prior to writing this deliverable:

```text
 M docs/stage5/cls05b2_isolated_restore_drill_plan.md
 M docs/stage5/cls05b2_static_validation_tests.ps1
?? docs/stage5/cls05b3_7_independent_final_static_audit.md
?? docs/stage5/cls05b3_8_targeted_defect_remediation_report.md
?? docs/stage5/cls05b3_9_independent_remediation_review.md
```

*(Following creation of this report, `?? docs/stage5/cls05b4_1_default_acl_evidence_readiness_review.md` is added as an untracked file in `docs/stage5/`.)*

---

## 4. SHA-256 Hashes of All Inspected Files

### 4.1 Stage 5, Stage 4, and Configuration Files Inspected

| Relative File Path | Bytes | SHA-256 Hash |
|---|---:|---|
| [docs/stage5/cls05b2_isolated_restore_drill_plan.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_isolated_restore_drill_plan.md) | `196,097` | `F91D7F0EAC0897CD67137793E387ED2AD3FFD0AAF853E8EB24DE9897AF7A70D6` |
| [docs/stage5/cls05b2_independent_backup_verification.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_independent_backup_verification.md) | `12,417` | `D2170006CF0B91BB19FF2263B2D1788128B3A5B397518C1DD5B1D17796325B7C` |
| [docs/stage5/cls05b2_restore_readiness_report.json](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_restore_readiness_report.json) | `9,734` | `48A74E1C6B77BB47B3DA8CE7B21161C1AAA31DF9D31ACAC5CCEDB8E9054C502E` |
| [docs/stage5/cls05b_backup_disaster_recovery_assessment.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b_backup_disaster_recovery_assessment.md) | `20,814` | `262D86881F47B84A38E9BC25F3A42D48441C2F44A1EBE00278E53FA0C8FBB3B8` |
| [docs/stage5/cls05b1_backup_script_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_backup_script_review.md) | `8,625` | `F4CFAB2867540A92151B129EB3E573E7BA6DA70D15BC0F48A386700DD8E316EF` |
| [docs/stage5/cls05b1_capture_post44_backup.ps1](file:///C:/Projects/LocalExchange/docs/stage5/cls05b1_capture_post44_backup.ps1) | `43,828` | `9D60036B1260FD9D376A9457861BBFC496E2F9EFAF581C849EAEECF225536FE` |
| [docs/stage5/cls05b2_defect_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b2_defect_remediation_report.md) | `43,116` | `94643230FD7A65274A0C9AED70C620BB7A03058BA2E2C498495E1F2ED50D1E86` |
| [docs/stage5/cls05b3_restore_drill_plan_review.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b3_restore_drill_plan_review.md) | `46,808` | `E21B4AA247DE636ABF33547625B1BC5E6B89E2733A88124D631A0E47D9C38BFA` |
| [docs/stage5/cls05b3_4_critical_safety_correction_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b3_4_critical_safety_correction_report.md) | `20,671` | `9A244627CD604101BD4C0E7A31CE464DE8DF4631C0DD6B976E9582C0C0A09094` |
| [docs/stage5/cls05b3_5_independent_review_corrections_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b3_5_independent_review_corrections_report.md) | `27,057` | `E271227AD560FF01E68607102E68FF5D999395B16921AE1B5F85AC5DEBBCB217` |
| [docs/stage5/cls05b3_6_final_safety_corrections_report.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05b3_6_final_safety_corrections_report.md) | `21,120` | `F3B5CB3455DD11A0B6CC3D782567C329A13B5EDBFC088A80B49642E6644DB68E` |
| [docs/stage5/cls05a_production_baseline_audit.md](file:///C:/Projects/LocalExchange/docs/stage5/cls05a_production_baseline_audit.md) | `32,035` | `B144FA2367ED6B40F81D94062FC59ACA5CC3FDCCEB86E9B55EDA0F6F8002497D` |
| [docs/stage4/stage4_cls04_phase4b_deployment_rehearsal.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_deployment_rehearsal.md) | `10,703` | `399B64FBF11A3949A5F9D11795AE8CF1B86819137D24D3C385189B376DD5CA0B` |
| [docs/stage4/stage4_cls04_phase4b_release_authorization_checklist.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_release_authorization_checklist.md) | `17,389` | `1BB21A984D16E2B5ABCAA1CF87E046F12CA652F104FDED742044F9AA6C170103` |
| [docs/stage4/stage4_cls04_phase4c_remediation_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4c_remediation_report.md) | `9,405` | `4637294AE3E6B2EC18565AF2A946EE9346CB855A2A59BFB2F8CA63827A6745E0` |
| [docs/stage4/stage4_cls04_phase4d_final_preflight_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4d_final_preflight_report.md) | `13,526` | `57A0EB81A79498AF5F437B9E7E712C88FDCFE12DA4B65095AA7CC42E76CEEB88` |
| [docs/stage4/stage4_cls04_phase5_production_deployment_report.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase5_production_deployment_report.md) | `7,824` | `7931642CFEAF95657A8B5F4A160E2B4CCBE18407917B494F8CF6C3C293AA2859` |
| [docs/stage4/stage4_cls04_phase4b_post_deployment_validation.sql](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase4b_post_deployment_validation.sql) | `12,051` | `CD108B40AA71B224A42E33C985CE280B1A0C5E4249BE748A7E25CF19FA99A80D` |
| [docs/stage4/stage4_cls04_closure_and_stage4_readiness_audit.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_closure_and_stage4_readiness_audit.md) | `49,682` | `191E8A7E2781E477DFC71E60756EB086AB3C5F392D2A286C371F0588C9808DCD` |
| [docs/stage4/stage4_cls04_phase3b_recovery_runbook.md](file:///C:/Projects/LocalExchange/docs/stage4/stage4_cls04_phase3b_recovery_runbook.md) | `5,303` | `33C8F98AAF812F798131E2C095FEE651CD7E62FF298CE9251720EE3213351ECC` |
| [supabase/config.toml](file:///C:/Projects/LocalExchange/supabase/config.toml) | `1,182` | `67787DA42DF288192DBF9382B4C8B9CAB0501BA36988AA116A0770AC61BF99CD` |

### 4.2 Inspected SQL Migrations `#31–#44` (`0` `ALTER DEFAULT PRIVILEGES` Across All `44` Migrations)

| # | Migration File (`supabase/migrations/`) | Bytes | SHA-256 Hash |
|---:|---|---:|---|
| 31 | `20261220150000_day3_conversations_and_chat_rpcs.sql` | `52,982` | `A52AC841C1F5EE0AC4119D14E3CC7853CDA5352632E867D9C830229BA6B5F47F` |
| 32 | `20261221120000_day3_messages_security_remediation.sql` | `17,545` | `C7F1C8C47A10B655E018310C2C86122E6C5CC53881D0547463A5109BB503E657` |
| 33 | `20261222120000_day6_7_trust_block_report_foundation.sql` | `37,366` | `C067794B70736EB7FCD26C6E585D79024A3242E4EA477CF4FF266CB626467D45` |
| 34 | `20261222180000_day6_7_sec_db_01_trust_permission_hardening.sql` | `6,841` | `9B26BB6FD7E2D2023C91202CEC85FE1D3D16E77E9A1D8EC51F58589695C4373D` |
| 35 | `20261222200000_day6_7_sec_db_02_enumeration_remediation.sql` | `17,363` | `FDFA15644B614B05A9A844A67AF7E70CD49AF90EBDF33A2B1FBB464A1C9BED97` |
| 36 | `20261224120000_phase4_1_moderator_onboarding_hardening.sql` | `22,138` | `1D89691CDFF561DDA8FBA706AD2667247F1CBFA47A8126729529C301D171F81A` |
| 37 | `20261224140000_phase4_2_account_deletion_anonymization.sql` | `46,629` | `418E8DC5B3C390A73B713355CD9B9247F6C1325130357F197726C69A940A0791` |
| 38 | `20261224180000_phase4_2_security_remediation.sql` | `32,994` | `42E5BBC8DCF5127499FD75E37497404B1B4CC35668171D39DEF6436AF8978A14` |
| 39 | `20261225120000_phase4_2_def03_def04_remediation.sql` | `43,930` | `9885E22F7A96CB8BE330A483F3B7CCC200998958632712D9DC14EA6AC62E29CD` |
| 40 | `20261226120000_phase4_3_cls02_part2_admin_user_reports_triage.sql` | `62,929` | `5981C8BA4305F0FE1D90681659ABF17E0DCEAFA279C75F73C11C9505E3A7DEBA` |
| 41 | `20261226132352_phase4_4_provision_user_phone_verification_hardening.sql` | `8,413` | `9DFAD4EF35F23CA54F704260A2DE4BB221EDD5FEDC161717F957573FBC7ACAE4` |
| 42 | `20261226140000_phase4_3_migration40_security_remediation.sql` | `42,532` | `EBCC146F5A6BBEDC2443DD3487EBFA1DC495206546F49E98A90671CCCEF528B2` |
| 43 | `20261226160000_phase4_3_r02_messages_allocation_alignment.sql` | `15,388` | `90AB84F23CC8D3ECAB39052922BA8713E860FC3E0258FBE84713EB5F3B15B8AD` |
| 44 | `20261226180000_phase4_3_cls02_utc_serialization.sql` | `4,863` | `3B364B44037E9FD6EC06891F1B6452E5DD1D31B845AA503BC4EB1547840B73CD` |

---

## 5. Final Verdict

**`EVIDENCE REQUIREMENTS DEFINED — READY FOR EVIDENCE COLLECTION PLANNING`**
