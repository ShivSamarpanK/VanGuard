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
