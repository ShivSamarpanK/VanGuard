# VanGuard — AML Transaction Investigation System
## Updated Master Plan and Implementation Specification — 21 October 2026

**Revision note (21 Oct 2026):** The approved policy and three execution prompts in Sections 20–23 supersede conflicting earlier suggestions (particularly demo data, frontend timing, GitHub publication, and existing-code assumptions). All original table definitions and relationships remain authoritative.

**Purpose:** This document is the single source of truth for any developer, teammate, or AI coding agent implementing VanGuard. Follow the plan from environment setup through final demonstration. Inspect the existing repository and database before changing anything. Do not assume an item is implemented just because it appears in this document.

---

## 1. Project Definition

**Project name:** VanGuard — AML Transaction Investigation System

**Goal:** Build a beginner-explainable, database-driven academic prototype that examines financial transaction records for selected suspicious patterns, calculates a risk score, generates alerts with supporting evidence, and lets analysts manage investigations.

**Core emphasis:** Relational database design, SQL, views, PL/pgSQL routines, controlled database access, Python–PostgreSQL connectivity, and a complete end-to-end workflow.

**Important limitation:** A suspicious-pattern match is an indicator for review, not proof of money laundering. This is an academic prototype, not a production banking or regulatory compliance system.

### Required suspicious patterns

1. **Circular transactions:** A → B → C → A. Start with cycles involving three accounts.
2. **Rapid fund movement:** Multiple/sequential transfers within a configurable short time window.
3. **Unusual transaction amount:** A transaction materially above the account's historical baseline, only when sufficient history exists.
4. **Unusual account relationships:** An increase in new/distinct counterparties within a configurable period.

Geographic anomaly detection is out of scope. Do not add machine learning, real banking integrations, or complex enterprise features unless the project owner explicitly changes scope.

---

## 2. Non-Negotiable Architecture and Database Rule

### Required technology stack

| Layer | Technology | Responsibility |
|---|---|---|
| Editor | VS Code | Edit source files |
| Development assistant | OpenCode | Assist with implementation; its MCP database connection is for development only |
| Frontend | HTML | Forms, tables, navigation, and page structure |
| Styling | CSS | Readable, consistent interface |
| Browser interactions | JavaScript | Client-side validation and small UI interactions only |
| Web backend | Python + Flask | Receive HTTP requests, validate inputs, call approved database routines, render pages |
| Database | PostgreSQL 18.6 | Persistent data, constraints, transactions, routines, and views |
| Database language | SQL + PL/pgSQL | Queries, functions, procedures, and triggers |
| Python DB driver | Psycopg 3 | Parameterized routine calls to PostgreSQL |
| Configuration | `python-dotenv` | Load local configuration from `.env` |
| DB GUI | pgAdmin 4 | Inspect and test the database |
| Version control | Git + GitHub | Branches, commits, review, and collaboration |
| Runtime | Local computer | Run PostgreSQL, Flask, and browser |

**Language distinction:** This project uses PostgreSQL, so database procedural code is **PL/pgSQL**, not Oracle PL/SQL. SQL is used for schema, views, constraints, and grants.

### Required request/data flow

```text
User
  ↓ clicks/submits in browser
HTML + CSS + JavaScript
  ↓ HTTP request
Flask route/controller
  ↓ validate request shape; do not implement AML business rules here
Psycopg 3
  ↓ parameterized CALL or SELECT of an approved routine
PostgreSQL function/procedure
  ↓ reads/writes underlying tables and may use internal helper routines
Tables / views / constraints / indexes
  ↓ result returned
Psycopg → Flask → rendered HTML/redirect/message → browser
```

### Strict rule: every frontend business-data action goes through a PostgreSQL routine

Every click, form submission, search, page load, filter, status change, or other frontend action that reads or changes business data must invoke an approved PostgreSQL function or procedure through Flask/Psycopg. This includes dashboard metrics and list/detail pages; do not query tables or views directly from Flask.

- **Read operations:** call a PostgreSQL function, e.g. `SELECT * FROM fn_get_transactions(...)`.
- **Write/business operations:** call a PostgreSQL procedure, e.g. `CALL sp_process_transaction(...)`.
- **Triggers:** only for automatic database behavior that belongs to the data change, such as maintaining `updated_at` or an audit action if explicitly designed. A trigger is not the frontend entry point.
- **Views:** may be queried internally by functions or routines. Flask must not query views directly under the strict interpretation of the professor's requirement.
- **No direct business SQL in Flask:** no `SELECT ... FROM CUSTOMER`, no `INSERT INTO "TRANSACTION"`, no direct table updates. Flask may call only approved routine interfaces and handle the returned data.
- **No direct database connection from the browser.**
- **No AML scoring/detection logic in JavaScript or Flask.** Keep that business logic in PL/pgSQL.
- Flask can perform basic input-shape checks (required fields, parseable numbers) and HTML rendering, but the database routines must enforce business rules and data integrity.

### Database permissions must enforce the architecture

Do not rely only on developer discipline.

1. Create a dedicated least-privilege application role/user, e.g. `vanguard_app`.
2. Do not use PostgreSQL `postgres` superuser credentials from Flask.
3. Revoke direct application-user DML privileges on business tables.
4. Grant `EXECUTE` on approved functions/procedures and only the schema privileges needed to resolve and call them.
5. For read operations, use functions that return well-defined result sets; do not give Flask direct table/view access.
6. If a routine needs elevated privileges to access tables, design its owner and security model deliberately. `SECURITY DEFINER` is optional, not automatic. If used, routines must use a fixed safe `search_path`, schema-qualify objects, validate inputs, and avoid dynamic SQL unless safely parameterized.
7. Test grants using the actual Flask database role. A test must show that an approved routine works and a direct table query/DML operation is denied.
8. Keep OpenCode MCP and pgAdmin as separate development/admin connections. Their privileges must not be confused with the restricted Flask application role.

Use a separate development/admin connection for schema installation and routine creation. Do not try to install schemas with the restricted runtime user.

---

## 3. Risk Score and Alert Policy

Use a deterministic, easy-to-explain score from **0 to 100**.

Suggested initial classification:

| Score | Level |
|---:|---|
| 0–19 | NORMAL |
| 20–39 | LOW |
| 40–59 | MEDIUM |
| 60–79 | HIGH |
| 80–100 | CRITICAL |

These thresholds and rule weights are prototype settings, not official legal or financial standards. Keep thresholds/weights configurable through `RISK_RULE` where possible.

Example starting contributions (configurable, not mandatory):
- Circular transaction: 35
- Rapid movement: 25
- Amount anomaly: 20
- Unusual relationships: 20

Combine contributions deterministically, cap the final score at 100, and document whether each rule can contribute once per assessment or multiple times. Prefer one contribution per rule per assessment in the initial version to prevent inflated scores. If no signals are detected, use score 0 and level `NORMAL`.

**Alert policy:** Define and document which levels create alerts (recommended initial policy: create alerts for `HIGH` and `CRITICAL`, with a configurable option for `MEDIUM`). Keep risk assessment separate from alert creation: a `LOW` or `MEDIUM` assessment may exist without an alert. Reprocessing the same transaction must not create duplicate alerts for the same assessment/policy.

---

## 4. Scope Boundaries

### In scope
- 12 relational tables listed below.
- Useful SQL views for application reporting.
- Four deterministic AML rules.
- Risk scoring and classification.
- Evidence linked to alerts and source transactions.
- Alert status management.
- Investigation case creation, analyst assignment, notes/actions, and status history.
- Flask-rendered web pages.
- Database-routine-only business-data access from Flask.
- Basic tests, README, screenshots, and Git repository.

### Out of scope for the MVP
- Geographic anomaly detection.
- ML/AI-based fraud decisions.
- Live bank integrations or real customer data.
- Complex graph processing.
- Full production authentication/authorization unless explicitly required.
- Automated legal reporting or claims that an alert proves crime.
- A separate REST API framework; ordinary Flask routes are sufficient.
- A frontend framework such as React; use HTML/CSS/JS.

---

## 5. Database Design: 12 Core Tables

Use these as the agreed logical baseline. First inspect the real database and repository. Create only missing objects and correct differences through safe, reviewed migrations. Do not drop, truncate, or overwrite existing objects/data. Do not claim that a table/routine exists without verifying the actual database catalog.

All IDs below use `BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY` unless otherwise specified. Use `TIMESTAMPTZ` for timestamps and `NUMERIC` for monetary values. Table/column names are proposed identifiers; preserve existing agreed names if already implemented, and document any intentional deviation.

### 5.1 `CUSTOMER`
- `customer_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY`
- `full_name VARCHAR(150) NOT NULL`
- `email VARCHAR(254) UNIQUE NULL`
- `phone VARCHAR(20) NULL`
- `created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`
- `status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','INACTIVE','BLOCKED'))`

### 5.2 `ACCOUNT`
- `account_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY`
- `customer_id BIGINT NOT NULL REFERENCES CUSTOMER(customer_id) ON DELETE RESTRICT`
- `account_number VARCHAR(34) NOT NULL UNIQUE`
- `account_type VARCHAR(30) NOT NULL CHECK (account_type IN ('SAVINGS','CURRENT','BUSINESS','OTHER'))`
- `balance NUMERIC(19,2) NOT NULL DEFAULT 0 CHECK (balance >= 0)`
- `currency_code CHAR(3) NOT NULL DEFAULT 'INR'`
- `created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`
- `status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','INACTIVE','FROZEN','CLOSED'))`

### 5.3 `MERCHANT`
- `merchant_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY`
- `merchant_name VARCHAR(150) NOT NULL`
- `merchant_category VARCHAR(80) NULL`
- `status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','INACTIVE','BLOCKED'))`
- `created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`

### 5.4 `"TRANSACTION"`
- `transaction_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY`
- `sender_account_id BIGINT NOT NULL REFERENCES ACCOUNT(account_id) ON DELETE RESTRICT`
- `receiver_account_id BIGINT NOT NULL REFERENCES ACCOUNT(account_id) ON DELETE RESTRICT`
- `merchant_id BIGINT NULL REFERENCES MERCHANT(merchant_id) ON DELETE RESTRICT`
- `amount NUMERIC(19,2) NOT NULL CHECK (amount > 0)`
- `currency_code CHAR(3) NOT NULL DEFAULT 'INR'`
- `transaction_type VARCHAR(30) NOT NULL CHECK (transaction_type IN ('TRANSFER','PAYMENT','DEPOSIT','WITHDRAWAL','OTHER'))`
- `transaction_time TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`
- `status VARCHAR(20) NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','COMPLETED','FAILED','REVERSED'))`
- `reference_code VARCHAR(100) UNIQUE NULL`
- `created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`
- `CHECK (sender_account_id <> receiver_account_id)`

**Design decision to document:** Both sender and receiver are mandatory, so deposits/withdrawals need a consistent counterparty convention. For the simplest MVP, either restrict AML input to account-to-account transfers/payments, or document a reserved system account convention. Do not silently invent balance updates; only update balances if a separately designed, atomic transaction-processing rule is implemented.

### 5.5 `RISK_RULE`
- `rule_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY`
- `rule_name VARCHAR(100) NOT NULL UNIQUE`
- `rule_type VARCHAR(50) NOT NULL CHECK (rule_type IN ('CIRCULAR_TRANSACTION','RAPID_MOVEMENT','AMOUNT_ANOMALY','UNUSUAL_RELATIONSHIPS'))`
- `description TEXT NOT NULL`
- `weight NUMERIC(5,2) NOT NULL CHECK (weight BETWEEN 0 AND 100)`
- `threshold NUMERIC(19,4) NULL CHECK (threshold IS NULL OR threshold >= 0)`
- `time_window_minutes INTEGER NULL CHECK (time_window_minutes IS NULL OR time_window_minutes > 0)`
- `minimum_history_count INTEGER NOT NULL DEFAULT 0 CHECK (minimum_history_count >= 0)`
- `is_enabled BOOLEAN NOT NULL DEFAULT TRUE`
- `created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`
- `updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`

### 5.6 `RISK_ASSESSMENT`
- `assessment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY`
- `transaction_id BIGINT NOT NULL UNIQUE REFERENCES "TRANSACTION"(transaction_id) ON DELETE RESTRICT`
- `risk_score NUMERIC(5,2) NOT NULL CHECK (risk_score BETWEEN 0 AND 100)`
- `suspicion_level VARCHAR(20) NOT NULL CHECK (suspicion_level IN ('NORMAL','LOW','MEDIUM','HIGH','CRITICAL'))`
- `primary_pattern VARCHAR(50) NULL CHECK (primary_pattern IN ('CIRCULAR_TRANSACTION','RAPID_MOVEMENT','AMOUNT_ANOMALY','UNUSUAL_RELATIONSHIPS','NONE'))`
- `recommended_action VARCHAR(100) NULL`
- `assessed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`
- `assessment_version INTEGER NOT NULL DEFAULT 1 CHECK (assessment_version > 0)`
- `assessment_notes TEXT NULL`

**Design decision:** `UNIQUE(transaction_id)` means one current assessment per transaction, not assessment history. For the MVP, update/rebuild the current assessment safely on reprocessing or make assessments immutable and skip repeat processing. Do not insert duplicate assessments. If full assessment history becomes necessary, change the schema intentionally.

### 5.7 `RISK_SIGNAL`
- `signal_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY`
- `assessment_id BIGINT NOT NULL REFERENCES RISK_ASSESSMENT(assessment_id) ON DELETE RESTRICT`
- `rule_id BIGINT NOT NULL REFERENCES RISK_RULE(rule_id) ON DELETE RESTRICT`
- `signal_type VARCHAR(50) NOT NULL`
- `description TEXT NOT NULL`
- `score_contribution NUMERIC(5,2) NOT NULL DEFAULT 0 CHECK (score_contribution BETWEEN 0 AND 100)`
- `detected_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`
- `evidence_summary TEXT NULL`
- Optional uniqueness `(assessment_id, rule_id)` if each rule can emit at most one signal per assessment.

### 5.8 `AML_ALERT`
- `alert_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY`
- `transaction_id BIGINT NOT NULL REFERENCES "TRANSACTION"(transaction_id) ON DELETE RESTRICT`
- `assessment_id BIGINT NOT NULL REFERENCES RISK_ASSESSMENT(assessment_id) ON DELETE RESTRICT`
- `alert_type VARCHAR(50) NOT NULL`
- `severity VARCHAR(20) NOT NULL CHECK (severity IN ('LOW','MEDIUM','HIGH','CRITICAL'))`
- `alert_status VARCHAR(30) NOT NULL DEFAULT 'OPEN' CHECK (alert_status IN ('OPEN','UNDER_REVIEW','ESCALATED','RESOLVED','CLOSED'))`
- `title VARCHAR(200) NOT NULL`
- `description TEXT NULL`
- `created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`
- `resolved_at TIMESTAMPTZ NULL`
- `updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`
- `CHECK (resolved_at IS NULL OR resolved_at >= created_at)`

**Consistency requirement:** Ensure the alert's `assessment_id` belongs to the same `transaction_id`. One robust solution is `UNIQUE(assessment_id, transaction_id)` on `RISK_ASSESSMENT` plus composite FK `(assessment_id, transaction_id)` from `AML_ALERT`. Also define the duplicate-alert policy and enforce it with a suitable unique constraint or idempotent procedure logic.

### 5.9 `EVIDENCE`
- `evidence_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY`
- `alert_id BIGINT NOT NULL REFERENCES AML_ALERT(alert_id) ON DELETE RESTRICT`
- `source_transaction_id BIGINT NOT NULL REFERENCES "TRANSACTION"(transaction_id) ON DELETE RESTRICT`
- `evidence_type VARCHAR(50) NOT NULL CHECK (evidence_type IN ('TRANSACTION_RECORD','CIRCULAR_FLOW','RAPID_MOVEMENT','AMOUNT_ANOMALY','ACCOUNT_RELATIONSHIP','ANALYST_NOTE','OTHER'))`
- `description TEXT NOT NULL`
- `evidence_data JSONB NULL`
- `recorded_by BIGINT NULL REFERENCES ANALYST(analyst_id) ON DELETE RESTRICT`
- `created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`

Circular-flow evidence may require multiple evidence rows, one for each related transaction. Because `EVIDENCE` refers to `ANALYST` and `ANALYST` is listed later, create tables in dependency order or add the FK after both tables exist.

### 5.10 `ANALYST`
- `analyst_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY`
- `full_name VARCHAR(150) NOT NULL`
- `email VARCHAR(254) NOT NULL UNIQUE`
- `role VARCHAR(50) NOT NULL DEFAULT 'AML_ANALYST' CHECK (role IN ('AML_ANALYST','SENIOR_ANALYST','SUPERVISOR'))`
- `department VARCHAR(100) NULL`
- `status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','INACTIVE'))`
- `created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`

Analyst rows represent application records, not authenticated sessions. Do not store plaintext passwords.

### 5.11 `INVESTIGATION_CASE`
- `case_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY`
- `alert_id BIGINT NOT NULL UNIQUE REFERENCES AML_ALERT(alert_id) ON DELETE RESTRICT`
- `assigned_to BIGINT NULL REFERENCES ANALYST(analyst_id) ON DELETE RESTRICT`
- `case_status VARCHAR(30) NOT NULL DEFAULT 'OPEN' CHECK (case_status IN ('OPEN','IN_PROGRESS','CLOSED'))`
- `priority VARCHAR(20) NOT NULL CHECK (priority IN ('LOW','MEDIUM','HIGH','CRITICAL'))`
- `case_summary TEXT NULL`
- `opened_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`
- `closed_at TIMESTAMPTZ NULL`
- `updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`
- `CHECK ((case_status = 'CLOSED' AND closed_at IS NOT NULL) OR (case_status IN ('OPEN','IN_PROGRESS') AND closed_at IS NULL))`
- `CHECK (closed_at IS NULL OR closed_at >= opened_at)`

The application/routines must not assign an inactive analyst. Closing a case does not automatically close its alert unless that is explicitly defined as a separate policy.

### 5.12 `INVESTIGATION_ACTION`
- `action_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY`
- `case_id BIGINT NOT NULL REFERENCES INVESTIGATION_CASE(case_id) ON DELETE RESTRICT`
- `performed_by BIGINT NOT NULL REFERENCES ANALYST(analyst_id) ON DELETE RESTRICT`
- `action_type VARCHAR(50) NOT NULL CHECK (action_type IN ('CASE_OPENED','TRANSACTION_REVIEWED','EVIDENCE_ADDED','NOTE_ADDED','ALERT_ESCALATED','STATUS_CHANGED','CASE_CLOSED','OTHER'))`
- `remarks TEXT NOT NULL`
- `previous_status VARCHAR(30) NULL`
- `new_status VARCHAR(30) NULL`
- `action_time TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP`

Actions are append-only history; do not overwrite previous actions.

---

## 6. Relationships

- `CUSTOMER` 1:N `ACCOUNT`
- `ACCOUNT` 1:N `"TRANSACTION"` as sender
- `ACCOUNT` 1:N `"TRANSACTION"` as receiver
- `MERCHANT` 1:N `"TRANSACTION"`
- `"TRANSACTION"` 1:1 `RISK_ASSESSMENT` (current assessment design)
- `RISK_ASSESSMENT` 1:N `RISK_SIGNAL`
- `RISK_RULE` 1:N `RISK_SIGNAL`
- `"TRANSACTION"` 1:N `AML_ALERT`
- `RISK_ASSESSMENT` 1:N `AML_ALERT`
- `AML_ALERT` 1:N `EVIDENCE`
- `"TRANSACTION"` 1:N `EVIDENCE`
- `ANALYST` 1:N `EVIDENCE`
- `AML_ALERT` 1:0..1 `INVESTIGATION_CASE`
- `ANALYST` 1:N `INVESTIGATION_CASE`
- `INVESTIGATION_CASE` 1:N `INVESTIGATION_ACTION`
- `ANALYST` 1:N `INVESTIGATION_ACTION`

---

## 7. Indexes

Create only indexes that do not already exist and that support actual access patterns. PK/UNIQUE constraints create indexes automatically; avoid duplicating those.

Suggested indexes:
- `ACCOUNT(customer_id)`
- `"TRANSACTION"(sender_account_id, transaction_time)`
- `"TRANSACTION"(receiver_account_id, transaction_time)`
- `"TRANSACTION"(transaction_time)`
- `"TRANSACTION"(status, transaction_time)`
- `RISK_SIGNAL(assessment_id)`
- `RISK_SIGNAL(rule_id)`
- `AML_ALERT(transaction_id)`
- `AML_ALERT(assessment_id)`
- `AML_ALERT(alert_status, severity)`
- `EVIDENCE(alert_id)`
- `EVIDENCE(source_transaction_id)`
- `INVESTIGATION_CASE(case_status, priority)`
- `INVESTIGATION_CASE(assigned_to)`
- `INVESTIGATION_ACTION(case_id, action_time)`

---

## 8. Database Files and Safe Execution Policy

Keep SQL organized by purpose:

```text
database/
├── schema.sql          # tables, constraints, indexes only
├── views.sql           # views only
├── functions.sql       # read/calculation functions and helper functions
├── procedures.sql      # business operations
├── triggers.sql        # explicitly required triggers only
├── permissions.sql     # app role and grants/revokes
├── test_data.sql       # fictional test data; only after schema is verified
└── test_queries.sql    # repeatable verification and test calls
```

### Schema-only phase rules
- Inspect the existing database and repository first.
- No `INSERT`, `UPDATE`, `DELETE`, or `MERGE`.
- No sample/demo/seed data.
- No functions, procedures, triggers, views, or extra tables in `schema.sql`.
- No `DROP`, `TRUNCATE`, `DROP CASCADE`, or destructive replacement.
- Create only missing tables/constraints/indexes after checking current objects.
- Save the reviewed schema in `database/schema.sql`.
- Execute through PostgreSQL MCP only after reviewing the proposed SQL and changes.
- Verify via `information_schema` and PostgreSQL catalogs.
- Report `PASS`, `FAIL`, or `NOT VERIFIED`; never claim unverified success.

Later phases may create views/routines and may load fictional test data in their dedicated files. Never mix these steps into `schema.sql`.

### General database safety
- Back up or commit current SQL before edits.
- Inspect before modifying.
- Prefer additive, reviewed migrations.
- Never run destructive SQL merely to make the database match this document.
- Run test routines in a controlled local database with fictional data.

---

## 9. PostgreSQL Routine Interface Contract

Routine names below are the proposed application API between Flask and PostgreSQL. Implement and test these before wiring frontend actions. Names/signatures may be adjusted during implementation, but once finalized, update this contract and all callers consistently.

### 9.1 Read functions

Each function should return a well-defined result shape (typically `RETURNS TABLE(...)` or a documented scalar/composite result). Support pagination/filter parameters when appropriate and use stable column names.

**Dashboard**
- `fn_get_dashboard_summary()` — counts: total transactions, assessed/suspicious transactions, open alerts, high/critical alerts, open cases.
- `fn_get_recent_transactions(p_limit INTEGER)` — recent transactions and their assessment summary.
- `fn_get_recent_alerts(p_limit INTEGER)` — recent alerts.
- `fn_get_risk_distribution()` — count by suspicion level.

**Transactions**
- `fn_get_transactions(p_status TEXT, p_level TEXT, p_from TIMESTAMPTZ, p_to TIMESTAMPTZ, p_limit INTEGER, p_offset INTEGER)` — filtered, paginated transaction list.
- `fn_search_transactions(p_search TEXT, p_limit INTEGER, p_offset INTEGER)` — search by transaction ID/reference/account number, with safely typed matching.
- `fn_get_transaction_details(p_transaction_id BIGINT)` — transaction, sender/receiver, assessment, and primary alert summary.
- `fn_get_transaction_signals(p_transaction_id BIGINT)` — signals and associated rule descriptions.

**Alerts**
- `fn_get_alerts(p_status TEXT, p_severity TEXT, p_limit INTEGER, p_offset INTEGER)` — filtered alert list.
- `fn_search_alerts(p_search TEXT, p_limit INTEGER, p_offset INTEGER)` — alert search.
- `fn_get_alert_details(p_alert_id BIGINT)` — alert, transaction, and assessment summary.
- `fn_get_alert_evidence(p_alert_id BIGINT)` — evidence with source transaction details.

**Cases**
- `fn_get_investigation_cases(p_status TEXT, p_priority TEXT, p_assigned_to BIGINT, p_limit INTEGER, p_offset INTEGER)` — filtered cases.
- `fn_get_case_details(p_case_id BIGINT)` — case, alert, transaction, and assigned analyst details.
- `fn_get_case_action_history(p_case_id BIGINT)` — chronological action history.
- `fn_get_analysts()` — eligible analyst list, optionally active-only.

**Rule configuration (optional MVP feature)**
- `fn_get_risk_rules()` — configured rules and enabled status.

### 9.2 Write procedures

Use explicit, documented input/output parameters. Procedures should validate business conditions and return a clear outcome, e.g. output parameters, a result row via an agreed pattern, or a documented exception. Do not make Flask infer success merely because `CALL` did not raise an exception.

- `sp_process_transaction(...)` — validate and insert transaction, run assessment, return transaction ID, score, level, and whether an alert was created.
- `sp_assess_transaction(p_transaction_id BIGINT, ...)` — evaluate enabled rules, save signals and assessment idempotently, and invoke alert policy. It may be an internal procedure called by `sp_process_transaction`.
- `sp_generate_aml_alert(p_transaction_id BIGINT, p_assessment_id BIGINT, ...)` — create an alert and evidence according to the policy, without duplicates. It may be internal to assessment processing.
- `sp_update_alert_status(p_alert_id BIGINT, p_new_status TEXT, p_analyst_id BIGINT, p_remarks TEXT)` — validate status transition and record audit/action history where applicable.
- `sp_create_investigation_case(p_alert_id BIGINT, p_analyst_id BIGINT, p_priority TEXT, p_summary TEXT, ...)` — create at most one case per alert and record initial action.
- `sp_assign_analyst(p_case_id BIGINT, p_analyst_id BIGINT, p_performed_by BIGINT, p_remarks TEXT)` — only assign active analysts; record the action.
- `sp_add_investigation_action(p_case_id BIGINT, p_analyst_id BIGINT, p_action_type TEXT, p_remarks TEXT, ...)` — append an action; do not edit old actions.
- `sp_update_case_status(p_case_id BIGINT, p_new_status TEXT, p_analyst_id BIGINT, p_remarks TEXT)` — validate transitions, update close timestamps, and append an action.
- Optional: `sp_set_risk_rule_status(...)`, `sp_update_risk_rule(...)`.

**Important:** Do not make one procedure call another in a way that commits midway through the overall business operation. Prefer one transaction boundary so that transaction insert, assessment, signals, alert, and evidence succeed or fail together.

### 9.3 Routine design requirements
- Use schema-qualified object names where appropriate.
- Use parameterized routine calls from Psycopg.
- Validate all IDs and business conditions in the database routine.
- Use stable return types for frontend consumption.
- Make processing idempotent: repeated calls must not duplicate assessments, signals, alerts, cases, or actions unintentionally.
- Use clear, beginner-friendly names and comments.
- Do not hide complex AML logic in triggers.
- Decide whether routines are `SECURITY INVOKER` (default) or `SECURITY DEFINER`; document the choice and test permissions.
- Avoid unsafe dynamic SQL.

---

## 10. Frontend Pages and Button-to-Routine Mapping

Every frontend action that reads or changes business data must have an explicit mapping to a PostgreSQL routine. Keep this mapping up to date whenever a new button/form/filter is added.

| Page | User action | Flask route (suggested) | Database routine |
|---|---|---|---|
| Dashboard | Open dashboard | `GET /` | `fn_get_dashboard_summary`, `fn_get_recent_transactions`, `fn_get_recent_alerts`, `fn_get_risk_distribution` |
| Transactions | Open/filter list | `GET /transactions` | `fn_get_transactions` |
| Transactions | Search | `GET /transactions/search` | `fn_search_transactions` |
| Transactions | Add transaction form | `GET /transactions/new` | No DB call required for static form; if dropdown data is loaded, call a routine |
| Transactions | Submit transaction | `POST /transactions/new` | `sp_process_transaction` |
| Transaction detail | Open transaction | `GET /transactions/<id>` | `fn_get_transaction_details`, `fn_get_transaction_signals` |
| Alerts | Open/filter list | `GET /alerts` | `fn_get_alerts` |
| Alerts | Search | `GET /alerts/search` | `fn_search_alerts` |
| Alert detail | Open alert | `GET /alerts/<id>` | `fn_get_alert_details`, `fn_get_alert_evidence` |
| Alert detail | Change alert status | `POST /alerts/<id>/status` | `sp_update_alert_status` |
| Alert detail | Create case | `POST /alerts/<id>/case` | `sp_create_investigation_case` |
| Cases | Open/filter list | `GET /cases` | `fn_get_investigation_cases` |
| Case detail | Open case | `GET /cases/<id>` | `fn_get_case_details`, `fn_get_case_action_history` |
| Case detail | Load analyst list | Same page | `fn_get_analysts` |
| Case detail | Assign analyst | `POST /cases/<id>/assign` | `sp_assign_analyst` |
| Case detail | Add note/action | `POST /cases/<id>/actions` | `sp_add_investigation_action` |
| Case detail | Change status | `POST /cases/<id>/status` | `sp_update_case_status` |
| Rules (optional) | View rules | `GET /rules` | `fn_get_risk_rules` |
| Rules (optional) | Enable/disable rule | `POST /rules/<id>/status` | `sp_set_risk_rule_status` |
| Rules (optional) | Update rule | `POST /rules/<id>` | `sp_update_risk_rule` |

Static page rendering and client-side-only interactions (opening a menu, showing a confirmation dialog) do not need a DB routine because they do not access business data. If any interaction loads or changes business data, it must call the corresponding routine.

**HTTP safety:** Use POST for changes, GET for reads, CSRF protection for state-changing forms, and the Post/Redirect/Get pattern. Never mutate business data via GET.

---

## 11. AML Detection Workflow Details

Implement one detection rule at a time. Use readable SQL and comments so the student can explain every step.

### R1 Circular transactions
- Examine completed account-to-account transactions.
- Detect cycles involving three distinct accounts.
- Do not count the same transaction multiple times for one cycle.
- Enforce a configurable cycle time window if configured.
- Store involved transaction IDs in evidence JSON and/or separate evidence rows.
- Avoid returning a cycle multiple times in different rotations; normalize account order or use another deterministic deduplication method.

### R2 Rapid movement
- For each relevant account, count completed transfers within the configured time window.
- Compare count with the configured threshold.
- Record the relevant transaction IDs/time interval as evidence.
- Clearly define whether a transaction is assessed using sender activity, receiver activity, or both; document the MVP decision.

### R3 Amount anomaly
- Use only completed historical transactions from a defined direction/scope.
- Require `minimum_history_count` before evaluating.
- Use a simple baseline (e.g. average prior outgoing amount) and a configurable multiple/threshold.
- Avoid including the current transaction in its own historical baseline.
- If insufficient history exists, do not claim “normal”; record that the rule was not evaluated or add an explicit informational note without risk contribution.

### R4 Unusual relationships
- Define a counterparty as the other account in a completed transaction.
- Compare distinct new counterparties in a configurable window with a threshold.
- Define the historical lookback and whether sender/receiver relationships are both counted.
- Save the count and relevant counterparties/transactions as evidence.

### Assessment consistency
- Assess only transactions with a valid status, normally `COMPLETED`.
- Record one signal per rule per assessment in the initial MVP.
- Score = `LEAST(100, sum(score_contribution))`.
- Classification boundaries must be implemented once in a single function or routine and reused consistently.
- `primary_pattern` should be the detected pattern with the highest contribution; define deterministic tie-breaking.
- No signals → score 0, `NORMAL`, primary pattern `NONE` or NULL according to the agreed convention.
- Assessment and alert creation should be atomic.
- Reprocessing must have a defined policy: either skip already assessed transactions or safely refresh the current assessment and related signals/alerts without creating duplicates.

---

## 12. Flask Implementation Rules

### Flask responsibilities
- Define routes and HTTP methods.
- Read form/query parameters.
- Perform basic shape/type validation and user-facing error handling.
- Call approved PostgreSQL functions/procedures through Psycopg.
- Render Jinja templates and redirect after POST.
- Never calculate AML scores or execute direct table DML/queries.

### Database access helper
Create a small `db.py` module (or use `config.py` plus a helper) that:
- Reads credentials from `.env`.
- Opens Psycopg connections.
- Provides small wrappers for function/procedure calls.
- Uses connection and transaction context managers.
- Does not expose a general arbitrary-SQL endpoint to the frontend.

Example call pattern for a read function:

```python
with get_connection() as conn:
    with conn.cursor() as cur:
        cur.execute(
            "SELECT * FROM fn_get_dashboard_summary()"
        )
        row = cur.fetchone()
```

Example call pattern for a write procedure:

```python
with get_connection() as conn:
    with conn.cursor() as cur:
        cur.execute(
            "CALL sp_update_case_status(%s, %s, %s, %s)",
            (case_id, new_status, analyst_id, remarks)
        )
```

These examples assume the named routines have been implemented and granted to the application user. Actual result handling must match the final signatures. All values must be parameterized. Only routine names are fixed by source code; never take a routine name or SQL fragment from user input.

Use a generic but safe error message in the UI; record technical details in development logs without secrets.

### Security and integrity
- Use `.env` for secrets and exclude it from Git.
- Use a dedicated runtime database role with least privilege.
- Add CSRF protection for state-changing forms.
- Validate all identifiers, amounts, status transitions, and relationships in the database routines.
- Do not use arbitrary SQL submitted from the frontend.
- Do not expose stack traces or DB credentials to users.
- If authentication is included, use proper password hashing and server-side authorization. Otherwise clearly state the prototype's user-role limitation.

---

## 13. Beginner-Friendly Code Standard

This is an academic explanation-focused project, not an enterprise production platform.

- Prefer simple, readable functions with one purpose.
- Use clear names such as `get_alert_details`, `process_transaction`, and `calculate_risk_score`.
- Add brief comments explaining why important steps exist.
- Use ordinary SQL joins and aggregates before advanced techniques.
- Use simple Flask routes and Jinja templates.
- Avoid unnecessary abstractions, design patterns, async frameworks, microservices, Docker, React, machine learning, and complex graph libraries.
- Do not compress code into one-line expressions.
- Do not introduce a new library without a clear need.
- Keep AML business logic in PostgreSQL routines to satisfy the professor's requirement.
- Make the database routine call flow easy to demonstrate from browser click → Flask route → PostgreSQL routine → table changes → response.

---

## 14. Testing Plan and Acceptance Criteria

### Database schema
- All 12 tables exist with the intended columns/types.
- PKs, FKs, UNIQUE, CHECK, and indexes are verified.
- No unintended destructive changes.
- `"TRANSACTION"` is referenced consistently with quotes.

### Routine tests
For each read function, verify the output columns and empty-result behavior.
For each write procedure, test valid and invalid inputs.
Test that:
- invalid IDs are rejected;
- negative/zero amounts are rejected;
- inactive analysts cannot be assigned;
- invalid status transitions are rejected;
- alerts link to assessments for the same transaction;
- repeated assessment does not duplicate signals/alerts;
- repeated case creation does not duplicate cases;
- actions are append-only.

### Detection tests
- One test case for each of the four rules.
- One ordinary transaction with no signal.
- One transaction with multiple signals.
- Insufficient historical data for amount anomaly.
- Boundary tests at risk levels 19/20, 39/40, 59/60, 79/80, and 100.
- Repeated processing of the same transaction.
- Transactions outside the configured time window.

### Application tests
- Every business-data page/action calls the correct routine.
- No Flask code queries business tables/views directly.
- Dashboard counts match routine/database results.
- Forms display database errors safely.
- Refreshing after POST does not repeat a transaction submission.
- Runtime role can execute approved routines but cannot directly query or modify protected business tables.
- The app runs locally from the documented setup instructions.

### Final acceptance criteria
The MVP is complete when this end-to-end flow works and is demonstrated:

1. User submits a fictional transaction.
2. Flask calls `sp_process_transaction`.
3. PostgreSQL stores the transaction.
4. PL/pgSQL evaluates the enabled rules.
5. PostgreSQL stores the risk assessment and signals.
6. An alert and evidence are created when the policy requires them.
7. Dashboard and list functions show the new records.
8. Analyst opens the alert and creates a case.
9. Analyst assignment, notes/actions, and status updates go through procedures.
10. The case history and dashboard update from actual database results.
11. All frontend business-data access uses approved database routines.
12. The user can explain the tables, views, functions, procedures, triggers, and connections.

---

## 15. Suggested Repository Structure

```text
VanGuard/
├── backend/
│   ├── app.py
│   ├── db.py
│   └── config.py
├── requirements.txt
├── .env                 # local only; never commit
├── .gitignore
├── README.md
├── database/
│   ├── schema.sql
│   ├── views.sql
│   ├── functions.sql
│   ├── procedures.sql
│   ├── triggers.sql
│   ├── permissions.sql
│   ├── test_data.sql
│   └── test_queries.sql
├── services/
│   ├── transaction_service.py
│   ├── risk_service.py
│   └── investigation_service.py
├── frontend/
│   ├── templates/
│   │   ├── base.html
│   │   ├── dashboard.html
│   │   ├── transactions.html
│   │   ├── transaction_form.html
│   │   ├── transaction_detail.html
│   │   ├── alerts.html
│   │   ├── alert_detail.html
│   │   ├── cases.html
│   │   └── case_detail.html
│   └── static/
│       ├── css/
│       │   └── style.css
│       └── js/
│           └── main.js
```

Keep the project smaller if splitting files makes it harder for a beginner to follow. The key requirement is separation of concerns, not a large number of files.

---

## 16. Team Division and Git Workflow

Two-person split:

### Developer A — Database and backend
- Inspect existing schema/repository.
- Create and verify tables/constraints/indexes.
- Create views and all required PL/pgSQL routines.
- Set up least-privilege runtime permissions.
- Test detection/scoring/alert logic.
- Connect Flask through Psycopg and implement backend routes.
- Integrate and verify end-to-end workflow.

### Developer B — Frontend and test support
- Build shared layout, dashboard, transaction, alert, and case pages.
- Build forms, filters, status badges, and CSS.
- Follow the agreed routine contract; do not invent direct SQL queries.
- Prepare fictional test scenarios after schema is ready.
- Test frontend navigation and error states.
- Capture screenshots and help document setup.

Suggested branches:
- `feature/database-aml`
- `feature/frontend`

Agree on routine names, parameters, result shapes, route names, and field names before parallel integration. Do not commit `.env`. Merge after review and testing.

---

## 17. Implementation Sequence

Follow this order. Do not skip ahead if a phase has not passed its acceptance checks.

1. Inspect repository, PostgreSQL database, and current objects.
2. Confirm actual database name and connections.
3. Create/verify `database/schema.sql` and the 12 tables.
4. Verify keys, constraints, and indexes from the live catalog.
5. Create and test `database/views.sql`.
6. Implement the four AML detection queries/routines individually.
7. Implement risk score and classification.
8. Implement assessment, alert, and evidence procedures with idempotency.
9. Implement investigation procedures and history.
10. Implement read functions for dashboard, transactions, alerts, and cases.
11. Create and test `permissions.sql` using a dedicated application role.
12. Add fictional test data and run repeatable database tests.
13. Implement `db.py` and verify routine-only Psycopg access.
14. Implement Flask routes that call only the approved routine interface.
15. Build frontend pages and map every business-data action to a routine.
16. Test browser → Flask → Psycopg → routine → table/view → response.
17. Verify permissions and prove direct table access is denied for the app role.
18. Complete integration tests and fix errors.
19. Write README and capture evidence screenshots.
20. Prepare a short demonstration of the full workflow.

---

## 18. Final Workflow Summary: Input → Processing → Users → Actions → Output

### Inputs
- Customer and account records.
- Transaction amount, currency, sender, receiver, type, time, and status.
- Historical transactions.
- Merchant information, if applicable.
- Configured AML thresholds and rule weights.
- Analyst decisions, notes, and status changes.

### End users
- **Data-entry/transaction operator:** enters fictional or authorized transaction records.
- **AML analyst:** reviews alerts, evidence, and risk signals.
- **Senior analyst/supervisor:** handles escalated alerts and oversees investigations.
- **Developer/administrator:** configures and maintains the academic prototype.

These are conceptual roles. Full authentication and role-based authorization are optional unless required by the professor; do not imply they exist if not implemented.

### Processing
1. Browser submits a request to Flask.
2. Flask validates basic input shape and calls the approved PostgreSQL routine.
3. PostgreSQL validates business rules and stores/reads data.
4. PL/pgSQL detects suspicious patterns and calculates risk.
5. PostgreSQL creates assessment, alert, and evidence records when required.
6. Analysts use procedure-backed actions to manage cases.
7. Read functions return current data to Flask.
8. Flask renders the results in the browser.

### Actions
- Add and search transactions.
- View risk assessments and signals.
- Review alerts and evidence.
- Create cases and assign analysts.
- Add notes/actions and change statuses.
- View dashboard counts and reports.
- Optionally manage AML rule configuration.

### Outputs
- Transaction records.
- Risk score (0–100) and classification.
- Detected rule signals and evidence.
- Alerts with severity and status.
- Investigation cases, assignments, notes, and action history.
- Dashboard metrics and filtered reports.

### One-line definition
**VanGuard is a beginner-explainable PostgreSQL and Flask AML investigation prototype in which every frontend business-data action calls an approved PL/pgSQL function or procedure, allowing transactions to be assessed against four explainable suspicious-pattern rules, alerts to be generated with evidence, and analysts to manage investigations through a database-controlled workflow.**

---

## 19. Instructions to the Next Developer or AI Agent

Before writing code:

1. Read this entire `RDBMS_MASTER_PLAN.md`.
2. Inspect the existing repository and actual PostgreSQL database.
3. Report what already exists versus what is missing.
4. Do not recreate or overwrite working objects blindly.
5. Implement one phase at a time and verify it before proceeding.
6. Keep all business-data access behind approved PostgreSQL functions/procedures.
7. Keep code beginner-friendly and explain important decisions briefly.
8. Never claim a feature or test passed without actually verifying it.
9. Preserve existing data and avoid destructive SQL.
10. Maintain this plan whenever routine names, signatures, route mappings, or scope change.


---

## 20. APPROVED OVERRIDES — MANDATORY FOR ALL AGENTS (21 OCT 2026)

**Precedence:** These approved overrides take priority over conflicting language in Sections 1–19. The original 12-table attribute definitions, constraints, cardinalities, permitted transaction-type schema values, and routine inventory remain the source of truth unless an explicit override below says otherwise. Do not silently change scope.

### 20.1 From-scratch build, with data protection

- Implement **VanGuard from scratch** against this document; do not assume prior code, database objects, or completed tasks exist.
- Still inspect the repository and target PostgreSQL instance before executing SQL. A from-scratch assignment **does not authorize deletion** of existing user files, schema, or data. Report collisions and request approval for destructive resets.
- Implement each specified table and **every attribute**, SQL type, precision, NULL rule, default, identity, PK, FK, UNIQUE, CHECK, index, referential action, and relationship. Verify the real database schema attribute-by-attribute against Section 5 and all relationships against Section 6. Never silently weaken an integrity constraint.
- The approved application schema consists of **12 original core tables plus exactly one additional approved table**: `ALERT_STATUS_HISTORY`. No other new application tables without approval.

### 20.2 Strict PL/pgSQL application gateway

**Business-data request pipeline:** Frontend → Flask → Psycopg 3 → **approved PostgreSQL PL/pgSQL function/procedure** → database tables/views. Applies to *all* business-data reads, searches, filters, dashboard summaries, writes, and state changes. Static-only browser interactions are exempt. Flask contains HTTP plumbing and basic input-shape validation, not AML/scoring/business-rule implementations. Runtime database account must have EXECUTE on approved routines only; explicitly deny direct SELECT/INSERT/UPDATE/DELETE on business tables and direct reads on business views. Test these denials using the real runtime role. Do not use a direct-SQL fallback if a routine is missing.

### 20.3 Approved policy decisions

1. **Transaction-type workflow: UNDECIDED.** Preserve original schema options `TRANSFER`, `PAYMENT`, `DEPOSIT`, `WITHDRAWAL`, `OTHER`; do not assume all can be submitted with mandatory sender/receiver fields or fabricate account conventions. Mark dependent implementation BLOCKED until user decision.
2. **Monitoring only:** Creating/assessing/reassessing a transaction must **never debit or credit `ACCOUNT.balance`**.
3. **Reassessment:** On request for an already assessed transaction, recompute safely, update the same assessment row, increment `assessment_version` on successful commit, replace/refesh current `RISK_SIGNAL` entries atomically, and prevent duplicates. Preserve investigation cases, analyst actions, and analyst-authored evidence; protect against concurrent conflicting changes. A repeated HTTP transaction submission must not silently create a duplicate transaction.
4. **New alert eligibility:** **HIGH (60–79) and CRITICAL (80–100) only.** NORMAL, LOW, MEDIUM do not generate new alerts. Reassessment must not silently close, delete, reopen or change analyst-managed alerts after risk downgrade; escalate unresolved history/severity policy to user.
5. **Alert status trail:** One additional approved `ALERT_STATUS_HISTORY` table recording each real status transition, including before a case exists; minimal fields: ID, alert FK, old/new status, changed timestamp, optional analyst FK, and reason. `sp_update_alert_status` must update alert and append history **atomically**; no status-change row for a no-op. History is append-only at the application level. Whether initial OPEN is recorded as a history event is a policy question to approve. Any new public read routine for history requires approved signature.
6. **Frontend:** No HTML/CSS/JS/Jinja page implementation until explicit owner approval. Backend contracts may be completed and tested first. Future interface should be clean, restrained, accessible, responsive, and basic-but-nice; avoid gratuitous gradients, motion, fake numbers, decorative cards, and needless frameworks.
7. **Never add any unapproved feature** — including authentication, ML, APIs, rule management, extra tables, or changing status transitions. Record unresolved decisions instead of guessing.

### 20.4 ZERO DEMO DATA — ABSOLUTE RUNTIME RULE

- **No demo, sample, dummy, fake, mocked, preloaded, generated, or seeded business records in the application backend or application database.** No fabricated customers, analysts, accounts, transactions, alerts, dashboard metrics, or automatically inserted startup rows.
- Do **not** execute or ship runtime `database/test_data.sql` as a seed mechanism. An old reference to fictional test data in Sections 8, 14, 16, or 17 is **superseded**.
- Isolated automated test fixtures are permitted *only* in disposable, separate test databases/transactions, never in the actual application database. Test environments must be cleaned or discarded; no test fixtures should run at startup or be loaded into the production/runtime app. If tests cannot be run safely without contaminating the app DB, mark NOT VERIFIED instead of inserting records.
- With an empty application database, functions and routes must return genuine empty states / zeros as derived by routines, not hardcoded simulated datasets. Initial RISK_RULE configuration requires confirmation of approved parameters; it is configuration, not demo transaction data, but do not invent missing weights or thresholds.

### 20.5 Git, authorship, and publication policy

- Git commit subjects must be meaningful and **3–5 words**. Example: `Create relational database schema` or `Implement alert status history`.
- **No Claude name, Claude commit footer, AI co-author/contributor line, `Co-authored-by` AI trailer, bot attribution, or generated contributor listing** may be added by the coding agent. Use only legitimately configured user Git identity; do not impersonate another person or rewrite others' historical attribution.
- Local commits may be created when Git is configured and it is safe; if not, record why. Do not install automated commit hooks that add disallowed trailers. Check generated commit text before committing.
- **NEVER push to GitHub, publish branches, create remote pull requests, alter remote branches, or change remotes without separate explicit user approval.** A request to implement or commit is **not** permission to push.
- Exclude `.env`, real passwords and other secrets from Git.

### 20.6 Persistent task-by-task audit and handoff

Maintain from Phase 1 onward:

- `IMPLEMENTATION_AUDIT.md` — **append-only** chronological task changes, for future AI agents.
- `PROJECT_STATUS.md` — current task matrix, verified completions, blockers, next safe step, and phase acceptance.
- `DATABASE_ROUTINE_CONTRACT.md` — actual/planned function/procedure signatures, typed parameters, outputs, validation, and intended Flask route.

For **every meaningful major or minor task**, immediately append to the audit: task ID, phase, objective, previous state, exact changes, files and DB objects affected, reasons and approvals, test command(s), *observed* result, PASS/FAIL/BLOCKED/NOT VERIFIED, blockers, next action, and local commit hash if applicable. **After each master prompt**, update all relevant files and record a phase summary before stopping. An unfamiliar agent must be able to resume from these files without access to earlier conversations. Do not erase prior audit entries or claim a test passed without executing it.

### 20.7 Completion boundary

The next three prompts deliver **database + PL/pgSQL + Flask/backend integration readiness**, **not a completed frontend**. The browser-level acceptance criteria in Section 14 and frontend steps in Section 17 are postponed to a separate, explicitly approved later phase. Do not claim visual/browser testing is complete in these three prompts.

---

## 21. MASTER PROMPT 1 — FROM-SCRATCH DATABASE FOUNDATION

**Copy the entire block below to the coding agent. Keep this master plan accessible.**

> **ROLE:** Implement VanGuard's PostgreSQL foundation from scratch. First read **all sections of this plan, especially Section 20**, inspect repository/Git/database, and create no unapproved feature. Section 5 defines the exact attributes/types/constraints; Section 6 defines relationships. Never guess missing details. **Do not build Flask, PL/pgSQL AML routines, or frontend in this phase.**
>
> **TASK 1 — INIT & AUDIT:** Inspect environment and existing objects without destructive operations. Establish `IMPLEMENTATION_AUDIT.md`, `PROJECT_STATUS.md`, `DATABASE_ROUTINE_CONTRACT.md`; log the initial gap report. Do not claim prior implementation exists without verification.
>
> **TASK 2 — ALL TABLES:** Build `database/schema.sql` implementing the 12 original tables (`CUSTOMER`, `ACCOUNT`, `MERCHANT`, `"TRANSACTION"`, `RISK_RULE`, `RISK_ASSESSMENT`, `RISK_SIGNAL`, `AML_ALERT`, `EVIDENCE`, `ANALYST`, `INVESTIGATION_CASE`, `INVESTIGATION_ACTION`) **plus only** approved `ALERT_STATUS_HISTORY`. Verify **each column** against Section 5, including SQL type, precision, default, nullability, identity, check and uniqueness. Define all FKs, composite consistency, cardinalities, and referential actions; preserve any existing user data. Alert-history fields: ID, alert FK, old/new status, timestamp, optional analyst FK, reason. Ask about unresolved initial-status history semantics rather than silently extending scope.
>
> **TASK 3 — INTEGRITY & INDEXES:** Enforce and inspect all PK/FK/UNIQUE/CHECK/NOT NULL rules and relationships, correct creation order, and indexes specified in Section 7 plus those strictly needed for approved alert-history lookup. Avoid redundant or speculative indexes. Use correct quoting of `"TRANSACTION"`. Verify via actual PostgreSQL catalogs and safe negative integrity tests in isolated disposable environments only.
>
> **TASK 4 — VIEWS:** Implement only approved reporting views in `database/views.sql`; test their column contracts and empty-data behavior. Flask will later query them **only via approved read functions**.
>
> **TASK 5 — ROUTINE CONTRACT:** Record proposed functions/procedures from Section 9, typed arguments, outputs, permissions, and intended routes as PLANNED. Include proposed alert-history reader signature for approval; do not silently create new public routines. Record transaction-type support as undecided and assessment/risk-downshift rules from Section 20.
>
> **TASK 6 — VERIFICATION & HANDOFF:** Compare actual 13-table schema attribute-by-attribute with the plan, verify all relationships/views, ensure **no application demo or test records inserted** and no account-balance mutation. Log after each task, then update project status and routine contract. Create local commits only with valid configured user identity; each subject **3–5 meaningful words**, never AI/Claude attribution. **DO NOT PUSH TO GITHUB.** Report verified work, changed objects/files, failed/unverified tests, blockers and exact readiness for Prompt 2. **STOP.**

---

## 22. MASTER PROMPT 2 — PL/pgSQL BUSINESS ENGINE

> **ROLE:** Implement only the approved database-side VanGuard functionality. Read **this entire plan**, especially Sections 9, 11 and 20, plus all three state/audit/contract files and actual PostgreSQL schema. Treat Prompt 1 as unverified until catalogs/tests confirm. **No Flask/frontend. No extra features or tables. Zero application demo data.**
>
> **TASK 1 — FOUR RULES:** Implement circular 3-account cycle, rapid movement, amount anomaly with adequate historical records, and unusual new/distinct counterparties, using approved directions/windows/thresholds and deterministic SQL. No invented thresholds. Record evidence references and test each rule with isolated disposable fixtures, never application DB seeds.
>
> **TASK 2 — SCORING & REASSESSMENT:** Use `RISK_RULE` configuration; aggregate each triggered rule once, cap score at 100, apply bands NORMAL 0–19 / LOW 20–39 / MEDIUM 40–59 / HIGH 60–79 / CRITICAL 80–100. Reassessment MUST keep the assessment ID, lock against races, atomically recalculate/replace current signals and increment `assessment_version`, while preserving case history and analyst evidence. Do not create duplicate alerts/signals or duplicate transactions on request replay.
>
> **TASK 3 — WRITE PROCEDURES:** Implement and verify all Section 9 approved procedures: `sp_process_transaction`, `sp_assess_transaction`, `sp_generate_aml_alert`, `sp_update_alert_status`, `sp_create_investigation_case`, `sp_assign_analyst`, `sp_add_investigation_action`, `sp_update_case_status`. Use atomic transactions, validation, clear errors and approved contract. **Never debit/credit account balances.** Block undecided transaction-type scenarios. New alerts only at HIGH/CRITICAL; do not auto-close/change analyst-managed alerts after downgrade without approval. Alert-status update must atomically append `ALERT_STATUS_HISTORY`, including pre-case changes; no-op transitions create no history.
>
> **TASK 4 — READ FUNCTIONS:** Implement all approved Section 9 dashboard/transactions/search/details/signals/alerts/evidence/cases/analysts/history-facing read functions with stable outputs, safe filtering, pagination and genuine empty states. An extra alert-status-history reader requires its contract to be approved first. All future Flask business-data reads must call functions; no direct view/table access.
>
> **TASK 5 — DATABASE SECURITY:** Implement restricted app role and `permissions.sql`. Grants limited to approved routines; deny direct business-table/view reads and writes. Harden routine privileges, ownership and search_path. Verify using actual runtime role, including both allowed CALL/SELECT-function and denied direct SQL.
>
> **TASK 6 — TEST & HANDOFF:** Execute integrity, four-rule, score boundary, duplicate, reassessment, downgrade, account-balance invariance, history, case, rollback and permission tests in **separate disposable test DBs** only. Do not ship/load runtime demo rows; if safe tests are unavailable mark NOT VERIFIED. After **each task** append exact changes and observed tests to `IMPLEMENTATION_AUDIT.md`; update status and routine contract. Local commits only: 3–5 meaningful words, legitimately configured Git identity, no Claude/AI trailers. **DO NOT PUSH TO GITHUB.** Report blockers and readiness for Prompt 3. **STOP before Flask/frontend.**

---

## 23. MASTER PROMPT 3 — FLASK BACKEND & FRONTEND READINESS

> **ROLE:** Complete only approved VanGuard Flask/Psycopg 3 backend integration; **do not create HTML/CSS/JS/Jinja frontend pages until separate user approval**. Read the whole master plan, especially Sections 9, 10, 12 and 20, all audit/status/contract files, and actual database routine signatures. Do not trust a PASS entry without relevant evidence.
>
> **TASK 1 — BACKEND SETUP:** Create/verify `app.py`, `db.py`, `config.py`, `requirements.txt`, `.env.example`, `.gitignore` using Flask, Psycopg 3, python-dotenv only. Use the restricted runtime role, environment variables, safe connection/cursor and transaction handling. Never commit secrets; no unnecessary libraries.
>
> **TASK 2 — ROUTINE-ONLY ACCESS:** Centralize parameterized calls to a fixed allowlist of approved PostgreSQL functions/procedures. HTTP input may not choose arbitrary SQL identifiers. **No Flask direct SELECT/INSERT/UPDATE/DELETE against business tables or views; no Python AML/risk/alert logic.** Verify restricted grants enforce this architecture.
>
> **TASK 3 — ROUTES:** Implement approved route/controller contracts from Section 10: dashboard `GET /`; transactions list/search/details/new POST; alerts list/search/details/status POST/case POST; cases list/details/assign POST/actions POST/status POST. Each maps to documented PL/pgSQL routines. Basic request shape validation and safe HTTP error handling are allowed. Missing routine or undecided transaction type = BLOCKED, never direct SQL fallback. Don't invent extra pages, auth, or APIs.
>
> **TASK 4 — ABSOLUTE NO-DEMO POLICY:** No hardcoded/sample/mock customers, accounts, analysts, transactions, alerts, scores, dashboard totals or automatic seed scripts in Flask/startup/application database. Genuine empty data returns controlled empty states. Test fixtures **only** in disposable isolated test databases, never the running app.
>
> **TASK 5 — INTEGRATION TESTS:** Verify route→routine signatures, empty results, valid/invalid requests, transaction atomicity, reassessment/versioning, HIGH/CRITICAL alert generation, alert history before case, investigation procedures, account-balance invariance, error handling and denied direct SQL with runtime role. Use Flask test client and disposable fixtures. Do not claim visual/browser UI tests passed before frontend exists.
>
> **TASK 6 — FRONTEND HANDOFF, NOT BUILD:** Document the approved future pages, data fields, action-to-HTTP-route-to-routine mapping, form validation, states and errors. Specify restrained, accessible, responsive, basic-but-nice HTML/CSS/Jinja/minimal JS; no excessive effects, fake metrics, AI-slop appearance or extra functionality. Wait for user approval to implement.
>
> **TASK 7 — AUDIT & EXIT:** After each task append objective, previous state, exact files/routines changed, actual tests/results, issues, status and next step to `IMPLEMENTATION_AUDIT.md`; update `PROJECT_STATUS.md`, `DATABASE_ROUTINE_CONTRACT.md`, and README after this prompt. Check no demo data, no unauthorized features, no frontend, no direct business SQL in Flask. Local commits 3–5 meaningful words, no Claude/AI coauthor/contributor trailers; use legitimate user Git identity. **NEVER PUSH TO GITHUB.** Report completed vs blocked/unverified and explicit readiness for a separately approved frontend phase. **STOP.**

---

## 24. Agent Completion Checklist

- [ ] Fully read original specification and Section 20 overrides.
- [ ] Created complete 12+1 approved table schema, with every attribute and integrity constraint checked against Sections 5–6.
- [ ] No unapproved schema tables, routines, behavior or feature expansions.
- [ ] Monitoring only: no change to ACCOUNT.balance from transaction/assessment routines.
- [ ] Four PL/pgSQL AML rules and deterministic risk scoring verified.
- [ ] Safe reassessment preserves assessment ID and investigation records, increments version.
- [ ] New alerts ONLY HIGH/CRITICAL; status-history trail works pre-case.
- [ ] Flask accesses business data exclusively through restricted PostgreSQL routine calls.
- [ ] NO demo/seed/mock data in runtime backend or application DB; test fixtures isolated and disposable.
- [ ] Per-task audit updates and per-prompt status/contract handoffs completed.
- [ ] Local Git subjects 3–5 words; no Claude/AI attribution or fabricated identities.
- [ ] **Nothing pushed to GitHub without explicit approval.**
- [ ] Frontend NOT implemented; user approval required separately.
- [ ] All unverified/blocked decisions and test results reported honestly.
