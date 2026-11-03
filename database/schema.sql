

BEGIN;

SET search_path = public;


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


CREATE TABLE MERCHANT (
    merchant_id        BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    merchant_name      VARCHAR(150) NOT NULL,
    merchant_category  VARCHAR(80)  NULL,
    status             VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE',
    created_at         TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT ck_merchant_status CHECK (status IN ('ACTIVE', 'INACTIVE', 'BLOCKED'))
);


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


CREATE INDEX ix_alert_status_history_alert_time
    ON ALERT_STATUS_HISTORY (alert_id, changed_at);

COMMIT;
