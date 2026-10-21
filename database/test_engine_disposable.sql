-- =====================================================================
-- VanGuard — database/test_engine_disposable.sql
--
-- !!! DISPOSABLE TEST DATABASE ONLY !!!
-- Tests the PL/pgSQL engine: four rules, scoring/boundaries, replay,
-- reassessment/upgrade/downgrade, alert policy, alert-status history,
-- cases/actions, read functions, rollback/atomicity, permissions and
-- account-balance invariance. Inserts fictional fixtures, so it aborts
-- unless the database name starts with 'vanguard_test_'.
--
-- Usage (from repo root):
--   createdb vanguard_test_<suffix>
--   psql -d vanguard_test_<suffix> -v ON_ERROR_STOP=1 -f database/schema.sql
--   ... views.sql, functions.sql, procedures.sql, master_data.sql, permissions.sql, rule_config.sql
--   psql -d vanguard_test_<suffix> -v ON_ERROR_STOP=1 -f database/test_engine_disposable.sql
--   dropdb vanguard_test_<suffix>
--
-- Business calls run as the real runtime role (SET ROLE vanguard_app).
-- Only fixtures, rule-weight changes and the internal reassessment
-- procedure run as the admin.
-- =====================================================================

\set ON_ERROR_STOP 1

DO $$
BEGIN
    IF current_database() NOT LIKE 'vanguard\_test\_%' THEN
        RAISE EXCEPTION 'Refusing to run: % is not a disposable vanguard_test_* database', current_database();
    END IF;
END
$$;

SET search_path = public;

-- ---------------------------------------------------------------------
-- Test harness (temporary objects; disappear with the session)
-- ---------------------------------------------------------------------
CREATE TEMP TABLE test_result (
    test_no   SERIAL,
    test_name TEXT,
    expected  TEXT,
    observed  TEXT,
    passed    BOOLEAN
);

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

CREATE FUNCTION pg_temp.expect_true(p_name TEXT, p_condition BOOLEAN)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO test_result (test_name, expected, observed, passed)
    VALUES (p_name, 'true', COALESCE(p_condition::TEXT, 'null'), COALESCE(p_condition, FALSE));
END
$$;

-- Submits one COMPLETED (by default) transaction through the public
-- procedure. p_minutes is the offset from a fixed base time, so every
-- scenario is deterministic.
CREATE FUNCTION pg_temp.tx(p_sender BIGINT, p_receiver BIGINT, p_amount NUMERIC, p_minutes INTEGER,
                           p_ref TEXT, p_status TEXT DEFAULT 'COMPLETED')
RETURNS TABLE (transaction_id BIGINT, replayed BOOLEAN, assessment_id BIGINT, risk_score NUMERIC,
               suspicion_level VARCHAR, alert_id BIGINT, alert_created BOOLEAN)
LANGUAGE plpgsql AS $$
DECLARE
    v_tx BIGINT; v_replayed BOOLEAN; v_assessment BIGINT; v_score NUMERIC(5,2);
    v_level VARCHAR(20); v_alert BIGINT; v_created BOOLEAN;
BEGIN
    CALL public.sp_process_transaction(
        p_sender, p_receiver, NULL, p_amount, NULL, 'TRANSFER',
        TIMESTAMPTZ '2026-01-01 00:00:00+00' + make_interval(mins => p_minutes),
        p_status, p_ref,
        v_tx, v_replayed, v_assessment, v_score, v_level, v_alert, v_created);
    RETURN QUERY SELECT v_tx, v_replayed, v_assessment, v_score, v_level, v_alert, v_created;
END
$$;

-- Internal reassessment (admin only).
CREATE FUNCTION pg_temp.reassess(p_transaction_id BIGINT)
RETURNS TABLE (assessment_id BIGINT, assessment_version INTEGER, risk_score NUMERIC,
               suspicion_level VARCHAR, alert_id BIGINT, alert_created BOOLEAN)
LANGUAGE plpgsql AS $$
DECLARE
    v_assessment BIGINT; v_version INTEGER; v_score NUMERIC(5,2); v_level VARCHAR(20);
    v_alert BIGINT; v_created BOOLEAN;
BEGIN
    CALL public.sp_assess_transaction(p_transaction_id, v_assessment, v_version, v_score, v_level, v_alert, v_created);
    RETURN QUERY SELECT v_assessment, v_version, v_score, v_level, v_alert, v_created;
END
$$;

CREATE TEMP TABLE r (name TEXT PRIMARY KEY, transaction_id BIGINT, replayed BOOLEAN, assessment_id BIGINT,
                     risk_score NUMERIC, suspicion_level VARCHAR, alert_id BIGINT, alert_created BOOLEAN);

-- The harness must be usable by the runtime role during SET ROLE.
GRANT ALL ON test_result, r TO vanguard_app;
GRANT USAGE ON SEQUENCE test_result_test_no_seq TO vanguard_app;
GRANT EXECUTE ON FUNCTION pg_temp.expect_error(TEXT, TEXT, TEXT), pg_temp.expect_ok(TEXT, TEXT),
      pg_temp.expect_true(TEXT, BOOLEAN), pg_temp.tx(BIGINT, BIGINT, NUMERIC, INTEGER, TEXT, TEXT)
      TO vanguard_app;

-- ---------------------------------------------------------------------
-- Fictional fixtures (admin; disposable DB only)
-- ---------------------------------------------------------------------
INSERT INTO customer (full_name) VALUES ('Test Customer');
INSERT INTO account (customer_id, account_number, account_type, balance)
SELECT 1, 'ACC-' || lpad(g::TEXT, 2, '0'), 'SAVINGS', 1000.00
FROM generate_series(1, 40) g;
INSERT INTO merchant (merchant_name) VALUES ('Test Merchant');
INSERT INTO analyst (full_name, email) VALUES ('Analyst One', 'one@test.invalid'), ('Analyst Two', 'two@test.invalid');
INSERT INTO analyst (full_name, email, status) VALUES ('Inactive Analyst', 'inactive@test.invalid', 'INACTIVE');

CREATE TEMP TABLE balance_before AS SELECT account_id, balance FROM account;

SELECT pg_temp.expect_true('Setup: 4 approved rules configured (35/25/20/20)',
    (SELECT COUNT(*) = 4 AND SUM(weight) = 100 FROM risk_rule WHERE is_enabled));

-- =====================================================================
-- SCORE BANDS (single classification function)
-- =====================================================================
SELECT pg_temp.expect_true('Band 0 -> NORMAL', fn_classify_risk_level(0) = 'NORMAL');
SELECT pg_temp.expect_true('Band 19 -> NORMAL', fn_classify_risk_level(19) = 'NORMAL');
SELECT pg_temp.expect_true('Band 19.99 -> NORMAL', fn_classify_risk_level(19.99) = 'NORMAL');
SELECT pg_temp.expect_true('Band 20 -> LOW', fn_classify_risk_level(20) = 'LOW');
SELECT pg_temp.expect_true('Band 39 -> LOW', fn_classify_risk_level(39) = 'LOW');
SELECT pg_temp.expect_true('Band 40 -> MEDIUM', fn_classify_risk_level(40) = 'MEDIUM');
SELECT pg_temp.expect_true('Band 59 -> MEDIUM', fn_classify_risk_level(59) = 'MEDIUM');
SELECT pg_temp.expect_true('Band 60 -> HIGH', fn_classify_risk_level(60) = 'HIGH');
SELECT pg_temp.expect_true('Band 79 -> HIGH', fn_classify_risk_level(79) = 'HIGH');
SELECT pg_temp.expect_true('Band 80 -> CRITICAL', fn_classify_risk_level(80) = 'CRITICAL');
SELECT pg_temp.expect_true('Band 100 -> CRITICAL', fn_classify_risk_level(100) = 'CRITICAL');
SELECT pg_temp.expect_error('Band -0.01 rejected', 'SELECT fn_classify_risk_level(-0.01)', '22023');
SELECT pg_temp.expect_error('Band 100.01 rejected', 'SELECT fn_classify_risk_level(100.01)', '22023');
SELECT pg_temp.expect_error('Band NULL rejected', 'SELECT fn_classify_risk_level(NULL)', '22023');

-- =====================================================================
-- Everything below runs as the runtime role unless RESET ROLE is used.
-- =====================================================================
SET ROLE vanguard_app;

-- ---------------------------------------------------------------------
-- NORMAL transaction: no signals
-- ---------------------------------------------------------------------
INSERT INTO r SELECT 'normal', * FROM pg_temp.tx(1, 2, 100, 0, 'N-1');
SELECT pg_temp.expect_true('NORMAL: score 0, level NORMAL, no alert',
    (SELECT risk_score = 0 AND suspicion_level = 'NORMAL' AND alert_id IS NULL AND NOT alert_created AND NOT replayed FROM r WHERE name = 'normal'));
SELECT pg_temp.expect_true('NORMAL: primary pattern NONE and zero signals',
    (SELECT primary_pattern = 'NONE' FROM fn_get_transaction_details((SELECT transaction_id FROM r WHERE name = 'normal')))
    AND NOT EXISTS (SELECT 1 FROM fn_get_transaction_signals((SELECT transaction_id FROM r WHERE name = 'normal'))));
SELECT pg_temp.expect_true('NORMAL: amount rule recorded as NOT evaluated (no history)',
    (SELECT assessment_notes LIKE '%AMOUNT_ANOMALY not evaluated: 0 of 5%' FROM fn_get_transaction_details((SELECT transaction_id FROM r WHERE name = 'normal'))));

-- ---------------------------------------------------------------------
-- R1 CIRCULAR
-- ---------------------------------------------------------------------
INSERT INTO r SELECT 'c1', * FROM pg_temp.tx(3, 4, 100, 0, 'C-1');
INSERT INTO r SELECT 'c2', * FROM pg_temp.tx(4, 5, 100, 60, 'C-2');
INSERT INTO r SELECT 'c3', * FROM pg_temp.tx(5, 3, 100, 120, 'C-3');
SELECT pg_temp.expect_true('R1: first two legs score 0 (no cycle yet)',
    (SELECT bool_and(risk_score = 0) FROM r WHERE name IN ('c1', 'c2')));
SELECT pg_temp.expect_true('R1: closing leg fires -> 35 LOW, no alert',
    (SELECT risk_score = 35 AND suspicion_level = 'LOW' AND alert_id IS NULL FROM r WHERE name = 'c3'));
SELECT pg_temp.expect_true('R1: one CIRCULAR signal with cycle transaction IDs in summary',
    (SELECT COUNT(*) = 1 AND bool_and(signal_type = 'CIRCULAR_TRANSACTION')
            AND bool_and(evidence_summary = format('Cycle transactions: %s, %s, %s',
                (SELECT transaction_id FROM r WHERE name = 'c3'), (SELECT transaction_id FROM r WHERE name = 'c1'),
                (SELECT transaction_id FROM r WHERE name = 'c2')))
     FROM fn_get_transaction_signals((SELECT transaction_id FROM r WHERE name = 'c3'))));
SELECT pg_temp.expect_true('R1: primary pattern CIRCULAR_TRANSACTION',
    (SELECT primary_pattern = 'CIRCULAR_TRANSACTION' FROM fn_get_transaction_details((SELECT transaction_id FROM r WHERE name = 'c3'))));

INSERT INTO r SELECT 'cw1', * FROM pg_temp.tx(6, 7, 100, 0, 'CW-1');
INSERT INTO r SELECT 'cw2', * FROM pg_temp.tx(7, 8, 100, 60, 'CW-2');
INSERT INTO r SELECT 'cw3', * FROM pg_temp.tx(8, 6, 100, 1500, 'CW-3');
SELECT pg_temp.expect_true('R1: cycle with a leg outside 1440-minute window does not fire',
    (SELECT risk_score = 0 FROM r WHERE name = 'cw3'));

INSERT INTO r SELECT 'cp1', * FROM pg_temp.tx(9, 10, 100, 0, 'CP-1');
INSERT INTO r SELECT 'cp2', * FROM pg_temp.tx(10, 11, 100, 10, 'CP-2', 'PENDING');
INSERT INTO r SELECT 'cp3', * FROM pg_temp.tx(11, 9, 100, 20, 'CP-3');
SELECT pg_temp.expect_true('R1: cycle with a non-COMPLETED leg does not fire',
    (SELECT risk_score = 0 FROM r WHERE name = 'cp3'));

-- ---------------------------------------------------------------------
-- R2 RAPID MOVEMENT (window 60, threshold 5)
-- ---------------------------------------------------------------------
INSERT INTO r SELECT 'rp' || g, t.* FROM generate_series(1, 5) g, LATERAL pg_temp.tx(12, 13, 100, (g - 1) * 10, 'RP-' || g) t;
SELECT pg_temp.expect_true('R2: 4th transaction (count 4) does not fire',
    (SELECT risk_score = 0 FROM r WHERE name = 'rp4'));
SELECT pg_temp.expect_true('R2: 5th transaction in 40 min fires -> 25 LOW',
    (SELECT risk_score = 25 AND suspicion_level = 'LOW' FROM r WHERE name = 'rp5'));
SELECT pg_temp.expect_true('R2: signal lists the 5 outgoing transaction IDs',
    (SELECT evidence_summary = 'Outgoing transactions in window: ' ||
            (SELECT string_agg(transaction_id::TEXT, ', ' ORDER BY transaction_id) FROM r WHERE name LIKE 'rp%')
     FROM fn_get_transaction_signals((SELECT transaction_id FROM r WHERE name = 'rp5'))));

INSERT INTO r SELECT 'ro' || g, t.* FROM generate_series(1, 5) g, LATERAL pg_temp.tx(14, 15, 100, (g - 1) * 20, 'RO-' || g) t;
SELECT pg_temp.expect_true('R2: 5 transactions over 80 min (only 4 inside window) do not fire',
    (SELECT risk_score = 0 FROM r WHERE name = 'ro5'));

INSERT INTO r SELECT 'rb' || g, t.* FROM generate_series(1, 5) g, LATERAL pg_temp.tx(16, 17, 100, (g - 1) * 15, 'RB-' || g) t;
SELECT pg_temp.expect_true('R2: window boundary is inclusive (exactly 60 min apart -> fires)',
    (SELECT risk_score = 25 FROM r WHERE name = 'rb5'));

-- ---------------------------------------------------------------------
-- R3 AMOUNT ANOMALY (threshold 3x, minimum history 5)
-- ---------------------------------------------------------------------
INSERT INTO r SELECT 'am' || g, t.* FROM generate_series(1, 5) g, LATERAL pg_temp.tx(18, 19, 100, (g - 1) * 1440, 'AM-' || g) t;
INSERT INTO r SELECT 'am6', * FROM pg_temp.tx(18, 19, 300, 5 * 1440, 'AM-6');
SELECT pg_temp.expect_true('R3: 300 vs baseline 100 (5 prior) fires -> 20 LOW',
    (SELECT risk_score = 20 AND suspicion_level = 'LOW' FROM r WHERE name = 'am6'));
SELECT pg_temp.expect_true('R3: baseline excludes the current transaction (100.00 average)',
    (SELECT description LIKE '%baseline 100.00 over 5 earlier%' FROM fn_get_transaction_signals((SELECT transaction_id FROM r WHERE name = 'am6'))));

INSERT INTO r SELECT 'ab' || g, t.* FROM generate_series(1, 5) g, LATERAL pg_temp.tx(20, 21, 100, (g - 1) * 1440, 'AB-' || g) t;
INSERT INTO r SELECT 'ab6', * FROM pg_temp.tx(20, 21, 299.99, 5 * 1440, 'AB-6');
SELECT pg_temp.expect_true('R3: 299.99 (just below 3x) does not fire and is recorded as evaluated',
    (SELECT r.risk_score = 0 FROM r WHERE name = 'ab6')
    AND (SELECT assessment_notes IS NULL FROM fn_get_transaction_details((SELECT transaction_id FROM r WHERE name = 'ab6'))));

INSERT INTO r SELECT 'ai' || g, t.* FROM generate_series(1, 4) g, LATERAL pg_temp.tx(22, 23, 100, (g - 1) * 1440, 'AI-' || g) t;
INSERT INTO r SELECT 'ai5', * FROM pg_temp.tx(22, 23, 10000, 4 * 1440, 'AI-5');
SELECT pg_temp.expect_true('R3: insufficient history (4 of 5) -> not evaluated, no contribution',
    (SELECT risk_score = 0 FROM r WHERE name = 'ai5')
    AND (SELECT assessment_notes LIKE '%AMOUNT_ANOMALY not evaluated: 4 of 5%' FROM fn_get_transaction_details((SELECT transaction_id FROM r WHERE name = 'ai5'))));

-- ---------------------------------------------------------------------
-- R4 UNUSUAL RELATIONSHIPS (window 1440, threshold 3)
-- ---------------------------------------------------------------------
INSERT INTO r SELECT 'u1', * FROM pg_temp.tx(24, 25, 100, 0, 'U-1');
INSERT INTO r SELECT 'u2', * FROM pg_temp.tx(24, 26, 100, 60, 'U-2');
INSERT INTO r SELECT 'u3', * FROM pg_temp.tx(24, 27, 100, 120, 'U-3');
SELECT pg_temp.expect_true('R4: 2 new counterparties do not fire',
    (SELECT risk_score = 0 FROM r WHERE name = 'u2'));
SELECT pg_temp.expect_true('R4: 3 new counterparties in window fire -> 20 LOW',
    (SELECT risk_score = 20 AND suspicion_level = 'LOW' FROM r WHERE name = 'u3'));

INSERT INTO r SELECT 'uo0', * FROM pg_temp.tx(28, 25, 100, 0, 'UO-0');
INSERT INTO r SELECT 'uo1', * FROM pg_temp.tx(28, 25, 100, 3000, 'UO-1');
INSERT INTO r SELECT 'uo2', * FROM pg_temp.tx(28, 26, 100, 3060, 'UO-2');
INSERT INTO r SELECT 'uo3', * FROM pg_temp.tx(28, 27, 100, 3120, 'UO-3');
SELECT pg_temp.expect_true('R4: counterparty paid before the window is not new (2 new -> no fire)',
    (SELECT risk_score = 0 FROM r WHERE name = 'uo3'));

-- ---------------------------------------------------------------------
-- MULTI-SIGNAL -> HIGH alert (circular 35 + rapid 25 = 60)
-- ---------------------------------------------------------------------
INSERT INTO r SELECT 'h1', * FROM pg_temp.tx(29, 30, 100, 0, 'H-1');
INSERT INTO r SELECT 'h2', * FROM pg_temp.tx(30, 31, 100, 5, 'H-2');
INSERT INTO r SELECT 'h' || (g + 2), t.* FROM generate_series(1, 4) g, LATERAL pg_temp.tx(31, 32, 100, 5 + g * 5, 'H-' || (g + 2)) t;
INSERT INTO r SELECT 'high', * FROM pg_temp.tx(31, 29, 100, 30, 'H-7');
SELECT pg_temp.expect_true('MULTI: circular + rapid = 60 HIGH, alert created',
    (SELECT risk_score = 60 AND suspicion_level = 'HIGH' AND alert_id IS NOT NULL AND alert_created FROM r WHERE name = 'high'));
SELECT pg_temp.expect_true('MULTI: exactly two signals, one per rule',
    (SELECT COUNT(*) = 2 AND COUNT(DISTINCT rule_id) = 2 FROM fn_get_transaction_signals((SELECT transaction_id FROM r WHERE name = 'high'))));
SELECT pg_temp.expect_true('ALERT: severity HIGH, type = primary pattern CIRCULAR_TRANSACTION, status OPEN',
    (SELECT severity = 'HIGH' AND alert_type = 'CIRCULAR_TRANSACTION' AND alert_status = 'OPEN'
     FROM fn_get_alert_details((SELECT alert_id FROM r WHERE name = 'high'))));
SELECT pg_temp.expect_true('ALERT: evidence = 1 record + 2 circular legs + 4 rapid transactions',
    (SELECT COUNT(*) FILTER (WHERE evidence_type = 'TRANSACTION_RECORD') = 1
        AND COUNT(*) FILTER (WHERE evidence_type = 'CIRCULAR_FLOW') = 2
        AND COUNT(*) FILTER (WHERE evidence_type = 'RAPID_MOVEMENT') = 4
        AND COUNT(*) = 7
     FROM fn_get_alert_evidence((SELECT alert_id FROM r WHERE name = 'high'))));
SELECT pg_temp.expect_true('ALERT: creation writes no initial status-history row',
    NOT EXISTS (SELECT 1 FROM fn_get_alert_status_history((SELECT alert_id FROM r WHERE name = 'high'))));
SELECT pg_temp.expect_true('POLICY: no alert for NORMAL/LOW transactions',
    (SELECT COUNT(*) = 1 FROM fn_get_alerts(NULL, NULL, 500, 0)));

-- ---------------------------------------------------------------------
-- REPLAY / IDEMPOTENT SUBMISSION
-- ---------------------------------------------------------------------
INSERT INTO r SELECT 'replay', * FROM pg_temp.tx(31, 29, 100, 30, 'H-7');
SELECT pg_temp.expect_true('REPLAY: same reference + payload returns same transaction, replayed = true',
    (SELECT a.transaction_id = b.transaction_id AND b.replayed AND NOT b.alert_created AND a.alert_id = b.alert_id
     FROM r a, r b WHERE a.name = 'high' AND b.name = 'replay'));
SELECT pg_temp.expect_true('REPLAY: no duplicate transaction or alert',
    (SELECT total_transactions = (SELECT COUNT(*) FROM r WHERE name <> 'replay') AND open_alerts = 1
     FROM fn_get_dashboard_summary()));
SELECT pg_temp.expect_ok('REPLAY: omitted time still counts as the same submission',
    $q$CALL sp_process_transaction(31, 29, NULL, 100, 'INR', 'TRANSFER', NULL, 'COMPLETED', 'H-7', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$);
SELECT pg_temp.expect_error('REPLAY: same reference with a different amount is rejected',
    $q$CALL sp_process_transaction(31, 29, NULL, 101, NULL, 'TRANSFER', NULL, 'COMPLETED', 'H-7', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '23505');

-- ---------------------------------------------------------------------
-- INPUT VALIDATION (each must leave no rows behind)
-- ---------------------------------------------------------------------
RESET ROLE;
CREATE TEMP TABLE count_before AS SELECT total_transactions FROM fn_get_dashboard_summary();
GRANT SELECT ON count_before TO vanguard_app;
SET ROLE vanguard_app;
SELECT pg_temp.expect_error('VALIDATE: amount 0', $q$CALL sp_process_transaction(1, 2, NULL, 0, NULL, 'TRANSFER', NULL, 'COMPLETED', 'V-1', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '22023');
SELECT pg_temp.expect_error('VALIDATE: negative amount', $q$CALL sp_process_transaction(1, 2, NULL, -5, NULL, 'TRANSFER', NULL, 'COMPLETED', 'V-2', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '22023');
SELECT pg_temp.expect_error('VALIDATE: more than 2 decimals', $q$CALL sp_process_transaction(1, 2, NULL, 10.005, NULL, 'TRANSFER', NULL, 'COMPLETED', 'V-3', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '22023');
SELECT pg_temp.expect_error('VALIDATE: sender = receiver', $q$CALL sp_process_transaction(1, 1, NULL, 10, NULL, 'TRANSFER', NULL, 'COMPLETED', 'V-4', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '22023');
SELECT pg_temp.expect_error('VALIDATE: missing reference code', $q$CALL sp_process_transaction(1, 2, NULL, 10, NULL, 'TRANSFER', NULL, 'COMPLETED', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '22023');
SELECT pg_temp.expect_error('VALIDATE: blank reference code', $q$CALL sp_process_transaction(1, 2, NULL, 10, NULL, 'TRANSFER', NULL, 'COMPLETED', '   ', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '22023');
SELECT pg_temp.expect_error('BLOCKED: DEPOSIT not supported', $q$CALL sp_process_transaction(1, 2, NULL, 10, NULL, 'DEPOSIT', NULL, 'COMPLETED', 'V-5', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '0A000');
SELECT pg_temp.expect_error('BLOCKED: WITHDRAWAL not supported', $q$CALL sp_process_transaction(1, 2, NULL, 10, NULL, 'WITHDRAWAL', NULL, 'COMPLETED', 'V-6', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '0A000');
SELECT pg_temp.expect_error('BLOCKED: OTHER not supported', $q$CALL sp_process_transaction(1, 2, NULL, 10, NULL, 'OTHER', NULL, 'COMPLETED', 'V-7', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '0A000');
SELECT pg_temp.expect_error('VALIDATE: unknown type', $q$CALL sp_process_transaction(1, 2, NULL, 10, NULL, 'REFUND', NULL, 'COMPLETED', 'V-8', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '22023');
SELECT pg_temp.expect_error('VALIDATE: unknown status', $q$CALL sp_process_transaction(1, 2, NULL, 10, NULL, 'TRANSFER', NULL, 'DONE', 'V-9', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '22023');
SELECT pg_temp.expect_error('VALIDATE: 2-letter currency', $q$CALL sp_process_transaction(1, 2, NULL, 10, 'IN', 'TRANSFER', NULL, 'COMPLETED', 'V-10', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '22023');
SELECT pg_temp.expect_error('VALIDATE: missing sender account', $q$CALL sp_process_transaction(999, 2, NULL, 10, NULL, 'TRANSFER', NULL, 'COMPLETED', 'V-11', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, 'P0002');
SELECT pg_temp.expect_error('VALIDATE: missing receiver account', $q$CALL sp_process_transaction(1, 999, NULL, 10, NULL, 'TRANSFER', NULL, 'COMPLETED', 'V-12', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, 'P0002');
SELECT pg_temp.expect_error('VALIDATE: missing merchant', $q$CALL sp_process_transaction(1, 2, 999, 10, NULL, 'PAYMENT', NULL, 'COMPLETED', 'V-13', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, 'P0002');
SELECT pg_temp.expect_true('VALIDATE: rejected submissions stored nothing',
    (SELECT total_transactions FROM fn_get_dashboard_summary()) = (SELECT total_transactions FROM count_before));
SELECT pg_temp.expect_ok('VALIDATE: PAYMENT with merchant accepted',
    $q$CALL sp_process_transaction(33, 34, 1, 10, 'INR', 'PAYMENT', '2026-02-01 00:00+00', 'COMPLETED', 'PM-1', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$);

-- ---------------------------------------------------------------------
-- NON-COMPLETED transactions are stored but not assessed
-- ---------------------------------------------------------------------
INSERT INTO r SELECT 'pending', * FROM pg_temp.tx(35, 36, 100, 0, 'P-1', 'PENDING');
SELECT pg_temp.expect_true('PENDING: stored, no assessment, NULL score/level',
    (SELECT transaction_id IS NOT NULL AND assessment_id IS NULL AND risk_score IS NULL AND suspicion_level IS NULL FROM r WHERE name = 'pending')
    AND (SELECT assessment_id IS NULL FROM fn_get_transaction_details((SELECT transaction_id FROM r WHERE name = 'pending'))));

-- ---------------------------------------------------------------------
-- ALERT STATUS + HISTORY (before any case exists)
-- ---------------------------------------------------------------------
RESET ROLE;
CREATE TEMP TABLE alert1 AS SELECT alert_id FROM r WHERE name = 'high';
GRANT SELECT ON alert1 TO vanguard_app;
SET ROLE vanguard_app;
DO $$
DECLARE v_outcome TEXT; v_history BIGINT; v_alert BIGINT := (SELECT alert_id FROM alert1);
BEGIN
    CALL sp_update_alert_status(v_alert, 'OPEN', 1, 'no change', v_outcome, v_history);
    PERFORM pg_temp.expect_true('HISTORY: OPEN -> OPEN returns NO_CHANGE and writes nothing',
        v_outcome = 'NO_CHANGE' AND v_history IS NULL
        AND NOT EXISTS (SELECT 1 FROM fn_get_alert_status_history(v_alert)));

    CALL sp_update_alert_status(v_alert, 'UNDER_REVIEW', 1, 'Starting review', v_outcome, v_history);
    PERFORM pg_temp.expect_true('HISTORY: OPEN -> UNDER_REVIEW before case: UPDATED + 1 history row with analyst and reason',
        v_outcome = 'UPDATED' AND v_history IS NOT NULL
        AND (SELECT COUNT(*) = 1 AND bool_and(old_status = 'OPEN' AND new_status = 'UNDER_REVIEW'
                                              AND changed_by = 1 AND changed_by_name = 'Analyst One' AND reason = 'Starting review')
             FROM fn_get_alert_status_history(v_alert))
        AND (SELECT case_id IS NULL AND alert_status = 'UNDER_REVIEW' FROM fn_get_alert_details(v_alert)));

    CALL sp_update_alert_status(v_alert, 'RESOLVED', NULL, NULL, v_outcome, v_history);
    PERFORM pg_temp.expect_true('HISTORY: UNDER_REVIEW -> RESOLVED without analyst/reason; resolved_at set',
        v_outcome = 'UPDATED'
        AND (SELECT resolved_at IS NOT NULL FROM fn_get_alert_details(v_alert))
        AND (SELECT changed_by IS NULL AND reason IS NULL FROM fn_get_alert_status_history(v_alert) WHERE history_id = v_history));

    CALL sp_update_alert_status(v_alert, 'UNDER_REVIEW', 2, 'Reopened', v_outcome, v_history);
    PERFORM pg_temp.expect_true('HISTORY: RESOLVED -> UNDER_REVIEW reopen clears resolved_at; 3 rows in order',
        (SELECT resolved_at IS NULL FROM fn_get_alert_details(v_alert))
        AND (SELECT array_agg(new_status ORDER BY changed_at, history_id) = ARRAY['UNDER_REVIEW', 'RESOLVED', 'UNDER_REVIEW']::VARCHAR[]
             FROM fn_get_alert_status_history(v_alert)));
END
$$;
SELECT pg_temp.expect_error('HISTORY: invalid transition UNDER_REVIEW -> OPEN rejected',
    format('CALL sp_update_alert_status(%s, %L, 1, NULL, NULL, NULL)', (SELECT alert_id FROM alert1), 'OPEN'), '55000');
SELECT pg_temp.expect_error('HISTORY: unknown status rejected',
    format('CALL sp_update_alert_status(%s, %L, 1, NULL, NULL, NULL)', (SELECT alert_id FROM alert1), 'DONE'), '22023');
SELECT pg_temp.expect_error('HISTORY: missing alert rejected', $q$CALL sp_update_alert_status(999999, 'CLOSED', 1, NULL, NULL, NULL)$q$, 'P0002');
SELECT pg_temp.expect_error('HISTORY: missing analyst rejected',
    format('CALL sp_update_alert_status(%s, %L, 999, NULL, NULL, NULL)', (SELECT alert_id FROM alert1), 'ESCALATED'), 'P0002');
SELECT pg_temp.expect_true('HISTORY: failed calls wrote no history (still 3 rows)',
    (SELECT COUNT(*) = 3 FROM fn_get_alert_status_history((SELECT alert_id FROM alert1))));

-- ---------------------------------------------------------------------
-- INVESTIGATION CASES AND ACTIONS
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_error('CASE: inactive analyst cannot open/assign',
    format('CALL sp_create_investigation_case(%s, 3, %L, NULL, NULL, NULL)', (SELECT alert_id FROM alert1), 'HIGH'), '55000');
SELECT pg_temp.expect_error('CASE: missing alert', $q$CALL sp_create_investigation_case(999999, 1, 'HIGH', NULL, NULL, NULL)$q$, 'P0002');
SELECT pg_temp.expect_error('CASE: invalid priority',
    format('CALL sp_create_investigation_case(%s, 1, %L, NULL, NULL, NULL)', (SELECT alert_id FROM alert1), 'URGENT'), '22023');

DO $$
DECLARE
    v_alert BIGINT := (SELECT alert_id FROM alert1);
    v_case BIGINT; v_case2 BIGINT; v_created BOOLEAN; v_created2 BOOLEAN;
    v_outcome TEXT; v_history BIGINT; v_action BIGINT; v_first_remarks TEXT;
BEGIN
    CALL sp_create_investigation_case(v_alert, 1, 'HIGH', 'Fixture case', v_case, v_created);
    PERFORM pg_temp.expect_true('CASE: created with assignee and CASE_OPENED action',
        v_created AND (SELECT assigned_to = 1 AND case_status = 'OPEN' FROM fn_get_case_details(v_case))
        AND (SELECT COUNT(*) = 1 AND bool_and(action_type = 'CASE_OPENED') FROM fn_get_case_action_history(v_case)));
    SELECT remarks INTO v_first_remarks FROM fn_get_case_action_history(v_case);

    CALL sp_create_investigation_case(v_alert, 2, 'LOW', 'Duplicate attempt', v_case2, v_created2);
    PERFORM pg_temp.expect_true('CASE: repeated creation returns the same case, writes nothing',
        NOT v_created2 AND v_case2 = v_case
        AND (SELECT COUNT(*) = 1 FROM fn_get_investigation_cases(NULL, NULL, NULL, 500, 0))
        AND (SELECT COUNT(*) = 1 FROM fn_get_case_action_history(v_case))
        AND (SELECT priority = 'HIGH' FROM fn_get_case_details(v_case)));

    CALL sp_update_alert_status(v_alert, 'ESCALATED', 2, 'Escalating', v_outcome, v_history);
    PERFORM pg_temp.expect_true('CASE: alert change with case appends ALERT_ESCALATED action and history',
        (SELECT COUNT(*) = 2 FROM fn_get_case_action_history(v_case))
        AND EXISTS (SELECT 1 FROM fn_get_case_action_history(v_case)
                    WHERE action_type = 'ALERT_ESCALATED' AND previous_status = 'UNDER_REVIEW' AND new_status = 'ESCALATED')
        AND (SELECT COUNT(*) = 4 FROM fn_get_alert_status_history(v_alert)));

    CALL sp_assign_analyst(v_case, 2, 1, NULL, v_outcome, v_action);
    PERFORM pg_temp.expect_true('CASE: assign active analyst -> ASSIGNED + action',
        v_outcome = 'ASSIGNED' AND (SELECT assigned_to = 2 FROM fn_get_case_details(v_case))
        AND (SELECT COUNT(*) = 3 FROM fn_get_case_action_history(v_case)));

    CALL sp_assign_analyst(v_case, 2, 1, NULL, v_outcome, v_action);
    PERFORM pg_temp.expect_true('CASE: re-assigning the same analyst is NO_CHANGE',
        v_outcome = 'NO_CHANGE' AND (SELECT COUNT(*) = 3 FROM fn_get_case_action_history(v_case)));

    CALL sp_add_investigation_action(v_case, 1, 'NOTE_ADDED', 'Reviewed counterparties', v_action);
    PERFORM pg_temp.expect_true('CASE: note appended',
        (SELECT COUNT(*) = 4 FROM fn_get_case_action_history(v_case)));

    CALL sp_update_case_status(v_case, 'IN_PROGRESS', 1, NULL, v_action);
    CALL sp_update_case_status(v_case, 'CLOSED', 2, 'Done', v_action);
    PERFORM pg_temp.expect_true('CASE: OPEN -> IN_PROGRESS -> CLOSED sets closed_at, CASE_CLOSED action',
        (SELECT case_status = 'CLOSED' AND closed_at IS NOT NULL FROM fn_get_case_details(v_case))
        AND (SELECT COUNT(*) = 6 FROM fn_get_case_action_history(v_case))
        AND (SELECT action_type = 'CASE_CLOSED' FROM fn_get_case_action_history(v_case) WHERE action_id = v_action));
    PERFORM pg_temp.expect_true('CASE: closing the case does not touch the alert (still ESCALATED)',
        (SELECT alert_status = 'ESCALATED' FROM fn_get_alert_details(v_alert)));
    PERFORM pg_temp.expect_true('CASE: actions are append-only (first action unchanged, ids ascending)',
        (SELECT remarks = v_first_remarks FROM fn_get_case_action_history(v_case) ORDER BY action_id LIMIT 1)
        AND (SELECT bool_and(action_type IS NOT NULL) FROM fn_get_case_action_history(v_case)));
END
$$;
SELECT pg_temp.expect_error('CASE: assigning an inactive analyst is rejected',
    $q$CALL sp_assign_analyst(1, 3, 1, NULL, NULL, NULL)$q$, '55000');
SELECT pg_temp.expect_error('CASE: CLOSED is final (no reopen)', $q$CALL sp_update_case_status(1, 'IN_PROGRESS', 1, NULL, NULL)$q$, '55000');
SELECT pg_temp.expect_error('CASE: same status is an error', $q$CALL sp_update_case_status(1, 'CLOSED', 1, NULL, NULL)$q$, '55000');
SELECT pg_temp.expect_error('CASE: cannot assign on a closed case', $q$CALL sp_assign_analyst(1, 1, 1, NULL, NULL, NULL)$q$, '55000');
SELECT pg_temp.expect_error('CASE: status action types cannot be added directly', $q$CALL sp_add_investigation_action(1, 1, 'CASE_CLOSED', 'x', NULL)$q$, '22023');
SELECT pg_temp.expect_error('CASE: empty remarks rejected', $q$CALL sp_add_investigation_action(1, 1, 'NOTE_ADDED', '  ', NULL)$q$, '22023');
SELECT pg_temp.expect_error('CASE: missing case rejected', $q$CALL sp_add_investigation_action(999, 1, 'NOTE_ADDED', 'x', NULL)$q$, 'P0002');
SELECT pg_temp.expect_true('CASE: rejected calls wrote no actions (still 6)',
    (SELECT COUNT(*) = 6 FROM fn_get_case_action_history(1)));

-- ---------------------------------------------------------------------
-- READ FUNCTIONS: filters, pagination, search, empty results
-- ---------------------------------------------------------------------
SELECT pg_temp.expect_true('READ: transactions list returns every transaction',
    (SELECT COUNT(*) FROM fn_get_transactions(NULL, NULL, NULL, NULL, 500, 0)) = (SELECT total_transactions FROM fn_get_dashboard_summary()));
SELECT pg_temp.expect_true('READ: level filter HIGH returns only HIGH',
    (SELECT COUNT(*) >= 1 AND bool_and(suspicion_level = 'HIGH') FROM fn_get_transactions(NULL, 'HIGH', NULL, NULL, NULL, NULL)));
SELECT pg_temp.expect_true('READ: status filter PENDING returns only PENDING',
    (SELECT COUNT(*) = 2 AND bool_and(transaction_status = 'PENDING') FROM fn_get_transactions('PENDING', NULL, NULL, NULL, NULL, NULL)));
SELECT pg_temp.expect_true('READ: time-range filter',
    (SELECT COUNT(*) = 1 FROM fn_get_transactions(NULL, NULL, '2026-02-01 00:00+00', '2026-02-01 00:00+00', NULL, NULL)));
SELECT pg_temp.expect_true('READ: pagination pages are disjoint and ordered',
    NOT EXISTS (SELECT transaction_id FROM fn_get_transactions(NULL, NULL, NULL, NULL, 5, 0)
                INTERSECT SELECT transaction_id FROM fn_get_transactions(NULL, NULL, NULL, NULL, 5, 5))
    AND (SELECT COUNT(*) = 5 FROM fn_get_transactions(NULL, NULL, NULL, NULL, 5, 5)));
SELECT pg_temp.expect_error('READ: invalid status filter', $q$SELECT * FROM fn_get_transactions('X', NULL, NULL, NULL, NULL, NULL)$q$, '22023');
SELECT pg_temp.expect_error('READ: from after to', $q$SELECT * FROM fn_get_transactions(NULL, NULL, '2026-02-02', '2026-02-01', NULL, NULL)$q$, '22023');
SELECT pg_temp.expect_error('READ: limit 0', $q$SELECT * FROM fn_get_transactions(NULL, NULL, NULL, NULL, 0, 0)$q$, '22023');
SELECT pg_temp.expect_error('READ: limit 501', $q$SELECT * FROM fn_get_recent_transactions(501)$q$, '22023');
SELECT pg_temp.expect_error('READ: negative offset', $q$SELECT * FROM fn_get_alerts(NULL, NULL, 10, -1)$q$, '22023');
SELECT pg_temp.expect_error('READ: invalid severity filter', $q$SELECT * FROM fn_get_alerts(NULL, 'NORMAL', NULL, NULL)$q$, '22023');
SELECT pg_temp.expect_error('READ: invalid case priority filter', $q$SELECT * FROM fn_get_investigation_cases(NULL, 'URGENT', NULL, NULL, NULL)$q$, '22023');
SELECT pg_temp.expect_true('READ: search by reference code',
    (SELECT COUNT(*) = 1 FROM fn_search_transactions('H-7', NULL, NULL)));
SELECT pg_temp.expect_true('READ: search by account number matches sender or receiver',
    (SELECT COUNT(*) = 4 FROM fn_search_transactions('ACC-32', NULL, NULL)));
SELECT pg_temp.expect_true('READ: search by numeric transaction ID',
    (SELECT bool_or(transaction_id = (SELECT transaction_id FROM r WHERE name = 'high')) FROM fn_search_transactions((SELECT transaction_id::TEXT FROM r WHERE name = 'high'), NULL, NULL)));
SELECT pg_temp.expect_true('READ: LIKE wildcards are literal (search "%" finds nothing)',
    NOT EXISTS (SELECT 1 FROM fn_search_transactions('%', NULL, NULL))
    AND NOT EXISTS (SELECT 1 FROM fn_search_transactions('_', NULL, NULL)));
SELECT pg_temp.expect_error('READ: blank search rejected', $q$SELECT * FROM fn_search_transactions('  ', NULL, NULL)$q$, '22023');
SELECT pg_temp.expect_true('READ: alert search by alert ID and by type',
    (SELECT COUNT(*) = 1 FROM fn_search_alerts((SELECT alert_id::TEXT FROM alert1), NULL, NULL))
    AND (SELECT COUNT(*) = 1 FROM fn_search_alerts('circular', NULL, NULL)));
SELECT pg_temp.expect_true('READ: details for missing IDs return zero rows (empty state)',
    NOT EXISTS (SELECT 1 FROM fn_get_transaction_details(999999))
    AND NOT EXISTS (SELECT 1 FROM fn_get_alert_details(999999))
    AND NOT EXISTS (SELECT 1 FROM fn_get_case_details(999999))
    AND NOT EXISTS (SELECT 1 FROM fn_get_alert_evidence(999999))
    AND NOT EXISTS (SELECT 1 FROM fn_get_alert_status_history(999999))
    AND NOT EXISTS (SELECT 1 FROM fn_get_case_action_history(999999))
    AND NOT EXISTS (SELECT 1 FROM fn_get_transaction_signals(999999)));
SELECT pg_temp.expect_true('READ: analysts active-only by default (2), all = 3',
    (SELECT COUNT(*) = 2 FROM fn_get_analysts()) AND (SELECT COUNT(*) = 3 FROM fn_get_analysts(FALSE)));
SELECT pg_temp.expect_true('READ: case list filters by assignee and status',
    (SELECT COUNT(*) = 1 FROM fn_get_investigation_cases('CLOSED', 'HIGH', 2, NULL, NULL))
    AND NOT EXISTS (SELECT 1 FROM fn_get_investigation_cases('OPEN', NULL, NULL, NULL, NULL)));
SELECT pg_temp.expect_true('READ: recent lists are newest first',
    (SELECT transaction_id FROM fn_get_recent_transactions(1)) =
    (SELECT transaction_id FROM fn_get_transactions(NULL, NULL, NULL, NULL, 1, 0)));

-- =====================================================================
-- PERMISSIONS (still running as vanguard_app)
-- =====================================================================
SELECT pg_temp.expect_true('PERM: running as vanguard_app', current_user = 'vanguard_app');
SELECT pg_temp.expect_error('PERM: SELECT customer denied', 'SELECT * FROM customer', '42501');
SELECT pg_temp.expect_error('PERM: SELECT "TRANSACTION" denied', 'SELECT * FROM "TRANSACTION"', '42501');
SELECT pg_temp.expect_error('PERM: SELECT aml_alert denied', 'SELECT * FROM aml_alert', '42501');
SELECT pg_temp.expect_error('PERM: SELECT view vw_alert_overview denied', 'SELECT * FROM vw_alert_overview', '42501');
SELECT pg_temp.expect_error('PERM: SELECT view vw_risk_distribution denied', 'SELECT * FROM vw_risk_distribution', '42501');
SELECT pg_temp.expect_error('PERM: INSERT customer denied', $q$INSERT INTO customer (full_name) VALUES ('x')$q$, '42501');
SELECT pg_temp.expect_error('PERM: UPDATE account balance denied', 'UPDATE account SET balance = 0', '42501');
SELECT pg_temp.expect_error('PERM: DELETE alert_status_history denied', 'DELETE FROM alert_status_history', '42501');
SELECT pg_temp.expect_error('PERM: UPDATE investigation_action denied', $q$UPDATE investigation_action SET remarks = 'x'$q$, '42501');
SELECT pg_temp.expect_error('PERM: internal sp_assess_transaction denied', 'CALL sp_assess_transaction(1, NULL, NULL, NULL, NULL, NULL, NULL)', '42501');
SELECT pg_temp.expect_error('PERM: internal sp_generate_aml_alert denied', 'CALL sp_generate_aml_alert(1, 1, NULL, NULL)', '42501');
SELECT pg_temp.expect_error('PERM: internal fn_classify_risk_level denied', 'SELECT fn_classify_risk_level(1)', '42501');
SELECT pg_temp.expect_error('PERM: internal fn_evaluate_rule denied', 'SELECT * FROM fn_evaluate_rule(1, 1)', '42501');
SELECT pg_temp.expect_error('PERM: internal fn_rule_circular denied', 'SELECT * FROM fn_rule_circular(1, 1440)', '42501');
SELECT pg_temp.expect_error('PERM: sequence nextval denied', $q$SELECT nextval('customer_customer_id_seq')$q$, '42501');
SELECT pg_temp.expect_error('PERM: CREATE TABLE in public denied', 'CREATE TABLE public.app_made (x INT)', '42501');

RESET ROLE;

-- Catalog-level privilege audit (admin)
SELECT pg_temp.expect_true('PERM: app role has no table/view privilege of any kind',
    NOT EXISTS (
        SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public' AND c.relkind IN ('r', 'v')
          AND (has_table_privilege('vanguard_app', c.oid, 'SELECT') OR has_table_privilege('vanguard_app', c.oid, 'INSERT')
            OR has_table_privilege('vanguard_app', c.oid, 'UPDATE') OR has_table_privilege('vanguard_app', c.oid, 'DELETE')
            OR has_table_privilege('vanguard_app', c.oid, 'TRUNCATE'))));
SELECT pg_temp.expect_true('PERM: app role can execute exactly the 30 approved routines',
    (SELECT array_agg(p.proname::TEXT ORDER BY p.proname)
     FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND has_function_privilege('vanguard_app', p.oid, 'EXECUTE'))
    = ARRAY['fn_get_accounts', 'fn_get_alert_details', 'fn_get_alert_evidence', 'fn_get_alert_status_history',
            'fn_get_alerts', 'fn_get_analysts', 'fn_get_case_action_history', 'fn_get_case_details',
            'fn_get_customers', 'fn_get_dashboard_summary', 'fn_get_investigation_cases', 'fn_get_merchants',
            'fn_get_recent_alerts', 'fn_get_recent_transactions',
            'fn_get_risk_distribution', 'fn_get_transaction_details', 'fn_get_transaction_signals',
            'fn_get_transactions', 'fn_search_alerts', 'fn_search_transactions',
            'sp_add_investigation_action', 'sp_assign_analyst', 'sp_create_account', 'sp_create_analyst',
            'sp_create_customer', 'sp_create_investigation_case', 'sp_create_merchant',
            'sp_process_transaction', 'sp_update_alert_status', 'sp_update_case_status']);
SELECT pg_temp.expect_true('PERM: every VanGuard object is owned by vanguard_owner',
    NOT EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
                WHERE n.nspname = 'public' AND c.relkind IN ('r', 'v', 'S') AND pg_get_userbyid(c.relowner) <> 'vanguard_owner')
    AND NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                    WHERE n.nspname = 'public' AND pg_get_userbyid(p.proowner) <> 'vanguard_owner'));
SELECT pg_temp.expect_true('PERM: granted routines are SECURITY DEFINER; internal ones are not',
    NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public'
                  AND p.prosecdef <> has_function_privilege('vanguard_app', p.oid, 'EXECUTE')));
SELECT pg_temp.expect_true('PERM: every routine pins search_path = pg_catalog, public, pg_temp',
    NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public'
                  AND NOT (COALESCE(p.proconfig, ARRAY[]::TEXT[]) @> ARRAY['search_path=pg_catalog, public, pg_temp'])));
SELECT pg_temp.expect_true('PERM: owner and app roles are not superusers; owner cannot log in',
    (SELECT bool_and(NOT rolsuper) FROM pg_roles WHERE rolname IN ('vanguard_owner', 'vanguard_app'))
    AND (SELECT NOT rolcanlogin FROM pg_roles WHERE rolname = 'vanguard_owner'));

CREATE FUNCTION public.zz_new_function_default_acl() RETURNS INT LANGUAGE sql AS 'SELECT 1';
SELECT pg_temp.expect_true('PERM: routines created later are not executable by PUBLIC/app (default privileges)',
    NOT has_function_privilege('vanguard_app', 'public.zz_new_function_default_acl()', 'EXECUTE'));
DROP FUNCTION public.zz_new_function_default_acl();

-- =====================================================================
-- REASSESSMENT (internal procedure, admin)
-- =====================================================================
CREATE TEMP TABLE hi AS
SELECT r.transaction_id, r.assessment_id, r.alert_id,
       (SELECT COUNT(*) FROM evidence e WHERE e.alert_id = r.alert_id) AS evidence_count,
       (SELECT al.alert_status FROM aml_alert al WHERE al.alert_id = r.alert_id) AS alert_status
FROM r WHERE name = 'high';

INSERT INTO r SELECT 'ra1', (SELECT transaction_id FROM hi), NULL, a.assessment_id, a.risk_score, a.suspicion_level, a.alert_id, a.alert_created
FROM pg_temp.reassess((SELECT transaction_id FROM hi)) a;
SELECT pg_temp.expect_true('REASSESS: same assessment ID, version 2, same score',
    (SELECT a.assessment_id = hi.assessment_id AND a.assessment_version = 2 AND a.risk_score = 60
     FROM risk_assessment a, hi WHERE a.transaction_id = hi.transaction_id));
SELECT pg_temp.expect_true('REASSESS: signals replaced, not duplicated (still 2)',
    (SELECT COUNT(*) = 2 FROM risk_signal s JOIN hi ON s.assessment_id = hi.assessment_id));
SELECT pg_temp.expect_true('REASSESS: no new alert, same alert returned, evidence unchanged',
    (SELECT alert_id = (SELECT alert_id FROM hi) AND NOT alert_created FROM r WHERE name = 'ra1')
    AND (SELECT COUNT(*) = 1 FROM aml_alert al JOIN hi ON al.transaction_id = hi.transaction_id)
    AND (SELECT COUNT(*) FROM evidence e JOIN hi ON e.alert_id = hi.alert_id) = (SELECT evidence_count FROM hi));

-- Upgrade with an existing alert: rapid weight 45 -> 35 + 45 = 80 CRITICAL
UPDATE risk_rule SET weight = 45, updated_at = CURRENT_TIMESTAMP WHERE rule_type = 'RAPID_MOVEMENT';
SELECT * FROM pg_temp.reassess((SELECT transaction_id FROM hi)) \gset up_
SELECT pg_temp.expect_true('UPGRADE: 80 -> CRITICAL, version 3',
    :'up_risk_score'::NUMERIC = 80 AND :'up_suspicion_level' = 'CRITICAL' AND :up_assessment_version = 3);
SELECT pg_temp.expect_true('UPGRADE: existing alert NOT modified (severity HIGH, status unchanged), note recorded',
    (SELECT al.severity = 'HIGH' AND al.alert_status = hi.alert_status FROM aml_alert al, hi WHERE al.alert_id = hi.alert_id)
    AND (SELECT assessment_notes LIKE '%changed level from HIGH to CRITICAL; existing alert % left unchanged%'
         FROM risk_assessment a, hi WHERE a.assessment_id = hi.assessment_id));

-- Cap at 100: circular weight 100 + rapid 45 = 145 -> 100
UPDATE risk_rule SET weight = 100 WHERE rule_type = 'CIRCULAR_TRANSACTION';
SELECT * FROM pg_temp.reassess((SELECT transaction_id FROM hi)) \gset cap_
SELECT pg_temp.expect_true('CAP: 145 is capped at 100 CRITICAL',
    :'cap_risk_score'::NUMERIC = 100 AND :'cap_suspicion_level' = 'CRITICAL');
UPDATE risk_rule SET weight = 35 WHERE rule_type = 'CIRCULAR_TRANSACTION';
UPDATE risk_rule SET weight = 25 WHERE rule_type = 'RAPID_MOVEMENT';

-- Downgrade: disable circular -> only rapid 25 LOW
UPDATE risk_rule SET is_enabled = FALSE WHERE rule_type = 'CIRCULAR_TRANSACTION';
SELECT * FROM pg_temp.reassess((SELECT transaction_id FROM hi)) \gset down_
SELECT pg_temp.expect_true('DOWNGRADE: 25 LOW, one signal, primary RAPID_MOVEMENT',
    :'down_risk_score'::NUMERIC = 25 AND :'down_suspicion_level' = 'LOW'
    AND (SELECT COUNT(*) = 1 FROM risk_signal s JOIN hi ON s.assessment_id = hi.assessment_id)
    AND (SELECT primary_pattern = 'RAPID_MOVEMENT' FROM risk_assessment a JOIN hi ON a.assessment_id = hi.assessment_id));
SELECT pg_temp.expect_true('DOWNGRADE: alert not closed/deleted/changed; evidence and case preserved',
    (SELECT al.severity = 'HIGH' AND al.alert_status = hi.alert_status FROM aml_alert al, hi WHERE al.alert_id = hi.alert_id)
    AND (SELECT COUNT(*) FROM evidence e JOIN hi ON e.alert_id = hi.alert_id) = (SELECT evidence_count FROM hi)
    AND (SELECT COUNT(*) = 6 FROM investigation_action ia JOIN investigation_case c ON c.case_id = ia.case_id JOIN hi ON c.alert_id = hi.alert_id)
    AND (SELECT COUNT(*) = 4 FROM alert_status_history h JOIN hi ON h.alert_id = hi.alert_id));
UPDATE risk_rule SET is_enabled = TRUE WHERE rule_type = 'CIRCULAR_TRANSACTION';
SELECT * FROM pg_temp.reassess((SELECT transaction_id FROM hi)) \gset back_
SELECT pg_temp.expect_true('RE-UPGRADE to HIGH: still exactly one alert, version 6',
    :'back_suspicion_level' = 'HIGH' AND :'back_alert_created' = 'f' AND :back_assessment_version = 6
    AND (SELECT COUNT(*) = 1 FROM aml_alert al JOIN hi ON al.transaction_id = hi.transaction_id));

-- Upgrade WITHOUT an existing alert creates one (circular-only transaction c3)
UPDATE risk_rule SET weight = 40 WHERE rule_type = 'CIRCULAR_TRANSACTION';
SELECT * FROM pg_temp.reassess((SELECT transaction_id FROM r WHERE name = 'c3')) \gset med_
SELECT pg_temp.expect_true('MEDIUM (40): no alert',
    :'med_suspicion_level' = 'MEDIUM' AND :'med_alert_created' = 'f'
    AND NOT EXISTS (SELECT 1 FROM aml_alert WHERE transaction_id = (SELECT transaction_id FROM r WHERE name = 'c3')));
UPDATE risk_rule SET weight = 60 WHERE rule_type = 'CIRCULAR_TRANSACTION';
SELECT * FROM pg_temp.reassess((SELECT transaction_id FROM r WHERE name = 'c3')) \gset newal_
SELECT pg_temp.expect_true('UPGRADE to HIGH without alert: alert created on version 3 with evidence',
    :'newal_suspicion_level' = 'HIGH' AND :'newal_alert_created' = 't' AND :newal_assessment_version = 3
    AND (SELECT COUNT(*) = 3 FROM evidence WHERE alert_id = :newal_alert_id));
UPDATE risk_rule SET weight = 35 WHERE rule_type = 'CIRCULAR_TRANSACTION';

SELECT pg_temp.expect_error('REASSESS: non-COMPLETED transaction rejected',
    format('CALL sp_assess_transaction(%s, NULL, NULL, NULL, NULL, NULL, NULL)', (SELECT transaction_id FROM r WHERE name = 'pending')), '55000');
SELECT pg_temp.expect_error('REASSESS: missing transaction rejected', 'CALL sp_assess_transaction(999999, NULL, NULL, NULL, NULL, NULL, NULL)', 'P0002');
SELECT pg_temp.expect_error('ALERT GEN: assessment/transaction mismatch rejected',
    format('CALL sp_generate_aml_alert(%s, %s, NULL, NULL)', (SELECT transaction_id FROM r WHERE name = 'normal'), (SELECT assessment_id FROM hi)), '22023');

-- =====================================================================
-- ROLLBACK / ATOMICITY (test-only failure injection)
-- =====================================================================
CREATE FUNCTION pg_temp.fail_trigger() RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'injected failure' USING ERRCODE = 'XX999';
END
$$;
GRANT EXECUTE ON FUNCTION pg_temp.fail_trigger() TO vanguard_owner, vanguard_app;
CREATE TRIGGER zz_fail_evidence BEFORE INSERT ON evidence FOR EACH ROW EXECUTE FUNCTION pg_temp.fail_trigger();

-- Build a HIGH scenario whose final call fails while writing evidence.
SET ROLE vanguard_app;
INSERT INTO r SELECT 'x1', * FROM pg_temp.tx(37, 38, 100, 0, 'X-1');
INSERT INTO r SELECT 'x2', * FROM pg_temp.tx(38, 39, 100, 5, 'X-2');
INSERT INTO r SELECT 'x' || (g + 2), t.* FROM generate_series(1, 4) g, LATERAL pg_temp.tx(39, 40, 100, 5 + g * 5, 'X-' || (g + 2)) t;
RESET ROLE;
CREATE TEMP TABLE before_fail AS
SELECT (SELECT total_transactions FROM fn_get_dashboard_summary()) AS tx_count,
       (SELECT assessed_transactions FROM fn_get_dashboard_summary()) AS assessed_count,
       (SELECT COUNT(*) FROM fn_get_alerts(NULL, NULL, 500, 0)) AS alert_count;
GRANT SELECT ON before_fail TO vanguard_app;
SET ROLE vanguard_app;
SELECT pg_temp.expect_error('ROLLBACK: failure during evidence insert aborts sp_process_transaction',
    $q$SELECT * FROM pg_temp.tx(39, 37, 100, 30, 'X-7')$q$, 'XX999');
SELECT pg_temp.expect_true('ROLLBACK: no transaction, assessment, signals or alert left behind',
    (SELECT total_transactions FROM fn_get_dashboard_summary()) = (SELECT tx_count FROM before_fail)
    AND (SELECT assessed_transactions FROM fn_get_dashboard_summary()) = (SELECT assessed_count FROM before_fail)
    AND (SELECT COUNT(*) FROM fn_get_alerts(NULL, NULL, 500, 0)) = (SELECT alert_count FROM before_fail)
    AND NOT EXISTS (SELECT 1 FROM fn_search_transactions('X-7', NULL, NULL)));
RESET ROLE;
DROP TRIGGER zz_fail_evidence ON evidence;

SET ROLE vanguard_app;
INSERT INTO r SELECT 'x7', * FROM pg_temp.tx(39, 37, 100, 30, 'X-7');
SELECT pg_temp.expect_true('ROLLBACK: the same submission succeeds after the failure is removed (not a replay)',
    (SELECT NOT replayed AND alert_created AND suspicion_level = 'HIGH' FROM r WHERE name = 'x7'));
RESET ROLE;

-- Reassessment failure leaves the previous assessment intact.
CREATE TEMP TABLE before_reassess AS
SELECT a.assessment_version, (SELECT COUNT(*) FROM risk_signal s WHERE s.assessment_id = a.assessment_id) AS signal_count
FROM risk_assessment a JOIN hi ON a.assessment_id = hi.assessment_id;
CREATE TRIGGER zz_fail_signal BEFORE INSERT ON risk_signal FOR EACH ROW EXECUTE FUNCTION pg_temp.fail_trigger();
SELECT pg_temp.expect_error('ROLLBACK: failure while replacing signals aborts reassessment',
    format('CALL sp_assess_transaction(%s, NULL, NULL, NULL, NULL, NULL, NULL)', (SELECT transaction_id FROM hi)), 'XX999');
DROP TRIGGER zz_fail_signal ON risk_signal;
SELECT pg_temp.expect_true('ROLLBACK: version and signals unchanged after failed reassessment',
    (SELECT a.assessment_version = b.assessment_version
            AND (SELECT COUNT(*) FROM risk_signal s WHERE s.assessment_id = a.assessment_id) = b.signal_count
     FROM risk_assessment a JOIN hi ON a.assessment_id = hi.assessment_id, before_reassess b));

-- =====================================================================
-- DASHBOARD CONSISTENCY AND BALANCE INVARIANCE (admin cross-checks)
-- =====================================================================
SELECT pg_temp.expect_true('DASHBOARD: counts match the tables',
    (SELECT d.total_transactions = (SELECT COUNT(*) FROM "TRANSACTION")
        AND d.assessed_transactions = (SELECT COUNT(*) FROM risk_assessment)
        AND d.suspicious_transactions = (SELECT COUNT(*) FROM risk_assessment WHERE suspicion_level IN ('HIGH', 'CRITICAL'))
        AND d.open_alerts = (SELECT COUNT(*) FROM aml_alert WHERE alert_status IN ('OPEN', 'UNDER_REVIEW', 'ESCALATED'))
        AND d.open_cases = (SELECT COUNT(*) FROM investigation_case WHERE case_status IN ('OPEN', 'IN_PROGRESS'))
     FROM fn_get_dashboard_summary() d));
SELECT pg_temp.expect_true('DASHBOARD: risk distribution sums to assessed transactions',
    (SELECT SUM(assessment_count) FROM fn_get_risk_distribution()) = (SELECT COUNT(*) FROM risk_assessment));
SELECT pg_temp.expect_true('INTEGRITY: every alert is HIGH/CRITICAL and at most one per assessment',
    NOT EXISTS (SELECT 1 FROM aml_alert WHERE severity NOT IN ('HIGH', 'CRITICAL'))
    AND NOT EXISTS (SELECT assessment_id FROM aml_alert GROUP BY assessment_id HAVING COUNT(*) > 1));
SELECT pg_temp.expect_true('INTEGRITY: at most one signal per rule per assessment, one assessment per transaction',
    NOT EXISTS (SELECT 1 FROM risk_signal GROUP BY assessment_id, rule_id HAVING COUNT(*) > 1)
    AND NOT EXISTS (SELECT 1 FROM risk_assessment GROUP BY transaction_id HAVING COUNT(*) > 1));
SELECT pg_temp.expect_true('MONITORING ONLY: every account balance unchanged after all operations',
    NOT EXISTS (SELECT 1 FROM account a JOIN balance_before b USING (account_id) WHERE a.balance <> b.balance)
    AND (SELECT COUNT(*) FROM account) = (SELECT COUNT(*) FROM balance_before));

-- =====================================================================
-- RESULTS
-- =====================================================================
\echo '==== Engine test results ===='
SELECT test_no, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS result, test_name, expected, observed
FROM test_result ORDER BY test_no;

SELECT COUNT(*) AS total,
       COUNT(*) FILTER (WHERE passed) AS passed,
       COUNT(*) FILTER (WHERE NOT passed) AS failed
FROM test_result;
