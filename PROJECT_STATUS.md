# VanGuard — Project Status

_Last updated: 2026-10-21. Master Prompt 1 complete._

## Environment
- PostgreSQL 18.6, localhost:5432. Application database: **`VanGuard`** (mixed case; use the exact name).
- Admin connection: `postgres` via `%APPDATA%\postgresql\pgpass.conf` (outside the repo). No runtime app role exists yet (Prompt 2).
- Git: local repo on `main`. Identity `ShivSamarpanK`. **No remote, nothing pushed.**

## Task matrix — Master Prompt 1

| ID | Task | Status | Evidence |
|---|---|---|---|
| P1-T1 | Repo/Git/DB inspection, gap report | PASS | Audit P1-T1, P1-T1b |
| P1-T2 | 13-table `schema.sql` (approved rebuild of empty legacy `VanGuard` schema) | PASS | Audit P1-T2-EXEC. V1–V5 diffs = 0 rows |
| P1-T3 | Integrity rules + Section 7 indexes (+ alert-history index) | PASS | V3/V4/V5/V6/V6b = 0 rows. 113/113 disposable tests |
| P1-T4 | Approved basic views (4) | PASS | V7 = 0 rows. V9 empty-data behaviour verified |
| P1-T5 | Routine contract (all PLANNED) | PASS (document) | `DATABASE_ROUTINE_CONTRACT.md` |
| P1-T6 | Verification + handoff | PASS | V8: 0 rows in all 13 tables. V10: 0 routines/triggers |

## Verified facts
- Exactly 13 approved tables, 108 attributes, 13 PK, 10 UNIQUE, 19 FK (all ON DELETE RESTRICT), 33 CHECK, 14 secondary indexes, 4 views.
- The application database contains **zero rows**: no demo, seed or test data. `RISK_RULE` is empty pending approved parameters.
- No routines or triggers exist, so nothing can mutate `account.balance` yet.

## Not verified / out of scope so far
- Routine-level behaviour (assessment, alerts, history writes, balance invariance through procedures): Prompt 2.
- Runtime role permissions and denial tests: Prompt 2.
- Flask/backend: Prompt 3. Frontend: not approved.

## Pending owner decisions (block parts of Prompt 2)
1. **Transaction-type workflow** (DEPOSIT/WITHDRAWAL/OTHER counterparty convention): UNDECIDED. Dependent paths are BLOCKED.
2. **RISK_RULE parameters** (weights, thresholds, time windows, minimum history) for the 4 rules. Nothing will be invented.
3. **Alert status transition matrix** for `sp_update_alert_status`.
4. **Case status transition matrix** for `sp_update_case_status` (e.g. whether reopen is allowed).
5. **Existing alert after reassessment upgrade/downgrade** (severity/status handling). The current rule is "no silent change".
6. Approve `fn_get_alert_status_history(p_alert_id BIGINT)` (contract §2.1).
7. **`updated_at` maintenance**: set in procedures, or an explicitly designed trigger.
8. **Dashboard "suspicious" definition** for `fn_get_dashboard_summary`.
9. SECURITY INVOKER vs DEFINER model for routines (agent to propose in Prompt 2).

## Decisions already approved (21 Oct 2026)
- ALERT_STATUS_HISTORY: transitions only (no initial OPEN row), `reason` optional, no-op rows rejected.
- Duplicate-alert policy: `UNIQUE(assessment_id, alert_type)`.
- Basic reporting views created.
- Rebuild of the empty legacy `VanGuard` schema (backup taken first).

## Next safe step
Master Prompt 2 (PL/pgSQL business engine). Resolve decisions 1–5 first, or Prompt 2 will mark those parts BLOCKED.
