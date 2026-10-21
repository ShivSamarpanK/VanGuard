# VanGuard — Project Status

_Last updated: 2026-10-21. Master Prompt 2 complete._

## Environment
- PostgreSQL 18.6, localhost:5432. Application database: **`VanGuard`** (mixed case; use the exact name).
- Admin connection: `postgres` through `%APPDATA%\postgresql\pgpass.conf` (outside the repo).
- Runtime role: **`vanguard_app`** (LOGIN, EXECUTE on 23 routines only). Its password is stored only in that pgpass file and must be copied into Prompt 3's local `.env`, never into Git.
- Owner role: `vanguard_owner` (NOLOGIN). It owns all VanGuard objects.
- Git: local repo on `main`. Identity `ShivSamarpanK`. **No remote, nothing pushed.**

## Install order (fresh database)
`schema.sql` → `views.sql` → `functions.sql` → `procedures.sql` → `permissions.sql` → `rule_config.sql`, each with `psql -v ON_ERROR_STOP=1 -f`.

## Task matrix

| ID | Task | Status | Evidence |
|---|---|---|---|
| P1-T1…T6 | Schema, integrity, indexes, views, contract | PASS (re-verified in P2-T0; integrity suite 113/113 re-run) | Audit P1-*, P2-T0, P2-T6 |
| P2-T0 | Re-verification + owner decisions | PASS | Audit P2-T0 |
| P2-T1 | Four AML rules | PASS | engine suite (R1–R4 tests) |
| P2-T2 | Scoring, bands, reassessment, locking | PASS | engine suite + 2-session race |
| P2-T3 | 8 procedures (6 public, 2 internal) | PASS | engine suite + races + rollback tests |
| P2-T4 | 17 read functions | PASS | engine suite + runtime-role test |
| P2-T5 | Roles, ownership, grants, denials | PASS | engine suite PERM tests + 38/38 real-login test on VanGuard |
| P2-T6 | Disposable test runs, handoff docs | PASS | 163/163 engine tests; `test_queries.sql` diffs = 0 on VanGuard |

## Verified facts (VanGuard)
- 13 tables, 4 views, 26 functions (9 internal + 17 public), 8 procedures (2 internal + 6 public), 0 triggers.
- 0 business rows. `risk_rule` holds the 4 approved configuration rows (35/25/20/20).
- `vanguard_app` can execute exactly the 23 approved routines. Any direct table/view SQL, internal routine, sequence use or CREATE is denied.
- No routine changes `account.balance` (verified per account in the engine suite).

## Not verified / out of scope
- Flask/Psycopg integration and HTTP routes: Prompt 3.
- Frontend / browser tests: not approved.

## Open items for the owner (affect Prompt 3)
1. **No master-data routines (blocks a real end-to-end run).** Section 9 has no procedure to create customers, accounts, merchants or analysts, and the application DB is (correctly) empty. Options:
   - an admin enters real/authorized records through pgAdmin;
   - approve new procedures, e.g. `sp_create_customer` / `sp_create_account` / `sp_create_analyst`;
   - keep end-to-end testing in disposable DBs only.

   Until this is decided, `sp_process_transaction` in VanGuard will always reject (account not found).
2. **Analyst-authored evidence:** Section 9 has no procedure to add an EVIDENCE row written by an analyst (`EVIDENCE_ADDED` is only an action-log entry). Decide whether one is needed.
3. **Reassessment entry point:** `sp_assess_transaction` is internal (admin only, per decision). A future UI button needs a separate approval.
4. **`recommended_action`** stays NULL unless wording is approved.
5. Optional `fn_get_risk_rules` and rule management: not implemented, not approved.
6. **Transaction types** DEPOSIT/WITHDRAWAL/OTHER: rejected by design (TRANSFER/PAYMENT only). Revisit only if the scope changes.

## Decisions approved (21 Oct 2026)
- Prompt 1: transitions-only alert history; optional reason; `UNIQUE(assessment_id, alert_type)`; basic views; rebuild of the empty legacy schema.
- Prompt 2 (audit P2-T0):
  - rule spec and weights 35/25/20/20 with configuration rows inserted;
  - TRANSFER/PAYMENT only; COMPLETED-only assessment; required reference_code replay key;
  - alert and case transition matrices; reassessment never touches alerts, one alert per assessment;
  - `fn_get_alert_status_history` approved; suspicious = HIGH+CRITICAL; assess/alert procedures internal-only.

## Next safe step
Master Prompt 3 (Flask backend). Resolve open item 1 first if a working end-to-end flow on the real DB is expected. Prompt 3 should re-run `database/test_queries.sql` (as admin) and `database/test_runtime_role.sql` (as `vanguard_app`) before trusting this file.
