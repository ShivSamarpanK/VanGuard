

import logging
import re
from contextlib import contextmanager

import psycopg
from psycopg.rows import dict_row

log = logging.getLogger(__name__)


FUNCTION = "function"
PROCEDURE = "procedure"

ROUTINES = {

    "fn_get_dashboard_summary":    (FUNCTION, 0, 0),
    "fn_get_recent_transactions":  (FUNCTION, 1, 0),
    "fn_get_recent_alerts":        (FUNCTION, 1, 0),
    "fn_get_risk_distribution":    (FUNCTION, 0, 0),
    "fn_get_transactions":         (FUNCTION, 6, 0),
    "fn_search_transactions":      (FUNCTION, 3, 0),
    "fn_get_transaction_details":  (FUNCTION, 1, 0),
    "fn_get_transaction_signals":  (FUNCTION, 1, 0),
    "fn_get_alerts":               (FUNCTION, 4, 0),
    "fn_search_alerts":            (FUNCTION, 3, 0),
    "fn_get_alert_details":        (FUNCTION, 1, 0),
    "fn_get_alert_evidence":       (FUNCTION, 1, 0),
    "fn_get_alert_status_history": (FUNCTION, 1, 0),
    "fn_get_investigation_cases":  (FUNCTION, 5, 0),
    "fn_get_case_details":         (FUNCTION, 1, 0),
    "fn_get_case_action_history":  (FUNCTION, 1, 0),
    "fn_get_analysts":             (FUNCTION, 1, 0),

    "fn_get_customers":            (FUNCTION, 2, 0),
    "fn_get_accounts":             (FUNCTION, 3, 0),
    "fn_get_merchants":            (FUNCTION, 2, 0),

    "sp_process_transaction":       (PROCEDURE, 9, 7),
    "sp_update_alert_status":       (PROCEDURE, 4, 2),
    "sp_create_investigation_case": (PROCEDURE, 4, 2),
    "sp_assign_analyst":            (PROCEDURE, 4, 2),
    "sp_add_investigation_action":  (PROCEDURE, 4, 1),
    "sp_update_case_status":        (PROCEDURE, 4, 1),

    "sp_create_customer":           (PROCEDURE, 3, 1),
    "sp_create_account":            (PROCEDURE, 5, 1),
    "sp_create_analyst":            (PROCEDURE, 4, 1),
    "sp_create_merchant":           (PROCEDURE, 2, 1),
}

ROUTINE_INPUT_TYPES = {
    "sp_process_transaction": ("BIGINT", "BIGINT", "BIGINT", "NUMERIC", "TEXT", "TEXT", "TIMESTAMPTZ", "TEXT", "TEXT"),
    "sp_update_alert_status": ("BIGINT", "TEXT", "BIGINT", "TEXT"),
    "sp_create_investigation_case": ("BIGINT", "BIGINT", "TEXT", "TEXT"),
    "sp_assign_analyst": ("BIGINT", "BIGINT", "BIGINT", "TEXT"),
    "sp_add_investigation_action": ("BIGINT", "BIGINT", "TEXT", "TEXT"),
    "sp_update_case_status": ("BIGINT", "TEXT", "BIGINT", "TEXT"),
    "sp_create_customer": ("TEXT", "TEXT", "TEXT"),
    "sp_create_account": ("BIGINT", "TEXT", "TEXT", "TEXT", "NUMERIC"),
    "sp_create_analyst": ("TEXT", "TEXT", "TEXT", "TEXT"),
    "sp_create_merchant": ("TEXT", "TEXT"),
}


def _build_sql(name, kind, in_count, out_count):

    if not re.fullmatch(r"(fn|sp)_[a-z_]+", name):
        raise ValueError(f"Unsafe routine name in allowlist: {name!r}")
    input_types = ROUTINE_INPUT_TYPES.get(name, ())
    if input_types and len(input_types) != in_count:
        raise ValueError(f"Routine {name!r} input type count does not match its allowlist entry")
    placeholders = [
        f"%s::{input_types[index]}" if input_types else "%s"
        for index in range(in_count)
    ]
    if kind == FUNCTION:
        return f"SELECT * FROM public.{name}({', '.join(placeholders)})"

    return f"CALL public.{name}({', '.join(placeholders + ['NULL'] * out_count)})"


_SQL = {name: _build_sql(name, *spec) for name, spec in ROUTINES.items()}


KNOWN_ERRORS = {
    "22023": 400,
    "0A000": 400,
    "P0002": 404,
    "55000": 409,
    "23505": 409,
}


class DatabaseError(Exception):


    def __init__(self, message, status, sqlstate=None):
        super().__init__(message)
        self.message = message
        self.status = status
        self.sqlstate = sqlstate


def _translate(error):

    sqlstate = getattr(error, "sqlstate", None)
    if sqlstate in KNOWN_ERRORS:
        return DatabaseError(error.diag.message_primary, KNOWN_ERRORS[sqlstate], sqlstate)

    log.error("Unexpected database error (SQLSTATE %s): %s", sqlstate, error)
    if isinstance(error, psycopg.OperationalError):
        return DatabaseError("The database is not available right now.", 503, sqlstate)
    return DatabaseError("A database error occurred. Please try again.", 500, sqlstate)


class RoutineSession:


    def __init__(self, connection):
        self._conn = connection

    def _execute(self, name, expected_kind, args):
        spec = ROUTINES.get(name)
        if spec is None:
            raise ValueError(f"Routine {name!r} is not in the approved allowlist")
        kind, in_count, _ = spec
        if kind != expected_kind:
            raise ValueError(f"Routine {name!r} is a {kind}, not a {expected_kind}")
        if len(args) != in_count:
            raise ValueError(f"Routine {name!r} takes {in_count} argument(s), got {len(args)}")
        try:
            with self._conn.cursor() as cur:
                cur.execute(_SQL[name], args)
                return cur.fetchall()
        except psycopg.Error as error:
            raise _translate(error) from error

    def read(self, name, *args):

        return self._execute(name, FUNCTION, args)

    def read_one(self, name, *args):

        rows = self.read(name, *args)
        return rows[0] if rows else None

    def call(self, name, *args):

        return self._execute(name, PROCEDURE, args)[0]


@contextmanager
def open_session(conninfo):


    try:
        connection = psycopg.connect(**conninfo, row_factory=dict_row)
    except psycopg.Error as error:
        raise _translate(error) from error
    try:
        with connection:
            yield RoutineSession(connection)
    finally:
        connection.close()
