# VanGuard — Implementation Audit (append-only)

Chronological, append-only log (Section 20.6). Never edit or delete earlier entries; add corrections as new entries.
Format per entry: Task ID | Phase | Objective | Previous state | Changes | Files | DB objects | Tests and results | Status | Decisions/approvals | Blockers | Next action | Commit.

---

## P1-T1 — Init & environment audit (2026-10-21)

- **Phase:** Master Prompt 1 (database foundation)
- **Objective:** Inspect the repository, Git and PostgreSQL without destructive operations; produce a gap report.
- **Previous state (observed):**
  - Repo folder `DBMS/` contained only `RDBMS_MASTER_PLAN.md` (958 lines, read in full including Section 20). No code, no `database/` folder.
  - Not a Git repository. Global Git identity is configured: `ShivSamarpanK <shivsamarpank@gmail.com>`. No remotes.
  - PostgreSQL client and server 18.6 at `C:\Program Files\PostgreSQL\18`. Windows service `postgresql-x64-18` is **Running** on localhost:5432.
  - No DB credentials are available to the agent. `psql -U postgres -w` returned `fe_sendauth: no password supplied`. No `%APPDATA%\postgresql\pgpass.conf` and no `PGPASSWORD`.
- **Gap report:** Everything is missing: all 13 tables, indexes, views, routines, permissions and docs. Existing DB objects are **NOT VERIFIED** (no connection yet). No claim of prior implementation is made.
- **Changes:** `git init -b main` (local only, no remote). Created `IMPLEMENTATION_AUDIT.md`, `PROJECT_STATUS.md`, `DATABASE_ROUTINE_CONTRACT.md`.
- **Decisions/approvals (owner, 21 Oct 2026, via question prompt):**
  1. ALERT_STATUS_HISTORY records **real transitions only**. Initial OPEN is not logged, so `old_status` is NOT NULL.
  2. `ALERT_STATUS_HISTORY.reason` is **optional** (NULL allowed).
  3. Duplicate-alert policy: **UNIQUE(assessment_id, alert_type)** on AML_ALERT.
  4. Views: create the **proposed basic set** (transaction-risk summary, alert overview, case overview, risk distribution).
- **Status:** PASS for repo/Git inspection. **BLOCKED** for database inspection (credentials).
- **Next action:** Owner provides credentials through pgpass. Then inspect existing databases.
- **Commit:** none yet.

## P1-T2/T3/T4 (authoring) — Schema, indexes, views, test scripts written (2026-10-21)

- **Objective:** Author `database/schema.sql` (13 tables + Section 7 indexes), `database/views.sql`, and verification scripts.
- **Previous state:** No `database/` folder.
- **Changes / files:**
  - `database/schema.sql`: 13 tables in dependency order (analyst before evidence). Named constraints. All FKs `ON DELETE RESTRICT`. Composite FK `aml_alert(assessment_id, transaction_id) → risk_assessment(assessment_id, transaction_id)` (target `uq_risk_assessment_id_transaction`). `uq_risk_signal_assessment_rule` (one signal per rule per assessment, Section 11). `uq_aml_alert_assessment_type`. ALERT_STATUS_HISTORY with `CHECK(old_status <> new_status)`. 14 secondary indexes. Plain CREATE in one transaction, with no IF NOT EXISTS, DROP or DML.
  - **Index decisions:** Section 7's `RISK_SIGNAL(assessment_id)` and `AML_ALERT(assessment_id)` were **not** created. Each is redundant with the leading column of a UNIQUE index (`uq_risk_signal_assessment_rule`, `uq_aml_alert_assessment_type`), and Section 7 says to avoid duplicates. Added `ix_alert_status_history_alert_time(alert_id, changed_at)` for the approved alert-history lookup.
  - **Identifier note:** unquoted names fold to lowercase (`customer`, ...). `"TRANSACTION"` stays upper-case and is always quoted.
  - `database/views.sql`: `vw_transaction_risk_summary`, `vw_alert_overview`, `vw_case_overview`, `vw_risk_distribution` (zero-filled 5 levels).
  - `database/test_queries.sql`: read-only catalog verification (V1–V10). Expected spec is transcribed from Section 5 and diffed against `pg_catalog`.
  - `database/test_integrity_disposable.sql`: negative and positive integrity tests. It is **guarded**: it aborts unless `current_database()` is `vanguard_test_*`. It inserts fictional fixtures only in that disposable DB.
  - `DATABASE_ROUTINE_CONTRACT.md`: all Section 9 routines marked PLANNED, plus the proposed `fn_get_alert_status_history(p_alert_id BIGINT)` pending approval and the undecided items.
- **DB objects:** none created yet.
- **Tests:** NOT RUN (blocked on credentials).
- **Status:** files authored. Execution and verification **BLOCKED**.
- **Next action:** Connect, inspect the existing DBs, create the `vanguard` DB if absent, apply the schema and views, run V1–V10 and the disposable integrity tests.
- **Commit:** none yet (work not verified).

## P1-T1b — Database inspection after credentials (2026-10-21)

- **Objective:** Inspect the PostgreSQL instance read-only now that credentials exist (owner created `%APPDATA%\postgresql\pgpass.conf`, outside the repo).
- **Observed:** Server `PostgreSQL 18.6 on x86_64-windows`. Databases: `VanGuard` (UTF8, owner postgres), `postgres`, `template0/1`. Only role: `postgres` (superuser).
- **Collision found:** `VanGuard` already contained an earlier 12-table schema (no routines, no views, no `alert_status_history`, extension plpgsql only). **All 12 tables had 0 rows and every identity sequence was unused (last_value NULL).**
- **Diff vs plan (ran `database/test_queries.sql` read-only):** V2 columns matched Section 5 exactly for all 12 tables. FKs, including the composite alert→assessment FK, matched. All Section 5 CHECKs were present under different names. Differences:
  - missing `alert_status_history`, `UNIQUE(assessment_id, alert_type)` and the views;
  - extra unplanned CHECKs `currency_code ~ '^[A-Z]{3}$'` on account and TRANSACTION;
  - extra unplanned CHECKs restricting `investigation_action.previous_status/new_status` to case statuses;
  - `idx_aml_alert_assessment_id` (would become redundant).
- **Status:** PASS (inspection). Collision reported to the owner.

## P1-T2-EXEC — Approved rebuild of VanGuard and schema install (2026-10-21)

- **Approval:** Owner chose **"Rebuild VanGuard"** (drop the empty legacy objects, then install `schema.sql` and `views.sql`).
- **Safety steps:**
  1. Schema-only backup: `pg_dump --schema-only -d VanGuard` → the agent's session scratchpad, `VanGuard_pre_rebuild_schema.sql` (856 lines). It is not in the repo.
  2. One transaction: a DO-block guard aborts unless the 12 tables total 0 rows. Then `DROP TABLE` on exactly the 12 legacy tables (no CASCADE). COMMIT. Afterwards `public` held 0 relations.
- **Install:** `psql -d VanGuard -v ON_ERROR_STOP=1 -f database/schema.sql` → OK. Then `-f database/views.sql` → OK.
- **DB objects created in `VanGuard`.public:**
  - 13 tables: customer, account, merchant, "TRANSACTION", risk_rule, risk_assessment, risk_signal, analyst, aml_alert, evidence, investigation_case, investigation_action, alert_status_history.
  - 13 identity sequences, 13 PKs, 10 UNIQUE, 19 FKs, 33 named CHECKs, 85 NOT NULL constraints, 14 secondary indexes (counts verified in pg_constraint).
  - 4 views: vw_transaction_risk_summary, vw_alert_overview, vw_case_overview, vw_risk_distribution.
- **Note:** the database name is mixed-case `VanGuard`. Connection strings must use exactly that name.
- **Status:** PASS.

## P1-T3/T4/T6 — Verification (2026-10-21)

- **Catalog verification on application DB `VanGuard`** (`psql -d VanGuard -v ON_ERROR_STOP=1 -f database/test_queries.sql`). Observed:
  - V1 table set diff: **0 rows**. Exactly the 13 approved tables, nothing unapproved.
  - V2 column diff (position, type/precision, NOT NULL, default, identity ALWAYS): **0 rows** for all 108 attributes (count verified in information_schema.columns).
  - V3 PK/UNIQUE diff: **0 rows**.
  - V4 FK diff (columns, target, ON DELETE RESTRICT): **0 rows** (19 FKs).
  - V5a CHECK name diff: **0 rows**. V5b: all 33 definitions reviewed manually against Section 5 and matching (`BETWEEN` is stored as `>= AND <=`).
  - V6 secondary index diff: **0 rows**. V6b redundant-index check: **0 rows**.
  - V7 view column-contract diff: **0 rows**.
  - V8: **all 13 tables have 0 rows**, so no application, demo or test data.
  - V9 empty-data views: three overview views return 0 rows. `vw_risk_distribution` returns 5 rows (NORMAL..CRITICAL), each with count 0.
  - V10: **0 routines, 0 user triggers** in public.
- **Disposable integrity tests** (`database/test_integrity_disposable.sql`, guarded to `vanguard_test_*`):
  - Run 1, in the disposable DB `vanguard_test_p1` (created, then dropped): 113 tests, **105 PASS / 8 FAIL**. All 8 failures were **test-expectation errors**: they expected SQLSTATE 23503, but PostgreSQL raises **23001 restrict_violation** for `ON DELETE RESTRICT`. Each delete was correctly blocked. Fixed the expectations to 23001 and renamed 3 tests to name the child rows that block the delete first.
  - Run 2, in a fresh `vanguard_test_p1` (created, then dropped): **113 tests, 113 PASS, 0 FAIL**. Coverage:
    - defaults and identity ALWAYS (428C9);
    - every CHECK (23514), NOT NULL (23502), UNIQUE (23505), FK orphan (23503) and RESTRICT delete (23001);
    - length and precision overflow;
    - invalid JSONB;
    - composite FK rejecting an alert whose assessment belongs to another transaction;
    - one assessment per transaction, and in-place reassessment keeping the id with version 2;
    - one signal per rule per assessment;
    - duplicate alert type per assessment rejected, while a second type is allowed (1:N kept);
    - 1:0..1 case per alert;
    - alert history recorded before any case exists, with no-op and NULL→OPEN rows rejected;
    - view grains and joins;
    - **ACCOUNT.balance unchanged** after inserting transactions.
  - After the runs: `pg_database` lists only `VanGuard, postgres, template0, template1`, so the test DB was discarded. Re-running V8 on `VanGuard` gives a total of 0 rows across the 13 tables.
- **Status:** PASS.
- **Balance invariance:** at the schema level, no triggers or routines exist that could mutate `account.balance` (V10). Routine-level invariance is a Prompt 2 test (NOT VERIFIED yet, since there are no routines).

## P1-T5 — Routine contract (2026-10-21)

- `DATABASE_ROUTINE_CONTRACT.md` lists every Section 9 routine as **PLANNED**, with typed arguments, planned outputs, dependencies and Section 10 routes.
- It also records the proposed `fn_get_alert_status_history(p_alert_id BIGINT)` (**awaiting approval, not created**), transaction type **UNDECIDED**, and the downgrade/no-silent-alert-change rule.
- **Status:** PASS (documentation).

## P1-SUMMARY — Master Prompt 1 phase summary (2026-10-21)

- **Done and verified:** 13-table schema, constraints, indexes and 4 views in `VanGuard`. Catalog diffs are all empty. 113/113 disposable integrity tests pass. The application DB is empty.
- **Not done (out of scope for Prompt 1):** routines, permissions/app role, Flask, frontend.
- **Open owner decisions:** see `PROJECT_STATUS.md`.
- **Commits:** see the following entry.

## P1-COMMITS — Local commits for Master Prompt 1 (2026-10-21)

Identity `ShivSamarpanK <shivsamarpank@gmail.com>` (user-configured). Subjects are 3–5 words with no AI attribution or trailers (bodies checked empty). **No remote is configured and nothing was pushed.**

| Hash | Subject | Files |
|---|---|---|
| 2a70d7f | Add VanGuard master specification | RDBMS_MASTER_PLAN.md |
| 37d439b | Create core database schema | database/schema.sql |
| 7d7ed84 | Add reporting database views | database/views.sql |
| beb91b7 | Add schema verification tests | database/test_queries.sql, database/test_integrity_disposable.sql |
| c8ed1f3 | Record foundation audit and status | IMPLEMENTATION_AUDIT.md, PROJECT_STATUS.md, DATABASE_ROUTINE_CONTRACT.md |

This entry itself is committed as "Log Prompt 1 commit hashes".

**Next action for any agent:** start Master Prompt 2 only after reading `PROJECT_STATUS.md` → "Pending owner decisions". Re-run `database/test_queries.sql` against `VanGuard` first, and treat Prompt 1 as unverified until it shows 0-row diffs again.

---

## P2-T0 — Prompt 2 start: re-verification and owner decisions (2026-10-21)

- **Phase:** Master Prompt 2 (PL/pgSQL business engine).
- **Re-verification of Prompt 1:** ran `psql -d VanGuard -v ON_ERROR_STOP=1 -f database/test_queries.sql`. V1–V7 diffs = 0 rows. V8: 13 tables with 0 rows. V10: 0 routines and 0 triggers. Working tree clean at `9567f37`. **PASS.**
- **Owner decisions (21 Oct 2026, via question prompts):**
  1. **Rule spec approved** (all rules use only COMPLETED transactions; look-back window `[T.time − W, T.time]`):
     - R1 CIRCULAR, W = 1440. T = A→B fires if completed B→C and C→A exist, C ∉ {A,B}, both ≠ T and both inside W. Order not required.
     - R2 RAPID, W = 60, threshold 5. Count of the sender's completed outgoing transactions in W, including T, must be ≥ 5.
     - R3 AMOUNT, threshold 3.0×, min history 5, no window. Baseline = AVG of the sender's completed outgoing amounts strictly before T. With < 5 prior transactions the rule is NOT EVALUATED (noted, 0 contribution).
     - R4 UNUSUAL RELATIONSHIPS, W = 1440, threshold 3. A new counterparty is a receiver paid in W that the sender never paid before W began. Fires at ≥ 3.
  2. **Weights 35/25/20/20 approved**, with the 4 RISK_RULE configuration rows to be inserted into VanGuard.
  3. **Transaction types:** sp_process_transaction accepts **TRANSFER and PAYMENT only**. DEPOSIT/WITHDRAWAL/OTHER are rejected as not supported. The schema keeps all five.
  4. **Assessment scope:** only COMPLETED transactions are assessed. Other statuses are stored without an assessment.
  5. **Replay protection:** reference_code is **required** in sp_process_transaction and is the idempotency key. Same code + same payload → return the existing transaction (replayed). Same code + different payload → reject.
  6. **Alert transition matrix approved:** OPEN→{UNDER_REVIEW, ESCALATED, CLOSED}; UNDER_REVIEW→{ESCALATED, RESOLVED, CLOSED}; ESCALATED→{UNDER_REVIEW, RESOLVED, CLOSED}; RESOLVED→{UNDER_REVIEW, CLOSED}; CLOSED is final. A same-status call is a no-op ('NO_CHANGE', no history). resolved_at is set on RESOLVED/CLOSED and cleared on reopen. If a case exists and an analyst is given, an investigation action is appended as well.
  7. **Case transitions, no reopen:** OPEN→{IN_PROGRESS, CLOSED}; IN_PROGRESS→{OPEN, CLOSED}; CLOSED is final. A same-status call is an error. Closing does not touch the alert.
  8. **Reassessment/downgrade:** existing alerts are **never** modified by reassessment, and level changes are noted in assessment_notes. At most one system alert per assessment, with alert_type = primary pattern at creation. A new alert is created only if none exists and the level is HIGH/CRITICAL.
  9. **`fn_get_alert_status_history(p_alert_id BIGINT)` approved.**
  10. **Dashboard "suspicious"** = HIGH + CRITICAL.
  11. **sp_assess_transaction and sp_generate_aml_alert are internal only** (not granted to the app role).
- **Status:** PASS (re-verification). Decisions recorded.

## P2-T1 — Four AML rules (2026-10-21)

- **Objective:** Implement the four approved detectors with deterministic SQL and no invented parameters.
- **Previous state:** No routines. RISK_RULE empty.
- **Changes:**
  - `database/rule_config.sql` (new): the 4 approved RISK_RULE rows, idempotent via `ON CONFLICT (rule_name) DO NOTHING`.
  - `database/functions.sql` (new): internal detectors `fn_rule_circular`, `fn_rule_rapid`, `fn_rule_amount_history`, `fn_rule_relationships`, plus `fn_evaluate_rule`, which gives a uniform per-rule result and the note for "not evaluated".
  - All detectors look back only (`(time, id) <= (T.time, T.id)`, so ties are deterministic) and use COMPLETED transactions only.
  - R2/R4 without a window or threshold, and R3 without a threshold, are reported as NOT EVALUATED rather than given default values.
- **DB objects:** 5 internal functions (SECURITY INVOKER, `search_path = pg_catalog, public, pg_temp`).
- **Tests (disposable DB, `test_engine_disposable.sql`):** PASS.
  - R1: the closing leg fires (35 LOW); the earlier legs do not; a leg outside 1440 min does not; a PENDING leg does not. The summary lists the cycle IDs.
  - R2: the 4th transaction does not fire; the 5th within 40 min fires; 4 inside the window does not; the 60-min boundary is inclusive.
  - R3: 300 vs 100 fires; 299.99 does not; the baseline excludes T; 4 of 5 history gives NOT EVALUATED.
  - R4: 2 new counterparties do not fire; 3 do; a counterparty paid before the window is not new.
- **Status:** PASS.

## P2-T2 — Scoring and reassessment (2026-10-21)

- **Changes:**
  - `fn_classify_risk_level`: the single definition of the bands.
  - `sp_assess_transaction` (internal):
    - one signal per fired rule; score = LEAST(100, sum); deterministic primary-pattern tie-break;
    - the first run inserts the assessment; a reassessment updates the same row, increments `assessment_version`, and deletes and re-inserts the signals of that assessment;
    - the `"TRANSACTION"` row is locked FOR UPDATE;
    - an existing alert is never modified, and a level change is noted in `assessment_notes`.
- **Tests:** PASS.
  - Bands: 0, 19, 19.99, 20, 39, 40, 59, 60, 79, 80 and 100 classify correctly; -0.01, 100.01 and NULL are rejected.
  - Multi-signal: 60 HIGH. Upgrade to 80 CRITICAL. A cap test gives 145 -> 100.
  - Reassessment keeps the same assessment ID with versions 2->6, signals are not duplicated, and evidence is unchanged.
  - Downgrade to 25 LOW leaves the alert's severity and status, the evidence, the 6 case actions and the 4 history rows intact.
  - An upgrade without an existing alert gives MEDIUM (40) with no alert, then HIGH (60) with an alert created on version 3.
  - **Concurrency (two real sessions, disposable DB `vanguard_test_p2c`):** session B waited about 2 s for A's lock, giving versions 7 then 8, still 2 signals and 1 alert.
- **Status:** PASS.

## P2-T3 — Write procedures (2026-10-21)

- **Changes (`database/procedures.sql`, new):**
  - Public (SECURITY DEFINER): `sp_process_transaction`, `sp_update_alert_status`, `sp_create_investigation_case`, `sp_assign_analyst`, `sp_add_investigation_action`, `sp_update_case_status`.
  - Internal (SECURITY INVOKER): `sp_assess_transaction`, `sp_generate_aml_alert`.
  - Outcomes are returned through OUT parameters. Errors use SQLSTATEs 22023, P0002, 55000, 0A000 and 23505. There is no COMMIT inside any procedure. **No statement touches `account.balance`.**
- **Implementation choices (documented in the contract):**
  - p_analyst_id in case creation is both opener and initial assignee.
  - Assignment is logged as action_type OTHER (there is no ASSIGNED value).
  - sp_add_investigation_action accepts only note-type actions.
  - Assignment is refused on closed cases.
  - recommended_action is NULL (no approved wording).
  - `updated_at` is set by the procedures.
- **Tests:** PASS.
  - HIGH alert with 7 evidence rows, and no initial history row. No alerts for NORMAL/LOW/MEDIUM.
  - Replay returns the same ID with replayed = t; a different payload is rejected with 23505.
  - Validation: 15 bad inputs rejected and nothing stored. DEPOSIT, WITHDRAWAL and OTHER are rejected with 0A000. PENDING is stored without an assessment.
  - Alert history: a no-op writes nothing; the transition matrix is enforced; history is recorded before any case exists; resolved_at is set and cleared correctly.
  - Cases:
    - an inactive analyst is refused; a duplicate creation returns the existing case;
    - escalation adds an action; assign / re-assign behaves as specified;
    - notes are appended; OPEN->IN_PROGRESS->CLOSED works;
    - CLOSED is final; closing does not touch the alert; actions are append-only.
  - **Rollback (an injected trigger failure, test DB only):**
    - a failed process call left no transaction, assessment or alert, and the same submission then succeeded;
    - a failed reassessment left the version and signals unchanged.
  - **Concurrency:** a concurrent replay of `RACE-1` produced 1 row (B: replayed = t); concurrent case creation produced 1 case and 1 CASE_OPENED action.
  - Balances: every account was unchanged after all operations.
- **Status:** PASS.

## P2-T4 — Read functions (2026-10-21)

- **Changes (`database/functions.sql`):**
  - 17 public SECURITY DEFINER STABLE functions: all of Section 9.1 except the optional `fn_get_risk_rules` (rule management not approved), plus the approved `fn_get_alert_status_history`.
  - Paging helpers `fn_check_limit` (NULL->50, range 1-500) and `fn_check_offset`. `fn_check_search` escapes LIKE wildcards.
  - Unknown IDs return zero rows.
- **Tests:** PASS.
  - Status, level, time, assignee and priority filters; disjoint pagination; invalid filter, limit and offset values rejected.
  - Search by reference, account, numeric ID and alert type. `%` and `_` match literally. A blank search is rejected.
  - Empty states for unknown IDs. Analysts are active-only by default.
  - Dashboard and distribution counts match the tables.
- **Status:** PASS.

## P2-T5 — Database security (2026-10-21)

- **Changes (`database/permissions.sql`, new):**
  - Roles `vanguard_owner` (NOLOGIN) and `vanguard_app` (LOGIN, no superuser/createdb/createrole). Both are cluster-wide and were first created by the disposable test runs.
  - Every table, view, sequence and routine in `public` is owned by `vanguard_owner`.
  - REVOKE ALL on the database from PUBLIC with GRANT CONNECT to the app; REVOKE ALL on schema public from PUBLIC with USAGE for both roles; revoke on all tables, sequences and routines.
  - Database-wide ALTER DEFAULT PRIVILEGES revoking routine EXECUTE from PUBLIC.
  - EXECUTE granted on exactly 23 routines.
  - **Bug found and fixed during testing:** the first draft used `ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ...`, which cannot remove the global PUBLIC default. It was changed to the database-wide form, and a test proves that a newly created function is not executable by the app.
- **App DB install (`VanGuard`):** functions, procedures, permissions and rule_config all applied with ON_ERROR_STOP -> OK. The 4 rule rows were verified.
- **App role password:** a random value was generated and set with ALTER ROLE. It is stored only in `%APPDATA%\postgresql\pgpass.conf` (outside the repo), was never printed, and is not in any file in Git.
- **Tests:**
  - Disposable DB, as the app via SET ROLE:
    - 17 denials (42501): tables, views, INSERT/UPDATE/DELETE, internal routines, sequences, CREATE;
    - the app can execute exactly the 23 approved routines and has no table/view privileges;
    - every object is owned by vanguard_owner; SECURITY DEFINER = granted;
    - every routine pins its search_path; neither role is a superuser.
  - **Real login as `vanguard_app` on `VanGuard`** (`database/test_runtime_role.sql`): **38/38 PASS**. All 17 read functions work. All 6 procedures are executable (validation errors only, no writes). 11 direct-SQL and internal-routine denials. The dashboard is all zeros, the distribution is 5 zeros, and the lists are empty.
- **Status:** PASS.

## P2-T6 — Test runs and handoff (2026-10-21)

- **Disposable databases used (all dropped afterwards; pg_database lists only postgres, VanGuard and the templates):**
  - `vanguard_test_smoke` (install/smoke);
  - `vanguard_test_p2` (full suite). The first attempt hit an SQL error in the test script, `*` including the generate_series column; it was fixed by aliasing, and the DB was recreated;
  - `vanguard_test_p2c` (suite + concurrency races);
  - `vanguard_test_p1r` (Prompt 1 integrity suite re-run: **113/113 PASS**).
- **Engine suite:** `database/test_engine_disposable.sql` gave **163 tests, 163 PASS, 0 FAIL** (twice: in p2 and in p2c). Every error-expecting test was checked by message, not only by SQLSTATE.
- **Catalog verification on `VanGuard`:** `test_queries.sql` was updated:
  - V8 now expects risk_rule = 4 configuration rows;
  - V10 is now a 34-routine inventory diff plus a user-trigger check.
  - Result: V1-V7 and V10 diffs = 0 rows. V8: 0 business rows in 12 tables, risk_rule = 4.
- **No demo data:** the application DB contains 0 business rows. Only the approved configuration exists.
- **Not verified:** Flask/Psycopg integration (Prompt 3). There is no browser/UI testing (no frontend).

## P2-COMMITS — Local commits for Master Prompt 2 (2026-10-21)

Identity `ShivSamarpanK` (user-configured). Subjects are 3-5 words; bodies are empty, with no AI attribution or trailers. **No remote; nothing pushed.**

| Hash | Subject | Files |
|---|---|---|
| 57b2daa | Add approved rule configuration | database/rule_config.sql |
| 4c47db3 | Implement rule and read functions | database/functions.sql |
| fad778e | Implement business write procedures | database/procedures.sql |
| 6f48962 | Restrict runtime database permissions | database/permissions.sql |
| c949f4d | Add engine and permission tests | database/test_engine_disposable.sql, database/test_runtime_role.sql, database/test_queries.sql |
| d770e9a | Record engine audit and contract | IMPLEMENTATION_AUDIT.md, PROJECT_STATUS.md, DATABASE_ROUTINE_CONTRACT.md |

Before committing, the repo was scanned and neither the admin password nor the app-role password is present. This entry is committed as "Log Prompt 2 commit hashes".

**Next action for any agent:** read PROJECT_STATUS.md -> 'Open items' (master-data routines decision) before Prompt 3. Re-run database/test_queries.sql as admin and database/test_runtime_role.sql as vanguard_app first.

---

## P3-T0 — Prompt 3 start: re-verification and owner decisions (2026-10-21)

- **Phase:** Master Prompt 3 (Flask/Psycopg 3 backend).
- **Re-verification (fresh evidence, not trusting earlier PASS entries):**
  - `test_queries.sql` on VanGuard (admin): V1-V7 and V10 diffs = 0 rows.
  - `test_runtime_role.sql` logged in as vanguard_app: TOTAL 38, PASS 38, FAIL 0.
  - Working tree clean at 6b1df5d.
- **Environment:** Python 3.12.10; Flask 3.1.3 (Werkzeug 3.1.8); psycopg 3.3.6 with psycopg-binary 3.3.6 (libpq 18.0.4); python-dotenv 1.2.3. All were already installed. Tests use the standard library's unittest and Flask's test client, with no extra test library.
- **Owner decisions (21 Oct 2026):**
  1. Until the frontend is approved, Section 10 routes return **JSON** for GET. POST routes use Post/Redirect/Get (**303** to the detail route) with flash messages; errors are returned as JSON. Templates replace the JSON bodies later.
  2. **CSRF:** a built-in per-session token (secrets + hmac + Flask's signed session) is checked on every POST. SECRET_KEY comes from .env.
  3. **Master-data procedures APPROVED** (resolves P2 open item 1):
     - sp_create_customer, sp_create_account (with an **optional opening balance**, NULL means 0, set once at creation and never changed by any routine), sp_create_analyst, sp_create_merchant;
     - list functions fn_get_customers, fn_get_accounts, fn_get_merchants;
     - routes POST /customers, /accounts, /analysts, /merchants and GET /customers, /accounts, /merchants.
  4. **reference_code must be sent by the client.** A missing code is a 400 error. In the frontend phase, GET /transactions/new will place a server-generated one-time code in a hidden field.
- **Status:** PASS (re-verification). Decisions recorded.

## P3-T1 — Backend setup (2026-10-21)

- **Objective:** Create `app.py`, `db.py`, `config.py`, `requirements.txt`, `.env.example` and `.gitignore` using only Flask, Psycopg 3 and python-dotenv.
- **Previous state:** No Python code in the repo.
- **Changes:**
  - `config.py`: loads `.env`. Requires DB name, user, password and SECRET_KEY. **Refuses `postgres` / `vanguard_owner`** as the DB user. HttpOnly + SameSite=Lax session cookie.
  - `requirements.txt`: Flask==3.1.3, psycopg[binary]==3.3.6, python-dotenv==1.2.3 (the installed, verified versions). Nothing else.
  - `.env.example`: keys only, no values.
  - `.gitignore`: `.env`, pgpass, `__pycache__`, venv, editor files.
  - `.env` (local, **ignored by Git**, confirmed with `git check-ignore`): app-role password copied from pgpass, plus a newly generated SECRET_KEY. Neither value was printed.
  - Connection handling: one psycopg connection and one DB transaction per request (`with connection:` commits on success and rolls back on any exception). There is no pool library.
- **Status:** PASS.

## P3-T2 — Routine-only access (2026-10-21)

- **Changes (`db.py`):**
  - `ROUTINES` allowlist (30 routines: name, kind, IN count, OUT count) mirrors the grants.
  - SQL text is generated once at import from the allowlist (`SELECT * FROM public.<fn>(%s, ...)` / `CALL public.<sp>(%s, ..., NULL...)`), with a regex guard on the names.
  - Request data is only ever passed as parameters.
  - `RoutineSession.read/read_one/call` reject names not in the allowlist, the wrong kind (function vs procedure), and the wrong argument count.
  - SQLSTATE mapping: 22023 and 0A000 → 400, P0002 → 404, 55000 and 23505 → 409 (the database's own user-facing message is shown). Any other error gives a generic 500 with details logged; connection failure gives 503.
- **Tests:** PASS.
  - Allowlist == the set of routines `vanguard_app` can EXECUTE in the DB (30).
  - Non-allowlisted, wrong-kind and wrong-arity calls raise ValueError.
  - Source scan: app.py and config.py contain no SQL keywords; db.py contains only the two generated templates.
  - Runtime role: direct SELECT on tables and views, UPDATE, DELETE and internal routines are denied (InsufficientPrivilege).

## P3-T3 — Routes (2026-10-21)

- **Changes (`app.py`, factory `create_app(config)`):** all Section 10 routes listed in Prompt 3, plus the approved master-data routes.
  - GET `/`, `/transactions`, `/transactions/search`, `/transactions/<id>`, `/alerts`, `/alerts/search`, `/alerts/<id>` (alert + evidence + history + active analysts), `/cases`, `/cases/<id>` (case + actions + active analysts), `/customers`, `/accounts`, `/merchants`.
  - POST `/transactions/new`, `/alerts/<id>/status`, `/alerts/<id>/case`, `/cases/<id>/assign`, `/cases/<id>/actions`, `/cases/<id>/status`, `/customers`, `/accounts`, `/analysts`, `/merchants`.
  - GET responses are JSON for now (owner decision). POST returns 303 Post/Redirect/Get plus a flash message. Errors are JSON `{"error": ...}`.
  - Shape-only validation: required fields, integers, decimals, ISO date-times, page ≥ 1. Every POST checks the CSRF token. Page size is 25; the dashboard shows the 10 most recent.
  - `GET /transactions/new` is **not** implemented, because it is a form page (frontend phase). It returns 405.
  - `POST /analysts` redirects to `/`, because no analyst list page was approved.
- **Bug found by tests and fixed:** `page=0` was silently treated as page 1 (`int_field(...) or 1`). It is now rejected with 400.
- **Status:** PASS.

## P3-T3b — Approved master-data routines (2026-10-21)

- **Changes:** `database/master_data.sql` (new):
  - procedures sp_create_customer, sp_create_account (optional opening balance: NULL means 0, ≥ 0, ≤ 2 decimals, set once at creation), sp_create_analyst and sp_create_merchant;
  - functions fn_get_customers, fn_get_accounts and fn_get_merchants;
  - all SECURITY DEFINER with a fixed search_path, and duplicates are reported as 23505.
- `permissions.sql` grants 7 more routines (30 in total).
- `test_engine_disposable.sql` expects 30 granted routines, `test_queries.sql` V10 inventory is 41 routines, and `test_runtime_role.sql` adds 7 checks.
- **Applied to VanGuard** (additive; `permissions.sql` re-run is idempotent).
  - `test_queries.sql`: V1–V7 and V10 = 0 rows.
  - `test_runtime_role.sql` as vanguard_app: **45/45 PASS**.
  - 41/41 routines are owned by vanguard_owner, and 30 are granted to the app.
- Engine suite in disposable `vanguard_test_p3e` with master_data installed: **163/163 PASS** (DB dropped).
- **Status:** PASS.

## P3-T4 — No-demo policy (2026-10-21)

- No sample data exists in Flask code, startup or the application DB. `create_app` makes no database call at startup, and no seed script exists.
- Live read-only smoke on **VanGuard** through the Flask test client with the real `.env`:
  - GET `/` returned all zeros and 5 zero risk levels; every list returned 0 items; unknown IDs returned 404 JSON.
  - POST `/transactions/new` returned 404 "Sender account 1 not found".
  - Admin re-count afterwards: **0 business rows**.
- **Status:** PASS.

## P3-T5 — Integration tests (2026-10-21)

- **Changes:** `tests/test_integration.py` (unittest + Flask test client).
  - Creates a disposable `vanguard_test_flask_<random>`, installs all 7 SQL files, runs the app as **vanguard_app**, and drops the DB afterwards (`WITH (FORCE)`).
  - Fixtures go through the app's own routes. Admin SQL is used only for harness tasks: create/drop the DB, deactivate one analyst (no routine exists for that), the internal reassessment, failure injection, and balance cross-checks.
- **Run 1:** 21 tests, 3 FAIL / 10 ERROR. Causes:
  - (a) the real `page=0` bug, fixed in app.py;
  - (b) the harness fetched the CSRF token with a GET before every POST, which consumed the flash messages under test; the token is now cached per session;
  - (c) cascade failures from (b).
- **Run 2:** 1 FAIL. The alert-search expectation was wrong: a numeric search also matches titles containing the digits, which is the documented contains-search. The test now asserts membership.
- **Run 3:** 21/21 PASS. A CRITICAL HTTP test was then added (circular + rapid + 4 new counterparties = 80).
- **Run 4 (final):** **22 tests, 22 PASS.** `pg_database` afterwards: only postgres, VanGuard and the templates. Coverage:
  - Empty state and JSON 404/405. CSRF missing or wrong gives 400 and writes nothing. Shape validation.
  - Master data: creates, 409 duplicates, 400/404 errors, opening balance.
  - HIGH alert via HTTP (60, 7 evidence rows, no history); CRITICAL alert via HTTP (80, CRITICAL severity).
  - Replay gives the same ID and "already recorded"; a different payload gives 409. DEPOSIT, WITHDRAWAL and OTHER give 400 "not supported" with nothing stored.
  - DB validation errors; PENDING transactions are not assessed; LOW (35) creates no alert.
  - Alert history before a case exists (no-op, 409 transition, 400 status, 404 alert).
  - Full case workflow: inactive analyst 409, duplicate case returns the existing case, assign/no-change, notes, a disallowed action type gives 400, OPEN→IN_PROGRESS→CLOSED, CLOSED is final, the alert is untouched, filters.
  - Reassessment keeps the ID and increments the version, with 1 alert.
  - **Atomicity:** an injected evidence failure gives a generic 500, the summary is unchanged, and the search finds nothing; the same submission succeeds afterwards.
  - Filters, search with literal `%`, and 3-page pagination.
  - **Every account balance is unchanged (1000.00).**
- **Not claimed:** no browser/visual UI tests (there is no frontend).
- **Status:** PASS.

## P3-COMMITS — Local commits for Master Prompt 3 (2026-10-21)

Identity `ShivSamarpanK` (user-configured). Subjects are 3-5 words; bodies are empty, with no AI attribution or trailers. **Nothing pushed by the agent.**

**Remote observed:** `origin` = https://github.com/ShivSamarpanK/VanGuard.git now exists, and `origin/main` is at 6b1df5d (end of Prompt 2). It was added and pushed by the owner outside the agent session; the agent did not create, modify or push to any remote. After this prompt, local `main` is ahead of `origin/main` by the commits below, which were left unpushed.

| Hash | Subject | Files |
|---|---|---|
| 418114a | Add master data routines | database/master_data.sql, database/permissions.sql |
| d3904bd | Update database verification tests | database/test_engine_disposable.sql, test_queries.sql, test_runtime_role.sql |
| 8dcf209 | Add Flask backend configuration | config.py, requirements.txt, .env.example, .gitignore |
| ac19952 | Add routine-only database layer | db.py |
| 6a73855 | Implement Flask backend routes | app.py |
| 4df6bc7 | Add Flask integration tests | tests/test_integration.py |
| 5c1886d | Document frontend handoff specification | FRONTEND_HANDOFF.md |
| d76148d | Record backend audit and docs | README.md, IMPLEMENTATION_AUDIT.md, PROJECT_STATUS.md, DATABASE_ROUTINE_CONTRACT.md |

**Final exit checks before committing:**

- 22/22 integration tests (re-run).
- No templates/, static/ or *.html/css/js files exist.
- Admin password, app password and SECRET_KEY are absent from every tracked or committable file. `.env` is git-ignored and untracked.
- No demo/sample/mock/seed words in Flask code.
- Only VanGuard and the system databases exist; all disposable DBs are dropped.
- VanGuard holds 0 business rows.

**Next action for any agent:** frontend work requires explicit owner approval of FRONTEND_HANDOFF.md. Re-run the three verification commands in PROJECT_STATUS.md first. Never push without separate approval.

## P4-T0 — Prompt 4 start: re-verification, frontend gate held (2026-10-22)

- **Objective:** Owner re-issued the complete master prompt. Confirm Phases 1–3 still hold before any further work.
- **Previous state:** P1–P3 PASS (commit c575958). Frontend not started.
- **Spec note:** The prompt names `RDBMS_MASTER_PLAN_UPDATED.md`. No file with that name exists in the repo or under the owner's Samarpan folder. `RDBMS_MASTER_PLAN.md` (commit 2a70d7f) remains the spec in use.
- **Verification (actual results):**
  - `python -m unittest discover -s tests`: **22/22 OK**.
  - `test_runtime_role.sql` as `vanguard_app`: **45/45 PASS**.
  - Row counts in VanGuard: every business table 0; `risk_rule` = 4 (approved configuration).
- **Changes:** None to code or database. Audit entry only.
- **Frontend:** NOT started. The prompt itself says Phase 4 needs separate explicit approval, and none has been given.
- **Status:** PASS (re-verification). Phase 4 BLOCKED on owner approval.

## P4-T1 — Frontend implementation (2026-10-22)

- **Objective:** Build the complete frontend per `FRONTEND_HANDOFF.md` and master plan Sections 10/15.
- **Approval:** Owner, 2026-10-22: "build the entire frontend". Open items 2–4 (analyst-authored evidence, reassessment button, editing/deactivating analysts) were explicitly left out because each needs an unapproved routine.
- **Previous state:** GET routes returned JSON; no templates/static files.
- **Decisions taken under the approval (owner may revise):**
  - `GET /transactions/new` form page (already listed in Section 10). Pick-lists call `fn_get_accounts` / `fn_get_merchants`, fetching every row in pages of 500 (the read functions' maximum). A fresh `secrets.token_hex(8)` reference code per rendered form.
  - **New `GET /analysts`** list page (calls the already granted `fn_get_analysts(FALSE)`) holding the "Add analyst" form; `POST /analysts` now redirects there instead of `/`.
  - `GET /cases` also calls `fn_get_analysts(FALSE)` for the "Assigned to" filter; `GET /accounts` also calls `fn_get_customers` for its customer pick-list.
  - A POST rejected with 400/404/409 re-renders the page that holds the form (same status code, error banner `role="alert"`, user input kept). If the target record itself does not exist, a plain 404 page is shown. 500/503 and HTTP errors render `error.html` without details.
  - Case page hides all three forms when CLOSED (as the handoff says), although `sp_add_investigation_action` would still accept notes on closed cases.
  - Status selects offer only the transitions in the routine matrix (UI convenience; the DB still enforces it).
  - Removed the now-unused JSON provider from `app.py`.
- **Files:** `app.py` (page builders + render, error re-render, filters), new `templates/` (base, _macros, error, dashboard, transactions, transaction_form, transaction_detail, alerts, alert_detail, cases, case_detail, customers, accounts, merchants, analysts), `static/css/style.css`, `static/js/main.js`.
- **Database objects affected:** none. No routine, grant, table or view changed. Allowlist still equals the 30 grants.
- **Design:** system font, neutral greys, one accent (#23518c) for links/primary buttons. Tinted badges are used only for MEDIUM/HIGH/CRITICAL/ESCALATED, and the text always names the level. Tables have bordered rows, uppercase headers, right-aligned tabular numbers, and horizontal scroll inside their own container. No frameworks, CDNs, icons, gradients or charts beyond the plain distribution bar computed from `fn_get_risk_distribution`.
- **JS (optional):** confirm before choosing CLOSED, disable the submit button while posting (re-enabled on back navigation). It makes no network calls, and the app works without it.
- **Status:** PASS (see P4-T2, P4-T3).

## P4-T2 — Tests (2026-10-22)

- `tests/test_integration.py` now captures each response's template context (`flask.template_rendered`) instead of JSON, so all 22 original data assertions keep their strength. Changes: Decimal comparisons for scores/balances (previously JSON strings); `/transactions/new` GET now renders the form, so the 405 check moved to `GET /alerts/1/status`; analyst redirect is `/analysts`; the flash check in test_05 moved before the failing POSTs (a re-rendered form page now shows and consumes pending flashes, which is the intended UI behaviour).
- New tests: `test_01b` (empty-state sentences on every page; the 6 dashboard counters are the real zeros), `test_17` (17 pages: every POST form maps to a real POST endpoint, all 10 POST endpoints reachable from the UI, each with the session CSRF token, every internal link resolves to a GET route, closed case has 0 forms, open case 3, transaction form offers only TRANSFER/PAYMENT with a unique reference), `test_18` (failed forms re-render with input kept; unknown record → 404 page), `test_19` (static assets served; JS has no fetch/XHR/WebSocket/localStorage), `test_templates_load_nothing_external_and_hold_no_data`.
- **Result:** `python -m unittest discover -s tests` → **27/27 OK** (disposable DB, dropped).
- **Bugs found and fixed while testing:** test_05 cascade (flash consumed by re-render) fixed in the test; `test_17` initially assumed every page has a table (the form page has none) and lacked a case-less alert page; both fixed in the test.
- **Status:** PASS.

## P4-T3 — Visual check (2026-10-22)

- Method: scratchpad script (outside the repo). It creates a disposable `vanguard_test_visual_*` database, starts the real app against it as `vanguard_app`, and adds fictional fixtures **through the HTTP routes**. Headless Chrome then screenshots the empty states and all 13 screens at 1280px, plus 5 screens at a true 360px (Chrome's minimum window width is wider than 360px, so the 360px shots used a 360px iframe). The database is dropped afterwards; 0 `vanguard_test_%` databases remain.
- **Defects found and fixed:** (1) on the alert page the evidence table sat beside the action sidebar and was clipped, so the evidence and history tables now span the full width below the summary and action row; (2) the `.panel + .panel` margin pushed the second summary panel down inside grids, so it is now scoped to `aside`; (3) the case page left a large gap beside its three stacked forms, so its action history stays in the left column; (4) a favicon 404, fixed with an empty data icon.
- At 360px: forms stack in one column, the nav scrolls on its own, tables scroll inside their containers, and the page itself has no horizontal overflow.
- **Not verified:** manual keyboard-only, JS-disabled and screen-reader runs; browsers other than Chrome.
- **Live DB after all work:** every business table 0 rows, `risk_rule` 4; `test_runtime_role.sql` 45/45 PASS.
- **Status:** PASS.

## P4-COMMITS — Local commits for Master Prompt 4 (2026-10-22)

Identity `ShivSamarpanK` (user-configured). Subjects have 3–5 words, with no AI attribution or trailers. **Nothing pushed.** Local `main` is ahead of `origin/main`.

| Hash | Subject | Files |
|---|---|---|
| d4d9892 | Record Prompt 4 reverification | IMPLEMENTATION_AUDIT.md |
| 1cd9d97 | Render pages with Jinja templates | app.py, templates/* |
| 8cbc6ed | Add frontend styles and script | static/css/style.css, static/js/main.js |
| faa2f0d | Test frontend pages and forms | tests/test_integration.py |
| 0cb6b55 | Record frontend audit and docs | README.md, IMPLEMENTATION_AUDIT.md, PROJECT_STATUS.md, DATABASE_ROUTINE_CONTRACT.md, FRONTEND_HANDOFF.md |

**Left uncommitted:** `.env.example` had a one-line whitespace change (a blank line added at 18:31). No agent command made it, so it was left for the owner.
