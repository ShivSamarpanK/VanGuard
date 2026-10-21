"""VanGuard Flask application (backend only).

Request flow (Section 2):  HTTP request -> route below -> db.py ->
approved PostgreSQL function/procedure -> tables.

Rules followed here:
  * Every business-data read or write calls an approved routine through
    db.open_session(); there is no SQL in this file.
  * Flask only checks the *shape* of input (required fields, numbers, dates).
    All business rules and AML logic live in PL/pgSQL.
  * GET routes return JSON until the frontend is approved; POST routes use
    Post/Redirect/Get (303) and report the outcome as a flash message.
  * Every POST must carry the session's CSRF token.
"""

import hmac
import logging
import os
import secrets
from datetime import date, datetime
from decimal import Decimal, InvalidOperation

from flask import Flask, abort, get_flashed_messages, flash, jsonify, redirect, request, session, url_for
from flask.json.provider import DefaultJSONProvider
from werkzeug.exceptions import HTTPException

import db
from config import Config

PAGE_SIZE = 25          # rows per list page
RECENT_LIMIT = 10       # rows in the dashboard "recent" lists


class VanGuardJSONProvider(DefaultJSONProvider):
    """Exact decimals as strings and timestamps in ISO 8601."""

    @staticmethod
    def default(value):
        if isinstance(value, Decimal):
            return str(value)
        if isinstance(value, (datetime, date)):
            return value.isoformat()
        return DefaultJSONProvider.default(value)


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
# Application factory
# ---------------------------------------------------------------------------
def create_app(config=None):
    config = config or Config()

    app = Flask(__name__)
    app.json = VanGuardJSONProvider(app)
    app.config.update(
        SECRET_KEY=config.SECRET_KEY,
        SESSION_COOKIE_HTTPONLY=config.SESSION_COOKIE_HTTPONLY,
        SESSION_COOKIE_SAMESITE=config.SESSION_COOKIE_SAMESITE,
    )
    conninfo = config.conninfo()

    def database():
        """One connection + one transaction for this request."""
        return db.open_session(conninfo)

    def page(payload, status=200):
        """JSON response for GET routes (replaced by templates later)."""
        payload["messages"] = [{"category": c, "text": t} for c, t in get_flashed_messages(with_categories=True)]
        payload["csrf_token"] = csrf_token()
        return jsonify(payload), status

    def not_found(what):
        return jsonify({"error": f"{what} not found"}), 404

    @app.before_request
    def protect_posts():
        if request.method == "POST":
            check_csrf()

    # ---------------------------------------------------------------- errors
    @app.errorhandler(InputError)
    def handle_input_error(error):
        return jsonify({"error": str(error)}), 400

    @app.errorhandler(db.DatabaseError)
    def handle_database_error(error):
        return jsonify({"error": error.message}), error.status

    @app.errorhandler(HTTPException)
    def handle_http_error(error):
        return jsonify({"error": error.description}), error.code

    @app.errorhandler(Exception)
    def handle_unexpected(error):
        app.logger.exception("Unhandled error")
        return jsonify({"error": "An unexpected error occurred."}), 500

    # ------------------------------------------------------------- dashboard
    @app.get("/")
    def dashboard():
        with database() as s:
            return page({
                "summary": s.read_one("fn_get_dashboard_summary"),
                "recent_transactions": s.read("fn_get_recent_transactions", RECENT_LIMIT),
                "recent_alerts": s.read("fn_get_recent_alerts", RECENT_LIMIT),
                "risk_distribution": s.read("fn_get_risk_distribution"),
            })

    # ---------------------------------------------------------- transactions
    @app.get("/transactions")
    def transactions():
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
        return page({"items": items, "page": number, "page_size": PAGE_SIZE, "filters": filters})

    @app.get("/transactions/search")
    def search_transactions():
        number, offset = page_offset()
        query = text_field(request.args, "q", required=True)
        with database() as s:
            items = s.read("fn_search_transactions", query, PAGE_SIZE, offset)
        return page({"items": items, "page": number, "page_size": PAGE_SIZE, "q": query})

    @app.get("/transactions/<int:transaction_id>")
    def transaction_detail(transaction_id):
        with database() as s:
            transaction = s.read_one("fn_get_transaction_details", transaction_id)
            if transaction is None:
                return not_found("Transaction")
            signals = s.read("fn_get_transaction_signals", transaction_id)
        return page({"transaction": transaction, "signals": signals})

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
        number, offset = page_offset()
        filters = {
            "status": text_field(request.args, "status"),
            "severity": text_field(request.args, "severity"),
        }
        with database() as s:
            items = s.read("fn_get_alerts", filters["status"], filters["severity"], PAGE_SIZE, offset)
        return page({"items": items, "page": number, "page_size": PAGE_SIZE, "filters": filters})

    @app.get("/alerts/search")
    def search_alerts():
        number, offset = page_offset()
        query = text_field(request.args, "q", required=True)
        with database() as s:
            items = s.read("fn_search_alerts", query, PAGE_SIZE, offset)
        return page({"items": items, "page": number, "page_size": PAGE_SIZE, "q": query})

    @app.get("/alerts/<int:alert_id>")
    def alert_detail(alert_id):
        with database() as s:
            alert = s.read_one("fn_get_alert_details", alert_id)
            if alert is None:
                return not_found("Alert")
            evidence = s.read("fn_get_alert_evidence", alert_id)
            history = s.read("fn_get_alert_status_history", alert_id)
            analysts = s.read("fn_get_analysts", True)
        return page({"alert": alert, "evidence": evidence, "history": history, "analysts": analysts})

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
        number, offset = page_offset()
        filters = {
            "status": text_field(request.args, "status"),
            "priority": text_field(request.args, "priority"),
            "assigned_to": int_field(request.args, "assigned_to"),
        }
        with database() as s:
            items = s.read("fn_get_investigation_cases", filters["status"], filters["priority"],
                           filters["assigned_to"], PAGE_SIZE, offset)
        return page({"items": items, "page": number, "page_size": PAGE_SIZE, "filters": filters})

    @app.get("/cases/<int:case_id>")
    def case_detail(case_id):
        with database() as s:
            case = s.read_one("fn_get_case_details", case_id)
            if case is None:
                return not_found("Case")
            actions = s.read("fn_get_case_action_history", case_id)
            analysts = s.read("fn_get_analysts", True)
        return page({"case": case, "actions": actions, "analysts": analysts})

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
        number, offset = page_offset()
        with database() as s:
            items = s.read("fn_get_customers", PAGE_SIZE, offset)
        return page({"items": items, "page": number, "page_size": PAGE_SIZE})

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
        number, offset = page_offset()
        customer_id = int_field(request.args, "customer_id")
        with database() as s:
            items = s.read("fn_get_accounts", customer_id, PAGE_SIZE, offset)
        return page({"items": items, "page": number, "page_size": PAGE_SIZE,
                     "filters": {"customer_id": customer_id}})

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

    @app.post("/analysts")
    def create_analyst():
        form = request.form
        with database() as s:
            result = s.call("sp_create_analyst", text_field(form, "full_name", required=True),
                            text_field(form, "email", required=True),
                            text_field(form, "role"), text_field(form, "department"))
        flash(f"Analyst {result['p_analyst_id']} created.", "success")
        # There is no analyst list page in the approved route set; the
        # dashboard is the neutral landing page.
        return redirect(url_for("dashboard"), code=303)

    @app.get("/merchants")
    def merchants():
        number, offset = page_offset()
        with database() as s:
            items = s.read("fn_get_merchants", PAGE_SIZE, offset)
        return page({"items": items, "page": number, "page_size": PAGE_SIZE})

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
