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
        self._scenario = None
        self._scenario_step = 0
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
        if self._scenario is None and self._mode == "MIXED":
            if random.random() < 0.35:
                self._scenario = random.choice(("HIGH", "CRITICAL"))
                self._scenario_step = 0
        elif self._mode == "SUSPICIOUS" and self._scenario is None:
            self._scenario = random.choice(("HIGH", "CRITICAL"))
            self._scenario_step = 0

        if self._scenario is not None:
            payload = self._scenario_payload(self._scenario, self._scenario_step)
            self._scenario_step += 1
            if self._scenario_step >= len(self._scenario_steps(self._scenario)):
                self._scenario = None
                self._scenario_step = 0
            return payload
        return self._normal_payload()

    def _normal_payload(self):
        sender, receiver = random.sample(self._accounts, 2)
        amount = round(random.uniform(100, 5000), 2)
        return self._payload(sender["account_id"], receiver["account_id"], amount, "TRANSFER")

    def _scenario_steps(self, scenario):
        if scenario == "HIGH":
            return [
                (201, 202, 1000), (201, 202, 1100), (201, 202, 1200),
                (201, 202, 1300), (202, 203, 700), (203, 201, 800),
                (201, 202, 1500),
            ]
        return [
            (207, 201, 100), (207, 202, 200), (207, 203, 300),
            (207, 204, 400), (207, 205, 500), (206, 208, 600),
            (208, 207, 700), (207, 206, 10000),
        ]

    def _scenario_payload(self, scenario, step):
        sender, receiver, amount = self._scenario_steps(scenario)[step]
        return self._payload(sender, receiver, amount, "TRANSFER")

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
