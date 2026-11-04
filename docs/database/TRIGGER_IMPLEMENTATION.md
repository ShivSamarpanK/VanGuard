# Permanent Business-Rule Triggers

## Implemented triggers

| Trigger | Table | Timing and event | Trigger function |
|---|---|---|---|
| `trg_alert_status_history` | `public.aml_alert` | `AFTER UPDATE OF alert_status`, each row | `public.fn_record_alert_status_history()` |
| `trg_investigation_action_immutable` | `public.investigation_action` | `BEFORE UPDATE OR DELETE`, each row | `public.fn_reject_investigation_action_change()` |

## Business rules

`trg_alert_status_history` inserts one row into `public.alert_status_history` when
`OLD.alert_status IS DISTINCT FROM NEW.alert_status`. It records the alert ID,
old status, new status, and database timestamp. Updates that do not change the
status do not create history rows.

The existing `sp_update_alert_status` validates the alert, analyst, requested
status, and transition before updating `aml_alert`. It passes its validated
analyst ID and remarks through transaction-local settings so the trigger can
preserve the existing attribution. A direct authorized database update that does
not provide this context is recorded with `changed_by = NULL`; no analyst is
invented. The procedure retains its signature and returns the history ID
created by the trigger.

`trg_investigation_action_immutable` rejects every update and delete of an
existing investigation action with SQLSTATE `55000` and the message:

> Investigation actions are immutable. Existing investigation history cannot be modified or deleted.

Insert operations remain valid, so `sp_add_investigation_action` and the
existing case workflow continue to create audit records normally.

## Installation

Run the repeatable installation script as the database owner or an administrator
after `schema.sql` and `procedures.sql`:

```sh
psql -U postgres -d VanGuard -v ON_ERROR_STOP=1 -f database/triggers.sql
```

The script uses `CREATE OR REPLACE FUNCTION` and `DROP TRIGGER IF EXISTS` before
creating each trigger. It does not drop data, tables, procedures, or the
database.

## Verification tests

The integration suite verifies:

1. `OPEN` to `UNDER_REVIEW` creates exactly one history row with the correct
   old/new statuses and reason.
2. Repeating the same status and changing unrelated alert columns do not add
   history rows.
3. `sp_add_investigation_action` inserts successfully.
4. Direct update and delete attempts against an investigation action fail, and
   the original row remains unchanged.
5. Existing transaction, assessment, alert, case, assignment, and rollback
   workflows continue to operate.

Live database verification is recorded below after installation:

- Trigger catalog query: **PASS** — both triggers are registered in `public`.
- Transactional trigger behavior checks: **PASS** — one status-history row,
  no-change protection, attribution, and rejected update/delete operations.
- Integration tests: **PASS** — `python -m unittest discover -s tests -v`
  completed with **27/27 OK**.
- Database catalog regression queries: **PASS** — `database/test_queries.sql`
  completed with exit code 0.

## AML pipeline impact

The triggers do not evaluate AML rules, calculate risk scores, generate alerts,
or modify transaction processing. The existing pipeline remains:

`sp_process_transaction()` -> `sp_assess_transaction()` -> `RISK_SIGNAL` /
`RISK_ASSESSMENT` -> `sp_generate_aml_alert()` -> `AML_ALERT` -> investigation.
