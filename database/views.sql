-- =====================================================================
-- VanGuard — database/views.sql : reporting views ONLY
--
-- Approved by the project owner on 21 Oct 2026 as a "basic set": plain
-- read-only joins/aggregates with no new business rules.
-- These views are internal objects. Flask must never query them directly;
-- later approved read functions (Prompt 2) may select from them.
-- Requires database/schema.sql to be installed first.
-- =====================================================================

BEGIN;

SET search_path = public;

-- ---------------------------------------------------------------------
-- vw_transaction_risk_summary
-- One row per transaction with sender/receiver account numbers, merchant
-- name and the current risk assessment (NULL columns if not yet assessed).
-- ---------------------------------------------------------------------
CREATE VIEW vw_transaction_risk_summary AS
SELECT
    t.transaction_id,
    t.reference_code,
    t.transaction_type,
    t.status                AS transaction_status,
    t.amount,
    t.currency_code,
    t.transaction_time,
    t.sender_account_id,
    sa.account_number       AS sender_account_number,
    t.receiver_account_id,
    ra.account_number       AS receiver_account_number,
    t.merchant_id,
    m.merchant_name,
    a.assessment_id,
    a.risk_score,
    a.suspicion_level,
    a.primary_pattern,
    a.assessment_version,
    a.assessed_at
FROM "TRANSACTION" t
JOIN ACCOUNT sa              ON sa.account_id = t.sender_account_id
JOIN ACCOUNT ra              ON ra.account_id = t.receiver_account_id
LEFT JOIN MERCHANT m         ON m.merchant_id = t.merchant_id
LEFT JOIN RISK_ASSESSMENT a  ON a.transaction_id = t.transaction_id;

-- ---------------------------------------------------------------------
-- vw_alert_overview
-- One row per alert with its transaction, assessment and (optional) case.
-- ---------------------------------------------------------------------
CREATE VIEW vw_alert_overview AS
SELECT
    al.alert_id,
    al.alert_type,
    al.severity,
    al.alert_status,
    al.title,
    al.created_at           AS alert_created_at,
    al.resolved_at,
    al.updated_at           AS alert_updated_at,
    al.transaction_id,
    t.amount,
    t.currency_code,
    t.transaction_time,
    t.sender_account_id,
    t.receiver_account_id,
    al.assessment_id,
    a.risk_score,
    a.suspicion_level,
    c.case_id,
    c.case_status
FROM AML_ALERT al
JOIN "TRANSACTION" t            ON t.transaction_id = al.transaction_id
JOIN RISK_ASSESSMENT a          ON a.assessment_id = al.assessment_id
LEFT JOIN INVESTIGATION_CASE c  ON c.alert_id = al.alert_id;

-- ---------------------------------------------------------------------
-- vw_case_overview
-- One row per investigation case with its alert and assigned analyst.
-- ---------------------------------------------------------------------
CREATE VIEW vw_case_overview AS
SELECT
    c.case_id,
    c.case_status,
    c.priority,
    c.case_summary,
    c.opened_at,
    c.closed_at,
    c.updated_at            AS case_updated_at,
    c.alert_id,
    al.title                AS alert_title,
    al.severity             AS alert_severity,
    al.alert_status,
    al.transaction_id,
    c.assigned_to,
    an.full_name            AS assigned_analyst_name,
    an.status               AS assigned_analyst_status
FROM INVESTIGATION_CASE c
JOIN AML_ALERT al       ON al.alert_id = c.alert_id
LEFT JOIN ANALYST an    ON an.analyst_id = c.assigned_to;

-- ---------------------------------------------------------------------
-- vw_risk_distribution
-- Count of current assessments per suspicion level. All five levels are
-- always listed (the values allowed by ck_risk_assessment_level), so an
-- empty database returns five rows with count 0, never invented numbers.
-- ---------------------------------------------------------------------
CREATE VIEW vw_risk_distribution AS
SELECT
    lvl.suspicion_level,
    lvl.level_order,
    COUNT(a.assessment_id)  AS assessment_count
FROM (
    VALUES ('NORMAL', 1), ('LOW', 2), ('MEDIUM', 3), ('HIGH', 4), ('CRITICAL', 5)
) AS lvl (suspicion_level, level_order)
LEFT JOIN RISK_ASSESSMENT a ON a.suspicion_level = lvl.suspicion_level
GROUP BY lvl.suspicion_level, lvl.level_order;

COMMIT;
