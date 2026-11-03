"""VanGuard database access: approved PostgreSQL routines ONLY.

This module is the single place where Flask talks to PostgreSQL. It can do
exactly two things:

    session.read("fn_name", arg1, arg2, ...)   -> SELECT * FROM public.fn_name(%s, ...)
    session.call("sp_name", arg1, arg2, ...)   -> CALL public.sp_name(%s, ..., NULL, ...)

Both only accept routine names from the fixed ROUTINES allowlist below, which
mirrors the grants in database/permissions.sql. The SQL text is built once,
from that allowlist, when the module is imported; request data is only ever
passed as query parameters. There is deliberately no way to run any other SQL.
"""

import logging
import re
from contextlib import contextmanager

import psycopg
from psycopg.rows import dict_row

log = logging.getLogger(__name__)

# ---------------------------------------------------------------------------
# Allowlist: routine name -> (kind, number of IN parameters, number of OUT parameters)
# Source of truth: docs/database/DATABASE_ROUTINE_CONTRACT.md.
# ---------------------------------------------------------------------------
FUNCTION = "function"
PROCEDURE = "procedure"

ROUTINES = {
    # Read functions (Section 9.1)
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
    # Master-data read functions (approved P3-T0)
    "fn_get_customers":            (FUNCTION, 2, 0),
    "fn_get_accounts":             (FUNCTION, 3, 0),
    "fn_get_merchants":            (FUNCTION, 2, 0),
    # Write procedures (Section 9.2)
    "sp_process_transaction":       (PROCEDURE, 9, 7),
    "sp_update_alert_status":       (PROCEDURE, 4, 2),
    "sp_create_investigation_case": (PROCEDURE, 4, 2),
    "sp_assign_analyst":            (PROCEDURE, 4, 2),
    "sp_add_investigation_action":  (PROCEDURE, 4, 1),
    "sp_update_case_status":        (PROCEDURE, 4, 1),
    # Master-data procedures (approved P3-T0)
    "sp_create_customer":           (PROCEDURE, 3, 1),
    "sp_create_account":            (PROCEDURE, 5, 1),
    "sp_create_analyst":            (PROCEDURE, 4, 1),
    "sp_create_merchant":           (PROCEDURE, 2, 1),
}


def _build_sql(name, kind, in_count, out_count):
    """Build the fixed SQL text for one allowlisted routine."""
    if not re.fullmatch(r"(fn|sp)_[a-z_]+", name):
        raise ValueError(f"Unsafe routine name in allowlist: {name!r}")
    placeholders = ["%s"] * in_count
    if kind == FUNCTION:
        return f"SELECT * FROM public.{name}({', '.join(placeholders)})"
    # Procedures: one NULL per OUT parameter; CALL returns them as one row.
    return f"CALL public.{name}({', '.join(placeholders + ['NULL'] * out_count)})"


_SQL = {name: _build_sql(name, *spec) for name, spec in ROUTINES.items()}


# ---------------------------------------------------------------------------
# Errors
# ---------------------------------------------------------------------------
# SQLSTATEs raised on purpose by VanGuard routines -> HTTP status. Their
# messages are written for users, so they may be shown as they are.
KNOWN_ERRORS = {
    "22023": 400,   # invalid input value
    "0A000": 400,   # transaction type not supported
    "P0002": 404,   # referenced row not found
    "55000": 409,   # invalid state or status transition
    "23505": 409,   # duplicate (reference code, email, account number)
}


class DatabaseError(Exception):
    """A routine call failed. `status` is the HTTP status to answer with."""

    def __init__(self, message, status, sqlstate=None):
        super().__init__(message)
        self.message = message
        self.status = status
        self.sqlstate = sqlstate


def _translate(error):
    """Turn a psycopg error into a DatabaseError that is safe to show."""
    sqlstate = getattr(error, "sqlstate", None)
    if sqlstate in KNOWN_ERRORS:
        return DatabaseError(error.diag.message_primary, KNOWN_ERRORS[sqlstate], sqlstate)
    # Anything else is unexpected: log the details, show a generic message.
    log.error("Unexpected database error (SQLSTATE %s): %s", sqlstate, error)
    if isinstance(error, psycopg.OperationalError):
        return DatabaseError("The database is not available right now.", 503, sqlstate)
    return DatabaseError("A database error occurred. Please try again.", 500, sqlstate)


# ---------------------------------------------------------------------------
# Session: one connection and one database transaction per HTTP request
# ---------------------------------------------------------------------------
class RoutineSession:
    """Calls allowlisted routines on one open connection."""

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
        """Call an approved read function; returns a list of dict rows."""
        return self._execute(name, FUNCTION, args)

    def read_one(self, name, *args):
        """Call an approved read function expected to return 0 or 1 row."""
        rows = self.read(name, *args)
        return rows[0] if rows else None

    def call(self, name, *args):
        """Call an approved procedure; returns its OUT parameters as a dict."""
        return self._execute(name, PROCEDURE, args)[0]


@contextmanager
def open_session(conninfo):
    """Open a connection for one request.

    The block runs inside one database transaction: it is committed if the
    block finishes normally and rolled back if anything raises, so a business
    operation either fully succeeds or leaves no trace.
    """
    try:
        connection = psycopg.connect(**conninfo, row_factory=dict_row)
    except psycopg.Error as error:
        raise _translate(error) from error
    try:
        with connection:          # commit on success, rollback on exception
            yield RoutineSession(connection)
    finally:
        connection.close()
