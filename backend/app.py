"""VanGuard Flask application.

Request flow (Section 2):  browser -> route below -> db.py ->
approved PostgreSQL function/procedure -> tables.

Rules followed here:
  * Every business-data read or write calls an approved routine through
    db.open_session(); there is no SQL in this file.
  * Flask only checks the *shape* of input (required fields, numbers, dates).
    All business rules and AML logic live in PL/pgSQL.
  * GET routes render Jinja templates. POST routes use Post/Redirect/Get (303)
    and report the outcome as a flash message. A POST that fails with a
    400/404/409 renders its page again with the error and the user's input.
  * Every POST must carry the session's CSRF token.
"""

import hmac
import json
import logging
import os
import secrets
from datetime import datetime
from decimal import Decimal, InvalidOperation
from pathlib import Path

from flask import Flask, abort, flash, get_flashed_messages, redirect, render_template, request, session, url_for
from werkzeug.exceptions import HTTPException

from . import db
from .config import Config

PROJECT_ROOT = Path(__file__).resolve().parent.parent

PAGE_SIZE = 25          # rows per list page
RECENT_LIMIT = 10       # rows in the dashboard "recent" lists
PICKLIST_BATCH = 500    # largest page the read functions allow (used to fill <select> lists)

# Fixed value lists for <select> inputs. They mirror the CHECK constraints in
# database/schema.sql and are a convenience only: the routines validate again.
CHOICES = {
    "transaction_status": ["PENDING", "COMPLETED", "FAILED", "REVERSED"],
    "transaction_type": ["TRANSFER", "PAYMENT"],      # the only types sp_process_transaction accepts
    "level": ["NORMAL", "LOW", "MEDIUM", "HIGH", "CRITICAL"],
    "severity": ["LOW", "MEDIUM", "HIGH", "CRITICAL"],
    "alert_status": ["OPEN", "UNDER_REVIEW", "ESCALATED", "RESOLVED", "CLOSED"],
    "case_status": ["OPEN", "IN_PROGRESS", "CLOSED"],
    "priority": ["LOW", "MEDIUM", "HIGH", "CRITICAL"],
    "action_type": ["TRANSACTION_REVIEWED", "EVIDENCE_ADDED", "NOTE_ADDED", "OTHER"],
    "account_type": ["SAVINGS", "CURRENT", "BUSINESS", "OTHER"],
    "analyst_role": ["AML_ANALYST", "SENIOR_ANALYST", "SUPERVISOR"],
}

# Status changes the database allows (sp_update_alert_status / sp_update_case_status).
# Only used to offer sensible options; the procedures enforce the same matrix.
ALERT_NEXT = {
    "OPEN": ["UNDER_REVIEW", "ESCALATED", "CLOSED"],
    "UNDER_REVIEW": ["ESCALATED", "RESOLVED", "CLOSED"],
    "ESCALATED": ["UNDER_REVIEW", "RESOLVED", "CLOSED"],
    "RESOLVED": ["UNDER_REVIEW", "CLOSED"],
    "CLOSED": [],
}
CASE_NEXT = {
    "OPEN": ["IN_PROGRESS", "CLOSED"],
    "IN_PROGRESS": ["OPEN", "CLOSED"],
    "CLOSED": [],
}

ERROR_TITLES = {
    400: "Request not accepted",
    404: "Not found",
    405: "Method not allowed",
    409: "Action not allowed",
    500: "Something went wrong",
    503: "Database unavailable",
}


class InputError(Exception):
    """The request did not have the expected shape (HTTP 400)."""


# ---------------------------------------------------------------------------
# Input-shape helpers (no business rules here)
# ---------------------------------------------------------------------------
def _raw(source, name):
    value = source.get(name)
    if value is None:
        return None
    value = value.strip()
    return value or None


def text_field(source, name, required=False):
    value = _raw(source, name)
    if required and value is None:
        raise InputError(f"{name} is required")
    return value


def int_field(source, name, required=False):
    value = _raw(source, name)
    if value is None:
        if required:
            raise InputError(f"{name} is required")
        return None
    try:
        number = int(value)
    except ValueError:
        raise InputError(f"{name} must be a whole number") from None
    if not -9223372036854775808 <= number <= 9223372036854775807:
        raise InputError(f"{name} is out of range")
    return number


def decimal_field(source, name, required=False):
    value = _raw(source, name)
    if value is None:
        if required:
            raise InputError(f"{name} is required")
        return None
    try:
        number = Decimal(value)
    except InvalidOperation:
        raise InputError(f"{name} must be a number") from None
    if not number.is_finite():
        raise InputError(f"{name} must be a finite number")
    return number


def datetime_field(source, name):
    """ISO 8601 date-time. Without an offset it is read in the database time zone."""
    value = _raw(source, name)
    if value is None:
        return None
    try:
        return datetime.fromisoformat(value)
    except ValueError:
        raise InputError(f"{name} must be an ISO 8601 date-time, e.g. 2026-10-21T14:30:00+05:30") from None


def page_offset():
    page = int_field(request.args, "page")
    if page is None:
        page = 1
    if page < 1:
        raise InputError("page must be 1 or greater")
    return page, (page - 1) * PAGE_SIZE


def read_all(s, name, *args):
    """Every row of a paginated read function, fetched in the largest allowed pages."""
    rows, offset = [], 0
    while True:
        batch = s.read(name, *args, PICKLIST_BATCH, offset)
        rows.extend(batch)
        if len(batch) < PICKLIST_BATCH:
            return rows
        offset += PICKLIST_BATCH


# ---------------------------------------------------------------------------
# CSRF (standard library only)
# ---------------------------------------------------------------------------
def csrf_token():
    if "_csrf_token" not in session:
        session["_csrf_token"] = secrets.token_urlsafe(32)
    return session["_csrf_token"]


def check_csrf():
    sent = request.form.get("csrf_token", "")
    expected = session.get("_csrf_token", "")
    if not expected or not hmac.compare_digest(sent, expected):
        abort(400, description="Missing or invalid CSRF token")


# ---------------------------------------------------------------------------
# Template filters (display formatting only)
# ---------------------------------------------------------------------------
def format_datetime(value):
    return value.strftime("%Y-%m-%d %H:%M") if value else ""


def format_datetime_input(value):
    """Value for <input type="datetime-local">."""
    return value.strftime("%Y-%m-%dT%H:%M") if value else ""


def format_money(value):
    return f"{value:,.2f}" if value is not None else ""


def format_label(value):
    """UNDER_REVIEW -> Under review."""
    return str(value).replace("_", " ").capitalize() if value else ""


def format_json(value):
    return json.dumps(value, indent=2, sort_keys=True, default=str)


# ---------------------------------------------------------------------------
# Application factory
# ---------------------------------------------------------------------------
def create_app(config=None):
    config = config or Config()

    app = Flask(
        __name__,
        template_folder=str(PROJECT_ROOT / "frontend" / "templates"),
        static_folder=str(PROJECT_ROOT / "frontend" / "static"),
    )
    app.config.update(
        SECRET_KEY=config.SECRET_KEY,
        SESSION_COOKIE_HTTPONLY=config.SESSION_COOKIE_HTTPONLY,
        SESSION_COOKIE_SAMESITE=config.SESSION_COOKIE_SAMESITE,
    )
    app.jinja_env.filters.update(dt=format_datetime, dtinput=format_datetime_input,
                                 money=format_money, label=format_label, pretty_json=format_json)
    app.jinja_env.globals.update(choices=CHOICES, alert_next=ALERT_NEXT, case_next=CASE_NEXT)
    conninfo = config.conninfo()

    def database():
        """One connection + one transaction for this request."""
        return db.open_session(conninfo)

    @app.template_global()
    def page_url(number):
        """The current list URL with its filters kept and a different page number."""
        args = request.args.to_dict()
        args["page"] = number
        return url_for(request.endpoint, **request.view_args, **args)

    def show(built, status=200, **extra):
        """Render a page built by one of the *_page() builders below."""
        template, context = built
        context.update({"error": None, "failed_form": None, "form": {}})
        context.update(extra)
        context["messages"] = [{"category": c, "text": t} for c, t in get_flashed_messages(with_categories=True)]
        context["csrf_token"] = csrf_token()
        return render_template(template, **context), status

    def error_page(message, status):
        return render_template("error.html", error=message, status=status,
                               title=ERROR_TITLES.get(status, "Error"), messages=[]), status

    # ------------------------------------------------------------ page builders
    # Each builder reads what one page needs through approved routines and
    # returns (template, context), or None if the record does not exist.
    def dashboard_page():
        with database() as s:
            return "dashboard.html", {
                "summary": s.read_one("fn_get_dashboard_summary"),
                "recent_transactions": s.read("fn_get_recent_transactions", RECENT_LIMIT),
                "recent_alerts": s.read("fn_get_recent_alerts", RECENT_LIMIT),
                "risk_distribution": s.read("fn_get_risk_distribution"),
            }

    def transactions_page():
        number, offset = page_offset()
        filters = {
            "status": text_field(request.args, "status"),
            "level": text_field(request.args, "level"),
            "from": datetime_field(request.args, "from"),
            "to": datetime_field(request.args, "to"),
        }
        with database() as s:
            items = s.read("fn_get_transactions", filters["status"], filters["level"],
                           filters["from"], filters["to"], PAGE_SIZE, offset)
        return "transactions.html", {"items": items, "page": number, "page_size": PAGE_SIZE,
                                     "filters": filters, "q": None}

    def search_transactions_page():
        number, offset = page_offset()
        query = text_field(request.args, "q", required=True)
        with database() as s:
            items = s.read("fn_search_transactions", query, PAGE_SIZE, offset)
        return "transactions.html", {"items": items, "page": number, "page_size": PAGE_SIZE,
                                     "filters": {}, "q": query}

    def transaction_form_page():
        with database() as s:
            accounts = read_all(s, "fn_get_accounts", None)
            merchants = read_all(s, "fn_get_merchants")
        # A fresh one-time reference per form: a double submit becomes a harmless replay.
        return "transaction_form.html", {"accounts": accounts, "merchants": merchants,
                                         "reference_code": secrets.token_hex(8)}

    def transaction_page(transaction_id):
        with database() as s:
            transaction = s.read_one("fn_get_transaction_details", transaction_id)
            if transaction is None:
                return None
            signals = s.read("fn_get_transaction_signals", transaction_id)
        return "transaction_detail.html", {"transaction": transaction, "signals": signals}

    def alerts_page():
        number, offset = page_offset()
        filters = {
            "status": text_field(request.args, "status"),
            "severity": text_field(request.args, "severity"),
        }
        with database() as s:
            items = s.read("fn_get_alerts", filters["status"], filters["severity"], PAGE_SIZE, offset)
        return "alerts.html", {"items": items, "page": number, "page_size": PAGE_SIZE,
                               "filters": filters, "q": None}

    def search_alerts_page():
        number, offset = page_offset()
        query = text_field(request.args, "q", required=True)
        with database() as s:
            items = s.read("fn_search_alerts", query, PAGE_SIZE, offset)
        return "alerts.html", {"items": items, "page": number, "page_size": PAGE_SIZE,
                               "filters": {}, "q": query}

    def alert_page(alert_id):
        with database() as s:
            alert = s.read_one("fn_get_alert_details", alert_id)
            if alert is None:
                return None
            evidence = s.read("fn_get_alert_evidence", alert_id)
            history = s.read("fn_get_alert_status_history", alert_id)
            analysts = s.read("fn_get_analysts", True)
        return "alert_detail.html", {"alert": alert, "evidence": evidence, "history": history,
                                     "analysts": analysts}

    def cases_page():
        number, offset = page_offset()
        filters = {
            "status": text_field(request.args, "status"),
            "priority": text_field(request.args, "priority"),
            "assigned_to": int_field(request.args, "assigned_to"),
        }
        with database() as s:
            items = s.read("fn_get_investigation_cases", filters["status"], filters["priority"],
                           filters["assigned_to"], PAGE_SIZE, offset)
            analysts = s.read("fn_get_analysts", False)
        return "cases.html", {"items": items, "page": number, "page_size": PAGE_SIZE,
                              "filters": filters, "analysts": analysts}

    def case_page(case_id):
        with database() as s:
            case = s.read_one("fn_get_case_details", case_id)
            if case is None:
                return None
            actions = s.read("fn_get_case_action_history", case_id)
            analysts = s.read("fn_get_analysts", True)
        return "case_detail.html", {"case": case, "actions": actions, "analysts": analysts}

    def customers_page():
        number, offset = page_offset()
        with database() as s:
            items = s.read("fn_get_customers", PAGE_SIZE, offset)
        return "customers.html", {"items": items, "page": number, "page_size": PAGE_SIZE}

    def accounts_page():
        number, offset = page_offset()
        customer_id = int_field(request.args, "customer_id")
        with database() as s:
            items = s.read("fn_get_accounts", customer_id, PAGE_SIZE, offset)
            customers = read_all(s, "fn_get_customers")
        return "accounts.html", {"items": items, "page": number, "page_size": PAGE_SIZE,
                                 "filters": {"customer_id": customer_id}, "customers": customers}

    def analysts_page():
        with database() as s:
            items = s.read("fn_get_analysts", False)
        return "analysts.html", {"items": items}

    def merchants_page():
        number, offset = page_offset()
        with database() as s:
            items = s.read("fn_get_merchants", PAGE_SIZE, offset)
        return "merchants.html", {"items": items, "page": number, "page_size": PAGE_SIZE}

    # POST endpoint -> (builder of the page that holds its form, record name for 404s)
    FORM_PAGES = {
        "submit_transaction": (transaction_form_page, None),
        "update_alert_status": (alert_page, "Alert"),
        "create_case": (alert_page, "Alert"),
        "assign_analyst": (case_page, "Case"),
        "add_case_action": (case_page, "Case"),
        "update_case_status": (case_page, "Case"),
        "create_customer": (customers_page, None),
        "create_account": (accounts_page, None),
        "create_analyst": (analysts_page, None),
        "create_merchant": (merchants_page, None),
    }

    def render_or_404(built, what):
        if built is None:
            return error_page(f"{what} not found", 404)
        return show(built)

    @app.before_request
    def protect_posts():
        if request.method == "POST":
            check_csrf()

    # ---------------------------------------------------------------- errors
    def request_error(message, status):
        """A failed form POST shows its page again with the error; anything else gets an error page."""
        target = FORM_PAGES.get(request.endpoint) if request.method == "POST" else None
        if target is None or status not in (400, 404, 409):
            return error_page(message, status)
        builder, _ = target
        try:
            built = builder(**request.view_args)
        except (db.DatabaseError, InputError):
            return error_page(message, status)
        if built is None:
            return error_page(message, status)
        return show(built, status=status, error=message, failed_form=request.endpoint, form=request.form)

    @app.errorhandler(InputError)
    def handle_input_error(error):
        return request_error(str(error), 400)

    @app.errorhandler(db.DatabaseError)
    def handle_database_error(error):
        return request_error(error.message, error.status)

    @app.errorhandler(HTTPException)
    def handle_http_error(error):
        return error_page(error.description, error.code)

    @app.errorhandler(Exception)
    def handle_unexpected(error):
        app.logger.exception("Unhandled error")
        return error_page("An unexpected error occurred.", 500)

    # ------------------------------------------------------------- dashboard
    @app.get("/")
    def dashboard():
        return show(dashboard_page())

    # ---------------------------------------------------------- transactions
    @app.get("/transactions")
    def transactions():
        return show(transactions_page())

    @app.get("/transactions/search")
    def search_transactions():
        return show(search_transactions_page())

    @app.get("/transactions/<int:transaction_id>")
    def transaction_detail(transaction_id):
        return render_or_404(transaction_page(transaction_id), "Transaction")

    @app.get("/transactions/new")
    def new_transaction():
        return show(transaction_form_page())

    @app.post("/transactions/new")
    def submit_transaction():
        form = request.form
        args = (
            int_field(form, "sender_account_id", required=True),
            int_field(form, "receiver_account_id", required=True),
            int_field(form, "merchant_id"),
            decimal_field(form, "amount", required=True),
            text_field(form, "currency_code"),
            text_field(form, "transaction_type", required=True),
            datetime_field(form, "transaction_time"),
            text_field(form, "status"),
            text_field(form, "reference_code", required=True),
        )
        with database() as s:
            result = s.call("sp_process_transaction", *args)

        tx_id = result["p_transaction_id"]
        if result["p_replayed"]:
            flash(f"Transaction {tx_id} was already recorded with this reference code; nothing new was saved.", "info")
        elif result["p_suspicion_level"] is None:
            flash(f"Transaction {tx_id} saved. It is not COMPLETED, so it was not assessed.", "success")
        else:
            flash(f"Transaction {tx_id} saved and assessed: {result['p_suspicion_level']} "
                  f"(score {result['p_risk_score']}).", "success")
        if result["p_alert_created"]:
            flash(f"Alert {result['p_alert_id']} was created.", "warning")
        return redirect(url_for("transaction_detail", transaction_id=tx_id), code=303)

    # ---------------------------------------------------------------- alerts
    @app.get("/alerts")
    def alerts():
        return show(alerts_page())

    @app.get("/alerts/search")
    def search_alerts():
        return show(search_alerts_page())

    @app.get("/alerts/<int:alert_id>")
    def alert_detail(alert_id):
        return render_or_404(alert_page(alert_id), "Alert")

    @app.post("/alerts/<int:alert_id>/status")
    def update_alert_status(alert_id):
        form = request.form
        new_status = text_field(form, "new_status", required=True)
        with database() as s:
            result = s.call("sp_update_alert_status", alert_id, new_status,
                            int_field(form, "analyst_id"), text_field(form, "remarks"))
        if result["p_outcome"] == "NO_CHANGE":
            flash(f"Alert {alert_id} already has status {new_status}; nothing changed.", "info")
        else:
            flash(f"Alert {alert_id} status changed to {new_status}.", "success")
        return redirect(url_for("alert_detail", alert_id=alert_id), code=303)

    @app.post("/alerts/<int:alert_id>/case")
    def create_case(alert_id):
        form = request.form
        with database() as s:
            result = s.call("sp_create_investigation_case", alert_id,
                            int_field(form, "analyst_id", required=True),
                            text_field(form, "priority", required=True),
                            text_field(form, "summary"))
        case_id = result["p_case_id"]
        if result["p_created"]:
            flash(f"Case {case_id} opened for alert {alert_id}.", "success")
        else:
            flash(f"Alert {alert_id} already has case {case_id}; no new case was created.", "info")
        return redirect(url_for("case_detail", case_id=case_id), code=303)

    # ----------------------------------------------------------------- cases
    @app.get("/cases")
    def cases():
        return show(cases_page())

    @app.get("/cases/<int:case_id>")
    def case_detail(case_id):
        return render_or_404(case_page(case_id), "Case")

    @app.post("/cases/<int:case_id>/assign")
    def assign_analyst(case_id):
        form = request.form
        analyst_id = int_field(form, "analyst_id", required=True)
        with database() as s:
            result = s.call("sp_assign_analyst", case_id, analyst_id,
                            int_field(form, "performed_by", required=True), text_field(form, "remarks"))
        if result["p_outcome"] == "NO_CHANGE":
            flash(f"Analyst {analyst_id} is already assigned to case {case_id}.", "info")
        else:
            flash(f"Case {case_id} assigned to analyst {analyst_id}.", "success")
        return redirect(url_for("case_detail", case_id=case_id), code=303)

    @app.post("/cases/<int:case_id>/actions")
    def add_case_action(case_id):
        form = request.form
        with database() as s:
            s.call("sp_add_investigation_action", case_id,
                   int_field(form, "analyst_id", required=True),
                   text_field(form, "action_type", required=True),
                   text_field(form, "remarks", required=True))
        flash(f"Action added to case {case_id}.", "success")
        return redirect(url_for("case_detail", case_id=case_id), code=303)

    @app.post("/cases/<int:case_id>/status")
    def update_case_status(case_id):
        form = request.form
        new_status = text_field(form, "new_status", required=True)
        with database() as s:
            s.call("sp_update_case_status", case_id, new_status,
                   int_field(form, "analyst_id", required=True), text_field(form, "remarks"))
        flash(f"Case {case_id} status changed to {new_status}.", "success")
        return redirect(url_for("case_detail", case_id=case_id), code=303)

    # ----------------------------------------------- master data (P3-T0)
    @app.get("/customers")
    def customers():
        return show(customers_page())

    @app.post("/customers")
    def create_customer():
        form = request.form
        with database() as s:
            result = s.call("sp_create_customer", text_field(form, "full_name", required=True),
                            text_field(form, "email"), text_field(form, "phone"))
        flash(f"Customer {result['p_customer_id']} created.", "success")
        return redirect(url_for("customers"), code=303)

    @app.get("/accounts")
    def accounts():
        return show(accounts_page())

    @app.post("/accounts")
    def create_account():
        form = request.form
        customer_id = int_field(form, "customer_id", required=True)
        with database() as s:
            result = s.call("sp_create_account", customer_id,
                            text_field(form, "account_number", required=True),
                            text_field(form, "account_type", required=True),
                            text_field(form, "currency_code"),
                            decimal_field(form, "opening_balance"))
        flash(f"Account {result['p_account_id']} created for customer {customer_id}.", "success")
        return redirect(url_for("accounts", customer_id=customer_id), code=303)

    @app.get("/analysts")
    def analysts():
        return show(analysts_page())

    @app.post("/analysts")
    def create_analyst():
        form = request.form
        with database() as s:
            result = s.call("sp_create_analyst", text_field(form, "full_name", required=True),
                            text_field(form, "email", required=True),
                            text_field(form, "role"), text_field(form, "department"))
        flash(f"Analyst {result['p_analyst_id']} created.", "success")
        return redirect(url_for("analysts"), code=303)

    @app.get("/merchants")
    def merchants():
        return show(merchants_page())

    @app.post("/merchants")
    def create_merchant():
        form = request.form
        with database() as s:
            result = s.call("sp_create_merchant", text_field(form, "merchant_name", required=True),
                            text_field(form, "merchant_category"))
        flash(f"Merchant {result['p_merchant_id']} created.", "success")
        return redirect(url_for("merchants"), code=303)

    return app


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    create_app().run(debug=os.environ.get("VANGUARD_DEBUG", "0") == "1")
