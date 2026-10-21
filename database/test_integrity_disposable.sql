-- =====================================================================
-- VanGuard — database/test_integrity_disposable.sql
--
-- !!! DISPOSABLE TEST DATABASE ONLY !!!
-- This script INSERTS fictional fixtures to prove constraints work.
-- It aborts immediately unless the current database name starts with
-- 'vanguard_test_'. Never run it against the application database
-- (Section 20.4: zero demo data). Drop the test database afterwards.
--
-- Usage (from repo root):
--   createdb vanguard_test_<suffix>
--   psql -d vanguard_test_<suffix> -v ON_ERROR_STOP=1 -f database/schema.sql
--   psql -d vanguard_test_<suffix> -v ON_ERROR_STOP=1 -f database/views.sql
--   psql -d vanguard_test_<suffix> -v ON_ERROR_STOP=1 -f database/test_integrity_disposable.sql
--   dropdb vanguard_test_<suffix>
-- =====================================================================

\set ON_ERROR_STOP 1

-- Guard: refuse to run anywhere except a disposable test database.
DO $$
BEGIN
    IF current_database() NOT LIKE 'vanguard\_test\_%' THEN
        RAISE EXCEPTION 'Refusing to run: % is not a disposable vanguard_test_* database', current_database();
    END IF;
END
$$;

SET search_path = public;

CREATE TEMP TABLE test_result (
    test_no   SERIAL,
    test_name TEXT,
    expected  TEXT,
    observed  TEXT,
    passed    BOOLEAN
);

-- Run a statement that MUST fail with the given SQLSTATE.
CREATE FUNCTION pg_temp.expect_error(p_name TEXT, p_sql TEXT, p_sqlstate TEXT)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    BEGIN
        EXECUTE p_sql;
        INSERT INTO test_result (test_name, expected, observed, passed)
        VALUES (p_name, p_sqlstate, 'no error', FALSE);
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO test_result (test_name, expected, observed, passed)
        VALUES (p_name, p_sqlstate, SQLSTATE || ' ' || SQLERRM, SQLSTATE = p_sqlstate);
    END;
END
$$;

-- Run a statement that MUST succeed.
CREATE FUNCTION pg_temp.expect_ok(p_name TEXT, p_sql TEXT)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    BEGIN
        EXECUTE p_sql;
        INSERT INTO test_result (test_name, expected, observed, passed)
        VALUES (p_name, 'ok', 'ok', TRUE);
    EXCEPTION WHEN OTHERS THEN
        INSERT INTO test_result (test_name, expected, observed, passed)
        VALUES (p_name, 'ok', SQLSTATE || ' ' || SQLERRM, FALSE);
    END;
END
$$;

-- Record a boolean assertion.
CREATE FUNCTION pg_temp.expect_true(p_name TEXT, p_condition BOOLEAN)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO test_result (test_name, expected, observed, passed)
    VALUES (p_name, 'true', COALESCE(p_condition::text, 'null'), COALESCE(p_condition, FALSE));
END
$$;

-- ---------------------------------------------------------------------
-- Fictional fixtures (disposable DB only)
-- ---------------------------------------------------------------------
INSERT INTO customer (full_name, email) VALUES ('Test Customer A', 'a@test.invalid'), ('Test Customer B', NULL);
INSERT INTO account (customer_id, account_number, account_type, balance)
VALUES (1, 'TEST-ACC-1', 'SAVINGS', 1000.00),
       (1, 'TEST-ACC-2', 'CURRENT', 500.00),
       (2, 'TEST-ACC-3', 'BUSINESS', 0);
INSERT INTO merchant (merchant_name) VALUES ('Test Merchant');
INSERT INTO "TRANSACTION" (sender_account_id, receiver_account_id, merchant_id, amount, transaction_type, status, reference_code)
VALUES (1, 2, NULL, 100.00, 'TRANSFER', 'COMPLETED', 'TEST-REF-1'),
       (2, 3, 1,    50.00,  'PAYMENT',  'COMPLETED', 'TEST-REF-2');
INSERT INTO risk_rule (rule_name, rule_type, description, weight)
VALUES ('test rule circular', 'CIRCULAR_TRANSACTION', 'fixture', 35),
       ('test rule rapid', 'RAPID_MOVEMENT', 'fixture', 25);
INSERT INTO risk_assessment (transaction_id, risk_score, suspicion_level, primary_pattern)
VALUES (1, 60, 'HIGH', 'CIRCULAR_TRANSACTION'),
       (2, 0, 'NORMAL', 'NONE');
INSERT INTO risk_signal (assessment_id, rule_id, signal_type, description, score_contribution)
VALUES (1, 1, 'CIRCULAR_TRANSACTION', 'fixture', 35);
INSERT INTO analyst (full_name, email) VALUES ('Test Analyst', 'analyst@test.invalid');
INSERT INTO analyst (full_name, email, status) VALUES ('Inactive Analyst', 'inactive@test.invalid', 'INACTIVE');
INSERT INTO aml_alert (transaction_id, assessment_id, alert_type, severity, title)
VALUES (1, 1, 'CIRCULAR_TRANSACTION', 'HIGH', 'fixture alert');

-- ---------------------------------------------------------------------
-- Defaults and identity
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_true('CUSTOMER default status ACTIVE',
    (SELECT status = 'ACTIVE' AND created_at IS NOT NULL FROM customer WHERE customer_id = 1));
SELECT pg_temp.expect_true('ACCOUNT default currency INR, status ACTIVE, balance 0',
    (SELECT currency_code = 'INR' AND status = 'ACTIVE' AND balance = 0 FROM account WHERE account_id = 3));
SELECT pg_temp.expect_true('TRANSACTION default currency INR',
    (SELECT currency_code = 'INR' FROM "TRANSACTION" WHERE transaction_id = 1));
SELECT pg_temp.expect_ok('TRANSACTION default status PENDING',
    $q$INSERT INTO "TRANSACTION" (sender_account_id, receiver_account_id, amount, transaction_type) VALUES (3, 1, 1, 'OTHER')$q$);
SELECT pg_temp.expect_true('TRANSACTION default status is PENDING',
    (SELECT status = 'PENDING' FROM "TRANSACTION" WHERE transaction_id = 3));
SELECT pg_temp.expect_true('RISK_RULE defaults min_history 0, enabled true',
    (SELECT minimum_history_count = 0 AND is_enabled AND updated_at IS NOT NULL FROM risk_rule WHERE rule_id = 1));
SELECT pg_temp.expect_true('RISK_ASSESSMENT default version 1',
    (SELECT assessment_version = 1 FROM risk_assessment WHERE assessment_id = 1));
SELECT pg_temp.expect_true('ANALYST default role AML_ANALYST, status ACTIVE',
    (SELECT role = 'AML_ANALYST' AND status = 'ACTIVE' FROM analyst WHERE analyst_id = 1));
SELECT pg_temp.expect_true('AML_ALERT default status OPEN',
    (SELECT alert_status = 'OPEN' FROM aml_alert WHERE alert_id = 1));
SELECT pg_temp.expect_error('Identity GENERATED ALWAYS rejects explicit id',
    $q$INSERT INTO customer (customer_id, full_name) VALUES (999, 'x')$q$, '428C9');

-- ---------------------------------------------------------------------
-- CUSTOMER
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_error('CUSTOMER bad status', $q$INSERT INTO customer (full_name, status) VALUES ('x', 'DELETED')$q$, '23514');
SELECT pg_temp.expect_error('CUSTOMER duplicate email', $q$INSERT INTO customer (full_name, email) VALUES ('x', 'a@test.invalid')$q$, '23505');
SELECT pg_temp.expect_error('CUSTOMER null full_name', $q$INSERT INTO customer (full_name) VALUES (NULL)$q$, '23502');
SELECT pg_temp.expect_ok('CUSTOMER multiple NULL emails allowed', $q$INSERT INTO customer (full_name) VALUES ('Test Customer C')$q$);
SELECT pg_temp.expect_error('CUSTOMER delete with accounts is RESTRICTed', $q$DELETE FROM customer WHERE customer_id = 1$q$, '23001');

-- ---------------------------------------------------------------------
-- ACCOUNT
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_error('ACCOUNT orphan customer', $q$INSERT INTO account (customer_id, account_number, account_type) VALUES (999, 'X1', 'SAVINGS')$q$, '23503');
SELECT pg_temp.expect_error('ACCOUNT duplicate number', $q$INSERT INTO account (customer_id, account_number, account_type) VALUES (1, 'TEST-ACC-1', 'SAVINGS')$q$, '23505');
SELECT pg_temp.expect_error('ACCOUNT bad type', $q$INSERT INTO account (customer_id, account_number, account_type) VALUES (1, 'X2', 'LOAN')$q$, '23514');
SELECT pg_temp.expect_error('ACCOUNT negative balance', $q$INSERT INTO account (customer_id, account_number, account_type, balance) VALUES (1, 'X3', 'SAVINGS', -0.01)$q$, '23514');
SELECT pg_temp.expect_error('ACCOUNT bad status', $q$INSERT INTO account (customer_id, account_number, account_type, status) VALUES (1, 'X4', 'SAVINGS', 'BLOCKED')$q$, '23514');
SELECT pg_temp.expect_error('ACCOUNT account_number > 34 chars', $q$INSERT INTO account (customer_id, account_number, account_type) VALUES (1, repeat('9', 35), 'SAVINGS')$q$, '22001');
SELECT pg_temp.expect_error('ACCOUNT balance precision overflow NUMERIC(19,2)', $q$INSERT INTO account (customer_id, account_number, account_type, balance) VALUES (1, 'X5', 'SAVINGS', 100000000000000000)$q$, '22003');

-- ---------------------------------------------------------------------
-- MERCHANT
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_error('MERCHANT bad status', $q$INSERT INTO merchant (merchant_name, status) VALUES ('x', 'FROZEN')$q$, '23514');

-- ---------------------------------------------------------------------
-- "TRANSACTION"
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_error('TRANSACTION amount zero', $q$INSERT INTO "TRANSACTION" (sender_account_id, receiver_account_id, amount, transaction_type) VALUES (1, 2, 0, 'TRANSFER')$q$, '23514');
SELECT pg_temp.expect_error('TRANSACTION amount negative', $q$INSERT INTO "TRANSACTION" (sender_account_id, receiver_account_id, amount, transaction_type) VALUES (1, 2, -5, 'TRANSFER')$q$, '23514');
SELECT pg_temp.expect_error('TRANSACTION sender = receiver', $q$INSERT INTO "TRANSACTION" (sender_account_id, receiver_account_id, amount, transaction_type) VALUES (1, 1, 5, 'TRANSFER')$q$, '23514');
SELECT pg_temp.expect_error('TRANSACTION bad type', $q$INSERT INTO "TRANSACTION" (sender_account_id, receiver_account_id, amount, transaction_type) VALUES (1, 2, 5, 'REFUND')$q$, '23514');
SELECT pg_temp.expect_error('TRANSACTION bad status', $q$INSERT INTO "TRANSACTION" (sender_account_id, receiver_account_id, amount, transaction_type, status) VALUES (1, 2, 5, 'TRANSFER', 'DONE')$q$, '23514');
SELECT pg_temp.expect_error('TRANSACTION orphan sender', $q$INSERT INTO "TRANSACTION" (sender_account_id, receiver_account_id, amount, transaction_type) VALUES (999, 2, 5, 'TRANSFER')$q$, '23503');
SELECT pg_temp.expect_error('TRANSACTION orphan receiver', $q$INSERT INTO "TRANSACTION" (sender_account_id, receiver_account_id, amount, transaction_type) VALUES (1, 999, 5, 'TRANSFER')$q$, '23503');
SELECT pg_temp.expect_error('TRANSACTION orphan merchant', $q$INSERT INTO "TRANSACTION" (sender_account_id, receiver_account_id, merchant_id, amount, transaction_type) VALUES (1, 2, 999, 5, 'PAYMENT')$q$, '23503');
SELECT pg_temp.expect_error('TRANSACTION duplicate reference_code', $q$INSERT INTO "TRANSACTION" (sender_account_id, receiver_account_id, amount, transaction_type, reference_code) VALUES (1, 2, 5, 'TRANSFER', 'TEST-REF-1')$q$, '23505');
SELECT pg_temp.expect_ok('TRANSACTION schema accepts DEPOSIT value (workflow undecided)', $q$INSERT INTO "TRANSACTION" (sender_account_id, receiver_account_id, amount, transaction_type) VALUES (1, 2, 5, 'DEPOSIT')$q$);
SELECT pg_temp.expect_ok('TRANSACTION schema accepts WITHDRAWAL value (workflow undecided)', $q$INSERT INTO "TRANSACTION" (sender_account_id, receiver_account_id, amount, transaction_type) VALUES (2, 1, 5, 'WITHDRAWAL')$q$);
SELECT pg_temp.expect_true('Monitoring only: inserting transactions did not change ACCOUNT.balance',
    (SELECT SUM(balance) = 1500.00 FROM account));
SELECT pg_temp.expect_error('TRANSACTION delete with assessment is RESTRICTed', $q$DELETE FROM "TRANSACTION" WHERE transaction_id = 1$q$, '23001');
SELECT pg_temp.expect_error('ACCOUNT delete with transactions is RESTRICTed', $q$DELETE FROM account WHERE account_id = 1$q$, '23001');

-- ---------------------------------------------------------------------
-- RISK_RULE
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_error('RISK_RULE duplicate name', $q$INSERT INTO risk_rule (rule_name, rule_type, description, weight) VALUES ('test rule rapid', 'RAPID_MOVEMENT', 'x', 1)$q$, '23505');
SELECT pg_temp.expect_error('RISK_RULE bad type', $q$INSERT INTO risk_rule (rule_name, rule_type, description, weight) VALUES ('r1', 'GEO_ANOMALY', 'x', 1)$q$, '23514');
SELECT pg_temp.expect_error('RISK_RULE weight > 100', $q$INSERT INTO risk_rule (rule_name, rule_type, description, weight) VALUES ('r2', 'AMOUNT_ANOMALY', 'x', 100.01)$q$, '23514');
SELECT pg_temp.expect_error('RISK_RULE weight < 0', $q$INSERT INTO risk_rule (rule_name, rule_type, description, weight) VALUES ('r3', 'AMOUNT_ANOMALY', 'x', -1)$q$, '23514');
SELECT pg_temp.expect_error('RISK_RULE negative threshold', $q$INSERT INTO risk_rule (rule_name, rule_type, description, weight, threshold) VALUES ('r4', 'AMOUNT_ANOMALY', 'x', 1, -1)$q$, '23514');
SELECT pg_temp.expect_error('RISK_RULE time window 0', $q$INSERT INTO risk_rule (rule_name, rule_type, description, weight, time_window_minutes) VALUES ('r5', 'AMOUNT_ANOMALY', 'x', 1, 0)$q$, '23514');
SELECT pg_temp.expect_error('RISK_RULE negative min history', $q$INSERT INTO risk_rule (rule_name, rule_type, description, weight, minimum_history_count) VALUES ('r6', 'AMOUNT_ANOMALY', 'x', 1, -1)$q$, '23514');
SELECT pg_temp.expect_error('RISK_RULE null description', $q$INSERT INTO risk_rule (rule_name, rule_type, description, weight) VALUES ('r7', 'AMOUNT_ANOMALY', NULL, 1)$q$, '23502');

-- ---------------------------------------------------------------------
-- RISK_ASSESSMENT
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_error('RISK_ASSESSMENT second assessment for same transaction', $q$INSERT INTO risk_assessment (transaction_id, risk_score, suspicion_level) VALUES (1, 10, 'NORMAL')$q$, '23505');
SELECT pg_temp.expect_error('RISK_ASSESSMENT score > 100', $q$INSERT INTO risk_assessment (transaction_id, risk_score, suspicion_level) VALUES (3, 100.01, 'CRITICAL')$q$, '23514');
SELECT pg_temp.expect_error('RISK_ASSESSMENT score < 0', $q$INSERT INTO risk_assessment (transaction_id, risk_score, suspicion_level) VALUES (3, -1, 'NORMAL')$q$, '23514');
SELECT pg_temp.expect_error('RISK_ASSESSMENT bad level', $q$INSERT INTO risk_assessment (transaction_id, risk_score, suspicion_level) VALUES (3, 1, 'SEVERE')$q$, '23514');
SELECT pg_temp.expect_error('RISK_ASSESSMENT bad primary_pattern', $q$INSERT INTO risk_assessment (transaction_id, risk_score, suspicion_level, primary_pattern) VALUES (3, 1, 'NORMAL', 'GEO')$q$, '23514');
SELECT pg_temp.expect_error('RISK_ASSESSMENT version 0', $q$INSERT INTO risk_assessment (transaction_id, risk_score, suspicion_level, assessment_version) VALUES (3, 1, 'NORMAL', 0)$q$, '23514');
SELECT pg_temp.expect_error('RISK_ASSESSMENT orphan transaction', $q$INSERT INTO risk_assessment (transaction_id, risk_score, suspicion_level) VALUES (999, 1, 'NORMAL')$q$, '23503');
SELECT pg_temp.expect_ok('RISK_ASSESSMENT in-place reassessment keeps id, increments version',
    $q$UPDATE risk_assessment SET risk_score = 80, suspicion_level = 'CRITICAL', assessment_version = assessment_version + 1 WHERE assessment_id = 1$q$);
SELECT pg_temp.expect_true('RISK_ASSESSMENT version is now 2 on same row',
    (SELECT assessment_version = 2 FROM risk_assessment WHERE assessment_id = 1 AND transaction_id = 1));

-- ---------------------------------------------------------------------
-- RISK_SIGNAL
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_error('RISK_SIGNAL duplicate rule per assessment', $q$INSERT INTO risk_signal (assessment_id, rule_id, signal_type, description) VALUES (1, 1, 'x', 'x')$q$, '23505');
SELECT pg_temp.expect_ok('RISK_SIGNAL different rule same assessment', $q$INSERT INTO risk_signal (assessment_id, rule_id, signal_type, description, score_contribution) VALUES (1, 2, 'RAPID_MOVEMENT', 'x', 25)$q$);
SELECT pg_temp.expect_error('RISK_SIGNAL contribution > 100', $q$INSERT INTO risk_signal (assessment_id, rule_id, signal_type, description, score_contribution) VALUES (2, 1, 'x', 'x', 101)$q$, '23514');
SELECT pg_temp.expect_error('RISK_SIGNAL orphan rule', $q$INSERT INTO risk_signal (assessment_id, rule_id, signal_type, description) VALUES (2, 999, 'x', 'x')$q$, '23503');
SELECT pg_temp.expect_error('RISK_SIGNAL orphan assessment', $q$INSERT INTO risk_signal (assessment_id, rule_id, signal_type, description) VALUES (999, 1, 'x', 'x')$q$, '23503');
SELECT pg_temp.expect_error('RISK_RULE delete with signals is RESTRICTed', $q$DELETE FROM risk_rule WHERE rule_id = 1$q$, '23001');

-- ---------------------------------------------------------------------
-- AML_ALERT
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_error('AML_ALERT assessment from a different transaction (composite FK)',
    $q$INSERT INTO aml_alert (transaction_id, assessment_id, alert_type, severity, title) VALUES (2, 1, 'RAPID_MOVEMENT', 'HIGH', 'x')$q$, '23503');
SELECT pg_temp.expect_error('AML_ALERT duplicate (assessment, alert_type)',
    $q$INSERT INTO aml_alert (transaction_id, assessment_id, alert_type, severity, title) VALUES (1, 1, 'CIRCULAR_TRANSACTION', 'HIGH', 'x')$q$, '23505');
SELECT pg_temp.expect_ok('AML_ALERT second alert of another type on same assessment (1:N preserved)',
    $q$INSERT INTO aml_alert (transaction_id, assessment_id, alert_type, severity, title) VALUES (1, 1, 'RAPID_MOVEMENT', 'HIGH', 'x')$q$);
SELECT pg_temp.expect_error('AML_ALERT bad severity', $q$INSERT INTO aml_alert (transaction_id, assessment_id, alert_type, severity, title) VALUES (1, 1, 't1', 'NORMAL', 'x')$q$, '23514');
SELECT pg_temp.expect_error('AML_ALERT bad status', $q$INSERT INTO aml_alert (transaction_id, assessment_id, alert_type, severity, title, alert_status) VALUES (1, 1, 't2', 'HIGH', 'x', 'DONE')$q$, '23514');
SELECT pg_temp.expect_error('AML_ALERT resolved_at before created_at',
    $q$INSERT INTO aml_alert (transaction_id, assessment_id, alert_type, severity, title, created_at, resolved_at) VALUES (1, 1, 't3', 'HIGH', 'x', now(), now() - interval '1 day')$q$, '23514');
SELECT pg_temp.expect_error('AML_ALERT orphan transaction', $q$INSERT INTO aml_alert (transaction_id, assessment_id, alert_type, severity, title) VALUES (999, 1, 't4', 'HIGH', 'x')$q$, '23503');
SELECT pg_temp.expect_error('RISK_ASSESSMENT delete with signals/alerts is RESTRICTed', $q$DELETE FROM risk_assessment WHERE assessment_id = 1$q$, '23001');

-- ---------------------------------------------------------------------
-- EVIDENCE
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_ok('EVIDENCE valid row with JSONB', $q$INSERT INTO evidence (alert_id, source_transaction_id, evidence_type, description, evidence_data, recorded_by) VALUES (1, 1, 'CIRCULAR_FLOW', 'x', '{"transactions":[1,2]}', 1)$q$);
SELECT pg_temp.expect_ok('EVIDENCE system row with NULL recorded_by', $q$INSERT INTO evidence (alert_id, source_transaction_id, evidence_type, description) VALUES (1, 2, 'TRANSACTION_RECORD', 'x')$q$);
SELECT pg_temp.expect_error('EVIDENCE bad type', $q$INSERT INTO evidence (alert_id, source_transaction_id, evidence_type, description) VALUES (1, 1, 'PHOTO', 'x')$q$, '23514');
SELECT pg_temp.expect_error('EVIDENCE orphan alert', $q$INSERT INTO evidence (alert_id, source_transaction_id, evidence_type, description) VALUES (999, 1, 'OTHER', 'x')$q$, '23503');
SELECT pg_temp.expect_error('EVIDENCE orphan source transaction', $q$INSERT INTO evidence (alert_id, source_transaction_id, evidence_type, description) VALUES (1, 999, 'OTHER', 'x')$q$, '23503');
SELECT pg_temp.expect_error('EVIDENCE orphan analyst', $q$INSERT INTO evidence (alert_id, source_transaction_id, evidence_type, description, recorded_by) VALUES (1, 1, 'OTHER', 'x', 999)$q$, '23503');
SELECT pg_temp.expect_error('EVIDENCE invalid JSON', $q$INSERT INTO evidence (alert_id, source_transaction_id, evidence_type, description, evidence_data) VALUES (1, 1, 'OTHER', 'x', '{bad')$q$, '22P02');

-- ---------------------------------------------------------------------
-- ANALYST
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_error('ANALYST duplicate email', $q$INSERT INTO analyst (full_name, email) VALUES ('x', 'analyst@test.invalid')$q$, '23505');
SELECT pg_temp.expect_error('ANALYST null email', $q$INSERT INTO analyst (full_name, email) VALUES ('x', NULL)$q$, '23502');
SELECT pg_temp.expect_error('ANALYST bad role', $q$INSERT INTO analyst (full_name, email, role) VALUES ('x', 'r@test.invalid', 'ADMIN')$q$, '23514');
SELECT pg_temp.expect_error('ANALYST bad status', $q$INSERT INTO analyst (full_name, email, status) VALUES ('x', 's@test.invalid', 'BLOCKED')$q$, '23514');

-- ---------------------------------------------------------------------
-- ALERT_STATUS_HISTORY (before any case exists for alert 1)
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_ok('HISTORY real transition before case exists, reason/analyst optional',
    $q$INSERT INTO alert_status_history (alert_id, old_status, new_status) VALUES (1, 'OPEN', 'UNDER_REVIEW')$q$);
SELECT pg_temp.expect_ok('HISTORY transition with analyst and reason',
    $q$INSERT INTO alert_status_history (alert_id, old_status, new_status, changed_by, reason) VALUES (1, 'UNDER_REVIEW', 'ESCALATED', 1, 'fixture')$q$);
SELECT pg_temp.expect_error('HISTORY no-op transition rejected', $q$INSERT INTO alert_status_history (alert_id, old_status, new_status) VALUES (1, 'OPEN', 'OPEN')$q$, '23514');
SELECT pg_temp.expect_error('HISTORY initial NULL -> OPEN rejected (transitions only)', $q$INSERT INTO alert_status_history (alert_id, old_status, new_status) VALUES (1, NULL, 'OPEN')$q$, '23502');
SELECT pg_temp.expect_error('HISTORY bad old status', $q$INSERT INTO alert_status_history (alert_id, old_status, new_status) VALUES (1, 'NEW', 'OPEN')$q$, '23514');
SELECT pg_temp.expect_error('HISTORY bad new status', $q$INSERT INTO alert_status_history (alert_id, old_status, new_status) VALUES (1, 'OPEN', 'DONE')$q$, '23514');
SELECT pg_temp.expect_error('HISTORY orphan alert', $q$INSERT INTO alert_status_history (alert_id, old_status, new_status) VALUES (999, 'OPEN', 'CLOSED')$q$, '23503');
SELECT pg_temp.expect_error('HISTORY orphan analyst', $q$INSERT INTO alert_status_history (alert_id, old_status, new_status, changed_by) VALUES (1, 'OPEN', 'CLOSED', 999)$q$, '23503');
SELECT pg_temp.expect_true('HISTORY has 2 rows for alert 1 with no investigation case',
    (SELECT COUNT(*) = 2 FROM alert_status_history WHERE alert_id = 1)
    AND NOT EXISTS (SELECT 1 FROM investigation_case WHERE alert_id = 1));

-- ---------------------------------------------------------------------
-- INVESTIGATION_CASE
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_ok('CASE valid open case', $q$INSERT INTO investigation_case (alert_id, assigned_to, priority) VALUES (1, 1, 'HIGH')$q$);
SELECT pg_temp.expect_true('CASE default status OPEN', (SELECT case_status = 'OPEN' FROM investigation_case WHERE alert_id = 1));
SELECT pg_temp.expect_error('CASE second case for same alert (1:0..1)', $q$INSERT INTO investigation_case (alert_id, priority) VALUES (1, 'LOW')$q$, '23505');
SELECT pg_temp.expect_error('CASE CLOSED without closed_at', $q$INSERT INTO investigation_case (alert_id, priority, case_status) VALUES ((SELECT alert_id FROM aml_alert WHERE alert_type = 'RAPID_MOVEMENT'), 'LOW', 'CLOSED')$q$, '23514');
SELECT pg_temp.expect_error('CASE OPEN with closed_at', $q$INSERT INTO investigation_case (alert_id, priority, closed_at) VALUES ((SELECT alert_id FROM aml_alert WHERE alert_type = 'RAPID_MOVEMENT'), 'LOW', now())$q$, '23514');
SELECT pg_temp.expect_error('CASE closed_at before opened_at', $q$INSERT INTO investigation_case (alert_id, priority, case_status, opened_at, closed_at) VALUES ((SELECT alert_id FROM aml_alert WHERE alert_type = 'RAPID_MOVEMENT'), 'LOW', 'CLOSED', now(), now() - interval '1 day')$q$, '23514');
SELECT pg_temp.expect_error('CASE bad priority', $q$INSERT INTO investigation_case (alert_id, priority) VALUES ((SELECT alert_id FROM aml_alert WHERE alert_type = 'RAPID_MOVEMENT'), 'URGENT')$q$, '23514');
SELECT pg_temp.expect_error('CASE bad status', $q$INSERT INTO investigation_case (alert_id, priority, case_status) VALUES ((SELECT alert_id FROM aml_alert WHERE alert_type = 'RAPID_MOVEMENT'), 'LOW', 'PENDING')$q$, '23514');
SELECT pg_temp.expect_error('CASE orphan analyst', $q$INSERT INTO investigation_case (alert_id, priority, assigned_to) VALUES ((SELECT alert_id FROM aml_alert WHERE alert_type = 'RAPID_MOVEMENT'), 'LOW', 999)$q$, '23503');
SELECT pg_temp.expect_error('CASE orphan alert', $q$INSERT INTO investigation_case (alert_id, priority) VALUES (999, 'LOW')$q$, '23503');
SELECT pg_temp.expect_ok('CASE valid CLOSED with closed_at', $q$INSERT INTO investigation_case (alert_id, priority, case_status, closed_at) VALUES ((SELECT alert_id FROM aml_alert WHERE alert_type = 'RAPID_MOVEMENT'), 'LOW', 'CLOSED', now())$q$);
SELECT pg_temp.expect_error('AML_ALERT delete with evidence/case is RESTRICTed', $q$DELETE FROM aml_alert WHERE alert_id = 1$q$, '23001');

-- ---------------------------------------------------------------------
-- INVESTIGATION_ACTION
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_ok('ACTION valid', $q$INSERT INTO investigation_action (case_id, performed_by, action_type, remarks, previous_status, new_status) VALUES (1, 1, 'STATUS_CHANGED', 'x', 'OPEN', 'IN_PROGRESS')$q$);
SELECT pg_temp.expect_error('ACTION bad type', $q$INSERT INTO investigation_action (case_id, performed_by, action_type, remarks) VALUES (1, 1, 'DELETED', 'x')$q$, '23514');
SELECT pg_temp.expect_error('ACTION null remarks', $q$INSERT INTO investigation_action (case_id, performed_by, action_type, remarks) VALUES (1, 1, 'NOTE_ADDED', NULL)$q$, '23502');
SELECT pg_temp.expect_error('ACTION null performed_by', $q$INSERT INTO investigation_action (case_id, performed_by, action_type, remarks) VALUES (1, NULL, 'NOTE_ADDED', 'x')$q$, '23502');
SELECT pg_temp.expect_error('ACTION orphan case', $q$INSERT INTO investigation_action (case_id, performed_by, action_type, remarks) VALUES (999, 1, 'NOTE_ADDED', 'x')$q$, '23503');
SELECT pg_temp.expect_error('ANALYST delete with evidence/actions is RESTRICTed', $q$DELETE FROM analyst WHERE analyst_id = 1$q$, '23001');
SELECT pg_temp.expect_error('CASE delete with actions is RESTRICTed', $q$DELETE FROM investigation_case WHERE case_id = 1$q$, '23001');

-- ---------------------------------------------------------------------
-- Views with data present
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_true('vw_transaction_risk_summary: one row per transaction',
    (SELECT COUNT(*) FROM vw_transaction_risk_summary) = (SELECT COUNT(*) FROM "TRANSACTION"));
SELECT pg_temp.expect_true('vw_transaction_risk_summary: unassessed transaction has NULL assessment',
    (SELECT assessment_id IS NULL FROM vw_transaction_risk_summary WHERE transaction_id = 3));
SELECT pg_temp.expect_true('vw_alert_overview: one row per alert, case joined',
    (SELECT COUNT(*) FROM vw_alert_overview) = (SELECT COUNT(*) FROM aml_alert)
    AND (SELECT case_id IS NOT NULL FROM vw_alert_overview WHERE alert_id = 1));
SELECT pg_temp.expect_true('vw_case_overview: one row per case with analyst name',
    (SELECT COUNT(*) FROM vw_case_overview) = (SELECT COUNT(*) FROM investigation_case)
    AND (SELECT assigned_analyst_name = 'Test Analyst' FROM vw_case_overview WHERE case_id = 1));
SELECT pg_temp.expect_true('vw_risk_distribution: 5 levels, counts match assessments',
    (SELECT COUNT(*) FROM vw_risk_distribution) = 5
    AND (SELECT SUM(assessment_count) FROM vw_risk_distribution) = (SELECT COUNT(*) FROM risk_assessment)
    AND (SELECT assessment_count FROM vw_risk_distribution WHERE suspicion_level = 'CRITICAL') = 1);

SELECT pg_temp.expect_true('Monitoring only: ACCOUNT.balance unchanged at end of tests',
    (SELECT SUM(balance) = 1500.00 FROM account));

-- ---------------------------------------------------------------------
-- Results
-- ---------------------------------------------------------------------
\echo '==== Integrity test results ===='
SELECT test_no, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS result, test_name, expected, observed
FROM test_result ORDER BY test_no;

SELECT COUNT(*) AS total,
       COUNT(*) FILTER (WHERE passed) AS passed,
       COUNT(*) FILTER (WHERE NOT passed) AS failed
FROM test_result;
