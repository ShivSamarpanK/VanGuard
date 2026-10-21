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
