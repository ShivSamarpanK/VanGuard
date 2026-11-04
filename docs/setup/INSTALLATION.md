# Installation

## Requirements

- PostgreSQL 18
- Python 3.12
- Access to an administrator PostgreSQL account for installing the schema and routines

## Database setup

Create the case-sensitive `VanGuard` database, then install the SQL files in dependency order:

```sh
createdb -U postgres VanGuard
for f in schema views functions procedures triggers master_data permissions rule_config; do
  psql -U postgres -d VanGuard -v ON_ERROR_STOP=1 -f database/$f.sql
done
```

Set a password for the restricted runtime role:

```sh
psql -U postgres -d VanGuard -c "\password vanguard_app"
```

## Python setup

Install the pinned dependencies:

```sh
pip install -r requirements.txt
```

Copy `.env.example` to `.env` and provide `VANGUARD_DB_PASSWORD` and `VANGUARD_SECRET_KEY`. Keep `.env` local and never commit it.
