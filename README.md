# VanGuard — AML Transaction Investigation System

An academic, database-driven prototype. PostgreSQL stores financial transactions, checks each completed transaction against four suspicious-pattern rules, scores it from 0 to 100, raises alerts with evidence for HIGH/CRITICAL risk, and lets analysts manage investigation cases.

> A pattern match is an indicator for review, **not proof of money laundering**. This is not a production banking or compliance system.

**Current state:** the database, PL/pgSQL engine, Flask backend and the server-rendered HTML frontend (Jinja, plain CSS, minimal vanilla JS) are built and tested.

## Architecture

```
Browser ─HTTP─▶ Flask route (app.py) ─▶ db.py allowlist ─Psycopg 3─▶ PL/pgSQL function / procedure ─▶ tables
```

- Flask contains **no SQL**. `db.py` can only call 30 approved routines, by name, with parameters.
- Flask connects as `vanguard_app`. That role can only `EXECUTE` those 30 routines, so any direct table or view access is refused by PostgreSQL itself.
- All AML rules, scoring, alert policy, status transitions and validation live in PL/pgSQL.
- Monitoring only: no routine ever changes an account balance.

| Rule | Fires when (approved settings) | Weight |
|---|---|---|
| Circular | the transfer A→B closes a cycle A→B→C→A within 24 h | 35 |
| Rapid movement | the sender made ≥ 5 completed outgoing transfers within 60 min | 25 |
| Amount anomaly | the amount is ≥ 3× the sender's earlier average (needs ≥ 5 earlier transactions) | 20 |
| Unusual relationships | the sender paid ≥ 3 new counterparties within 24 h | 20 |

Score bands: NORMAL 0–19, LOW 20–39, MEDIUM 40–59, **HIGH 60–79, CRITICAL 80–100**. Only HIGH and CRITICAL create alerts.

## Repository layout

| Path | Purpose |
|---|---|
| `app.py`, `db.py`, `config.py` | Flask app (routes), routine-only DB access, configuration |
| `templates/`, `static/css/style.css`, `static/js/main.js` | Jinja pages (one per screen + `base.html`, `_macros.html`, `error.html`), the single stylesheet, optional JS (confirm on CLOSED, no double submit) |
| `requirements.txt`, `.env.example` | Flask, Psycopg 3, python-dotenv; configuration keys |
| `database/schema.sql`, `views.sql` | 13 tables, constraints, indexes; 4 internal reporting views |
| `database/functions.sql`, `procedures.sql`, `master_data.sql` | Rule detectors, read functions, business and master-data procedures |
| `database/permissions.sql` | `vanguard_owner` / `vanguard_app` roles, ownership, grants |
| `database/rule_config.sql` | The 4 approved rule settings (configuration, not demo data) |
| `database/test_*.sql`, `tests/` | Verification and test suites (see below) |
| `IMPLEMENTATION_AUDIT.md`, `PROJECT_STATUS.md`, `DATABASE_ROUTINE_CONTRACT.md`, `FRONTEND_HANDOFF.md` | Audit log, status, routine contract, frontend specification |

## Setup

Requirements: PostgreSQL 18, Python 3.12.

1. **Create the database** as an admin user. The name is case-sensitive: `VanGuard`.
   ```sh
   createdb -U postgres VanGuard
   for f in schema views functions procedures master_data permissions rule_config; do
     psql -U postgres -d VanGuard -v ON_ERROR_STOP=1 -f database/$f.sql
   done
   ```
2. **Give the runtime role a password.** Never commit it.
   ```sh
   psql -U postgres -d VanGuard -c "\password vanguard_app"
   ```
3. **Configure and run Flask:**
   ```sh
   pip install -r requirements.txt
   cp .env.example .env        # fill in VANGUARD_DB_PASSWORD and VANGUARD_SECRET_KEY
   python app.py               # http://127.0.0.1:5000/
   ```

The application database starts **empty**, and no sample data is ever loaded; every page shows a real empty state until records exist. Suggested order in the browser: **Customers → Accounts → Analysts** (and optionally Merchants), then **Record transaction**. Alerts appear by themselves for HIGH/CRITICAL assessments; open a case from the alert page.

## Routes

| Method & path | Routine(s) |
|---|---|
| `GET /` | fn_get_dashboard_summary, fn_get_recent_transactions, fn_get_recent_alerts, fn_get_risk_distribution |
| `GET /transactions`, `/transactions/search?q=`, `/transactions/<id>` | fn_get_transactions, fn_search_transactions, fn_get_transaction_details + fn_get_transaction_signals |
| `GET /transactions/new` (form) | fn_get_accounts, fn_get_merchants (pick-lists; a fresh one-time `reference_code` per form) |
| `POST /transactions/new` | sp_process_transaction (TRANSFER/PAYMENT only; `reference_code` required, so a repeat submit is a harmless replay) |
| `GET /alerts`, `/alerts/search?q=`, `/alerts/<id>` | fn_get_alerts, fn_search_alerts, fn_get_alert_details + fn_get_alert_evidence + fn_get_alert_status_history + fn_get_analysts |
| `POST /alerts/<id>/status`, `/alerts/<id>/case` | sp_update_alert_status, sp_create_investigation_case |
| `GET /cases`, `/cases/<id>` | fn_get_investigation_cases + fn_get_analysts (filter list), fn_get_case_details + fn_get_case_action_history + fn_get_analysts |
| `POST /cases/<id>/assign`, `/actions`, `/status` | sp_assign_analyst, sp_add_investigation_action, sp_update_case_status |
| `GET/POST /customers`, `/accounts`, `/merchants`, `/analysts` | fn_get_customers / sp_create_customer; fn_get_accounts + fn_get_customers (pick-list) / sp_create_account; fn_get_merchants / sp_create_merchant; fn_get_analysts / sp_create_analyst |

GET routes render HTML. POSTs redirect (303) with a flash message. A POST rejected with 400/404/409 shows its page again with the database's error message and the user's input kept; 404/500/503 get a plain error page (never a stack trace). Every POST form carries the session CSRF token.

Full signatures, outputs and error codes are in `DATABASE_ROUTINE_CONTRACT.md`.

## Tests

All tests that write data run in **disposable** `vanguard_test_*` databases, which are created and dropped automatically. The application database is never used for fixtures.

| Command | What it checks |
|---|---|
| `python -m unittest discover -s tests -v` | Flask routes end-to-end as `vanguard_app`: empty states, CSRF, validation, master data, HIGH/CRITICAL alerts, replay, blocked types, alert history, cases, reassessment, rollback, paging, balances, grants and allowlist, plus the HTML layer: empty-state sentences, every form posts to a real POST route with the CSRF token, every link resolves, failed forms keep input, no external or data-loading JS (27 tests). Needs admin access through pgpass or `VANGUARD_TEST_ADMIN_PASSWORD`. |
| `database/test_engine_disposable.sql` | PL/pgSQL engine: rules, score boundaries, reassessment, rollback, permissions (163 checks). Install all SQL files into a `vanguard_test_*` DB first. |
| `database/test_integrity_disposable.sql` | Schema constraints (113 checks), on a `vanguard_test_*` DB with schema and views only. |
| `psql -U postgres -d VanGuard -f database/test_queries.sql` | Read-only catalog verification of the live schema against the specification. |
| `psql -U vanguard_app -d VanGuard -f database/test_runtime_role.sql` | Read-only runtime-role check on the live DB: allowed routines work, direct SQL is denied (45 checks). |

## Limitations

- No authentication: the acting analyst is chosen in forms (prototype limitation, Section 12).
- Analysts cannot add their own EVIDENCE rows, and reassessment has no button (both need routines that are not approved).
- Pick-lists load every account/customer/merchant (in pages of 500); fine for a prototype, slow for very large data.
- Only TRANSFER and PAYMENT transactions are processed. DEPOSIT, WITHDRAWAL and OTHER are rejected until a workflow is decided.
- Reassessment is an internal, admin-only procedure. Master data can be created but not edited or deactivated.
