

BEGIN;

SET search_path = public;


CREATE OR REPLACE PROCEDURE public.sp_generate_aml_alert(
    IN  p_transaction_id BIGINT,
    IN  p_assessment_id  BIGINT,
    OUT p_alert_id       BIGINT,
    OUT p_alert_created  BOOLEAN)
LANGUAGE plpgsql
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_assessment public.risk_assessment%ROWTYPE;
    v_signal     RECORD;
    v_result     RECORD;
    v_related    BIGINT;
    v_type       VARCHAR(50);
    v_signals    TEXT;
BEGIN
    p_alert_created := FALSE;

    IF p_transaction_id IS NULL OR p_assessment_id IS NULL THEN
        RAISE EXCEPTION 'Transaction ID and assessment ID are required' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO v_assessment
    FROM public.risk_assessment a
    WHERE a.assessment_id = p_assessment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Assessment % not found', p_assessment_id USING ERRCODE = 'P0002';
    END IF;
    IF v_assessment.transaction_id <> p_transaction_id THEN
        RAISE EXCEPTION 'Assessment % belongs to transaction %, not %',
            p_assessment_id, v_assessment.transaction_id, p_transaction_id USING ERRCODE = '22023';
    END IF;


    SELECT al.alert_id INTO p_alert_id
    FROM public.aml_alert al
    WHERE al.assessment_id = p_assessment_id
    ORDER BY al.alert_id
    LIMIT 1;

    IF p_alert_id IS NOT NULL THEN
        RETURN;
    END IF;


    IF v_assessment.suspicion_level NOT IN ('HIGH', 'CRITICAL') THEN
        RETURN;
    END IF;

    SELECT string_agg(s.signal_type || ' (+' || s.score_contribution || ')', ', '
                      ORDER BY s.score_contribution DESC, s.signal_id)
    INTO v_signals
    FROM public.risk_signal s
    WHERE s.assessment_id = p_assessment_id;

    INSERT INTO public.aml_alert (transaction_id, assessment_id, alert_type, severity, title, description)
    VALUES (
        p_transaction_id,
        p_assessment_id,
        v_assessment.primary_pattern,
        v_assessment.suspicion_level,
        format('%s risk: %s on transaction %s',
               v_assessment.suspicion_level, v_assessment.primary_pattern, p_transaction_id),
        format('Risk score %s (assessment version %s). Signals: %s',
               v_assessment.risk_score, v_assessment.assessment_version, v_signals)
    )
    RETURNING alert_id INTO p_alert_id;

    p_alert_created := TRUE;


    INSERT INTO public.evidence (alert_id, source_transaction_id, evidence_type, description, evidence_data)
    SELECT p_alert_id, t.transaction_id, 'TRANSACTION_RECORD',
           'Transaction that triggered the alert',
           jsonb_build_object('amount', t.amount, 'currency_code', t.currency_code,
                              'sender_account_id', t.sender_account_id,
                              'receiver_account_id', t.receiver_account_id,
                              'transaction_time', t.transaction_time,
                              'risk_score', v_assessment.risk_score)
    FROM public."TRANSACTION" t
    WHERE t.transaction_id = p_transaction_id;


    FOR v_signal IN
        SELECT s.rule_id, s.signal_type, s.description
        FROM public.risk_signal s
        WHERE s.assessment_id = p_assessment_id
        ORDER BY s.signal_id
    LOOP
        SELECT * INTO v_result FROM public.fn_evaluate_rule(p_transaction_id, v_signal.rule_id);

        v_type := CASE v_signal.signal_type
                      WHEN 'CIRCULAR_TRANSACTION'  THEN 'CIRCULAR_FLOW'
                      WHEN 'RAPID_MOVEMENT'        THEN 'RAPID_MOVEMENT'
                      WHEN 'AMOUNT_ANOMALY'        THEN 'AMOUNT_ANOMALY'
                      WHEN 'UNUSUAL_RELATIONSHIPS' THEN 'ACCOUNT_RELATIONSHIP'
                      ELSE 'OTHER'
                  END;

        IF COALESCE(array_length(array_remove(v_result.related_transaction_ids, p_transaction_id), 1), 0) = 0 THEN

            INSERT INTO public.evidence (alert_id, source_transaction_id, evidence_type, description, evidence_data)
            VALUES (p_alert_id, p_transaction_id, v_type, v_signal.description,
                    jsonb_build_object('rule_id', v_signal.rule_id, 'rule_type', v_signal.signal_type,
                                       'details', v_result.details));
        ELSE
            FOREACH v_related IN ARRAY array_remove(v_result.related_transaction_ids, p_transaction_id)
            LOOP
                INSERT INTO public.evidence (alert_id, source_transaction_id, evidence_type, description, evidence_data)
                VALUES (p_alert_id, v_related, v_type, v_signal.description,
                        jsonb_build_object('rule_id', v_signal.rule_id, 'rule_type', v_signal.signal_type,
                                           'details', v_result.details));
            END LOOP;
        END IF;
    END LOOP;
END
$$;


CREATE OR REPLACE PROCEDURE public.sp_assess_transaction(
    IN  p_transaction_id     BIGINT,
    OUT p_assessment_id      BIGINT,
    OUT p_assessment_version INTEGER,
    OUT p_risk_score         NUMERIC(5,2),
    OUT p_suspicion_level    VARCHAR(20),
    OUT p_alert_id           BIGINT,
    OUT p_alert_created      BOOLEAN)
LANGUAGE plpgsql
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_status        VARCHAR(20);
    v_rule          RECORD;
    v_result        RECORD;
    v_rule_ids      BIGINT[]  := ARRAY[]::BIGINT[];
    v_types         VARCHAR[] := ARRAY[]::VARCHAR[];
    v_contributions NUMERIC[] := ARRAY[]::NUMERIC[];
    v_descriptions  TEXT[]    := ARRAY[]::TEXT[];
    v_summaries     TEXT[]    := ARRAY[]::TEXT[];
    v_notes         TEXT[]    := ARRAY[]::TEXT[];
    v_total         NUMERIC   := 0;
    v_primary       VARCHAR(50) := 'NONE';
    v_best_score    NUMERIC   := -1;
    v_best_rank     INTEGER   := 99;
    v_rank          INTEGER;
    v_old           RECORD;
    v_existing      BIGINT;
BEGIN
    IF p_transaction_id IS NULL THEN
        RAISE EXCEPTION 'Transaction ID is required' USING ERRCODE = '22023';
    END IF;


    SELECT t.status INTO v_status
    FROM public."TRANSACTION" t
    WHERE t.transaction_id = p_transaction_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Transaction % not found', p_transaction_id USING ERRCODE = 'P0002';
    END IF;
    IF v_status <> 'COMPLETED' THEN
        RAISE EXCEPTION 'Only COMPLETED transactions are assessed (transaction % is %)',
            p_transaction_id, v_status USING ERRCODE = '55000';
    END IF;


    FOR v_rule IN
        SELECT r.rule_id, r.rule_type
        FROM public.risk_rule r
        WHERE r.is_enabled
        ORDER BY r.rule_id
    LOOP
        SELECT * INTO v_result FROM public.fn_evaluate_rule(p_transaction_id, v_rule.rule_id);

        IF v_result.note IS NOT NULL THEN
            v_notes := v_notes || v_result.note;
        END IF;

        IF v_result.fired THEN
            v_rule_ids      := v_rule_ids || v_rule.rule_id;
            v_types         := v_types || v_rule.rule_type;
            v_contributions := v_contributions || v_result.score_contribution;
            v_descriptions  := v_descriptions || v_result.description;
            v_summaries     := v_summaries || v_result.evidence_summary;
            v_total         := v_total + v_result.score_contribution;


            v_rank := CASE v_rule.rule_type
                          WHEN 'CIRCULAR_TRANSACTION'  THEN 1
                          WHEN 'RAPID_MOVEMENT'        THEN 2
                          WHEN 'AMOUNT_ANOMALY'        THEN 3
                          ELSE 4
                      END;
            IF v_result.score_contribution > v_best_score
               OR (v_result.score_contribution = v_best_score AND v_rank < v_best_rank) THEN
                v_best_score := v_result.score_contribution;
                v_best_rank  := v_rank;
                v_primary    := v_rule.rule_type;
            END IF;
        END IF;
    END LOOP;


    p_risk_score      := LEAST(100, v_total);
    p_suspicion_level := public.fn_classify_risk_level(p_risk_score);


    SELECT a.assessment_id, a.suspicion_level
    INTO v_old
    FROM public.risk_assessment a
    WHERE a.transaction_id = p_transaction_id
    FOR UPDATE;

    IF NOT FOUND THEN
        INSERT INTO public.risk_assessment
            (transaction_id, risk_score, suspicion_level, primary_pattern, assessment_notes)
        VALUES
            (p_transaction_id, p_risk_score, p_suspicion_level, v_primary,
             NULLIF(array_to_string(v_notes, E'\n'), ''))
        RETURNING assessment_id, assessment_version
        INTO p_assessment_id, p_assessment_version;
    ELSE
        SELECT al.alert_id INTO v_existing
        FROM public.aml_alert al
        WHERE al.assessment_id = v_old.assessment_id
        ORDER BY al.alert_id
        LIMIT 1;

        IF v_existing IS NOT NULL AND v_old.suspicion_level <> p_suspicion_level THEN
            v_notes := v_notes || format(
                'Reassessment changed level from %s to %s; existing alert %s left unchanged (policy: reassessment never modifies alerts)',
                v_old.suspicion_level, p_suspicion_level, v_existing);
        END IF;

        UPDATE public.risk_assessment a
        SET risk_score         = p_risk_score,
            suspicion_level    = p_suspicion_level,
            primary_pattern    = v_primary,
            assessed_at        = CURRENT_TIMESTAMP,
            assessment_version = a.assessment_version + 1,
            assessment_notes   = NULLIF(array_to_string(v_notes, E'\n'), '')
        WHERE a.assessment_id = v_old.assessment_id
        RETURNING a.assessment_id, a.assessment_version
        INTO p_assessment_id, p_assessment_version;


        DELETE FROM public.risk_signal s WHERE s.assessment_id = p_assessment_id;
    END IF;

    INSERT INTO public.risk_signal
        (assessment_id, rule_id, signal_type, description, score_contribution, evidence_summary)
    SELECT p_assessment_id, x.rule_id, x.signal_type, x.description, x.contribution, x.summary
    FROM unnest(v_rule_ids, v_types, v_descriptions, v_contributions, v_summaries)
         AS x(rule_id, signal_type, description, contribution, summary);


    CALL public.sp_generate_aml_alert(p_transaction_id, p_assessment_id, p_alert_id, p_alert_created);
END
$$;


CREATE OR REPLACE PROCEDURE public.sp_process_transaction(
    IN  p_sender_account_id   BIGINT,
    IN  p_receiver_account_id BIGINT,
    IN  p_merchant_id         BIGINT,
    IN  p_amount              NUMERIC,
    IN  p_currency_code       TEXT,
    IN  p_transaction_type    TEXT,
    IN  p_transaction_time    TIMESTAMPTZ,
    IN  p_status              TEXT,
    IN  p_reference_code      TEXT,
    OUT p_transaction_id      BIGINT,
    OUT p_replayed            BOOLEAN,
    OUT p_assessment_id       BIGINT,
    OUT p_risk_score          NUMERIC(5,2),
    OUT p_suspicion_level     VARCHAR(20),
    OUT p_alert_id            BIGINT,
    OUT p_alert_created       BOOLEAN)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_reference  TEXT := btrim(p_reference_code);
    v_currency   TEXT := COALESCE(p_currency_code, 'INR');
    v_status     TEXT := COALESCE(p_status, 'PENDING');
    v_existing   public."TRANSACTION"%ROWTYPE;
    v_version    INTEGER;
BEGIN
    p_replayed := FALSE;
    p_alert_created := FALSE;


    IF v_reference IS NULL OR v_reference = '' THEN
        RAISE EXCEPTION 'Reference code is required' USING ERRCODE = '22023';
    END IF;
    IF length(v_reference) > 100 THEN
        RAISE EXCEPTION 'Reference code must be at most 100 characters' USING ERRCODE = '22023';
    END IF;
    IF p_sender_account_id IS NULL OR p_receiver_account_id IS NULL THEN
        RAISE EXCEPTION 'Sender and receiver accounts are required' USING ERRCODE = '22023';
    END IF;
    IF p_sender_account_id = p_receiver_account_id THEN
        RAISE EXCEPTION 'Sender and receiver must be different accounts' USING ERRCODE = '22023';
    END IF;
    IF p_amount IS NULL OR p_amount <= 0 THEN
        RAISE EXCEPTION 'Amount must be greater than zero' USING ERRCODE = '22023';
    END IF;
    IF p_amount <> round(p_amount, 2) THEN
        RAISE EXCEPTION 'Amount must have at most 2 decimal places' USING ERRCODE = '22023';
    END IF;
    IF p_amount >= 100000000000000000 THEN
        RAISE EXCEPTION 'Amount is too large' USING ERRCODE = '22023';
    END IF;
    IF length(v_currency) <> 3 THEN
        RAISE EXCEPTION 'Currency code must be exactly 3 characters' USING ERRCODE = '22023';
    END IF;
    IF v_status NOT IN ('PENDING', 'COMPLETED', 'FAILED', 'REVERSED') THEN
        RAISE EXCEPTION 'Invalid transaction status: %', v_status USING ERRCODE = '22023';
    END IF;
    IF p_transaction_type IS NULL
       OR p_transaction_type NOT IN ('TRANSFER', 'PAYMENT', 'DEPOSIT', 'WITHDRAWAL', 'OTHER') THEN
        RAISE EXCEPTION 'Invalid transaction type: %', p_transaction_type USING ERRCODE = '22023';
    END IF;

    IF p_transaction_type NOT IN ('TRANSFER', 'PAYMENT') THEN
        RAISE EXCEPTION 'Transaction type % is not supported (only TRANSFER and PAYMENT)', p_transaction_type
            USING ERRCODE = '0A000';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.account a WHERE a.account_id = p_sender_account_id) THEN
        RAISE EXCEPTION 'Sender account % not found', p_sender_account_id USING ERRCODE = 'P0002';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.account a WHERE a.account_id = p_receiver_account_id) THEN
        RAISE EXCEPTION 'Receiver account % not found', p_receiver_account_id USING ERRCODE = 'P0002';
    END IF;
    IF p_merchant_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.merchant m WHERE m.merchant_id = p_merchant_id) THEN
        RAISE EXCEPTION 'Merchant % not found', p_merchant_id USING ERRCODE = 'P0002';
    END IF;


    INSERT INTO public."TRANSACTION"
        (sender_account_id, receiver_account_id, merchant_id, amount, currency_code,
         transaction_type, transaction_time, status, reference_code)
    VALUES
        (p_sender_account_id, p_receiver_account_id, p_merchant_id, p_amount, v_currency,
         p_transaction_type, COALESCE(p_transaction_time, CURRENT_TIMESTAMP), v_status, v_reference)
    ON CONFLICT ON CONSTRAINT uq_transaction_reference_code DO NOTHING
    RETURNING transaction_id INTO p_transaction_id;

    IF p_transaction_id IS NULL THEN
        SELECT * INTO v_existing
        FROM public."TRANSACTION" t
        WHERE t.reference_code = v_reference
        FOR UPDATE;

        IF v_existing.sender_account_id   <> p_sender_account_id
           OR v_existing.receiver_account_id <> p_receiver_account_id
           OR v_existing.merchant_id IS DISTINCT FROM p_merchant_id
           OR v_existing.amount              <> p_amount
           OR v_existing.currency_code       <> v_currency
           OR v_existing.transaction_type    <> p_transaction_type
           OR v_existing.status              <> v_status
           OR (p_transaction_time IS NOT NULL AND v_existing.transaction_time <> p_transaction_time) THEN
            RAISE EXCEPTION 'Reference code % is already used by a different transaction (%)',
                v_reference, v_existing.transaction_id USING ERRCODE = '23505';
        END IF;


        p_transaction_id := v_existing.transaction_id;
        p_replayed := TRUE;

        SELECT a.assessment_id, a.risk_score, a.suspicion_level
        INTO p_assessment_id, p_risk_score, p_suspicion_level
        FROM public.risk_assessment a
        WHERE a.transaction_id = p_transaction_id;

        SELECT al.alert_id INTO p_alert_id
        FROM public.aml_alert al
        WHERE al.transaction_id = p_transaction_id
        ORDER BY al.alert_id
        LIMIT 1;
        RETURN;
    END IF;


    IF v_status = 'COMPLETED' THEN
        CALL public.sp_assess_transaction(p_transaction_id, p_assessment_id, v_version,
                                          p_risk_score, p_suspicion_level, p_alert_id, p_alert_created);
    END IF;
END
$$;


CREATE OR REPLACE PROCEDURE public.sp_update_alert_status(
    IN  p_alert_id   BIGINT,
    IN  p_new_status TEXT,
    IN  p_analyst_id BIGINT,
    IN  p_remarks    TEXT,
    OUT p_outcome    TEXT,
    OUT p_history_id BIGINT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_old     VARCHAR(30);
    v_case_id BIGINT;
    v_allowed BOOLEAN;
BEGIN
    IF p_alert_id IS NULL THEN
        RAISE EXCEPTION 'Alert ID is required' USING ERRCODE = '22023';
    END IF;
    IF p_new_status IS NULL
       OR p_new_status NOT IN ('OPEN', 'UNDER_REVIEW', 'ESCALATED', 'RESOLVED', 'CLOSED') THEN
        RAISE EXCEPTION 'Invalid alert status: %', p_new_status USING ERRCODE = '22023';
    END IF;
    IF p_analyst_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.analyst an WHERE an.analyst_id = p_analyst_id) THEN
        RAISE EXCEPTION 'Analyst % not found', p_analyst_id USING ERRCODE = 'P0002';
    END IF;

    SELECT al.alert_status INTO v_old
    FROM public.aml_alert al
    WHERE al.alert_id = p_alert_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Alert % not found', p_alert_id USING ERRCODE = 'P0002';
    END IF;

    IF v_old = p_new_status THEN
        p_outcome := 'NO_CHANGE';
        RETURN;
    END IF;

    PERFORM set_config('vanguard.alert_changed_by', COALESCE(p_analyst_id::TEXT, ''), true);
    PERFORM set_config('vanguard.alert_change_reason', COALESCE(NULLIF(btrim(p_remarks), ''), ''), true);
    PERFORM set_config('vanguard.alert_history_id', '', true);

    v_allowed := CASE v_old
        WHEN 'OPEN'         THEN p_new_status IN ('UNDER_REVIEW', 'ESCALATED', 'CLOSED')
        WHEN 'UNDER_REVIEW' THEN p_new_status IN ('ESCALATED', 'RESOLVED', 'CLOSED')
        WHEN 'ESCALATED'    THEN p_new_status IN ('UNDER_REVIEW', 'RESOLVED', 'CLOSED')
        WHEN 'RESOLVED'     THEN p_new_status IN ('UNDER_REVIEW', 'CLOSED')
        ELSE FALSE
    END;

    IF NOT v_allowed THEN
        RAISE EXCEPTION 'Alert status cannot change from % to %', v_old, p_new_status
            USING ERRCODE = '55000';
    END IF;

    UPDATE public.aml_alert al
    SET alert_status = p_new_status,
        updated_at   = CURRENT_TIMESTAMP,
        resolved_at  = CASE
                           WHEN p_new_status IN ('RESOLVED', 'CLOSED') THEN COALESCE(al.resolved_at, CURRENT_TIMESTAMP)
                           ELSE NULL
                       END
    WHERE al.alert_id = p_alert_id;

    p_history_id := NULLIF(current_setting('vanguard.alert_history_id', true), '')::BIGINT;


    SELECT c.case_id INTO v_case_id FROM public.investigation_case c WHERE c.alert_id = p_alert_id;

    IF v_case_id IS NOT NULL AND p_analyst_id IS NOT NULL THEN
        INSERT INTO public.investigation_action
            (case_id, performed_by, action_type, remarks, previous_status, new_status)
        VALUES
            (v_case_id, p_analyst_id,
             CASE WHEN p_new_status = 'ESCALATED' THEN 'ALERT_ESCALATED' ELSE 'STATUS_CHANGED' END,
             COALESCE(NULLIF(btrim(p_remarks), ''), format('Alert status changed from %s to %s', v_old, p_new_status)),
             v_old, p_new_status);
    END IF;

    p_outcome := 'UPDATED';
END
$$;


CREATE OR REPLACE PROCEDURE public.sp_create_investigation_case(
    IN  p_alert_id   BIGINT,
    IN  p_analyst_id BIGINT,
    IN  p_priority   TEXT,
    IN  p_summary    TEXT,
    OUT p_case_id    BIGINT,
    OUT p_created    BOOLEAN)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_analyst_status VARCHAR(20);
BEGIN
    p_created := FALSE;

    IF p_alert_id IS NULL OR p_analyst_id IS NULL THEN
        RAISE EXCEPTION 'Alert ID and analyst ID are required' USING ERRCODE = '22023';
    END IF;
    IF p_priority IS NULL OR p_priority NOT IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL') THEN
        RAISE EXCEPTION 'Invalid priority: %', p_priority USING ERRCODE = '22023';
    END IF;

    SELECT an.status INTO v_analyst_status FROM public.analyst an WHERE an.analyst_id = p_analyst_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Analyst % not found', p_analyst_id USING ERRCODE = 'P0002';
    END IF;
    IF v_analyst_status <> 'ACTIVE' THEN
        RAISE EXCEPTION 'Analyst % is not active', p_analyst_id USING ERRCODE = '55000';
    END IF;


    PERFORM 1 FROM public.aml_alert al WHERE al.alert_id = p_alert_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Alert % not found', p_alert_id USING ERRCODE = 'P0002';
    END IF;

    SELECT c.case_id INTO p_case_id FROM public.investigation_case c WHERE c.alert_id = p_alert_id;
    IF p_case_id IS NOT NULL THEN
        RETURN;
    END IF;

    INSERT INTO public.investigation_case (alert_id, assigned_to, priority, case_summary)
    VALUES (p_alert_id, p_analyst_id, p_priority, NULLIF(btrim(p_summary), ''))
    RETURNING case_id INTO p_case_id;

    INSERT INTO public.investigation_action (case_id, performed_by, action_type, remarks, new_status)
    VALUES (p_case_id, p_analyst_id, 'CASE_OPENED',
            format('Case opened for alert %s with %s priority', p_alert_id, p_priority), 'OPEN');

    p_created := TRUE;
END
$$;


CREATE OR REPLACE PROCEDURE public.sp_assign_analyst(
    IN  p_case_id      BIGINT,
    IN  p_analyst_id   BIGINT,
    IN  p_performed_by BIGINT,
    IN  p_remarks      TEXT,
    OUT p_outcome      TEXT,
    OUT p_action_id    BIGINT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_case           RECORD;
    v_analyst_status VARCHAR(20);
BEGIN
    IF p_case_id IS NULL OR p_analyst_id IS NULL OR p_performed_by IS NULL THEN
        RAISE EXCEPTION 'Case ID, analyst ID and performing analyst ID are required' USING ERRCODE = '22023';
    END IF;

    SELECT an.status INTO v_analyst_status FROM public.analyst an WHERE an.analyst_id = p_analyst_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Analyst % not found', p_analyst_id USING ERRCODE = 'P0002';
    END IF;
    IF v_analyst_status <> 'ACTIVE' THEN
        RAISE EXCEPTION 'Analyst % is not active and cannot be assigned', p_analyst_id USING ERRCODE = '55000';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.analyst an WHERE an.analyst_id = p_performed_by) THEN
        RAISE EXCEPTION 'Analyst % not found', p_performed_by USING ERRCODE = 'P0002';
    END IF;

    SELECT c.case_status, c.assigned_to INTO v_case
    FROM public.investigation_case c
    WHERE c.case_id = p_case_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Case % not found', p_case_id USING ERRCODE = 'P0002';
    END IF;
    IF v_case.case_status = 'CLOSED' THEN
        RAISE EXCEPTION 'Case % is closed', p_case_id USING ERRCODE = '55000';
    END IF;
    IF v_case.assigned_to IS NOT DISTINCT FROM p_analyst_id THEN
        p_outcome := 'NO_CHANGE';
        RETURN;
    END IF;

    UPDATE public.investigation_case c
    SET assigned_to = p_analyst_id,
        updated_at  = CURRENT_TIMESTAMP
    WHERE c.case_id = p_case_id;


    INSERT INTO public.investigation_action (case_id, performed_by, action_type, remarks)
    VALUES (p_case_id, p_performed_by, 'OTHER',
            COALESCE(NULLIF(btrim(p_remarks), ''),
                     format('Case assigned to analyst %s (previously %s)', p_analyst_id,
                            COALESCE(v_case.assigned_to::TEXT, 'unassigned'))))
    RETURNING action_id INTO p_action_id;

    p_outcome := 'ASSIGNED';
END
$$;


CREATE OR REPLACE PROCEDURE public.sp_add_investigation_action(
    IN  p_case_id     BIGINT,
    IN  p_analyst_id  BIGINT,
    IN  p_action_type TEXT,
    IN  p_remarks     TEXT,
    OUT p_action_id   BIGINT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF p_case_id IS NULL OR p_analyst_id IS NULL THEN
        RAISE EXCEPTION 'Case ID and analyst ID are required' USING ERRCODE = '22023';
    END IF;
    IF p_action_type IS NULL
       OR p_action_type NOT IN ('TRANSACTION_REVIEWED', 'EVIDENCE_ADDED', 'NOTE_ADDED', 'OTHER') THEN
        RAISE EXCEPTION 'Action type % cannot be added directly (allowed: TRANSACTION_REVIEWED, EVIDENCE_ADDED, NOTE_ADDED, OTHER)',
            p_action_type USING ERRCODE = '22023';
    END IF;
    IF p_remarks IS NULL OR btrim(p_remarks) = '' THEN
        RAISE EXCEPTION 'Remarks are required' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.analyst an WHERE an.analyst_id = p_analyst_id) THEN
        RAISE EXCEPTION 'Analyst % not found', p_analyst_id USING ERRCODE = 'P0002';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.investigation_case c WHERE c.case_id = p_case_id) THEN
        RAISE EXCEPTION 'Case % not found', p_case_id USING ERRCODE = 'P0002';
    END IF;

    INSERT INTO public.investigation_action (case_id, performed_by, action_type, remarks)
    VALUES (p_case_id, p_analyst_id, p_action_type, btrim(p_remarks))
    RETURNING action_id INTO p_action_id;
END
$$;


CREATE OR REPLACE PROCEDURE public.sp_update_case_status(
    IN  p_case_id    BIGINT,
    IN  p_new_status TEXT,
    IN  p_analyst_id BIGINT,
    IN  p_remarks    TEXT,
    OUT p_action_id  BIGINT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_old     VARCHAR(30);
    v_allowed BOOLEAN;
BEGIN
    IF p_case_id IS NULL OR p_analyst_id IS NULL THEN
        RAISE EXCEPTION 'Case ID and analyst ID are required' USING ERRCODE = '22023';
    END IF;
    IF p_new_status IS NULL OR p_new_status NOT IN ('OPEN', 'IN_PROGRESS', 'CLOSED') THEN
        RAISE EXCEPTION 'Invalid case status: %', p_new_status USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.analyst an WHERE an.analyst_id = p_analyst_id) THEN
        RAISE EXCEPTION 'Analyst % not found', p_analyst_id USING ERRCODE = 'P0002';
    END IF;

    SELECT c.case_status INTO v_old
    FROM public.investigation_case c
    WHERE c.case_id = p_case_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Case % not found', p_case_id USING ERRCODE = 'P0002';
    END IF;

    v_allowed := CASE v_old
        WHEN 'OPEN'        THEN p_new_status IN ('IN_PROGRESS', 'CLOSED')
        WHEN 'IN_PROGRESS' THEN p_new_status IN ('OPEN', 'CLOSED')
        ELSE FALSE
    END;

    IF NOT v_allowed THEN
        RAISE EXCEPTION 'Case status cannot change from % to %', v_old, p_new_status
            USING ERRCODE = '55000';
    END IF;

    UPDATE public.investigation_case c
    SET case_status = p_new_status,
        closed_at   = CASE WHEN p_new_status = 'CLOSED' THEN CURRENT_TIMESTAMP ELSE NULL END,
        updated_at  = CURRENT_TIMESTAMP
    WHERE c.case_id = p_case_id;

    INSERT INTO public.investigation_action
        (case_id, performed_by, action_type, remarks, previous_status, new_status)
    VALUES
        (p_case_id, p_analyst_id,
         CASE WHEN p_new_status = 'CLOSED' THEN 'CASE_CLOSED' ELSE 'STATUS_CHANGED' END,
         COALESCE(NULLIF(btrim(p_remarks), ''), format('Case status changed from %s to %s', v_old, p_new_status)),
         v_old, p_new_status)
    RETURNING action_id INTO p_action_id;
END
$$;

COMMIT;
