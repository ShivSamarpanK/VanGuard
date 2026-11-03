# VanGuard

VanGuard is an academic, database-driven AML transaction investigation system. PostgreSQL stores transactions, evaluates four suspicious-pattern rules, scores risk from 0 to 100, creates HIGH/CRITICAL alerts with evidence, and lets analysts manage investigation cases.

> A pattern match is an indicator for review, not proof of money laundering. This is not a production banking or compliance system.

## Features

- Rule-based detection for circular transfers, rapid movement, amount anomalies, and unusual relationships.
- Deterministic NORMAL through CRITICAL risk scoring.
- Alert evidence, status history, cases, analyst assignment, and investigation actions.
- Flask-rendered pages with CSRF protection and empty-state handling.
- Routine-only application database access enforced by PostgreSQL permissions.
- Disposable-database integration and SQL verification tests.

## Technology stack

Python 3.12, Flask 3.1, Psycopg 3, PostgreSQL 18, PL/pgSQL, Jinja, CSS, minimal vanilla JavaScript, and `python-dotenv`.

## Architecture

```text
Browser -> frontend assets -> Flask (backend/app.py)
        -> backend/db.py -> approved PostgreSQL routines -> database tables
```

Flask performs input-shape validation and rendering. Business rules, scoring, state transitions, and persistence are implemented in PostgreSQL routines. The runtime role can execute approved routines but cannot access application tables directly.

## Folder structure

```text
backend/       Flask application, configuration, and database gateway
frontend/      Jinja templates, CSS, and browser JavaScript
database/      PostgreSQL schema, routines, permissions, and SQL tests
tests/         Python integration tests
docs/          Detailed project, database, development, and setup documentation
README.md      Main project entry point
```

## Installation

Requirements: PostgreSQL 18 and Python 3.12.

1. Create the case-sensitive database:

   ```sh
   createdb -U postgres VanGuard
   ```

2. Install the SQL files in this order:

   ```sh
   for f in schema views functions procedures master_data permissions rule_config; do
     psql -U postgres -d VanGuard -v ON_ERROR_STOP=1 -f database/$f.sql
   done
   ```

3. Set a password for `vanguard_app` and install Python dependencies:

   ```sh
   psql -U postgres -d VanGuard -c "\password vanguard_app"
   pip install -r requirements.txt
   ```

4. Copy `.env.example` to `.env` and set `VANGUARD_DB_PASSWORD` and `VANGUARD_SECRET_KEY`.

Detailed setup instructions are in [INSTALLATION.md](docs/setup/INSTALLATION.md).

## Running the application

From the repository root:

```sh
python -m backend.app
```

Open <http://127.0.0.1:5000/>. The database starts empty; create customers, accounts, analysts, and optional merchants before recording transactions.

See [RUNNING_THE_PROJECT.md](docs/setup/RUNNING_THE_PROJECT.md) for the workflow and verification commands.

## Documentation

- [RDBMS master plan](docs/project/RDBMS_MASTER_PLAN.md)
- [Project status](docs/project/PROJECT_STATUS.md)
- [Database routine contract](docs/database/DATABASE_ROUTINE_CONTRACT.md)
- [Implementation audit](docs/development/IMPLEMENTATION_AUDIT.md)
- [Frontend handoff](docs/development/FRONTEND_HANDOFF.md)
- [Documentation notes](docs/project/README_NOTES.md)

## Tests

```sh
python -m unittest discover -s tests -v
```

SQL verification scripts are in `database/`. Tests that write data use disposable `vanguard_test_*` databases and never use the application database for fixtures.
