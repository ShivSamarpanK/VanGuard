-- =====================================================================
-- VanGuard — database/functions.sql : helper, rule and read functions
--
-- Requires schema.sql and views.sql. Run permissions.sql afterwards
-- (it sets ownership and grants; nothing here is granted on its own).
--
-- Two kinds of functions:
--   INTERNAL helpers (fn_classify_risk_level, fn_check_*, fn_rule_*,
--     fn_evaluate_rule): SECURITY INVOKER, never granted to the app role.
--   PUBLIC read functions (fn_get_*, fn_search_*): SECURITY DEFINER with a
--     fixed search_path; the only way Flask may read business data.
--
-- Error codes raised by VanGuard routines (see docs/database/DATABASE_ROUTINE_CONTRACT.md):
--   22023 invalid input value        P0002 referenced row not found
--   55000 invalid state/transition   0A000 transaction type not supported
--   23505 reference_code reused with a different payload
-- =====================================================================

BEGIN;

SET search_path = public;

-- =====================================================================
-- INTERNAL HELPERS
-- =====================================================================

-- The ONLY place the score bands are defined (Section 3 / Section 11).
CREATE FUNCTION public.fn_classify_risk_level(p_score NUMERIC)
RETURNS VARCHAR(20)
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF p_score IS NULL OR p_score < 0 OR p_score > 100 THEN
        RAISE EXCEPTION 'Risk score must be between 0 and 100 (got %)', p_score
            USING ERRCODE = '22023';
    END IF;

    IF p_score < 20 THEN
        RETURN 'NORMAL';
    ELSIF p_score < 40 THEN
        RETURN 'LOW';
    ELSIF p_score < 60 THEN
        RETURN 'MEDIUM';
    ELSIF p_score < 80 THEN
        RETURN 'HIGH';
    END IF;
    RETURN 'CRITICAL';
END
$$;

-- Page size for list functions: NULL means 50; allowed range 1..500.
CREATE FUNCTION public.fn_check_limit(p_limit INTEGER)
RETURNS INTEGER
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF p_limit IS NULL THEN
        RETURN 50;
    END IF;
    IF p_limit < 1 OR p_limit > 500 THEN
        RAISE EXCEPTION 'Limit must be between 1 and 500 (got %)', p_limit
            USING ERRCODE = '22023';
    END IF;
    RETURN p_limit;
END
$$;

-- Row offset for list functions: NULL means 0; must not be negative.
CREATE FUNCTION public.fn_check_offset(p_offset INTEGER)
RETURNS INTEGER
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF p_offset IS NULL THEN
        RETURN 0;
    END IF;
    IF p_offset < 0 THEN
        RAISE EXCEPTION 'Offset must not be negative (got %)', p_offset
            USING ERRCODE = '22023';
    END IF;
    RETURN p_offset;
END
$$;

-- Turns free search text into a safe ILIKE pattern ('%text%'), escaping
-- the LIKE wildcards so user input is always matched literally.
CREATE FUNCTION public.fn_check_search(p_search TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_text TEXT := btrim(p_search);
BEGIN
    IF v_text IS NULL OR v_text = '' THEN
        RAISE EXCEPTION 'Search text is required' USING ERRCODE = '22023';
    END IF;
    IF length(v_text) > 100 THEN
        RAISE EXCEPTION 'Search text must be at most 100 characters' USING ERRCODE = '22023';
    END IF;
    v_text := replace(v_text, '\', '\\');
    v_text := replace(v_text, '%', '\%');
    v_text := replace(v_text, '_', '\_');
    RETURN '%' || v_text || '%';
END
$$;

-- =====================================================================
-- RULE DETECTORS (Section 11, approved spec in audit entry P2-T0)
-- All look backwards from the assessed transaction T: a row counts as
-- "before or at T" when (time, id) <= (T.time, T.id), which makes the
-- result deterministic even when two transactions share a timestamp.
-- Only COMPLETED transactions are used.
-- =====================================================================

-- R1: three-account cycles closed by T (T = A->B, X = B->C, Y = C->A).
CREATE FUNCTION public.fn_rule_circular(p_transaction_id BIGINT, p_window_minutes INTEGER)
RETURNS TABLE (via_account_id BIGINT, second_leg_id BIGINT, third_leg_id BIGINT)
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RETURN QUERY
    SELECT x.receiver_account_id,
           x.transaction_id,
           y.transaction_id
    FROM public."TRANSACTION" t
    JOIN public."TRANSACTION" x
      ON x.sender_account_id = t.receiver_account_id          -- B -> C
    JOIN public."TRANSACTION" y
      ON y.sender_account_id = x.receiver_account_id          -- C -> A
     AND y.receiver_account_id = t.sender_account_id
    WHERE t.transaction_id = p_transaction_id
      AND x.status = 'COMPLETED'
      AND y.status = 'COMPLETED'
      AND x.transaction_id <> t.transaction_id
      AND y.transaction_id <> t.transaction_id
      -- C must be a third, distinct account
      AND x.receiver_account_id <> t.sender_account_id
      AND x.receiver_account_id <> t.receiver_account_id
      -- look-back only
      AND (x.transaction_time, x.transaction_id) <= (t.transaction_time, t.transaction_id)
      AND (y.transaction_time, y.transaction_id) <= (t.transaction_time, t.transaction_id)
      -- inside the window, if one is configured
      AND (p_window_minutes IS NULL
           OR (x.transaction_time >= t.transaction_time - make_interval(mins => p_window_minutes)
               AND y.transaction_time >= t.transaction_time - make_interval(mins => p_window_minutes)))
    ORDER BY x.transaction_id, y.transaction_id;
END
$$;

-- R2: the sender's completed outgoing transactions inside the window
-- (T itself included).
CREATE FUNCTION public.fn_rule_rapid(p_transaction_id BIGINT, p_window_minutes INTEGER)
RETURNS TABLE (transaction_id BIGINT, transaction_time TIMESTAMPTZ)
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
#variable_conflict use_column
BEGIN
    RETURN QUERY
    SELECT o.transaction_id, o.transaction_time
    FROM public."TRANSACTION" t
    JOIN public."TRANSACTION" o
      ON o.sender_account_id = t.sender_account_id
    WHERE t.transaction_id = p_transaction_id
      AND o.status = 'COMPLETED'
      AND (o.transaction_time, o.transaction_id) <= (t.transaction_time, t.transaction_id)
      AND o.transaction_time >= t.transaction_time - make_interval(mins => p_window_minutes)
    ORDER BY o.transaction_time, o.transaction_id;
END
$$;

-- R3: history of the sender's completed outgoing amounts strictly before T
-- (T excluded). Optional window limits how far back the history goes.
CREATE FUNCTION public.fn_rule_amount_history(p_transaction_id BIGINT, p_window_minutes INTEGER)
RETURNS TABLE (history_count INTEGER, baseline_amount NUMERIC)
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RETURN QUERY
    SELECT COUNT(h.transaction_id)::INTEGER,
           AVG(h.amount)
    FROM public."TRANSACTION" t
    LEFT JOIN public."TRANSACTION" h
      ON h.sender_account_id = t.sender_account_id
     AND h.status = 'COMPLETED'
     AND (h.transaction_time, h.transaction_id) < (t.transaction_time, t.transaction_id)
     AND (p_window_minutes IS NULL
          OR h.transaction_time >= t.transaction_time - make_interval(mins => p_window_minutes))
    WHERE t.transaction_id = p_transaction_id;
END
$$;

-- R4: counterparties the sender paid inside the window but never paid
-- before the window began. One row per new counterparty, with the first
-- in-window transaction to it.
CREATE FUNCTION public.fn_rule_relationships(p_transaction_id BIGINT, p_window_minutes INTEGER)
RETURNS TABLE (counterparty_account_id BIGINT, first_transaction_id BIGINT)
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RETURN QUERY
    SELECT w.receiver_account_id,
           MIN(w.transaction_id)
    FROM public."TRANSACTION" t
    JOIN public."TRANSACTION" w
      ON w.sender_account_id = t.sender_account_id
    WHERE t.transaction_id = p_transaction_id
      AND w.status = 'COMPLETED'
      AND (w.transaction_time, w.transaction_id) <= (t.transaction_time, t.transaction_id)
      AND w.transaction_time >= t.transaction_time - make_interval(mins => p_window_minutes)
      AND NOT EXISTS (
          SELECT 1
          FROM public."TRANSACTION" old
          WHERE old.sender_account_id = t.sender_account_id
            AND old.receiver_account_id = w.receiver_account_id
            AND old.status = 'COMPLETED'
            AND old.transaction_time < t.transaction_time - make_interval(mins => p_window_minutes)
      )
    GROUP BY w.receiver_account_id
    ORDER BY w.receiver_account_id;
END
$$;

-- Evaluates ONE configured rule for ONE transaction and returns a uniform
-- result. Used by sp_assess_transaction (signals) and sp_generate_aml_alert
-- (evidence). A rule whose required settings are missing, or whose history
-- is insufficient, is reported as evaluated = FALSE with a note.
CREATE FUNCTION public.fn_evaluate_rule(p_transaction_id BIGINT, p_rule_id BIGINT)
RETURNS TABLE (
    evaluated               BOOLEAN,
    fired                   BOOLEAN,
    score_contribution      NUMERIC(5,2),
    description             TEXT,
    evidence_summary        TEXT,
    related_transaction_ids BIGINT[],
    details                 JSONB,
    note                    TEXT
)
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_rule     public.risk_rule%ROWTYPE;
    v_amount   NUMERIC(19,2);
    v_count    INTEGER;
    v_baseline NUMERIC;
    v_ids      BIGINT[];
    v_cycles   JSONB;
BEGIN
    SELECT * INTO v_rule FROM public.risk_rule r WHERE r.rule_id = p_rule_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Risk rule % not found', p_rule_id USING ERRCODE = 'P0002';
    END IF;

    SELECT t.amount INTO v_amount FROM public."TRANSACTION" t WHERE t.transaction_id = p_transaction_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Transaction % not found', p_transaction_id USING ERRCODE = 'P0002';
    END IF;

    -- Defaults: evaluated, not fired.
    evaluated := TRUE;
    fired := FALSE;
    score_contribution := 0;
    related_transaction_ids := ARRAY[]::BIGINT[];

    IF v_rule.rule_type = 'CIRCULAR_TRANSACTION' THEN
        SELECT COUNT(*)::INTEGER,
               COALESCE(jsonb_agg(jsonb_build_object(
                   'via_account_id', c.via_account_id,
                   'transaction_ids', jsonb_build_array(p_transaction_id, c.second_leg_id, c.third_leg_id))
                   ORDER BY c.second_leg_id, c.third_leg_id), '[]'::jsonb)
        INTO v_count, v_cycles
        FROM public.fn_rule_circular(p_transaction_id, v_rule.time_window_minutes) c;

        SELECT COALESCE(array_agg(DISTINCT x.id ORDER BY x.id), ARRAY[]::BIGINT[])
        INTO v_ids
        FROM (
            SELECT c.second_leg_id AS id FROM public.fn_rule_circular(p_transaction_id, v_rule.time_window_minutes) c
            UNION
            SELECT c.third_leg_id FROM public.fn_rule_circular(p_transaction_id, v_rule.time_window_minutes) c
        ) x;

        fired := v_count > 0;
        description := format('Circular flow: %s three-account cycle(s) closed by this transaction', v_count);
        details := jsonb_build_object('cycle_count', v_count, 'window_minutes', v_rule.time_window_minutes,
                                      'cycles', v_cycles);
        related_transaction_ids := v_ids;
        IF fired THEN
            evidence_summary := format('Cycle transactions: %s', array_to_string(p_transaction_id || v_ids, ', '));
        END IF;

    ELSIF v_rule.rule_type = 'RAPID_MOVEMENT' THEN
        IF v_rule.time_window_minutes IS NULL OR v_rule.threshold IS NULL THEN
            evaluated := FALSE;
            note := format('%s not evaluated: rule "%s" needs both threshold and time_window_minutes',
                           v_rule.rule_type, v_rule.rule_name);
        ELSE
            SELECT COUNT(*)::INTEGER, COALESCE(array_agg(r.transaction_id ORDER BY r.transaction_time, r.transaction_id), ARRAY[]::BIGINT[])
            INTO v_count, v_ids
            FROM public.fn_rule_rapid(p_transaction_id, v_rule.time_window_minutes) r;

            fired := v_count >= v_rule.threshold;
            description := format('Rapid movement: %s completed outgoing transaction(s) within %s minutes (threshold %s)',
                                  v_count, v_rule.time_window_minutes, v_rule.threshold);
            details := jsonb_build_object('transaction_count', v_count, 'threshold', v_rule.threshold,
                                          'window_minutes', v_rule.time_window_minutes, 'transaction_ids', to_jsonb(v_ids));
            related_transaction_ids := v_ids;
            IF fired THEN
                evidence_summary := format('Outgoing transactions in window: %s', array_to_string(v_ids, ', '));
            END IF;
        END IF;

    ELSIF v_rule.rule_type = 'AMOUNT_ANOMALY' THEN
        IF v_rule.threshold IS NULL THEN
            evaluated := FALSE;
            note := format('%s not evaluated: rule "%s" has no threshold', v_rule.rule_type, v_rule.rule_name);
        ELSE
            SELECT h.history_count, h.baseline_amount
            INTO v_count, v_baseline
            FROM public.fn_rule_amount_history(p_transaction_id, v_rule.time_window_minutes) h;

            IF v_count < v_rule.minimum_history_count OR v_count = 0 THEN
                -- Insufficient history: do not claim "normal" (Section 11 R3).
                evaluated := FALSE;
                note := format('%s not evaluated: %s of %s required earlier completed outgoing transactions',
                               v_rule.rule_type, v_count, GREATEST(v_rule.minimum_history_count, 1));
            ELSE
                fired := v_amount >= v_rule.threshold * v_baseline;
                description := format('Amount anomaly: amount %s vs baseline %s over %s earlier transaction(s) (threshold %sx)',
                                      v_amount, round(v_baseline, 2), v_count, v_rule.threshold);
                details := jsonb_build_object('amount', v_amount, 'baseline_amount', round(v_baseline, 2),
                                              'ratio', round(v_amount / v_baseline, 4), 'history_count', v_count,
                                              'threshold', v_rule.threshold);
                IF fired THEN
                    evidence_summary := format('Amount is %sx the sender''s average of %s',
                                               round(v_amount / v_baseline, 2), round(v_baseline, 2));
                END IF;
            END IF;
        END IF;

    ELSIF v_rule.rule_type = 'UNUSUAL_RELATIONSHIPS' THEN
        IF v_rule.time_window_minutes IS NULL OR v_rule.threshold IS NULL THEN
            evaluated := FALSE;
            note := format('%s not evaluated: rule "%s" needs both threshold and time_window_minutes',
                           v_rule.rule_type, v_rule.rule_name);
        ELSE
            SELECT COUNT(*)::INTEGER,
                   COALESCE(array_agg(n.first_transaction_id ORDER BY n.first_transaction_id), ARRAY[]::BIGINT[]),
                   COALESCE(jsonb_agg(n.counterparty_account_id ORDER BY n.counterparty_account_id), '[]'::jsonb)
            INTO v_count, v_ids, v_cycles
            FROM public.fn_rule_relationships(p_transaction_id, v_rule.time_window_minutes) n;

            fired := v_count >= v_rule.threshold;
            description := format('Unusual relationships: %s new counterparty account(s) within %s minutes (threshold %s)',
                                  v_count, v_rule.time_window_minutes, v_rule.threshold);
            details := jsonb_build_object('new_counterparty_count', v_count, 'threshold', v_rule.threshold,
                                          'window_minutes', v_rule.time_window_minutes,
                                          'counterparty_account_ids', v_cycles, 'transaction_ids', to_jsonb(v_ids));
            related_transaction_ids := v_ids;
            IF fired THEN
                evidence_summary := format('New counterparties: %s', v_cycles::TEXT);
            END IF;
        END IF;
    END IF;

    IF fired THEN
        score_contribution := v_rule.weight;
    END IF;

    RETURN NEXT;
END
$$;

-- =====================================================================
-- PUBLIC READ FUNCTIONS (Section 9.1) — SECURITY DEFINER, STABLE.
-- Missing IDs return zero rows (a genuine empty state), never an error.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Dashboard
-- ---------------------------------------------------------------------
CREATE FUNCTION public.fn_get_dashboard_summary()
RETURNS TABLE (
    total_transactions      BIGINT,
    assessed_transactions   BIGINT,
    suspicious_transactions BIGINT,   -- HIGH + CRITICAL (owner decision)
    open_alerts             BIGINT,   -- OPEN, UNDER_REVIEW, ESCALATED
    high_critical_alerts    BIGINT,   -- unresolved alerts with HIGH/CRITICAL severity
    open_cases              BIGINT    -- OPEN, IN_PROGRESS
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RETURN QUERY
    SELECT
        (SELECT COUNT(*) FROM public."TRANSACTION"),
        (SELECT COUNT(*) FROM public.risk_assessment),
        (SELECT COUNT(*) FROM public.risk_assessment a WHERE a.suspicion_level IN ('HIGH', 'CRITICAL')),
        (SELECT COUNT(*) FROM public.aml_alert al WHERE al.alert_status IN ('OPEN', 'UNDER_REVIEW', 'ESCALATED')),
        (SELECT COUNT(*) FROM public.aml_alert al
          WHERE al.alert_status IN ('OPEN', 'UNDER_REVIEW', 'ESCALATED')
            AND al.severity IN ('HIGH', 'CRITICAL')),
        (SELECT COUNT(*) FROM public.investigation_case c WHERE c.case_status IN ('OPEN', 'IN_PROGRESS'));
END
$$;

CREATE FUNCTION public.fn_get_recent_transactions(p_limit INTEGER)
RETURNS TABLE (
    transaction_id BIGINT, reference_code VARCHAR, transaction_type VARCHAR, transaction_status VARCHAR,
    amount NUMERIC, currency_code CHAR(3), transaction_time TIMESTAMPTZ,
    sender_account_id BIGINT, sender_account_number VARCHAR,
    receiver_account_id BIGINT, receiver_account_number VARCHAR,
    merchant_id BIGINT, merchant_name VARCHAR,
    assessment_id BIGINT, risk_score NUMERIC, suspicion_level VARCHAR, primary_pattern VARCHAR,
    assessment_version INTEGER, assessed_at TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_limit INTEGER := public.fn_check_limit(p_limit);
BEGIN
    RETURN QUERY
    SELECT v.*
    FROM public.vw_transaction_risk_summary v
    ORDER BY v.transaction_time DESC, v.transaction_id DESC
    LIMIT v_limit;
END
$$;

CREATE FUNCTION public.fn_get_recent_alerts(p_limit INTEGER)
RETURNS TABLE (
    alert_id BIGINT, alert_type VARCHAR, severity VARCHAR, alert_status VARCHAR, title VARCHAR,
    alert_created_at TIMESTAMPTZ, resolved_at TIMESTAMPTZ, alert_updated_at TIMESTAMPTZ,
    transaction_id BIGINT, amount NUMERIC, currency_code CHAR(3), transaction_time TIMESTAMPTZ,
    sender_account_id BIGINT, receiver_account_id BIGINT,
    assessment_id BIGINT, risk_score NUMERIC, suspicion_level VARCHAR,
    case_id BIGINT, case_status VARCHAR
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_limit INTEGER := public.fn_check_limit(p_limit);
BEGIN
    RETURN QUERY
    SELECT v.*
    FROM public.vw_alert_overview v
    ORDER BY v.alert_created_at DESC, v.alert_id DESC
    LIMIT v_limit;
END
$$;

CREATE FUNCTION public.fn_get_risk_distribution()
RETURNS TABLE (suspicion_level TEXT, level_order INTEGER, assessment_count BIGINT)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RETURN QUERY
    SELECT v.suspicion_level, v.level_order, v.assessment_count
    FROM public.vw_risk_distribution v
    ORDER BY v.level_order;
END
$$;

-- ---------------------------------------------------------------------
-- Transactions
-- ---------------------------------------------------------------------
CREATE FUNCTION public.fn_get_transactions(
    p_status TEXT, p_level TEXT, p_from TIMESTAMPTZ, p_to TIMESTAMPTZ, p_limit INTEGER, p_offset INTEGER)
RETURNS TABLE (
    transaction_id BIGINT, reference_code VARCHAR, transaction_type VARCHAR, transaction_status VARCHAR,
    amount NUMERIC, currency_code CHAR(3), transaction_time TIMESTAMPTZ,
    sender_account_id BIGINT, sender_account_number VARCHAR,
    receiver_account_id BIGINT, receiver_account_number VARCHAR,
    merchant_id BIGINT, merchant_name VARCHAR,
    assessment_id BIGINT, risk_score NUMERIC, suspicion_level VARCHAR, primary_pattern VARCHAR,
    assessment_version INTEGER, assessed_at TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_limit  INTEGER := public.fn_check_limit(p_limit);
    v_offset INTEGER := public.fn_check_offset(p_offset);
BEGIN
    IF p_status IS NOT NULL AND p_status NOT IN ('PENDING', 'COMPLETED', 'FAILED', 'REVERSED') THEN
        RAISE EXCEPTION 'Invalid transaction status filter: %', p_status USING ERRCODE = '22023';
    END IF;
    IF p_level IS NOT NULL AND p_level NOT IN ('NORMAL', 'LOW', 'MEDIUM', 'HIGH', 'CRITICAL') THEN
        RAISE EXCEPTION 'Invalid suspicion level filter: %', p_level USING ERRCODE = '22023';
    END IF;
    IF p_from IS NOT NULL AND p_to IS NOT NULL AND p_from > p_to THEN
        RAISE EXCEPTION 'From-time must not be after to-time' USING ERRCODE = '22023';
    END IF;

    RETURN QUERY
    SELECT v.*
    FROM public.vw_transaction_risk_summary v
    WHERE (p_status IS NULL OR v.transaction_status = p_status)
      AND (p_level IS NULL OR v.suspicion_level = p_level)
      AND (p_from IS NULL OR v.transaction_time >= p_from)
      AND (p_to IS NULL OR v.transaction_time <= p_to)
    ORDER BY v.transaction_time DESC, v.transaction_id DESC
    LIMIT v_limit OFFSET v_offset;
END
$$;

-- Matches transaction ID (only when the text is a whole number), reference
-- code, or sender/receiver account number. Wildcards in the text are literal.
CREATE FUNCTION public.fn_search_transactions(p_search TEXT, p_limit INTEGER, p_offset INTEGER)
RETURNS TABLE (
    transaction_id BIGINT, reference_code VARCHAR, transaction_type VARCHAR, transaction_status VARCHAR,
    amount NUMERIC, currency_code CHAR(3), transaction_time TIMESTAMPTZ,
    sender_account_id BIGINT, sender_account_number VARCHAR,
    receiver_account_id BIGINT, receiver_account_number VARCHAR,
    merchant_id BIGINT, merchant_name VARCHAR,
    assessment_id BIGINT, risk_score NUMERIC, suspicion_level VARCHAR, primary_pattern VARCHAR,
    assessment_version INTEGER, assessed_at TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_pattern TEXT    := public.fn_check_search(p_search);
    v_limit   INTEGER := public.fn_check_limit(p_limit);
    v_offset  INTEGER := public.fn_check_offset(p_offset);
    v_id      BIGINT;
BEGIN
    IF btrim(p_search) ~ '^[0-9]{1,18}$' THEN
        v_id := btrim(p_search)::BIGINT;
    END IF;

    RETURN QUERY
    SELECT v.*
    FROM public.vw_transaction_risk_summary v
    WHERE v.transaction_id = v_id
       OR v.reference_code ILIKE v_pattern ESCAPE '\'
       OR v.sender_account_number ILIKE v_pattern ESCAPE '\'
       OR v.receiver_account_number ILIKE v_pattern ESCAPE '\'
    ORDER BY v.transaction_time DESC, v.transaction_id DESC
    LIMIT v_limit OFFSET v_offset;
END
$$;

CREATE FUNCTION public.fn_get_transaction_details(p_transaction_id BIGINT)
RETURNS TABLE (
    transaction_id BIGINT, reference_code VARCHAR, transaction_type VARCHAR, transaction_status VARCHAR,
    amount NUMERIC, currency_code CHAR(3), transaction_time TIMESTAMPTZ, created_at TIMESTAMPTZ,
    sender_account_id BIGINT, sender_account_number VARCHAR, sender_customer_id BIGINT, sender_customer_name VARCHAR,
    receiver_account_id BIGINT, receiver_account_number VARCHAR, receiver_customer_id BIGINT, receiver_customer_name VARCHAR,
    merchant_id BIGINT, merchant_name VARCHAR,
    assessment_id BIGINT, risk_score NUMERIC, suspicion_level VARCHAR, primary_pattern VARCHAR,
    recommended_action VARCHAR, assessment_version INTEGER, assessed_at TIMESTAMPTZ, assessment_notes TEXT,
    alert_id BIGINT, alert_type VARCHAR, alert_severity VARCHAR, alert_status VARCHAR, alert_count BIGINT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RETURN QUERY
    SELECT t.transaction_id, t.reference_code, t.transaction_type, t.status,
           t.amount, t.currency_code, t.transaction_time, t.created_at,
           sa.account_id, sa.account_number, sc.customer_id, sc.full_name,
           ra.account_id, ra.account_number, rc.customer_id, rc.full_name,
           m.merchant_id, m.merchant_name,
           a.assessment_id, a.risk_score, a.suspicion_level, a.primary_pattern,
           a.recommended_action, a.assessment_version, a.assessed_at, a.assessment_notes,
           pa.alert_id, pa.alert_type, pa.severity, pa.alert_status,
           (SELECT COUNT(*) FROM public.aml_alert x WHERE x.transaction_id = t.transaction_id)
    FROM public."TRANSACTION" t
    JOIN public.account sa       ON sa.account_id = t.sender_account_id
    JOIN public.customer sc      ON sc.customer_id = sa.customer_id
    JOIN public.account ra       ON ra.account_id = t.receiver_account_id
    JOIN public.customer rc      ON rc.customer_id = ra.customer_id
    LEFT JOIN public.merchant m  ON m.merchant_id = t.merchant_id
    LEFT JOIN public.risk_assessment a ON a.transaction_id = t.transaction_id
    -- primary alert = the earliest alert for this transaction
    LEFT JOIN LATERAL (
        SELECT al.alert_id, al.alert_type, al.severity, al.alert_status
        FROM public.aml_alert al
        WHERE al.transaction_id = t.transaction_id
        ORDER BY al.alert_id
        LIMIT 1
    ) pa ON TRUE
    WHERE t.transaction_id = p_transaction_id;
END
$$;

CREATE FUNCTION public.fn_get_transaction_signals(p_transaction_id BIGINT)
RETURNS TABLE (
    signal_id BIGINT, rule_id BIGINT, rule_name VARCHAR, rule_type VARCHAR, signal_type VARCHAR,
    description TEXT, score_contribution NUMERIC, detected_at TIMESTAMPTZ, evidence_summary TEXT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RETURN QUERY
    SELECT s.signal_id, s.rule_id, r.rule_name, r.rule_type, s.signal_type,
           s.description, s.score_contribution, s.detected_at, s.evidence_summary
    FROM public.risk_assessment a
    JOIN public.risk_signal s ON s.assessment_id = a.assessment_id
    JOIN public.risk_rule r   ON r.rule_id = s.rule_id
    WHERE a.transaction_id = p_transaction_id
    ORDER BY s.score_contribution DESC, s.signal_id;
END
$$;

-- ---------------------------------------------------------------------
-- Alerts
-- ---------------------------------------------------------------------
CREATE FUNCTION public.fn_get_alerts(p_status TEXT, p_severity TEXT, p_limit INTEGER, p_offset INTEGER)
RETURNS TABLE (
    alert_id BIGINT, alert_type VARCHAR, severity VARCHAR, alert_status VARCHAR, title VARCHAR,
    alert_created_at TIMESTAMPTZ, resolved_at TIMESTAMPTZ, alert_updated_at TIMESTAMPTZ,
    transaction_id BIGINT, amount NUMERIC, currency_code CHAR(3), transaction_time TIMESTAMPTZ,
    sender_account_id BIGINT, receiver_account_id BIGINT,
    assessment_id BIGINT, risk_score NUMERIC, suspicion_level VARCHAR,
    case_id BIGINT, case_status VARCHAR
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_limit  INTEGER := public.fn_check_limit(p_limit);
    v_offset INTEGER := public.fn_check_offset(p_offset);
BEGIN
    IF p_status IS NOT NULL AND p_status NOT IN ('OPEN', 'UNDER_REVIEW', 'ESCALATED', 'RESOLVED', 'CLOSED') THEN
        RAISE EXCEPTION 'Invalid alert status filter: %', p_status USING ERRCODE = '22023';
    END IF;
    IF p_severity IS NOT NULL AND p_severity NOT IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL') THEN
        RAISE EXCEPTION 'Invalid severity filter: %', p_severity USING ERRCODE = '22023';
    END IF;

    RETURN QUERY
    SELECT v.*
    FROM public.vw_alert_overview v
    WHERE (p_status IS NULL OR v.alert_status = p_status)
      AND (p_severity IS NULL OR v.severity = p_severity)
    ORDER BY v.alert_created_at DESC, v.alert_id DESC
    LIMIT v_limit OFFSET v_offset;
END
$$;

-- Matches alert ID or transaction ID (whole numbers), title or alert type.
CREATE FUNCTION public.fn_search_alerts(p_search TEXT, p_limit INTEGER, p_offset INTEGER)
RETURNS TABLE (
    alert_id BIGINT, alert_type VARCHAR, severity VARCHAR, alert_status VARCHAR, title VARCHAR,
    alert_created_at TIMESTAMPTZ, resolved_at TIMESTAMPTZ, alert_updated_at TIMESTAMPTZ,
    transaction_id BIGINT, amount NUMERIC, currency_code CHAR(3), transaction_time TIMESTAMPTZ,
    sender_account_id BIGINT, receiver_account_id BIGINT,
    assessment_id BIGINT, risk_score NUMERIC, suspicion_level VARCHAR,
    case_id BIGINT, case_status VARCHAR
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_pattern TEXT    := public.fn_check_search(p_search);
    v_limit   INTEGER := public.fn_check_limit(p_limit);
    v_offset  INTEGER := public.fn_check_offset(p_offset);
    v_id      BIGINT;
BEGIN
    IF btrim(p_search) ~ '^[0-9]{1,18}$' THEN
        v_id := btrim(p_search)::BIGINT;
    END IF;

    RETURN QUERY
    SELECT v.*
    FROM public.vw_alert_overview v
    WHERE v.alert_id = v_id
       OR v.transaction_id = v_id
       OR v.title ILIKE v_pattern ESCAPE '\'
       OR v.alert_type ILIKE v_pattern ESCAPE '\'
    ORDER BY v.alert_created_at DESC, v.alert_id DESC
    LIMIT v_limit OFFSET v_offset;
END
$$;

CREATE FUNCTION public.fn_get_alert_details(p_alert_id BIGINT)
RETURNS TABLE (
    alert_id BIGINT, alert_type VARCHAR, severity VARCHAR, alert_status VARCHAR, title VARCHAR,
    description TEXT, created_at TIMESTAMPTZ, resolved_at TIMESTAMPTZ, updated_at TIMESTAMPTZ,
    transaction_id BIGINT, reference_code VARCHAR, amount NUMERIC, currency_code CHAR(3),
    transaction_time TIMESTAMPTZ, sender_account_number VARCHAR, receiver_account_number VARCHAR,
    assessment_id BIGINT, risk_score NUMERIC, suspicion_level VARCHAR, primary_pattern VARCHAR,
    assessment_version INTEGER, case_id BIGINT, case_status VARCHAR
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RETURN QUERY
    SELECT al.alert_id, al.alert_type, al.severity, al.alert_status, al.title,
           al.description, al.created_at, al.resolved_at, al.updated_at,
           t.transaction_id, t.reference_code, t.amount, t.currency_code,
           t.transaction_time, sa.account_number, ra.account_number,
           a.assessment_id, a.risk_score, a.suspicion_level, a.primary_pattern,
           a.assessment_version, c.case_id, c.case_status
    FROM public.aml_alert al
    JOIN public."TRANSACTION" t    ON t.transaction_id = al.transaction_id
    JOIN public.account sa         ON sa.account_id = t.sender_account_id
    JOIN public.account ra         ON ra.account_id = t.receiver_account_id
    JOIN public.risk_assessment a  ON a.assessment_id = al.assessment_id
    LEFT JOIN public.investigation_case c ON c.alert_id = al.alert_id
    WHERE al.alert_id = p_alert_id;
END
$$;

CREATE FUNCTION public.fn_get_alert_evidence(p_alert_id BIGINT)
RETURNS TABLE (
    evidence_id BIGINT, evidence_type VARCHAR, description TEXT, evidence_data JSONB,
    recorded_by BIGINT, recorded_by_name VARCHAR, created_at TIMESTAMPTZ,
    source_transaction_id BIGINT, source_reference_code VARCHAR, source_amount NUMERIC,
    source_currency_code CHAR(3), source_transaction_time TIMESTAMPTZ,
    source_sender_account_number VARCHAR, source_receiver_account_number VARCHAR
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RETURN QUERY
    SELECT e.evidence_id, e.evidence_type, e.description, e.evidence_data,
           e.recorded_by, an.full_name, e.created_at,
           t.transaction_id, t.reference_code, t.amount,
           t.currency_code, t.transaction_time,
           sa.account_number, ra.account_number
    FROM public.evidence e
    JOIN public."TRANSACTION" t ON t.transaction_id = e.source_transaction_id
    JOIN public.account sa      ON sa.account_id = t.sender_account_id
    JOIN public.account ra      ON ra.account_id = t.receiver_account_id
    LEFT JOIN public.analyst an ON an.analyst_id = e.recorded_by
    WHERE e.alert_id = p_alert_id
    ORDER BY e.evidence_id;
END
$$;

-- Approved by the owner on 21 Oct 2026 (contract section 2.1).
CREATE FUNCTION public.fn_get_alert_status_history(p_alert_id BIGINT)
RETURNS TABLE (
    history_id BIGINT, old_status VARCHAR, new_status VARCHAR, changed_at TIMESTAMPTZ,
    changed_by BIGINT, changed_by_name VARCHAR, reason TEXT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RETURN QUERY
    SELECT h.history_id, h.old_status, h.new_status, h.changed_at,
           h.changed_by, an.full_name, h.reason
    FROM public.alert_status_history h
    LEFT JOIN public.analyst an ON an.analyst_id = h.changed_by
    WHERE h.alert_id = p_alert_id
    ORDER BY h.changed_at, h.history_id;
END
$$;

-- ---------------------------------------------------------------------
-- Cases
-- ---------------------------------------------------------------------
CREATE FUNCTION public.fn_get_investigation_cases(
    p_status TEXT, p_priority TEXT, p_assigned_to BIGINT, p_limit INTEGER, p_offset INTEGER)
RETURNS TABLE (
    case_id BIGINT, case_status VARCHAR, priority VARCHAR, case_summary TEXT,
    opened_at TIMESTAMPTZ, closed_at TIMESTAMPTZ, case_updated_at TIMESTAMPTZ,
    alert_id BIGINT, alert_title VARCHAR, alert_severity VARCHAR, alert_status VARCHAR,
    transaction_id BIGINT, assigned_to BIGINT, assigned_analyst_name VARCHAR, assigned_analyst_status VARCHAR
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_limit  INTEGER := public.fn_check_limit(p_limit);
    v_offset INTEGER := public.fn_check_offset(p_offset);
BEGIN
    IF p_status IS NOT NULL AND p_status NOT IN ('OPEN', 'IN_PROGRESS', 'CLOSED') THEN
        RAISE EXCEPTION 'Invalid case status filter: %', p_status USING ERRCODE = '22023';
    END IF;
    IF p_priority IS NOT NULL AND p_priority NOT IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL') THEN
        RAISE EXCEPTION 'Invalid priority filter: %', p_priority USING ERRCODE = '22023';
    END IF;

    RETURN QUERY
    SELECT v.*
    FROM public.vw_case_overview v
    WHERE (p_status IS NULL OR v.case_status = p_status)
      AND (p_priority IS NULL OR v.priority = p_priority)
      AND (p_assigned_to IS NULL OR v.assigned_to = p_assigned_to)
    ORDER BY v.opened_at DESC, v.case_id DESC
    LIMIT v_limit OFFSET v_offset;
END
$$;

CREATE FUNCTION public.fn_get_case_details(p_case_id BIGINT)
RETURNS TABLE (
    case_id BIGINT, case_status VARCHAR, priority VARCHAR, case_summary TEXT,
    opened_at TIMESTAMPTZ, closed_at TIMESTAMPTZ, updated_at TIMESTAMPTZ,
    alert_id BIGINT, alert_title VARCHAR, alert_type VARCHAR, alert_severity VARCHAR, alert_status VARCHAR,
    transaction_id BIGINT, reference_code VARCHAR, amount NUMERIC, currency_code CHAR(3),
    transaction_time TIMESTAMPTZ, risk_score NUMERIC, suspicion_level VARCHAR,
    assigned_to BIGINT, assigned_analyst_name VARCHAR, assigned_analyst_status VARCHAR
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RETURN QUERY
    SELECT c.case_id, c.case_status, c.priority, c.case_summary,
           c.opened_at, c.closed_at, c.updated_at,
           al.alert_id, al.title, al.alert_type, al.severity, al.alert_status,
           t.transaction_id, t.reference_code, t.amount, t.currency_code,
           t.transaction_time, a.risk_score, a.suspicion_level,
           c.assigned_to, an.full_name, an.status
    FROM public.investigation_case c
    JOIN public.aml_alert al        ON al.alert_id = c.alert_id
    JOIN public."TRANSACTION" t     ON t.transaction_id = al.transaction_id
    JOIN public.risk_assessment a   ON a.assessment_id = al.assessment_id
    LEFT JOIN public.analyst an     ON an.analyst_id = c.assigned_to
    WHERE c.case_id = p_case_id;
END
$$;

CREATE FUNCTION public.fn_get_case_action_history(p_case_id BIGINT)
RETURNS TABLE (
    action_id BIGINT, action_type VARCHAR, remarks TEXT, previous_status VARCHAR, new_status VARCHAR,
    action_time TIMESTAMPTZ, performed_by BIGINT, performed_by_name VARCHAR
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RETURN QUERY
    SELECT ia.action_id, ia.action_type, ia.remarks, ia.previous_status, ia.new_status,
           ia.action_time, ia.performed_by, an.full_name
    FROM public.investigation_action ia
    JOIN public.analyst an ON an.analyst_id = ia.performed_by
    WHERE ia.case_id = p_case_id
    ORDER BY ia.action_time, ia.action_id;
END
$$;

-- Analyst list for assignment drop-downs; active analysts only by default.
CREATE FUNCTION public.fn_get_analysts(p_active_only BOOLEAN DEFAULT TRUE)
RETURNS TABLE (
    analyst_id BIGINT, full_name VARCHAR, email VARCHAR, role VARCHAR, department VARCHAR, status VARCHAR
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RETURN QUERY
    SELECT an.analyst_id, an.full_name, an.email, an.role, an.department, an.status
    FROM public.analyst an
    WHERE COALESCE(p_active_only, TRUE) = FALSE OR an.status = 'ACTIVE'
    ORDER BY an.full_name, an.analyst_id;
END
$$;

COMMIT;
