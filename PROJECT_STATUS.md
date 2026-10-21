# VanGuard — Project Status

_Last updated: 2026-10-21. Master Prompt 3 complete. Frontend NOT started (awaiting approval)._

## Environment
- PostgreSQL 18.6, localhost:5432. Application database: **`VanGuard`** (mixed case).
- Admin: `postgres` through `%APPDATA%\postgresql\pgpass.conf` (outside the repo).
- Runtime role **`vanguard_app`**: EXECUTE on 30 routines only. Its password is in pgpass and the local `.env` (git-ignored).
- Owner role `vanguard_owner` (NOLOGIN) owns all 13 tables, 4 views and 41 routines.
- Python 3.12.10, Flask 3.1.3, psycopg 3.3.6 (binary), python-dotenv 1.2.3.
- Git: local `main`, identity `ShivSamarpanK`. **No remote, nothing pushed.**

## Install order
`schema` → `views` → `functions` → `procedures` → `master_data` → `permissions` → `rule_config` (all `database/*.sql`, `psql -v ON_ERROR_STOP=1`).

## Task matrix

| ID | Task | Status | Evidence |
|---|---|---|---|
| P1 | Schema, integrity, indexes, views | PASS | catalog diffs 0 (re-run in P3-T0 and after migration); integrity 113/113 |
| P2 | PL/pgSQL engine, read functions, permissions | PASS | engine 163/163 (re-run in P3 with master_data); races PASS |
| P3-T0 | Re-verification + decisions | PASS | audit P3-T0 |
| P3-T1 | Backend setup (config, db, app, requirements, .env.example, .gitignore) | PASS | audit P3-T1 |
| P3-T2 | Routine-only access (allowlist = grants) | PASS | integration tests (allowlist, source scan, denied SQL) |
| P3-T3 | Section 10 routes (+ approved master-data routes) | PASS | 22/22 integration tests |
| P3-T3b | Master-data routines (approved) applied to VanGuard | PASS | runtime-role 45/45; V10 inventory diff 0 |
| P3-T4 | No-demo policy | PASS | live read-only smoke: zeros/empty; 0 business rows |
| P3-T5 | Integration tests (Flask test client, disposable DB) | PASS | **22/22** |
| P3-T6 | Frontend handoff document | DONE (doc only) | `FRONTEND_HANDOFF.md` |
| P3-T7 | Audit, status, contract, README | DONE | this file, audit, contract, README |
| Frontend | HTML/CSS/Jinja/JS | **NOT STARTED: needs owner approval** | — |

## Verified facts (VanGuard, 21 Oct 2026)
- 13 tables, 4 views, 41 routines (30 granted), 0 triggers. Every catalog diff is empty.
- **0 business rows.** `risk_rule` holds the 4 approved configuration rows.
- The Flask app on the real `.env` returns genuine empty states (dashboard zeros, empty lists, 404 for unknown IDs).

## Not verified
- Browser/visual/UI behaviour: there is no frontend.
- Real-world usage with real records (the DB is intentionally empty).

## Open items for the owner
1. **Approve the frontend phase** (spec in `FRONTEND_HANDOFF.md`). This includes `GET /transactions/new` (form page) and where the "Add analyst" form lives.
2. Analyst-authored evidence: no routine adds EVIDENCE rows written by analysts (`EVIDENCE_ADDED` is only an action-log entry).
3. Reassessment stays internal/admin-only; a UI trigger needs approval.
4. Editing/deactivating master data (e.g. marking an analyst INACTIVE) has no routine; not approved.
5. `recommended_action` stays NULL unless wording is approved.
6. DEPOSIT/WITHDRAWAL/OTHER processing: rejected by design until a workflow is decided.
7. No authentication: the analyst ID is supplied in forms (prototype limitation).

## Next safe step
Owner reviews `FRONTEND_HANDOFF.md` and approves (or adjusts) the frontend phase. Before building, re-run `python -m unittest discover -s tests -v`, `test_queries.sql` (admin) and `test_runtime_role.sql` (as vanguard_app).
