-- =====================================================================
-- VanGuard — AML Transaction Investigation System
-- database/schema.sql : tables, constraints and indexes ONLY
--
-- Source of truth: docs/project/RDBMS_MASTER_PLAN.md Sections 5, 6, 7 and 20.
-- Approved application tables: 12 original core tables + ALERT_STATUS_HISTORY.
--
-- Rules for this file (Section 8, schema-only phase):
--   * No INSERT / UPDATE / DELETE / MERGE, no seed or demo data.
--   * No views, functions, procedures or triggers.
--   * No DROP / TRUNCATE / destructive replacement.
--   * Plain CREATE (no IF NOT EXISTS) inside one transaction, so that a
--     collision with an existing object fails loudly instead of silently
--     keeping a different definition. Inspect the target database first.
--
-- Identifier note: the plan writes table names unquoted (CUSTOMER, ACCOUNT,
-- ...), which PostgreSQL folds to lowercase. "TRANSACTION" is always quoted,
-- so its catalog name is upper-case TRANSACTION.
-- =====================================================================

BEGIN;

SET search_path = public;

-- ---------------------------------------------------------------------
-- 5.1 CUSTOMER
-- ---------------------------------------------------------------------
CREATE TABLE CUSTOMER (
    customer_id  BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name    VARCHAR(150) NOT NULL,
    email        VARCHAR(254) NULL,
    phone        VARCHAR(20)  NULL,
    created_at   TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    status       VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE',
    CONSTRAINT uq_customer_email UNIQUE (email),
    CONSTRAINT ck_customer_status CHECK (status IN ('ACTIVE', 'INACTIVE', 'BLOCKED'))
);

-- ---------------------------------------------------------------------
-- 5.2 ACCOUNT  (CUSTOMER 1:N ACCOUNT)
-- balance is never changed by transaction monitoring (Section 20.3.2).
-- ---------------------------------------------------------------------
CREATE TABLE ACCOUNT (
    account_id      BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_id     BIGINT        NOT NULL,
    account_number  VARCHAR(34)   NOT NULL,
    account_type    VARCHAR(30)   NOT NULL,
    balance         NUMERIC(19,2) NOT NULL DEFAULT 0,
    currency_code   CHAR(3)       NOT NULL DEFAULT 'INR',
    created_at      TIMESTAMPTZ   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    status          VARCHAR(20)   NOT NULL DEFAULT 'ACTIVE',
    CONSTRAINT fk_account_customer
        FOREIGN KEY (customer_id) REFERENCES CUSTOMER (customer_id) ON DELETE RESTRICT,
    CONSTRAINT uq_account_number UNIQUE (account_number),
    CONSTRAINT ck_account_type CHECK (account_type IN ('SAVINGS', 'CURRENT', 'BUSINESS', 'OTHER')),
    CONSTRAINT ck_account_balance CHECK (balance >= 0),
    CONSTRAINT ck_account_status CHECK (status IN ('ACTIVE', 'INACTIVE', 'FROZEN', 'CLOSED'))
);

-- ---------------------------------------------------------------------
-- 5.3 MERCHANT
-- ---------------------------------------------------------------------
CREATE TABLE MERCHANT (
    merchant_id        BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    merchant_name      VARCHAR(150) NOT NULL,
    merchant_category  VARCHAR(80)  NULL,
    status             VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE',
    created_at         TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT ck_merchant_status CHECK (status IN ('ACTIVE', 'INACTIVE', 'BLOCKED'))
);

-- ---------------------------------------------------------------------
-- 5.4 "TRANSACTION"  (ACCOUNT 1:N as sender, ACCOUNT 1:N as receiver,
--                     MERCHANT 1:N)
-- All five transaction_type values are preserved. How DEPOSIT/WITHDRAWAL
-- are processed is UNDECIDED (Section 20.3.1); no convention is assumed here.
-- ---------------------------------------------------------------------
CREATE TABLE "TRANSACTION" (
    transaction_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sender_account_id    BIGINT        NOT NULL,
    receiver_account_id  BIGINT        NOT NULL,
    merchant_id          BIGINT        NULL,
    amount               NUMERIC(19,2) NOT NULL,
    currency_code        CHAR(3)       NOT NULL DEFAULT 'INR',
    transaction_type     VARCHAR(30)   NOT NULL,
    transaction_time     TIMESTAMPTZ   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    status               VARCHAR(20)   NOT NULL DEFAULT 'PENDING',
    reference_code       VARCHAR(100)  NULL,
    created_at           TIMESTAMPTZ   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_transaction_sender
        FOREIGN KEY (sender_account_id) REFERENCES ACCOUNT (account_id) ON DELETE RESTRICT,
    CONSTRAINT fk_transaction_receiver
        FOREIGN KEY (receiver_account_id) REFERENCES ACCOUNT (account_id) ON DELETE RESTRICT,
    CONSTRAINT fk_transaction_merchant
        FOREIGN KEY (merchant_id) REFERENCES MERCHANT (merchant_id) ON DELETE RESTRICT,
    CONSTRAINT uq_transaction_reference_code UNIQUE (reference_code),
    CONSTRAINT ck_transaction_amount CHECK (amount > 0),
    CONSTRAINT ck_transaction_type
        CHECK (transaction_type IN ('TRANSFER', 'PAYMENT', 'DEPOSIT', 'WITHDRAWAL', 'OTHER')),
    CONSTRAINT ck_transaction_status
        CHECK (status IN ('PENDING', 'COMPLETED', 'FAILED', 'REVERSED')),
    CONSTRAINT ck_transaction_distinct_accounts
        CHECK (sender_account_id <> receiver_account_id)
);

-- ---------------------------------------------------------------------
-- 5.5 RISK_RULE
-- No rule rows are inserted here: weights/thresholds need owner approval
-- (Section 20.4).
-- ---------------------------------------------------------------------
CREATE TABLE RISK_RULE (
    rule_id                BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    rule_name              VARCHAR(100)  NOT NULL,
    rule_type              VARCHAR(50)   NOT NULL,
    description            TEXT          NOT NULL,
    weight                 NUMERIC(5,2)  NOT NULL,
    threshold              NUMERIC(19,4) NULL,
    time_window_minutes    INTEGER       NULL,
    minimum_history_count  INTEGER       NOT NULL DEFAULT 0,
    is_enabled             BOOLEAN       NOT NULL DEFAULT TRUE,
    created_at             TIMESTAMPTZ   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at             TIMESTAMPTZ   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_risk_rule_name UNIQUE (rule_name),
    CONSTRAINT ck_risk_rule_type
        CHECK (rule_type IN ('CIRCULAR_TRANSACTION', 'RAPID_MOVEMENT', 'AMOUNT_ANOMALY', 'UNUSUAL_RELATIONSHIPS')),
    CONSTRAINT ck_risk_rule_weight CHECK (weight BETWEEN 0 AND 100),
    CONSTRAINT ck_risk_rule_threshold CHECK (threshold IS NULL OR threshold >= 0),
    CONSTRAINT ck_risk_rule_time_window CHECK (time_window_minutes IS NULL OR time_window_minutes > 0),
    CONSTRAINT ck_risk_rule_min_history CHECK (minimum_history_count >= 0)
);

-- ---------------------------------------------------------------------
-- 5.6 RISK_ASSESSMENT  ("TRANSACTION" 1:1 current assessment)
-- UNIQUE(transaction_id): one current assessment per transaction; a
-- reassessment updates this row and increments assessment_version.
-- UNIQUE(assessment_id, transaction_id) exists only as the target of the
-- AML_ALERT composite FK (Section 5.8 consistency requirement).
-- ---------------------------------------------------------------------
CREATE TABLE RISK_ASSESSMENT (
    assessment_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    transaction_id      BIGINT       NOT NULL,
    risk_score          NUMERIC(5,2) NOT NULL,
    suspicion_level     VARCHAR(20)  NOT NULL,
    primary_pattern     VARCHAR(50)  NULL,
    recommended_action  VARCHAR(100) NULL,
    assessed_at         TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    assessment_version  INTEGER      NOT NULL DEFAULT 1,
    assessment_notes    TEXT         NULL,
    CONSTRAINT fk_risk_assessment_transaction
        FOREIGN KEY (transaction_id) REFERENCES "TRANSACTION" (transaction_id) ON DELETE RESTRICT,
    CONSTRAINT uq_risk_assessment_transaction UNIQUE (transaction_id),
    CONSTRAINT uq_risk_assessment_id_transaction UNIQUE (assessment_id, transaction_id),
    CONSTRAINT ck_risk_assessment_score CHECK (risk_score BETWEEN 0 AND 100),
    CONSTRAINT ck_risk_assessment_level
        CHECK (suspicion_level IN ('NORMAL', 'LOW', 'MEDIUM', 'HIGH', 'CRITICAL')),
    CONSTRAINT ck_risk_assessment_pattern
        CHECK (primary_pattern IN ('CIRCULAR_TRANSACTION', 'RAPID_MOVEMENT', 'AMOUNT_ANOMALY', 'UNUSUAL_RELATIONSHIPS', 'NONE')),
    CONSTRAINT ck_risk_assessment_version CHECK (assessment_version > 0)
);

-- ---------------------------------------------------------------------
-- 5.7 RISK_SIGNAL  (RISK_ASSESSMENT 1:N, RISK_RULE 1:N)
-- UNIQUE(assessment_id, rule_id): one signal per rule per assessment
-- (Section 11 "Assessment consistency" and Prompt 2 Task 2).
-- ---------------------------------------------------------------------
CREATE TABLE RISK_SIGNAL (
    signal_id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    assessment_id       BIGINT       NOT NULL,
    rule_id             BIGINT       NOT NULL,
    signal_type         VARCHAR(50)  NOT NULL,
    description         TEXT         NOT NULL,
    score_contribution  NUMERIC(5,2) NOT NULL DEFAULT 0,
    detected_at         TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    evidence_summary    TEXT         NULL,
    CONSTRAINT fk_risk_signal_assessment
        FOREIGN KEY (assessment_id) REFERENCES RISK_ASSESSMENT (assessment_id) ON DELETE RESTRICT,
    CONSTRAINT fk_risk_signal_rule
        FOREIGN KEY (rule_id) REFERENCES RISK_RULE (rule_id) ON DELETE RESTRICT,
    CONSTRAINT uq_risk_signal_assessment_rule UNIQUE (assessment_id, rule_id),
    CONSTRAINT ck_risk_signal_contribution CHECK (score_contribution BETWEEN 0 AND 100)
);

-- ---------------------------------------------------------------------
-- 5.10 ANALYST  (created before EVIDENCE because EVIDENCE references it)
-- Application records only; no passwords stored.
-- ---------------------------------------------------------------------
CREATE TABLE ANALYST (
    analyst_id  BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name   VARCHAR(150) NOT NULL,
    email       VARCHAR(254) NOT NULL,
    role        VARCHAR(50)  NOT NULL DEFAULT 'AML_ANALYST',
    department  VARCHAR(100) NULL,
    status      VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE',
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_analyst_email UNIQUE (email),
    CONSTRAINT ck_analyst_role CHECK (role IN ('AML_ANALYST', 'SENIOR_ANALYST', 'SUPERVISOR')),
    CONSTRAINT ck_analyst_status CHECK (status IN ('ACTIVE', 'INACTIVE'))
);

-- ---------------------------------------------------------------------
-- 5.8 AML_ALERT  ("TRANSACTION" 1:N, RISK_ASSESSMENT 1:N)
-- Composite FK guarantees the alert's assessment belongs to the same
-- transaction. UNIQUE(assessment_id, alert_type) is the approved
-- duplicate-alert policy (user decision, 21 Oct 2026).
-- ---------------------------------------------------------------------
CREATE TABLE AML_ALERT (
    alert_id        BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    transaction_id  BIGINT       NOT NULL,
    assessment_id   BIGINT       NOT NULL,
    alert_type      VARCHAR(50)  NOT NULL,
    severity        VARCHAR(20)  NOT NULL,
    alert_status    VARCHAR(30)  NOT NULL DEFAULT 'OPEN',
    title           VARCHAR(200) NOT NULL,
    description     TEXT         NULL,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    resolved_at     TIMESTAMPTZ  NULL,
    updated_at      TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_aml_alert_transaction
        FOREIGN KEY (transaction_id) REFERENCES "TRANSACTION" (transaction_id) ON DELETE RESTRICT,
    CONSTRAINT fk_aml_alert_assessment
        FOREIGN KEY (assessment_id) REFERENCES RISK_ASSESSMENT (assessment_id) ON DELETE RESTRICT,
    CONSTRAINT fk_aml_alert_assessment_transaction
        FOREIGN KEY (assessment_id, transaction_id)
        REFERENCES RISK_ASSESSMENT (assessment_id, transaction_id) ON DELETE RESTRICT,
    CONSTRAINT uq_aml_alert_assessment_type UNIQUE (assessment_id, alert_type),
    CONSTRAINT ck_aml_alert_severity CHECK (severity IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')),
    CONSTRAINT ck_aml_alert_status
        CHECK (alert_status IN ('OPEN', 'UNDER_REVIEW', 'ESCALATED', 'RESOLVED', 'CLOSED')),
    CONSTRAINT ck_aml_alert_resolved_after_created
        CHECK (resolved_at IS NULL OR resolved_at >= created_at)
);

-- ---------------------------------------------------------------------
-- 5.9 EVIDENCE  (AML_ALERT 1:N, "TRANSACTION" 1:N, ANALYST 1:N)
-- ---------------------------------------------------------------------
CREATE TABLE EVIDENCE (
    evidence_id            BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    alert_id               BIGINT      NOT NULL,
    source_transaction_id  BIGINT      NOT NULL,
    evidence_type          VARCHAR(50) NOT NULL,
    description            TEXT        NOT NULL,
    evidence_data          JSONB       NULL,
    recorded_by            BIGINT      NULL,
    created_at             TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_evidence_alert
        FOREIGN KEY (alert_id) REFERENCES AML_ALERT (alert_id) ON DELETE RESTRICT,
    CONSTRAINT fk_evidence_source_transaction
        FOREIGN KEY (source_transaction_id) REFERENCES "TRANSACTION" (transaction_id) ON DELETE RESTRICT,
    CONSTRAINT fk_evidence_recorded_by
        FOREIGN KEY (recorded_by) REFERENCES ANALYST (analyst_id) ON DELETE RESTRICT,
    CONSTRAINT ck_evidence_type
        CHECK (evidence_type IN ('TRANSACTION_RECORD', 'CIRCULAR_FLOW', 'RAPID_MOVEMENT', 'AMOUNT_ANOMALY',
                                 'ACCOUNT_RELATIONSHIP', 'ANALYST_NOTE', 'OTHER'))
);

-- ---------------------------------------------------------------------
-- 5.11 INVESTIGATION_CASE  (AML_ALERT 1:0..1, ANALYST 1:N)
-- ---------------------------------------------------------------------
CREATE TABLE INVESTIGATION_CASE (
    case_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    alert_id      BIGINT      NOT NULL,
    assigned_to   BIGINT      NULL,
    case_status   VARCHAR(30) NOT NULL DEFAULT 'OPEN',
    priority      VARCHAR(20) NOT NULL,
    case_summary  TEXT        NULL,
    opened_at     TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    closed_at     TIMESTAMPTZ NULL,
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_investigation_case_alert
        FOREIGN KEY (alert_id) REFERENCES AML_ALERT (alert_id) ON DELETE RESTRICT,
    CONSTRAINT fk_investigation_case_assigned_to
        FOREIGN KEY (assigned_to) REFERENCES ANALYST (analyst_id) ON DELETE RESTRICT,
    CONSTRAINT uq_investigation_case_alert UNIQUE (alert_id),
    CONSTRAINT ck_investigation_case_status CHECK (case_status IN ('OPEN', 'IN_PROGRESS', 'CLOSED')),
    CONSTRAINT ck_investigation_case_priority CHECK (priority IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')),
    CONSTRAINT ck_investigation_case_closed_state
        CHECK ((case_status = 'CLOSED' AND closed_at IS NOT NULL)
            OR (case_status IN ('OPEN', 'IN_PROGRESS') AND closed_at IS NULL)),
    CONSTRAINT ck_investigation_case_closed_after_opened
        CHECK (closed_at IS NULL OR closed_at >= opened_at)
);

-- ---------------------------------------------------------------------
-- 5.12 INVESTIGATION_ACTION  (INVESTIGATION_CASE 1:N, ANALYST 1:N)
-- Append-only history (enforced by routines/permissions in later phases).
-- ---------------------------------------------------------------------
CREATE TABLE INVESTIGATION_ACTION (
    action_id        BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    case_id          BIGINT      NOT NULL,
    performed_by     BIGINT      NOT NULL,
    action_type      VARCHAR(50) NOT NULL,
    remarks          TEXT        NOT NULL,
    previous_status  VARCHAR(30) NULL,
    new_status       VARCHAR(30) NULL,
    action_time      TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_investigation_action_case
        FOREIGN KEY (case_id) REFERENCES INVESTIGATION_CASE (case_id) ON DELETE RESTRICT,
    CONSTRAINT fk_investigation_action_performed_by
        FOREIGN KEY (performed_by) REFERENCES ANALYST (analyst_id) ON DELETE RESTRICT,
    CONSTRAINT ck_investigation_action_type
        CHECK (action_type IN ('CASE_OPENED', 'TRANSACTION_REVIEWED', 'EVIDENCE_ADDED', 'NOTE_ADDED',
                               'ALERT_ESCALATED', 'STATUS_CHANGED', 'CASE_CLOSED', 'OTHER'))
);

-- ---------------------------------------------------------------------
-- 13th approved table: ALERT_STATUS_HISTORY  (AML_ALERT 1:N, ANALYST 1:N)
-- Section 20.3.5 + user decisions (21 Oct 2026):
--   * Records real transitions only; alert creation (initial OPEN) is NOT
--     logged, so old_status is NOT NULL.
--   * No-op rows are rejected: old_status <> new_status.
--   * Does not reference INVESTIGATION_CASE, so it works before a case exists.
--   * reason is optional.
--   * Append-only at the application level (no update/delete routine).
-- ---------------------------------------------------------------------
CREATE TABLE ALERT_STATUS_HISTORY (
    history_id  BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    alert_id    BIGINT      NOT NULL,
    old_status  VARCHAR(30) NOT NULL,
    new_status  VARCHAR(30) NOT NULL,
    changed_at  TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    changed_by  BIGINT      NULL,
    reason      TEXT        NULL,
    CONSTRAINT fk_alert_status_history_alert
        FOREIGN KEY (alert_id) REFERENCES AML_ALERT (alert_id) ON DELETE RESTRICT,
    CONSTRAINT fk_alert_status_history_changed_by
        FOREIGN KEY (changed_by) REFERENCES ANALYST (analyst_id) ON DELETE RESTRICT,
    CONSTRAINT ck_alert_status_history_old_status
        CHECK (old_status IN ('OPEN', 'UNDER_REVIEW', 'ESCALATED', 'RESOLVED', 'CLOSED')),
    CONSTRAINT ck_alert_status_history_new_status
        CHECK (new_status IN ('OPEN', 'UNDER_REVIEW', 'ESCALATED', 'RESOLVED', 'CLOSED')),
    CONSTRAINT ck_alert_status_history_real_change CHECK (old_status <> new_status)
);

-- =====================================================================
-- Section 7 indexes
-- PK/UNIQUE constraints already create indexes. Two Section 7 entries are
-- intentionally NOT created because an existing UNIQUE index already has
-- the same leading column:
--   RISK_SIGNAL(assessment_id) -> covered by uq_risk_signal_assessment_rule
--   AML_ALERT(assessment_id)   -> covered by uq_aml_alert_assessment_type
-- =====================================================================
CREATE INDEX ix_account_customer_id
    ON ACCOUNT (customer_id);

CREATE INDEX ix_transaction_sender_time
    ON "TRANSACTION" (sender_account_id, transaction_time);

CREATE INDEX ix_transaction_receiver_time
    ON "TRANSACTION" (receiver_account_id, transaction_time);

CREATE INDEX ix_transaction_time
    ON "TRANSACTION" (transaction_time);

CREATE INDEX ix_transaction_status_time
    ON "TRANSACTION" (status, transaction_time);

CREATE INDEX ix_risk_signal_rule_id
    ON RISK_SIGNAL (rule_id);

CREATE INDEX ix_aml_alert_transaction_id
    ON AML_ALERT (transaction_id);

CREATE INDEX ix_aml_alert_status_severity
    ON AML_ALERT (alert_status, severity);

CREATE INDEX ix_evidence_alert_id
    ON EVIDENCE (alert_id);

CREATE INDEX ix_evidence_source_transaction_id
    ON EVIDENCE (source_transaction_id);

CREATE INDEX ix_investigation_case_status_priority
    ON INVESTIGATION_CASE (case_status, priority);

CREATE INDEX ix_investigation_case_assigned_to
    ON INVESTIGATION_CASE (assigned_to);

CREATE INDEX ix_investigation_action_case_time
    ON INVESTIGATION_ACTION (case_id, action_time);

-- Approved alert-history lookup: chronological history of one alert.
CREATE INDEX ix_alert_status_history_alert_time
    ON ALERT_STATUS_HISTORY (alert_id, changed_at);

COMMIT;
