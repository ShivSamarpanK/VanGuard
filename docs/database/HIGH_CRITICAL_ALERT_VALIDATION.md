# HIGH and CRITICAL Alert Validation

## Scope

The scenarios embedded in [`data.sql`](../../database/seed/data.sql) were
executed against `VanGuard`. The seed script adds transactions only through
`sp_process_transaction`; it does not insert assessments, signals, alerts, or
evidence directly.

The fixed reference codes make reruns idempotent. A replay returns the existing
transaction and assessment instead of creating duplicates.

## Configured scoring

| Rule | Contribution | Condition |
|---|---:|---|
| `CIRCULAR_TRANSACTION` | 35 | A completed three-account cycle closes |
| `RAPID_MOVEMENT` | 25 | At least five completed outgoing transactions in 60 minutes |
| `AMOUNT_ANOMALY` | 20 | At least 3x the earlier average with five earlier transactions |
| `UNUSUAL_RELATIONSHIPS` | 20 | At least three new counterparties in 1,440 minutes |

Alerts are generated for `HIGH` and `CRITICAL` assessments.

## Scenarios

### SC07 — HIGH

The final transaction is `522` (`VG-SC07-FINAL`), from account `201` to
account `202`, for INR 1,500 at `2026-11-03 21:30 +05:30`.

The preceding calls provide:

- Four earlier completed outgoing transactions from account `201` for rapid
  movement.
- `202 -> 203` and `203 -> 201` legs for the circular pattern.

Expected result: `35 + 25 = 60`, `HIGH`.

Actual result:

| Transaction | Assessment | Score | Classification | Signals | Alert |
|---:|---:|---:|---|---:|---:|
| 522 | 20 | 60.00 | HIGH | 2 | 1 (`HIGH`, `OPEN`) |

Signals were `CIRCULAR_TRANSACTION (+35)` and `RAPID_MOVEMENT (+25)`.

### SC08 — CRITICAL

The final transaction is `530` (`VG-SC08-FINAL`), from account `207` to
account `206`, for INR 10,000 at `2026-11-03 22:35 +05:30`.

The preceding calls provide five earlier outgoing transactions from account
`207` to distinct counterparties, plus `206 -> 208` and `208 -> 207` circular
legs.

Expected result: `35 + 25 + 20 + 20 = 100`, `CRITICAL`.

Actual result:

| Transaction | Assessment | Score | Classification | Signals | Alert |
|---:|---:|---:|---|---:|---:|
| 530 | 28 | 100.00 | CRITICAL | 4 | 2 (`CRITICAL`, `OPEN`) |

Signals were `CIRCULAR_TRANSACTION (+35)`, `RAPID_MOVEMENT (+25)`,
`AMOUNT_ANOMALY (+20)`, and `UNUSUAL_RELATIONSHIPS (+20)`.

## Verification results

| Check | Result |
|---|---|
| Transactions added | 15 |
| Assessments generated for added transactions | 15 |
| HIGH assessments | 1 |
| CRITICAL assessments | 1 |
| HIGH alerts | 1 |
| CRITICAL alerts | 1 |
| Duplicate scenario references | None |
| Alert evidence | Present for alerts 1 and 2 |
| Existing records deleted | No |

The dashboard summary returned:

| Metric | Actual |
|---|---:|
| Total transactions | 30 |
| Assessed transactions | 28 |
| Suspicious transactions (`HIGH` + `CRITICAL`) | 2 |
| Open alerts | 2 |
| Open HIGH/CRITICAL alerts | 2 |

Risk distribution:

| Level | Assessments |
|---|---:|
| NORMAL | 11 |
| LOW | 12 |
| MEDIUM | 3 |
| HIGH | 1 |
| CRITICAL | 1 |

The two unassessed transactions are the existing `PENDING` and `FAILED`
records, preserving the original business rule.
