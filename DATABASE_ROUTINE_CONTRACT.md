# VanGuard — Database Routine Contract

**Status of every routine below: PLANNED (not implemented).** No function, procedure or trigger exists in the database after Prompt 1. Verified by catalog query V10 in `database/test_queries.sql`.

Source: `RDBMS_MASTER_PLAN.md` Sections 9, 10 and 20. Names come from the plan. Argument types follow the plan where it gives them. Anything marked **TBD** is decided in Prompt 2 and must be written back here before any caller uses it.

## 1. Global rules for all routines

| Rule | Detail |
|---|---|
| Gateway | Frontend → Flask → Psycopg 3 → **routine** → tables/views. Flask never touches tables or views directly (Section 20.2). |
| Reads | `SELECT * FROM fn_...(...)`, which returns a stable `RETURNS TABLE(...)` shape and a genuine empty result when there is no data. |
| Writes | `CALL sp_...(...)`. The outcome is reported through documented OUT parameters or a documented exception. Flask must not infer success merely because no exception was raised. |
| Atomicity | One transaction boundary per business operation. No mid-operation COMMIT inside nested procedure calls. |
| Permissions (planned, Prompt 2) | Runtime role `vanguard_app`: `EXECUTE` on approved routines only, plus `USAGE` on the schema. No SELECT/INSERT/UPDATE/DELETE on business tables. No SELECT on views. SECURITY INVOKER vs DEFINER is **TBD** in Prompt 2. If DEFINER is chosen, routines get a fixed `search_path` and schema-qualified names. |
| Monitoring only | No routine may debit or credit `account.balance` (Section 20.3.2). |
| No demo data | No routine inserts seed or demo rows. Empty database → empty results / zeros. |

## 2. Read functions (PLANNED)

| Function | Arguments | Output (planned columns) | Depends on | Flask route (Section 10) |
|---|---|---|---|---|
| `fn_get_dashboard_summary()` | none | one row: total_transactions, assessed_transactions, suspicious_transactions*, open_alerts, high_critical_alerts, open_cases (BIGINT) | `"TRANSACTION"`, `risk_assessment`, `aml_alert`, `investigation_case` | `GET /` |
| `fn_get_recent_transactions(p_limit INTEGER)` | p_limit | rows of `vw_transaction_risk_summary` columns | `vw_transaction_risk_summary` | `GET /` |
| `fn_get_recent_alerts(p_limit INTEGER)` | p_limit | rows of `vw_alert_overview` columns | `vw_alert_overview` | `GET /` |
| `fn_get_risk_distribution()` | none | suspicion_level TEXT, level_order INTEGER, assessment_count BIGINT | `vw_risk_distribution` | `GET /` |
| `fn_get_transactions(p_status TEXT, p_level TEXT, p_from TIMESTAMPTZ, p_to TIMESTAMPTZ, p_limit INTEGER, p_offset INTEGER)` | filters + paging | `vw_transaction_risk_summary` columns | `vw_transaction_risk_summary` | `GET /transactions` |
| `fn_search_transactions(p_search TEXT, p_limit INTEGER, p_offset INTEGER)` | search text + paging | `vw_transaction_risk_summary` columns. Matches transaction ID (safe numeric cast), reference_code and account number. | `vw_transaction_risk_summary` | `GET /transactions/search` |
| `fn_get_transaction_details(p_transaction_id BIGINT)` | id | transaction, sender/receiver, assessment, primary alert summary (TBD) | `"TRANSACTION"`, `account`, `risk_assessment`, `aml_alert` | `GET /transactions/<id>` |
| `fn_get_transaction_signals(p_transaction_id BIGINT)` | id | signal_id, rule_id, rule_name, rule_type, signal_type, description, score_contribution, detected_at, evidence_summary | `risk_signal`, `risk_rule`, `risk_assessment` | `GET /transactions/<id>` |
| `fn_get_alerts(p_status TEXT, p_severity TEXT, p_limit INTEGER, p_offset INTEGER)` | filters + paging | `vw_alert_overview` columns | `vw_alert_overview` | `GET /alerts` |
| `fn_search_alerts(p_search TEXT, p_limit INTEGER, p_offset INTEGER)` | search + paging | `vw_alert_overview` columns | `vw_alert_overview` | `GET /alerts/search` |
| `fn_get_alert_details(p_alert_id BIGINT)` | id | alert, transaction, assessment summary | `vw_alert_overview`, `aml_alert` | `GET /alerts/<id>` |
| `fn_get_alert_evidence(p_alert_id BIGINT)` | id | evidence rows + source transaction details | `evidence`, `"TRANSACTION"`, `analyst` | `GET /alerts/<id>` |
| `fn_get_investigation_cases(p_status TEXT, p_priority TEXT, p_assigned_to BIGINT, p_limit INTEGER, p_offset INTEGER)` | filters + paging | `vw_case_overview` columns | `vw_case_overview` | `GET /cases` |
| `fn_get_case_details(p_case_id BIGINT)` | id | case, alert, transaction, assigned analyst | `vw_case_overview`, `"TRANSACTION"` | `GET /cases/<id>` |
| `fn_get_case_action_history(p_case_id BIGINT)` | id | action rows in chronological order, with analyst name | `investigation_action`, `analyst` | `GET /cases/<id>` |
| `fn_get_analysts()` | TBD (optional active-only flag) | analyst_id, full_name, role, department, status | `analyst` | `GET /cases/<id>` |
| `fn_get_risk_rules()` *(optional MVP)* | none | rule configuration rows | `risk_rule` | `GET /rules` (optional) |

\* The exact definition of "suspicious" for the dashboard count is TBD in Prompt 2. One candidate is suspicion_level HIGH/CRITICAL, matching alert eligibility. It must be approved.

### 2.1 PROPOSED — requires owner approval before it is created

| Function | Arguments | Output | Depends on | Route |
|---|---|---|---|---|
| `fn_get_alert_status_history(p_alert_id BIGINT)` | alert id | history_id BIGINT, old_status VARCHAR(30), new_status VARCHAR(30), changed_at TIMESTAMPTZ, changed_by BIGINT, changed_by_name VARCHAR(150), reason TEXT, ordered by changed_at, history_id | `alert_status_history`, `analyst` (LEFT JOIN) | `GET /alerts/<id>` (same page as alert details) |

Supported by index `ix_alert_status_history_alert_time (alert_id, changed_at)`. **Not created.** It waits for the owner's approval of this signature (Section 20.3.5).

## 3. Write procedures (PLANNED)

| Procedure | Arguments (plan) | Outcome (TBD in Prompt 2) | Business rules recorded so far | Route |
|---|---|---|---|---|
| `sp_process_transaction(...)` | TBD: sender, receiver, merchant, amount, currency, type, time, status, reference_code | OUT transaction_id, risk_score, suspicion_level, alert_created | Validate and insert, then assess, all atomically. **Never changes balances.** Replaying the same submission must not silently create a duplicate transaction. **BLOCKED for DEPOSIT/WITHDRAWAL/OTHER workflow until the owner decides** (§5 below). | `POST /transactions/new` |
| `sp_assess_transaction(p_transaction_id BIGINT, ...)` | id (+TBD) | OUT assessment_id, version, score, level | Evaluates enabled rules, with one signal per rule (enforced by `uq_risk_signal_assessment_rule`). Score = LEAST(100, Σ contributions). Bands: NORMAL 0–19, LOW 20–39, MEDIUM 40–59, HIGH 60–79, CRITICAL 80–100. A reassessment keeps the same assessment_id, increments `assessment_version`, atomically replaces the current signals, locks against concurrent runs, and preserves cases, actions and analyst-authored evidence. | internal |
| `sp_generate_aml_alert(p_transaction_id BIGINT, p_assessment_id BIGINT, ...)` | ids (+TBD) | OUT alert_id / created flag | New alerts only for **HIGH/CRITICAL**. Duplicates are blocked by `uq_aml_alert_assessment_type`. The alert/assessment transaction match is enforced by the composite FK. | internal |
| `sp_update_alert_status(p_alert_id BIGINT, p_new_status TEXT, p_analyst_id BIGINT, p_remarks TEXT)` | as listed | TBD | Updates `aml_alert` and appends `alert_status_history` **atomically**. A no-op (same status) writes no history row (also enforced by CHECK). Works before a case exists. Allowed transitions are **TBD (needs approval)**. | `POST /alerts/<id>/status` |
| `sp_create_investigation_case(p_alert_id BIGINT, p_analyst_id BIGINT, p_priority TEXT, p_summary TEXT, ...)` | as listed | OUT case_id | At most one case per alert (`uq_investigation_case_alert`). Records the initial `CASE_OPENED` action. Must not assign an inactive analyst. | `POST /alerts/<id>/case` |
| `sp_assign_analyst(p_case_id BIGINT, p_analyst_id BIGINT, p_performed_by BIGINT, p_remarks TEXT)` | as listed | TBD | Active analysts only. Appends an action. | `POST /cases/<id>/assign` |
| `sp_add_investigation_action(p_case_id BIGINT, p_analyst_id BIGINT, p_action_type TEXT, p_remarks TEXT, ...)` | as listed | OUT action_id | Append-only. Never edits old actions. | `POST /cases/<id>/actions` |
| `sp_update_case_status(p_case_id BIGINT, p_new_status TEXT, p_analyst_id BIGINT, p_remarks TEXT)` | as listed | TBD | Validates the transition. Sets/clears `closed_at` consistently with `ck_investigation_case_closed_state`. Appends an action. Closing a case does **not** close its alert. | `POST /cases/<id>/status` |
| `sp_set_risk_rule_status(...)`, `sp_update_risk_rule(...)` | optional | — | Optional feature. Not approved for implementation (Section 20.3.7). | `/rules` (optional) |

## 4. Reporting views (implemented, internal only)

Created in `database/views.sql` and verified in Prompt 1. They are **not** granted to the runtime role. Read functions may use them.

| View | Grain | Planned consumers |
|---|---|---|
| `vw_transaction_risk_summary` | 1 row per transaction (LEFT JOIN current assessment) | fn_get_recent_transactions, fn_get_transactions, fn_search_transactions |
| `vw_alert_overview` | 1 row per alert (+ transaction, assessment, optional case) | fn_get_recent_alerts, fn_get_alerts, fn_search_alerts, fn_get_alert_details |
| `vw_case_overview` | 1 row per case (+ alert, optional analyst) | fn_get_investigation_cases, fn_get_case_details |
| `vw_risk_distribution` | 5 rows, one per suspicion level, zero counts included | fn_get_risk_distribution |

## 5. Undecided / policy items affecting routines

1. **Transaction-type workflow: UNDECIDED** (Section 20.3.1). The schema keeps TRANSFER, PAYMENT, DEPOSIT, WITHDRAWAL and OTHER, with mandatory sender and receiver and sender ≠ receiver. No counterparty convention (e.g. a system account) is assumed. Any routine path that depends on it is BLOCKED.
2. **Risk downgrade on reassessment** (Section 20.3.4): reassessment must **not** silently close, delete, reopen or modify analyst-managed alerts when the level drops. How an existing alert's severity is handled after an upgrade or downgrade is **unresolved** and must go to the owner.
3. **Alert status transition matrix:** not defined in the plan. It needs owner approval before `sp_update_alert_status` is implemented.
4. **Case status transition matrix** (e.g. whether CLOSED can be reopened): not defined. Needs approval.
5. **`updated_at` maintenance** on `risk_rule`, `aml_alert` and `investigation_case`: set by procedures, or by an explicitly designed trigger (Section 2 allows such a trigger only if explicitly designed). Decide in Prompt 2.
6. **RISK_RULE configuration rows:** no weights or thresholds are inserted. The owner must approve parameter values (Section 20.4). Section 3's example weights are explicitly "not mandatory".
7. **Initial alert status:** creating an alert (status OPEN) writes **no** history row. History records real transitions only (owner decision, 21 Oct 2026).
