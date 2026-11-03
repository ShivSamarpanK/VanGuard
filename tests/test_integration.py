"""VanGuard Flask integration tests (standard library unittest + Flask test client).

!!! Uses a DISPOSABLE database only !!!
setUpModule creates a fresh database named vanguard_test_flask_<random>,
installs every database/*.sql file into it, and tearDownModule drops it.
The application database (VanGuard) is never touched.

The app under test connects as the real runtime role (vanguard_app), using
the password from .env. An admin connection (postgres, via pgpass or
VANGUARD_TEST_ADMIN_PASSWORD) is used ONLY by this harness to create/drop the
disposable database and for checks the app role must not be able to do.

Run from the repository root:
    python -m unittest discover -s tests -v
"""

import os
import re
import secrets
import sys
import unittest
from decimal import Decimal
from pathlib import Path
from urllib.parse import urlparse

import psycopg
from flask import template_rendered
from psycopg.rows import dict_row

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

import backend.config as config_module  # noqa: E402
import backend.db as db  # noqa: E402
from backend.app import create_app  # noqa: E402

INSTALL_ORDER = ["schema", "views", "functions", "procedures", "master_data", "permissions", "rule_config"]
TEST_DB = f"vanguard_test_flask_{secrets.token_hex(4)}"
ADMIN = {
    "host": os.environ.get("VANGUARD_DB_HOST", "localhost"),
    "port": int(os.environ.get("VANGUARD_DB_PORT", "5432")),
    "user": os.environ.get("VANGUARD_TEST_ADMIN_USER", "postgres"),
}
if os.environ.get("VANGUARD_TEST_ADMIN_PASSWORD"):
    ADMIN["password"] = os.environ["VANGUARD_TEST_ADMIN_PASSWORD"]


def admin_connect(dbname):
    assert dbname == "postgres" or dbname.startswith("vanguard_test_"), dbname
    return psycopg.connect(**ADMIN, dbname=dbname, autocommit=True, row_factory=dict_row)


def admin_sql(query, params=None):
    """Admin query on the DISPOSABLE test database (harness use only)."""
    with admin_connect(TEST_DB) as conn:
        cur = conn.execute(query, params)
        return cur.fetchall() if cur.description else None


class TestConfig(config_module.Config):
    """Same as Config, but pointing at the disposable database."""

    def __init__(self):
        super().__init__()          # reads .env: runtime user, password, secret
        self.DB_NAME = TEST_DB


def setUpModule():
    with admin_connect("postgres") as conn:
        conn.execute(f'CREATE DATABASE "{TEST_DB}"')
    with admin_connect(TEST_DB) as conn:
        for name in INSTALL_ORDER:
            conn.execute((ROOT / "database" / f"{name}.sql").read_text(encoding="utf-8"))


def tearDownModule():
    with admin_connect("postgres") as conn:
        conn.execute(f'DROP DATABASE IF EXISTS "{TEST_DB}" WITH (FORCE)')


class VanGuardFlow(unittest.TestCase):
    """End-to-end flow through the HTTP routes, in order (tests share state)."""

    app = None
    client = None
    ids = {}
    rendered = []

    @classmethod
    def setUpClass(cls):
        cls.app = create_app(TestConfig())
        cls.client = cls.app.test_client()
        # Pages are HTML; the tests inspect the data each template was given.
        template_rendered.connect(cls._record, cls.app)

    @classmethod
    def tearDownClass(cls):
        template_rendered.disconnect(cls._record, cls.app)

    @classmethod
    def _record(cls, sender, template, context, **extra):
        cls.rendered.append(context)

    # ------------------------------------------------------------ helpers
    def fetch(self, method, path, **kwargs):
        """Send a request; attach the rendered template context as response.context."""
        VanGuardFlow.rendered.clear()
        response = getattr(self.client, method)(path, **kwargs)
        response.context = self.rendered[-1] if self.rendered else None
        return response

    def get(self, path, status=200):
        response = self.fetch("get", path)
        self.assertEqual(response.status_code, status, response.get_data(as_text=True)[:500])
        self.assertEqual(response.mimetype, "text/html")
        return response.context

    def get_html(self, path, status=200):
        response = self.fetch("get", path)
        self.assertEqual(response.status_code, status, path)
        return response.get_data(as_text=True)

    def token(self):
        # Fetched once per session; fetching it with a GET before every POST
        # would also consume the flash messages a test wants to inspect.
        if "csrf" not in self.ids:
            VanGuardFlow.ids["csrf"] = self.get("/customers")["csrf_token"]
        return self.ids["csrf"]

    def post(self, path, data, status=303):
        data = dict(data)
        data.setdefault("csrf_token", self.token())
        response = self.fetch("post", path, data={k: v for k, v in data.items() if v is not None})
        self.assertEqual(response.status_code, status, response.get_data(as_text=True)[:500])
        return response

    def location(self, response):
        return urlparse(response.headers["Location"]).path

    def submit(self, sender, receiver, amount, minutes, ref, status="COMPLETED", tx_type="TRANSFER", expect=303):
        return self.post("/transactions/new", {
            "sender_account_id": sender, "receiver_account_id": receiver, "amount": amount,
            "transaction_type": tx_type, "status": status, "reference_code": ref,
            "transaction_time": f"2026-01-01T00:00:00+00:00" if minutes == 0 else
                                f"2026-01-01T{minutes // 60:02d}:{minutes % 60:02d}:00+00:00",
        }, status=expect)

    def tx_id(self, response):
        return int(self.location(response).rsplit("/", 1)[1])

    def acc(self, n):
        return self.ids["accounts"][n]

    # ------------------------------------------------------------ 01 empty state
    def test_01_empty_state_is_genuine(self):
        page = self.get("/")
        self.assertEqual(page["summary"], {
            "total_transactions": 0, "assessed_transactions": 0, "suspicious_transactions": 0,
            "open_alerts": 0, "high_critical_alerts": 0, "open_cases": 0})
        self.assertEqual(page["recent_transactions"], [])
        self.assertEqual(page["recent_alerts"], [])
        self.assertEqual([(r["suspicion_level"], r["assessment_count"]) for r in page["risk_distribution"]],
                         [("NORMAL", 0), ("LOW", 0), ("MEDIUM", 0), ("HIGH", 0), ("CRITICAL", 0)])
        for path in ("/transactions", "/alerts", "/cases", "/customers", "/accounts", "/merchants"):
            self.assertEqual(self.get(path)["items"], [], path)

    def test_01b_empty_state_pages_say_so(self):
        expected = {
            "/": ["No transactions recorded yet.", "No alerts raised yet.", "No transactions have been assessed yet."],
            "/transactions": ["No transactions recorded yet."],
            "/alerts": ["No alerts raised yet."],
            "/cases": ["No investigation cases opened yet."],
            "/customers": ["No customers added yet."],
            "/accounts": ["Add a customer first"],
            "/merchants": ["No merchants added yet."],
            "/analysts": ["No analysts added yet."],
            "/transactions/new": ["A transaction needs two accounts"],
        }
        for path, sentences in expected.items():
            html = self.get_html(path)
            for sentence in sentences:
                self.assertIn(sentence, html, path)
        # The six dashboard counters are the real zeros, not placeholders.
        self.assertEqual(re.findall(r'class="stat-value">(\d+)<', self.get_html("/")), ["0"] * 6)

    def test_02_not_found_and_method_errors_render_error_page(self):
        for path in ("/transactions/1", "/alerts/1", "/cases/1", "/no-such-page"):
            body = self.get(path, status=404)
            self.assertIn("not found", body["error"].lower())
            self.assertEqual(body["status"], 404)
        self.assertEqual(self.get("/alerts/1/status", status=405)["status"], 405)
        html = self.get_html("/cases/1", status=404)
        self.assertIn("Case not found", html)
        self.assertNotIn("Traceback", html)

    def test_03_csrf_is_enforced(self):
        response = self.fetch("post", "/customers", data={"full_name": "No Token"})
        self.assertEqual(response.status_code, 400)
        self.assertIn("CSRF", response.context["error"])
        self.token()
        response = self.fetch("post", "/customers", data={"full_name": "Bad Token", "csrf_token": "wrong"})
        self.assertEqual(response.status_code, 400)
        self.assertEqual(self.get("/customers")["items"], [])

    def test_04_request_shape_validation(self):
        cases = [
            ({"sender_account_id": 1, "receiver_account_id": 2, "amount": "10", "transaction_type": "TRANSFER"},
             "reference_code is required"),
            ({"sender_account_id": "x", "receiver_account_id": 2, "amount": "10", "transaction_type": "TRANSFER",
              "reference_code": "R"}, "sender_account_id must be a whole number"),
            ({"sender_account_id": 1, "receiver_account_id": 2, "amount": "abc", "transaction_type": "TRANSFER",
              "reference_code": "R"}, "amount must be a number"),
            ({"sender_account_id": 1, "receiver_account_id": 2, "amount": "10", "transaction_type": "TRANSFER",
              "reference_code": "R", "transaction_time": "yesterday"}, "transaction_time must be an ISO 8601"),
        ]
        for data, message in cases:
            body = self.post("/transactions/new", data, status=400).context
            self.assertIn(message, body["error"])
        self.assertIn("page", self.get("/transactions?page=abc", status=400)["error"])
        self.assertIn("page", self.get("/transactions?page=0", status=400)["error"])
        self.assertIn("q is required", self.get("/transactions/search", status=400)["error"])
        self.assertIn("from", self.get("/transactions?from=notadate", status=400)["error"])

    # ------------------------------------------------------------ 05 master data
    def test_05_master_data(self):
        r = self.post("/customers", {"full_name": "Test Customer A", "email": "a@test.invalid", "phone": "+91 1"})
        self.assertEqual(self.location(r), "/customers")
        self.post("/customers", {"full_name": "Test Customer B"})
        # Check the flash now: a failed POST re-renders the page, which shows (and consumes) pending messages.
        self.assertIn("Customer", " ".join(m["text"] for m in self.get("/customers")["messages"]))
        self.assertIn("already exists", self.post("/customers", {"full_name": "Dup", "email": "a@test.invalid"},
                                                  status=409).context["error"])
        self.assertIn("full_name is required", self.post("/customers", {"full_name": " "}, status=400).context["error"])
        self.assertIn("Email must look like", self.post("/customers", {"full_name": "X", "email": "nope"},
                                                        status=400).context["error"])
        customers = self.get("/customers")
        customer_id = next(c["customer_id"] for c in customers["items"] if c["email"] == "a@test.invalid")

        accounts = {}
        for n in range(1, 21):
            r = self.post("/accounts", {"customer_id": customer_id, "account_number": f"TEST-ACC-{n:02d}",
                                        "account_type": "SAVINGS", "opening_balance": "1000.00"})
            self.assertEqual(self.location(r), "/accounts")
        for row in self.get(f"/accounts?customer_id={customer_id}")["items"]:
            accounts[int(row["account_number"][-2:])] = row["account_id"]
        self.assertEqual(len(accounts), 20)
        self.assertEqual(self.get(f"/accounts?customer_id={customer_id}")["items"][0]["balance"], Decimal("1000.00"))
        VanGuardFlow.ids["accounts"] = accounts

        self.assertIn("Opening balance", self.post("/accounts", {
            "customer_id": customer_id, "account_number": "NEG", "account_type": "SAVINGS",
            "opening_balance": "-1"}, status=400).context["error"])
        self.assertIn("already exists", self.post("/accounts", {
            "customer_id": customer_id, "account_number": "TEST-ACC-01", "account_type": "SAVINGS"},
            status=409).context["error"])
        self.assertIn("not found", self.post("/accounts", {
            "customer_id": 999999, "account_number": "ORPHAN", "account_type": "SAVINGS"},
            status=404).context["error"])
        self.assertIn("Invalid account type", self.post("/accounts", {
            "customer_id": customer_id, "account_number": "BADTYPE", "account_type": "LOAN"},
            status=400).context["error"])

        for name, email in (("Analyst One", "one@test.invalid"), ("Analyst Two", "two@test.invalid"),
                            ("Analyst Three", "three@test.invalid")):
            r = self.post("/analysts", {"full_name": name, "email": email, "department": "AML"})
            self.assertEqual(self.location(r), "/analysts")
        self.assertIn("Invalid analyst role", self.post("/analysts", {
            "full_name": "X", "email": "x@test.invalid", "role": "ADMIN"}, status=400).context["error"])
        self.assertIn("already exists", self.post("/analysts", {
            "full_name": "X", "email": "one@test.invalid"}, status=409).context["error"])
        analysts = {a["email"]: a["analyst_id"] for a in admin_sql("SELECT analyst_id, email FROM analyst")}
        VanGuardFlow.ids["a1"] = analysts["one@test.invalid"]
        VanGuardFlow.ids["a2"] = analysts["two@test.invalid"]
        VanGuardFlow.ids["a3"] = analysts["three@test.invalid"]
        # No routine deactivates analysts; the harness does it for the inactive-analyst tests.
        admin_sql("UPDATE analyst SET status = 'INACTIVE' WHERE analyst_id = %s", (self.ids["a3"],))

        r = self.post("/merchants", {"merchant_name": "Test Merchant", "merchant_category": "Retail"})
        self.assertEqual(self.location(r), "/merchants")
        self.assertEqual(len(self.get("/merchants")["items"]), 1)

        VanGuardFlow.ids["balances"] = {row["account_id"]: row["balance"]
                                        for row in admin_sql("SELECT account_id, balance FROM account")}

    # ------------------------------------------------------------ 06 HIGH alert via HTTP
    def test_06_high_risk_transaction_creates_alert(self):
        a = self.acc
        self.submit(a(1), a(2), "100", 0, "H-1")
        self.submit(a(2), a(3), "100", 5, "H-2")
        for g in range(1, 5):
            self.submit(a(3), a(4), "100", 5 + g * 5, f"H-{g + 2}")
        r = self.submit(a(3), a(1), "100", 30, "H-7")
        tx = self.tx_id(r)
        VanGuardFlow.ids["high_tx"] = tx

        detail = self.get(f"/transactions/{tx}")
        texts = " ".join(m["text"] for m in detail["messages"])
        self.assertIn("saved and assessed: HIGH (score 60.00)", texts)
        self.assertIn("was created", texts)
        t = detail["transaction"]
        self.assertEqual((t["suspicion_level"], t["risk_score"], t["primary_pattern"]),
                         ("HIGH", Decimal("60.00"), "CIRCULAR_TRANSACTION"))
        self.assertIsNotNone(t["alert_id"])
        self.assertEqual(sorted(s["signal_type"] for s in detail["signals"]), ["CIRCULAR_TRANSACTION", "RAPID_MOVEMENT"])
        VanGuardFlow.ids["alert"] = t["alert_id"]
        VanGuardFlow.ids["assessment"] = t["assessment_id"]

        alert = self.get(f"/alerts/{t['alert_id']}")
        self.assertEqual((alert["alert"]["severity"], alert["alert"]["alert_status"]), ("HIGH", "OPEN"))
        self.assertEqual(len(alert["evidence"]), 7)
        self.assertEqual(alert["history"], [])
        self.assertEqual(self.get("/")["summary"]["open_alerts"], 1)

    def test_07_replay_does_not_duplicate(self):
        before = self.get("/")["summary"]["total_transactions"]
        r = self.submit(self.acc(3), self.acc(1), "100", 30, "H-7")
        self.assertEqual(self.tx_id(r), self.ids["high_tx"])
        self.assertIn("already recorded", " ".join(m["text"] for m in self.get(self.location(r))["messages"]))
        self.assertEqual(self.get("/")["summary"]["total_transactions"], before)
        body = self.submit(self.acc(3), self.acc(1), "101", 30, "H-7", expect=409).context
        self.assertIn("already used by a different transaction", body["error"])

    def test_08_undecided_types_are_blocked(self):
        before = self.get("/")["summary"]["total_transactions"]
        for tx_type in ("DEPOSIT", "WITHDRAWAL", "OTHER"):
            body = self.submit(self.acc(5), self.acc(6), "10", 0, f"B-{tx_type}", tx_type=tx_type, expect=400).context
            self.assertIn("not supported", body["error"])
        self.assertEqual(self.get("/")["summary"]["total_transactions"], before)

    def test_09_database_validation_errors(self):
        self.assertIn("greater than zero", self.submit(self.acc(5), self.acc(6), "0", 0, "V-1", expect=400).context["error"])
        self.assertIn("2 decimal", self.submit(self.acc(5), self.acc(6), "1.005", 0, "V-2", expect=400).context["error"])
        self.assertIn("different accounts", self.submit(self.acc(5), self.acc(5), "1", 0, "V-3", expect=400).context["error"])
        self.assertIn("not found", self.submit(999999, self.acc(5), "1", 0, "V-4", expect=404).context["error"])
        r = self.submit(self.acc(5), self.acc(6), "50", 0, "P-1", status="PENDING")
        detail = self.get(self.location(r))
        self.assertIn("not assessed", " ".join(m["text"] for m in detail["messages"]))
        self.assertIsNone(detail["transaction"]["assessment_id"])

    def test_10_low_risk_creates_no_alert(self):
        a = self.acc
        self.submit(a(7), a(8), "100", 0, "C-1")
        self.submit(a(8), a(9), "100", 60, "C-2")
        r = self.submit(a(9), a(7), "100", 120, "C-3")
        t = self.get(self.location(r))["transaction"]
        self.assertEqual((t["suspicion_level"], t["risk_score"], t["alert_id"]), ("LOW", Decimal("35.00"), None))
        self.assertEqual(len(self.get("/alerts")["items"]), 1)

    # ------------------------------------------------------------ 11 alert history before case
    def test_11_alert_status_history_before_case(self):
        alert = self.ids["alert"]
        r = self.post(f"/alerts/{alert}/status", {"new_status": "UNDER_REVIEW", "analyst_id": self.ids["a1"],
                                                 "remarks": "Starting review"})
        self.assertEqual(self.location(r), f"/alerts/{alert}")
        page = self.get(f"/alerts/{alert}")
        self.assertIsNone(page["alert"]["case_id"])
        self.assertEqual([(h["old_status"], h["new_status"], h["reason"]) for h in page["history"]],
                         [("OPEN", "UNDER_REVIEW", "Starting review")])

        self.post(f"/alerts/{alert}/status", {"new_status": "UNDER_REVIEW"})
        page = self.get(f"/alerts/{alert}")
        self.assertIn("nothing changed", " ".join(m["text"] for m in page["messages"]))
        self.assertEqual(len(page["history"]), 1)

        self.assertIn("cannot change", self.post(f"/alerts/{alert}/status", {"new_status": "OPEN"},
                                                 status=409).context["error"])
        self.assertIn("Invalid alert status", self.post(f"/alerts/{alert}/status", {"new_status": "DONE"},
                                                        status=400).context["error"])
        self.assertIn("not found", self.post("/alerts/999999/status", {"new_status": "CLOSED"},
                                             status=404).context["error"])
        self.assertEqual(len(self.get(f"/alerts/{alert}")["history"]), 1)

    # ------------------------------------------------------------ 12 cases
    def test_12_investigation_case_workflow(self):
        alert, a1, a2, a3 = self.ids["alert"], self.ids["a1"], self.ids["a2"], self.ids["a3"]
        self.assertIn("not active", self.post(f"/alerts/{alert}/case", {"analyst_id": a3, "priority": "HIGH"},
                                              status=409).context["error"])
        r = self.post(f"/alerts/{alert}/case", {"analyst_id": a1, "priority": "HIGH", "summary": "Review cycle"})
        case_path = self.location(r)
        self.assertRegex(case_path, r"^/cases/\d+$")
        case_id = int(case_path.rsplit("/", 1)[1])
        VanGuardFlow.ids["case"] = case_id

        r = self.post(f"/alerts/{alert}/case", {"analyst_id": a2, "priority": "LOW"})
        self.assertEqual(self.location(r), case_path)
        page = self.get(case_path)
        self.assertIn("already has case", " ".join(m["text"] for m in page["messages"]))
        self.assertEqual(page["case"]["priority"], "HIGH")
        self.assertEqual([a["action_type"] for a in page["actions"]], ["CASE_OPENED"])
        self.assertNotIn(a3, [a["analyst_id"] for a in page["analysts"]])

        self.assertIn("not active", self.post(f"{case_path}/assign", {"analyst_id": a3, "performed_by": a1},
                                              status=409).context["error"])
        self.post(f"{case_path}/assign", {"analyst_id": a2, "performed_by": a1})
        self.post(f"{case_path}/assign", {"analyst_id": a2, "performed_by": a1})
        self.assertIn("already assigned", " ".join(m["text"] for m in self.get(case_path)["messages"]))
        self.post(f"{case_path}/actions", {"analyst_id": a2, "action_type": "NOTE_ADDED", "remarks": "Checked accounts"})
        self.assertIn("cannot be added directly", self.post(f"{case_path}/actions", {
            "analyst_id": a2, "action_type": "CASE_CLOSED", "remarks": "x"}, status=400).context["error"])
        self.assertIn("remarks is required", self.post(f"{case_path}/actions", {
            "analyst_id": a2, "action_type": "NOTE_ADDED"}, status=400).context["error"])

        self.post(f"/alerts/{alert}/status", {"new_status": "ESCALATED", "analyst_id": a2, "remarks": "Escalate"})
        self.post(f"{case_path}/status", {"new_status": "IN_PROGRESS", "analyst_id": a2})
        self.post(f"{case_path}/status", {"new_status": "CLOSED", "analyst_id": a2, "remarks": "Done"})
        page = self.get(case_path)
        self.assertEqual(page["case"]["case_status"], "CLOSED")
        self.assertIsNotNone(page["case"]["closed_at"])
        self.assertEqual([a["action_type"] for a in page["actions"]],
                         ["CASE_OPENED", "OTHER", "NOTE_ADDED", "ALERT_ESCALATED", "STATUS_CHANGED", "CASE_CLOSED"])
        self.assertEqual(page["case"]["alert_status"], "ESCALATED")   # closing the case leaves the alert alone
        self.assertIn("cannot change", self.post(f"{case_path}/status", {"new_status": "IN_PROGRESS", "analyst_id": a2},
                                                 status=409).context["error"])
        self.assertEqual(len(self.get(f"/cases?status=CLOSED&assigned_to={a2}")["items"]), 1)

    # ------------------------------------------------------------ 13 reassessment
    def test_13_reassessment_keeps_id_and_increments_version(self):
        tx = self.ids["high_tx"]
        before = self.get(f"/transactions/{tx}")["transaction"]
        # sp_assess_transaction is internal (not granted to the app); run it as admin.
        admin_sql("CALL sp_assess_transaction(%s, NULL, NULL, NULL, NULL, NULL, NULL)", (tx,))
        after = self.get(f"/transactions/{tx}")
        self.assertEqual(after["transaction"]["assessment_id"], before["assessment_id"])
        self.assertEqual(after["transaction"]["assessment_version"], before["assessment_version"] + 1)
        self.assertEqual(len(after["signals"]), 2)
        self.assertEqual(after["transaction"]["alert_count"], 1)
        self.assertEqual(self.get(f"/alerts/{self.ids['alert']}")["alert"]["alert_status"], "ESCALATED")

    # ------------------------------------------------------------ 14 atomicity
    def test_14_failed_request_leaves_no_partial_data(self):
        a = self.acc
        self.submit(a(11), a(12), "100", 0, "X-1")
        self.submit(a(12), a(13), "100", 5, "X-2")
        for g in range(1, 5):
            self.submit(a(13), a(14), "100", 5 + g * 5, f"X-{g + 2}")
        before = self.get("/")["summary"]
        admin_sql("CREATE FUNCTION test_fail() RETURNS trigger LANGUAGE plpgsql AS "
                  "$$ BEGIN RAISE EXCEPTION 'injected failure' USING ERRCODE = 'XX999'; END $$")
        admin_sql("GRANT EXECUTE ON FUNCTION test_fail() TO vanguard_owner")
        admin_sql("CREATE TRIGGER zz_fail BEFORE INSERT ON evidence FOR EACH ROW EXECUTE FUNCTION test_fail()")
        try:
            body = self.submit(a(13), a(11), "100", 30, "X-7", expect=500).context
            self.assertEqual(body["error"], "A database error occurred. Please try again.")
        finally:
            admin_sql("DROP TRIGGER zz_fail ON evidence")
            admin_sql("DROP FUNCTION test_fail()")
        self.assertEqual(self.get("/")["summary"], before)
        self.assertEqual(self.get("/transactions/search?q=X-7")["items"], [])
        r = self.submit(a(13), a(11), "100", 30, "X-7")
        self.assertIn("was created", " ".join(m["text"] for m in self.get(self.location(r))["messages"]))

    # ------------------------------------------------------------ 14b CRITICAL alert via HTTP
    def test_14b_critical_risk_creates_critical_alert(self):
        # circular (35) + rapid (25) + 4 new counterparties (20) = 80 CRITICAL
        a = self.acc
        self.submit(a(17), a(18), "100", 0, "K-1")
        self.submit(a(18), a(19), "100", 5, "K-2")
        for g, receiver in enumerate((a(20), a(15), a(16), a(20)), start=1):
            self.submit(a(19), receiver, "100", 5 + g * 5, f"K-{g + 2}")
        r = self.submit(a(19), a(17), "100", 30, "K-7")
        detail = self.get(self.location(r))
        t = detail["transaction"]
        self.assertEqual((t["suspicion_level"], t["risk_score"]), ("CRITICAL", Decimal("80.00")))
        self.assertEqual(sorted(s["signal_type"] for s in detail["signals"]),
                         ["CIRCULAR_TRANSACTION", "RAPID_MOVEMENT", "UNUSUAL_RELATIONSHIPS"])
        alert = self.get(f"/alerts/{t['alert_id']}")["alert"]
        self.assertEqual((alert["severity"], alert["alert_status"]), ("CRITICAL", "OPEN"))
        self.assertEqual(len(self.get("/alerts?severity=CRITICAL")["items"]), 1)
        VanGuardFlow.ids["critical_alert"] = t["alert_id"]

    # ------------------------------------------------------------ 15 lists
    def test_15_list_filters_search_and_paging(self):
        high = self.get("/transactions?level=HIGH")["items"]
        self.assertEqual({t["suspicion_level"] for t in high}, {"HIGH"})
        self.assertEqual(len(high), 2)
        self.assertIn("Invalid suspicion level", self.get("/transactions?level=SEVERE", status=400)["error"])
        self.assertIn("Invalid severity", self.get("/alerts?severity=NORMAL", status=400)["error"])
        self.assertEqual(len(self.get("/transactions/search?q=H-7")["items"]), 1)
        self.assertEqual(self.get("/transactions/search?q=%25")["items"], [])
        # A numeric search matches the alert ID and also titles containing the digits.
        found = [a["alert_id"] for a in self.get(f"/alerts/search?q={self.ids['alert']}")["items"]]
        self.assertIn(self.ids["alert"], found)
        self.assertEqual([a["alert_id"] for a in self.get("/alerts/search?q=circular")["items"]].count(self.ids["alert"]), 1)
        # Paging: add PENDING transactions until there are more than two pages.
        total = self.get("/")["summary"]["total_transactions"]
        for n in range(total, 55):
            self.submit(self.acc(15), self.acc(16), "1", 0, f"PG-{n}", status="PENDING")
        total = self.get("/")["summary"]["total_transactions"]
        pages = [{t["transaction_id"] for t in self.get(f"/transactions?page={p}")["items"]} for p in (1, 2, 3)]
        self.assertEqual([len(p) for p in pages], [25, 25, total - 50])
        self.assertFalse(pages[0] & pages[1] or pages[1] & pages[2] or pages[0] & pages[2])
        self.assertEqual(self.get("/transactions?page=99")["items"], [])
        dist = {r["suspicion_level"]: r["assessment_count"] for r in self.get("/")["risk_distribution"]}
        self.assertEqual(sum(dist.values()), self.get("/")["summary"]["assessed_transactions"])

    # ------------------------------------------------------------ 16 balances
    def test_16_account_balances_never_change(self):
        now = {row["account_id"]: row["balance"] for row in admin_sql("SELECT account_id, balance FROM account")}
        self.assertEqual(now, self.ids["balances"])
        self.assertTrue(all(b == Decimal("1000.00") for b in now.values()))


    # ------------------------------------------------------------ 17+ frontend
    def test_17_pages_forms_and_links_map_to_routes(self):
        # Open a case on the CRITICAL alert so a case page with its three forms exists.
        r = self.post(f"/alerts/{self.ids['critical_alert']}/case", {"analyst_id": self.ids["a1"], "priority": "CRITICAL"})
        open_case = self.location(r)
        caseless = [a["alert_id"] for a in self.get("/alerts")["items"] if a["case_id"] is None]
        self.assertTrue(caseless)       # the X-7 alert from test_14 has no case
        pages = ["/", "/transactions", "/transactions/new", f"/transactions/{self.ids['high_tx']}",
                 "/transactions/search?q=H-7", "/alerts", f"/alerts/{self.ids['alert']}",
                 f"/alerts/{self.ids['critical_alert']}", f"/alerts/{caseless[0]}", "/alerts/search?q=circular", "/cases",
                 f"/cases/{self.ids['case']}", open_case, "/customers", "/accounts", "/merchants", "/analysts",
                 "/transactions?page=2"]
        adapter = self.app.url_map.bind("localhost")
        posted_endpoints = set()
        for path in pages:
            html = self.get_html(path)
            if path != "/transactions/new":
                self.assertIn('<table', html, path)
            for attrs, body in re.findall(r"<form([^>]*)>(.*?)</form>", html, re.S):
                method = re.search(r'method="(\w+)"', attrs).group(1)
                action = re.search(r'action="([^"]+)"', attrs).group(1)
                endpoint, _ = adapter.match(action, method=method.upper())
                if method == "post":
                    posted_endpoints.add(endpoint)
                    self.assertIn(f'name="csrf_token" value="{self.ids["csrf"]}"', body, f"{path} {action}")
            for href in re.findall(r'href="(/[^"]*)"', html):
                if not href.startswith("/static/"):
                    adapter.match(href.split("?")[0], method="GET")      # raises if the link is broken
        self.assertEqual(posted_endpoints, {
            "submit_transaction", "update_alert_status", "create_case", "assign_analyst", "add_case_action",
            "update_case_status", "create_customer", "create_account", "create_analyst", "create_merchant"})

        # Closed case: no state-changing forms. Open case: all three.
        self.assertNotIn('method="post"', self.get_html(f"/cases/{self.ids['case']}"))
        self.assertEqual(self.get_html(open_case).count('method="post"'), 3)
        # Transaction form: only the supported types, a one-time reference, real accounts.
        form = self.get("/transactions/new")
        self.assertEqual(len(form["accounts"]), 20)
        self.assertRegex(form["reference_code"], r"^[0-9a-f]{16}$")
        self.assertNotEqual(form["reference_code"], self.get("/transactions/new")["reference_code"])
        html = self.get_html("/transactions/new")
        self.assertNotIn('value="DEPOSIT"', html)
        self.assertIn('value="TRANSFER"', html)

    def test_18_failed_form_is_shown_again_with_input(self):
        r = self.post("/customers", {"full_name": "Kept Name", "email": "not-an-email"}, status=400)
        html = r.get_data(as_text=True)
        self.assertIn("Not saved:", html)
        self.assertIn("Email must look like", html)
        self.assertIn('value="Kept Name"', html)
        self.assertIn('<details class="add-form" open>', html)
        self.assertEqual(r.context["failed_form"], "create_customer")

        alert = self.ids["alert"]
        r = self.post(f"/alerts/{alert}/status", {"new_status": "OPEN", "remarks": "keep me"}, status=409)
        html = r.get_data(as_text=True)
        self.assertIn("Not saved:", html)
        self.assertIn("keep me", html)
        self.assertEqual(r.context["alert"]["alert_id"], alert)

        # A record that does not exist still gets a plain 404 page, not a form.
        r = self.post("/cases/999999/actions", {"analyst_id": self.ids["a1"], "action_type": "NOTE_ADDED",
                                                "remarks": "x"}, status=404)
        self.assertIn("not found", r.context["error"])
        self.assertNotIn("failed_form", r.context)

    def test_19_static_assets(self):
        css = self.client.get("/static/css/style.css")
        js = self.client.get("/static/js/main.js")
        self.assertEqual((css.status_code, js.status_code), (200, 200))
        source = js.get_data(as_text=True)
        for forbidden in ("fetch(", "XMLHttpRequest", "WebSocket", "localStorage"):
            self.assertNotIn(forbidden, source)
        css.close()
        js.close()


class RuntimeRoleAndCode(unittest.TestCase):
    """Architecture checks: grants, allowlist and source code."""

    def runtime_connect(self):
        cfg = TestConfig()
        return psycopg.connect(**cfg.conninfo(), autocommit=True)

    def test_runtime_role_cannot_run_direct_sql(self):
        with self.runtime_connect() as conn:
            for statement in ("SELECT * FROM customer", 'SELECT * FROM "TRANSACTION"', "SELECT * FROM vw_alert_overview",
                              "UPDATE account SET balance = 0", "DELETE FROM alert_status_history",
                              "CALL sp_assess_transaction(1, NULL, NULL, NULL, NULL, NULL, NULL)",
                              "SELECT fn_classify_risk_level(1)"):
                with self.subTest(statement=statement):
                    with self.assertRaises(psycopg.errors.InsufficientPrivilege):
                        conn.execute(statement)
            self.assertEqual(len(conn.execute("SELECT * FROM fn_get_dashboard_summary()").fetchall()), 1)

    def test_allowlist_matches_database_grants(self):
        granted = {row["proname"] for row in admin_sql(
            "SELECT p.proname FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace "
            "WHERE n.nspname = 'public' AND has_function_privilege('vanguard_app', p.oid, 'EXECUTE')")}
        self.assertEqual(set(db.ROUTINES), granted)
        self.assertEqual(len(granted), 30)

    def test_allowlist_rejects_everything_else(self):
        session = db.RoutineSession(connection=None)
        for name in ("sp_assess_transaction", "customer", "fn_get_dashboard_summary(); DROP TABLE customer"):
            with self.assertRaises(ValueError):
                session.read(name)
        with self.assertRaises(ValueError):
            session.call("fn_get_dashboard_summary")           # a function is not a procedure
        with self.assertRaises(ValueError):
            session.read("fn_get_transaction_details")          # wrong argument count

    def test_flask_code_contains_no_business_sql(self):
        sql_word = re.compile(r"\b(SELECT|INSERT|UPDATE|DELETE|FROM|INTO|JOIN|TRUNCATE|DROP|ALTER)\b")
        for name in ("backend/app.py", "backend/config.py"):
            source = (ROOT / name).read_text(encoding="utf-8")
            self.assertIsNone(sql_word.search(source), f"SQL keyword found in {name}")
        # db.py may only build "SELECT * FROM public.<routine>(...)" and "CALL public.<routine>(...)".
        source = (ROOT / "backend/db.py").read_text(encoding="utf-8")
        code_lines = [line for line in source.splitlines() if not line.strip().startswith("#")]
        for line in code_lines:
            if sql_word.search(line) and '"""' not in line and "session." not in line:
                self.assertRegex(line, r'f"SELECT \* FROM public\.\{name\}|SELECT \* FROM public\.fn_name|CALL public',
                                 f"Unexpected SQL in db.py: {line.strip()}")

    def test_templates_load_nothing_external_and_hold_no_data(self):
        for path in (ROOT / "frontend" / "templates").glob("*.html"):
            source = path.read_text(encoding="utf-8")
            with self.subTest(template=path.name):
                self.assertNotRegex(source, r"https?://", "external resource")
                self.assertNotRegex(source, r"<script(?![^>]*main\.js)", "inline or extra script")
                self.assertNotIn("fetch(", source)

    def test_config_refuses_admin_roles(self):
        old = os.environ.get("VANGUARD_DB_USER")
        try:
            for user in ("postgres", "vanguard_owner"):
                os.environ["VANGUARD_DB_USER"] = user
                with self.assertRaises(config_module.ConfigError):
                    config_module.Config()
        finally:
            if old is None:
                os.environ.pop("VANGUARD_DB_USER", None)
            else:
                os.environ["VANGUARD_DB_USER"] = old


if __name__ == "__main__":
    unittest.main(verbosity=2)
