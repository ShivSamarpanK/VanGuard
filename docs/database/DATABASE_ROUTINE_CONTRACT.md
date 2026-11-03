# VanGuard — Database Routine Contract

**Status: IMPLEMENTED and VERIFIED (Prompt 2; master data and Flask callers added in Prompt 3, 2026-10-21; frontend callers added in Prompt 4, 2026-10-22). No routine, signature or grant changed in Prompt 4.** All routines below exist in the `VanGuard` database: 41 in total, 30 granted to `vanguard_app`. Verification:
- `database/test_engine_disposable.sql`: 163/163 PASS in a disposable DB.
- Concurrency races: PASS.
- `database/test_runtime_role.sql`: 45/45 PASS, logged in as `vanguard_app` on `VanGuard`.
- `tests/test_integration.py` (Flask test client against a disposable DB, as `vanguard_app`): 27/27 PASS (22 in Prompt 3 + 5 frontend tests in Prompt 4).

**Flask caller:** `backend/db.py` holds the fixed allowlist `ROUTINES`, which must equal the granted set; a test enforces this. `backend/app.py` maps each route to the routines shown in the Route column.

Sources: [RDBMS_MASTER_PLAN.md](../project/RDBMS_MASTER_PLAN.md) Sections 9, 10, 11 and 20, plus owner decisions in [IMPLEMENTATION_AUDIT.md](../development/IMPLEMENTATION_AUDIT.md) entry **P2-T0**.

## 1. How Flask (Prompt 3) must call the database

| Rule | Detail |
|---|---|
| Gateway | Frontend → Flask → Psycopg 3 → **routine below** → tables/views. No direct table/view SQL. It is denied by grants anyway. |
| Connect as | `vanguard_app` to database **`VanGuard`** (mixed case). The password lives in the local `.env` / pgpass, never in Git. |
| Reads | `SELECT * FROM public.fn_...(%s, ...)` with parameters only. |
| Writes | `CALL public.sp_...(%s, ..., NULL, NULL, ...)`, passing `NULL` for each OUT parameter (implemented in `db.RoutineSession.call`). `CALL` returns **one row** holding the OUT values, and Flask must read that row (Section 9.2: never infer success from the absence of an exception). |
| Transactions | One `CALL` = one business operation. Commit after a successful CALL; roll back on an exception. Procedures contain no COMMIT/ROLLBACK. |
| Not found | Detail/list read functions return **zero rows** for unknown IDs (render 404 / empty state). Procedures raise `P0002`. |
| Security | Public routines are `SECURITY DEFINER`, owned by `vanguard_owner` (NOLOGIN), with `search_path = pg_catalog, public, pg_temp`, and every object is schema-qualified. Internal routines are `SECURITY INVOKER` and **not** granted. |

### Error codes (SQLSTATE) raised by VanGuard routines

| SQLSTATE | Meaning | Suggested HTTP mapping (Prompt 3) |
|---|---|---|
| `22023` | Invalid input value (missing field, bad enum, bad amount, bad paging) | 400 / form error |
| `P0002` | Referenced row not found | 404 |
| `55000` | Invalid state or transition (e.g. closed case, inactive analyst, disallowed status change) | 409 / form error |
| `0A000` | Transaction type not supported (DEPOSIT/WITHDRAWAL/OTHER) | 400 / form error |
| `23505` | reference_code already used by a *different* transaction | 409 |
| `42501` | Permission denied (direct SQL or internal routine) | 500, a programming error |

## 2. Read functions (public, granted to `vanguard_app`)

Paging: `p_limit` NULL → 50, allowed 1–500. `p_offset` NULL → 0, must be ≥ 0. Filter parameters: NULL means "any", and invalid values raise 22023. Search text: required, trimmed, at most 100 characters. `%` and `_` are matched literally, and a whole-number text also matches IDs.

| Function | Returns (columns) | Order | Route (Section 10) |
|---|---|---|---|
| `fn_get_dashboard_summary()` | total_transactions, assessed_transactions, suspicious_transactions (HIGH+CRITICAL), open_alerts (OPEN/UNDER_REVIEW/ESCALATED), high_critical_alerts (unresolved HIGH/CRITICAL), open_cases (OPEN/IN_PROGRESS), all BIGINT, exactly 1 row | — | `GET /` |
| `fn_get_recent_transactions(p_limit INTEGER)` | **TxRow** (below) | newest transaction_time, id | `GET /` |
| `fn_get_recent_alerts(p_limit INTEGER)` | **AlertRow** | newest created, id | `GET /` |
| `fn_get_risk_distribution()` | suspicion_level TEXT, level_order INTEGER, assessment_count BIGINT. Always 5 rows. | level_order | `GET /` |
| `fn_get_transactions(p_status TEXT, p_level TEXT, p_from TIMESTAMPTZ, p_to TIMESTAMPTZ, p_limit INTEGER, p_offset INTEGER)` | **TxRow** | newest first | `GET /transactions` |
| `fn_search_transactions(p_search TEXT, p_limit INTEGER, p_offset INTEGER)` | **TxRow**. Matches ID, reference_code, or sender/receiver account number. | newest first | `GET /transactions/search` |
| `fn_get_transaction_details(p_transaction_id BIGINT)` | transaction_id, reference_code, transaction_type, transaction_status, amount, currency_code, transaction_time, created_at, sender_account_id, sender_account_number, sender_customer_id, sender_customer_name, receiver_account_id, receiver_account_number, receiver_customer_id, receiver_customer_name, merchant_id, merchant_name, assessment_id, risk_score, suspicion_level, primary_pattern, recommended_action, assessment_version, assessed_at, assessment_notes, alert_id, alert_type, alert_severity, alert_status (earliest alert), alert_count. 0 or 1 row. | — | `GET /transactions/<id>` |
| `fn_get_transaction_signals(p_transaction_id BIGINT)` | signal_id, rule_id, rule_name, rule_type, signal_type, description, score_contribution, detected_at, evidence_summary | contribution desc | `GET /transactions/<id>` |
| `fn_get_alerts(p_status TEXT, p_severity TEXT, p_limit INTEGER, p_offset INTEGER)` | **AlertRow** | newest first | `GET /alerts` |
| `fn_search_alerts(p_search TEXT, p_limit INTEGER, p_offset INTEGER)` | **AlertRow**. Matches alert ID, transaction ID, title or alert_type. | newest first | `GET /alerts/search` |
| `fn_get_alert_details(p_alert_id BIGINT)` | alert_id, alert_type, severity, alert_status, title, description, created_at, resolved_at, updated_at, transaction_id, reference_code, amount, currency_code, transaction_time, sender_account_number, receiver_account_number, assessment_id, risk_score, suspicion_level, primary_pattern, assessment_version, case_id, case_status. 0 or 1 row. | — | `GET /alerts/<id>` |
| `fn_get_alert_evidence(p_alert_id BIGINT)` | evidence_id, evidence_type, description, evidence_data JSONB, recorded_by, recorded_by_name, created_at, source_transaction_id, source_reference_code, source_amount, source_currency_code, source_transaction_time, source_sender_account_number, source_receiver_account_number | evidence_id | `GET /alerts/<id>` |
| `fn_get_alert_status_history(p_alert_id BIGINT)` **(approved 21 Oct 2026)** | history_id, old_status, new_status, changed_at, changed_by, changed_by_name, reason | changed_at, history_id | `GET /alerts/<id>` |
| `fn_get_investigation_cases(p_status TEXT, p_priority TEXT, p_assigned_to BIGINT, p_limit INTEGER, p_offset INTEGER)` | **CaseRow** | newest opened first | `GET /cases` |
| `fn_get_case_details(p_case_id BIGINT)` | case_id, case_status, priority, case_summary, opened_at, closed_at, updated_at, alert_id, alert_title, alert_type, alert_severity, alert_status, transaction_id, reference_code, amount, currency_code, transaction_time, risk_score, suspicion_level, assigned_to, assigned_analyst_name, assigned_analyst_status. 0 or 1 row. | — | `GET /cases/<id>` |
| `fn_get_case_action_history(p_case_id BIGINT)` | action_id, action_type, remarks, previous_status, new_status, action_time, performed_by, performed_by_name | action_time, action_id | `GET /cases/<id>` |
| `fn_get_analysts(p_active_only BOOLEAN DEFAULT TRUE)` | analyst_id, full_name, email, role, department, status | full_name | `GET /alerts/<id>`, `GET /cases/<id>` (TRUE: form pick-lists); `GET /cases` (FALSE: filter list); `GET /analysts` (FALSE: list page, Prompt 4) |

- **TxRow** = transaction_id, reference_code, transaction_type, transaction_status, amount, currency_code, transaction_time, sender_account_id, sender_account_number, receiver_account_id, receiver_account_number, merchant_id, merchant_name, assessment_id, risk_score, suspicion_level, primary_pattern, assessment_version, assessed_at. The assessment columns are NULL when the transaction is unassessed.
- **AlertRow** = alert_id, alert_type, severity, alert_status, title, alert_created_at, resolved_at, alert_updated_at, transaction_id, amount, currency_code, transaction_time, sender_account_id, receiver_account_id, assessment_id, risk_score, suspicion_level, case_id, case_status.
- **CaseRow** = case_id, case_status, priority, case_summary, opened_at, closed_at, case_updated_at, alert_id, alert_title, alert_severity, alert_status, transaction_id, assigned_to, assigned_analyst_name, assigned_analyst_status.

### 2.1 Master-data read functions (approved 21 Oct 2026, P3-T0; `database/master_data.sql`)

| Function | Returns | Order | Route |
|---|---|---|---|
| `fn_get_customers(p_limit INTEGER, p_offset INTEGER)` | customer_id, full_name, email, phone, status, created_at, account_count | full_name | `GET /customers`; `GET /accounts` (all rows, pick-list) |
| `fn_get_accounts(p_customer_id BIGINT, p_limit INTEGER, p_offset INTEGER)` (NULL customer = all) | account_id, account_number, account_type, currency_code, balance, status, created_at, customer_id, customer_name | account_number | `GET /accounts`; `GET /transactions/new` (all rows, pick-list) |
| `fn_get_merchants(p_limit INTEGER, p_offset INTEGER)` | merchant_id, merchant_name, merchant_category, status, created_at | merchant_name | `GET /merchants`; `GET /transactions/new` (all rows, pick-list) |

`fn_get_risk_rules()` (optional in Section 9) is **not implemented**. Rule management is not approved (Section 20.3.7).

## 3. Write procedures (public, granted to `vanguard_app`)

| Procedure | IN parameters | OUT parameters (returned as one row) | Rules | Route |
|---|---|---|---|---|
| `sp_process_transaction` | p_sender_account_id BIGINT, p_receiver_account_id BIGINT, p_merchant_id BIGINT (nullable), p_amount NUMERIC, p_currency_code TEXT (NULL→'INR'), p_transaction_type TEXT, p_transaction_time TIMESTAMPTZ (NULL→now), p_status TEXT (NULL→'PENDING'), p_reference_code TEXT (**required**) | p_transaction_id BIGINT, p_replayed BOOLEAN, p_assessment_id BIGINT, p_risk_score NUMERIC(5,2), p_suspicion_level VARCHAR(20), p_alert_id BIGINT, p_alert_created BOOLEAN | Only **TRANSFER/PAYMENT** (else 0A000). Amount > 0 with ≤ 2 decimals. Accounts and merchant must exist. Only **COMPLETED** transactions are assessed; others return NULL score/level. **Replay:** same reference + same payload → existing result, `p_replayed = true`, nothing written. Same reference + different payload → 23505. **Never changes balances.** Flask must generate a unique reference per form submission. | `POST /transactions/new` |
| `sp_update_alert_status` | p_alert_id BIGINT, p_new_status TEXT, p_analyst_id BIGINT (nullable), p_remarks TEXT (nullable) | p_outcome TEXT ('UPDATED' / 'NO_CHANGE'), p_history_id BIGINT | Matrix: OPEN→{UNDER_REVIEW, ESCALATED, CLOSED}; UNDER_REVIEW→{ESCALATED, RESOLVED, CLOSED}; ESCALATED→{UNDER_REVIEW, RESOLVED, CLOSED}; RESOLVED→{UNDER_REVIEW, CLOSED}; CLOSED is final (55000). Same status → NO_CHANGE with no history. A real change updates the alert and appends `alert_status_history` atomically, works before any case exists, sets resolved_at on RESOLVED/CLOSED and clears it on reopen. With a case and an analyst it also appends an action (ALERT_ESCALATED or STATUS_CHANGED). | `POST /alerts/<id>/status` |
| `sp_create_investigation_case` | p_alert_id BIGINT, p_analyst_id BIGINT (opens the case and becomes the initial assignee; must be ACTIVE), p_priority TEXT, p_summary TEXT (nullable) | p_case_id BIGINT, p_created BOOLEAN | At most one case per alert. A repeat returns the existing case with `p_created = false` and writes nothing. Appends CASE_OPENED. The alert is locked, so concurrent requests are safe. | `POST /alerts/<id>/case` |
| `sp_assign_analyst` | p_case_id BIGINT, p_analyst_id BIGINT, p_performed_by BIGINT, p_remarks TEXT (nullable) | p_outcome TEXT ('ASSIGNED' / 'NO_CHANGE'), p_action_id BIGINT | The assignee must be ACTIVE (55000). The case must not be CLOSED (55000). Appends an action of type `OTHER`, because the schema has no ASSIGNED action type. | `POST /cases/<id>/assign` |
| `sp_add_investigation_action` | p_case_id BIGINT, p_analyst_id BIGINT, p_action_type TEXT, p_remarks TEXT (required) | p_action_id BIGINT | Allowed types: TRANSACTION_REVIEWED, EVIDENCE_ADDED, NOTE_ADDED, OTHER. Status-related types are written only by their dedicated procedures. Append-only. Allowed on closed cases. | `POST /cases/<id>/actions` |
| `sp_update_case_status` | p_case_id BIGINT, p_new_status TEXT, p_analyst_id BIGINT, p_remarks TEXT (nullable) | p_action_id BIGINT | Matrix: OPEN→{IN_PROGRESS, CLOSED}; IN_PROGRESS→{OPEN, CLOSED}; CLOSED is final. Same status is an error (55000). CLOSED sets closed_at and appends CASE_CLOSED; other changes append STATUS_CHANGED. **Never closes the alert.** | `POST /cases/<id>/status` |

### 3.1 Master-data procedures (approved 21 Oct 2026, P3-T0; `database/master_data.sql`)

| Procedure | IN parameters | OUT | Rules | Route |
|---|---|---|---|---|
| `sp_create_customer` | p_full_name TEXT (required, ≤ 150), p_email TEXT (optional, name@domain, ≤ 254, unique), p_phone TEXT (optional, ≤ 20) | p_customer_id BIGINT | Duplicate email → 23505 | `POST /customers` → 303 `/customers` |
| `sp_create_account` | p_customer_id BIGINT, p_account_number TEXT (≤ 34, unique), p_account_type TEXT (SAVINGS/CURRENT/BUSINESS/OTHER), p_currency_code TEXT (NULL→INR, 3 chars), p_opening_balance NUMERIC (NULL→0, ≥ 0, ≤ 2 decimals) | p_account_id BIGINT | The opening balance is set once at creation; **no routine ever changes it afterwards**. Unknown customer → P0002. | `POST /accounts` → 303 `/accounts?customer_id=` |
| `sp_create_analyst` | p_full_name TEXT, p_email TEXT (required, unique), p_role TEXT (NULL→AML_ANALYST), p_department TEXT | p_analyst_id BIGINT | Application record only; no passwords | `POST /analysts` → 303 `/analysts` |
| `sp_create_merchant` | p_merchant_name TEXT (≤ 150), p_merchant_category TEXT (≤ 80) | p_merchant_id BIGINT | — | `POST /merchants` → 303 `/merchants` |

There is no routine to update or deactivate master data (not approved).

Example (Psycopg 3):
```python
cur.execute("CALL public.sp_process_transaction(%s,%s,%s,%s,%s,%s,%s,%s,%s, NULL,NULL,NULL,NULL,NULL,NULL,NULL)",
            (sender, receiver, merchant, amount, currency, tx_type, tx_time, status, reference))
(transaction_id, replayed, assessment_id, risk_score, level, alert_id, alert_created) = cur.fetchone()
```

## 4. Internal routines (NOT granted to `vanguard_app`)

| Routine | Purpose |
|---|---|
| `sp_assess_transaction(IN p_transaction_id BIGINT, OUT p_assessment_id, OUT p_assessment_version, OUT p_risk_score, OUT p_suspicion_level, OUT p_alert_id, OUT p_alert_created)` | Evaluates enabled rules (one signal per rule). Score = LEAST(100, Σ weights of fired rules). Level comes from `fn_classify_risk_level`. Primary pattern = highest contribution, with ties broken Circular > Rapid > Amount > Relationships, or 'NONE'. The first run inserts the assessment. **A reassessment updates the same row, increments assessment_version and replaces its signals.** The transaction row is locked (`FOR UPDATE`). Then it applies the alert policy. Admin-only entry point for reassessment (owner decision). |
| `sp_generate_aml_alert(IN p_transaction_id BIGINT, IN p_assessment_id BIGINT, OUT p_alert_id, OUT p_alert_created)` | Creates **one** alert per assessment, only for HIGH/CRITICAL: alert_type = primary pattern, severity = level. Evidence = 1 TRANSACTION_RECORD row plus one row per related transaction for each fired rule (CIRCULAR_FLOW / RAPID_MOVEMENT / AMOUNT_ANOMALY / ACCOUNT_RELATIONSHIP), with details in evidence_data. An existing alert is returned **unchanged**. |
| `fn_classify_risk_level(NUMERIC)` | The only definition of the bands: NORMAL 0–19.99, LOW 20–39.99, MEDIUM 40–59.99, HIGH 60–79.99, CRITICAL 80–100. |
| `fn_evaluate_rule(BIGINT, BIGINT)` | Uniform result for one rule: evaluated, fired, contribution, description, summary, related IDs, details JSONB, note. |
| `fn_rule_circular`, `fn_rule_rapid`, `fn_rule_amount_history`, `fn_rule_relationships` | The four detectors (spec in audit P2-T0). |
| `fn_check_limit`, `fn_check_offset`, `fn_check_search` | Input validation for the read functions. |

## 5. Rule configuration in `VanGuard` (approved; `database/rule_config.sql`)

| rule_id | Rule | Weight | Threshold | Window (min) | Min history |
|---|---|---|---|---|---|
| 1 | Circular transaction (3 accounts) | 35 | — | 1440 | 0 |
| 2 | Rapid fund movement | 25 | 5 transactions | 60 | 0 |
| 3 | Unusual transaction amount | 20 | 3.0 × baseline | none (all history) | 5 |
| 4 | Unusual account relationships | 20 | 3 new counterparties | 1440 | 0 |

With these weights a single rule gives at most 35 (LOW). An alert needs ≥ 60, which takes at least two rules (e.g. circular + rapid = 60 HIGH). All four together give 100 (CRITICAL).

## 6. Recorded policies and remaining limits

1. **Transaction types:** TRANSFER and PAYMENT only. DEPOSIT/WITHDRAWAL/OTHER stay in the schema but are rejected by `sp_process_transaction` (0A000).
2. **Reassessment** never modifies, closes, reopens or deletes an existing alert. A level change is written into `assessment_notes`. Cases, actions, history and evidence are preserved.
3. **Alert creation** writes no initial history row. History records real transitions only.
4. **`updated_at`** is maintained by the procedures (alert, case). No triggers exist. `risk_rule.updated_at` has no procedure because rule management is not approved.
5. **`recommended_action`** is left NULL. No wording was approved.
6. **Master data:** RESOLVED in Prompt 3. Create and list routines were approved and implemented (§2.1, §3.1). Updating or deactivating customers, accounts, analysts or merchants is not approved.
7. **Analyst-authored evidence:** no Section 9 procedure inserts EVIDENCE rows written by analysts. `EVIDENCE_ADDED` is only an action-log entry. Existing evidence is never deleted.
8. **Evidence re-evaluation:** `sp_generate_aml_alert` re-runs the detectors within the same database transaction to list related transactions. In READ COMMITTED a concurrent insert could, in rare cases, add a related row that wasn't present when the signals were computed. This is acceptable for the prototype and documented here.
