import logging
import random
import threading
from dataclasses import dataclass, field
from datetime import datetime, timezone
from uuid import uuid4

import psycopg
from psycopg.rows import dict_row

from .. import db

log = logging.getLogger(__name__)

ADVISORY_LOCK_KEY = 718239451
MIN_INTERVAL_SECONDS = 60
MAX_INTERVAL_SECONDS = 90
ROUND_ROBIN_CYCLE = (
    "HIGH_SETUP", "HIGH_SETUP", "HIGH_SETUP", "HIGH_SETUP", "HIGH",
    "CRITICAL_SETUP", "CRITICAL_SETUP", "CRITICAL_SETUP", "CRITICAL_SETUP", "CRITICAL",
)
SUSPICIOUS_SCENARIO_CYCLE = ROUND_ROBIN_CYCLE


@dataclass
class SimulationStatus:
    active: bool = False
    last_generated_at: datetime | None = None
    last_transaction_id: int | None = None
    last_result: dict = field(default_factory=dict)
    lock = threading.Lock()


class TransactionSimulator:
    def __init__(self, conninfo, mode="MIXED", min_interval=MIN_INTERVAL_SECONDS,
                 max_interval=MAX_INTERVAL_SECONDS):
        self._conninfo = dict(conninfo)
        self._conninfo["application_name"] = "vanguard_transaction_simulator"
        self._mode = mode.upper()
        self._min_interval = min_interval
        self._max_interval = max_interval
        self._stop = threading.Event()
        self._thread = None
        self.status = SimulationStatus()
        self._cycle_index = 0
        self._accounts = []

    def start(self):
        if self._thread is not None and self._thread.is_alive():
            return
        self._thread = threading.Thread(target=self._run, name="vanguard-simulator", daemon=True)
        self._thread.start()

    def stop(self):
        self._stop.set()
        if self._thread is not None:
            self._thread.join(timeout=5)

    def _run(self):
        self._set_active(False)
        try:
            with psycopg.connect(**self._conninfo, row_factory=dict_row) as connection:
                with connection.cursor() as cursor:
                    cursor.execute(
                        "SELECT pg_try_advisory_lock(%s) AS acquired",
                        (ADVISORY_LOCK_KEY,),
                    )
                    acquired = cursor.fetchone()["acquired"]
                if not acquired:
                    log.info("Another simulator worker owns the advisory lock")
                    return

                self._set_active(True)
                log.info("Transaction simulator started in %s mode", self._mode)
                self._run_locked(connection)
        except Exception:
            log.exception("Transaction simulator stopped because of an unexpected error")
        finally:
            self._set_active(False)

    def _run_locked(self, connection):
        session = db.RoutineSession(connection)
        while not self._stop.wait(random.randint(self._min_interval, self._max_interval)):
            try:
                self._generate_transaction(session)
                connection.commit()
            except Exception:
                connection.rollback()
                log.exception("Transaction simulation attempt failed")

    def _generate_transaction(self, session):
        if not self._accounts:
            self._accounts = session.read("fn_get_accounts", None, 500, 0)
        if len(self._accounts) < 2:
            raise RuntimeError("At least two accounts are required for simulation")

        payload = self._next_payload()
        result = session.call("sp_process_transaction", *payload)
        transaction_id = result["p_transaction_id"]
        generated_at = datetime.now(timezone.utc)
        with self.status.lock:
            self.status.last_generated_at = generated_at
            self.status.last_transaction_id = transaction_id
            self.status.last_result = {
                "replayed": result["p_replayed"],
                "risk_score": str(result["p_risk_score"]) if result["p_risk_score"] is not None else None,
                "suspicion_level": result["p_suspicion_level"],
                "alert_id": result["p_alert_id"],
                "alert_created": result["p_alert_created"],
            }
        log.info(
            "Simulated transaction %s: level=%s score=%s alert=%s replayed=%s",
            transaction_id,
            result["p_suspicion_level"],
            result["p_risk_score"],
            result["p_alert_id"],
            result["p_replayed"],
        )

    def _next_payload(self):
        if self._mode == "NORMAL":
            scenario = "NORMAL"
        elif self._mode == "SUSPICIOUS":
            scenario = SUSPICIOUS_SCENARIO_CYCLE[
                self._cycle_index % len(SUSPICIOUS_SCENARIO_CYCLE)
            ]
        else:
            scenario = ROUND_ROBIN_CYCLE[self._cycle_index % len(ROUND_ROBIN_CYCLE)]
        self._cycle_index += 1

        if scenario == "HIGH":
            return self._high_payload()
        if scenario == "CRITICAL":
            return self._critical_payload()
        if scenario == "HIGH_SETUP":
            return self._high_setup_payload()
        if scenario == "CRITICAL_SETUP":
            return self._critical_setup_payload()
        return self._normal_payload()

    def _normal_payload(self):
        sender, receiver = random.sample(self._accounts, 2)
        amount = round(random.uniform(100, 5000), 2)
        return self._payload(sender["account_id"], receiver["account_id"], amount, "TRANSFER")

    def _high_payload(self):
        # Seeded history supplies the circular legs; the repeated sender
        # activity makes this transaction score HIGH.
        return self._payload(201, 202, 1500, "TRANSFER")

    def _high_setup_payload(self):
        receivers = (201, 202, 203, 204)
        receiver = receivers[(self._cycle_index - 1) % len(receivers)]
        return self._payload(209, receiver, random.choice((100, 110, 120, 130)), "TRANSFER")

    def _critical_setup_payload(self):
        return self._payload(207, 201, random.choice((100, 200, 300, 400)), "TRANSFER")

    def _critical_payload(self):
        # The four setup rows establish rapid movement and new counterparties;
        # seeded history supplies the amount and circular-flow evidence.
        return self._payload(207, 206, 10000, "TRANSFER")

    def _payload(self, sender, receiver, amount, transaction_type):
        reference = f"SIM-{uuid4().hex.upper()}"
        return (
            sender,
            receiver,
            None,
            amount,
            "INR",
            transaction_type,
            datetime.now(timezone.utc),
            "COMPLETED",
            reference,
        )

    def _set_active(self, active):
        with self.status.lock:
            self.status.active = active


def status_dict(status):
    with status.lock:
        return {
            "active": status.active,
            "last_generated_at": status.last_generated_at.isoformat()
            if status.last_generated_at else None,
            "last_transaction_id": status.last_transaction_id,
            "last_result": dict(status.last_result),
        }
