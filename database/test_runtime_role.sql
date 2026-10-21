-- =====================================================================
-- VanGuard — database/test_runtime_role.sql
--
-- Permission and empty-state checks that are SAFE on the application
-- database: run while LOGGED IN AS vanguard_app (not via SET ROLE).
-- Nothing is written: every procedure call below uses inputs that fail
-- validation before any INSERT/UPDATE, and every result is printed as a
-- NOTICE (the runtime role cannot create temp tables).
--
-- Run: psql -h localhost -U vanguard_app -d VanGuard -v ON_ERROR_STOP=1 -f database/test_runtime_role.sql
-- =====================================================================

\set ON_ERROR_STOP 1

DO $$
DECLARE
    v_pass   INTEGER := 0;
    v_fail   INTEGER := 0;
    v_test   RECORD;
    v_state  TEXT;
    v_ok     BOOLEAN;
BEGIN
    IF session_user <> 'vanguard_app' OR current_user <> 'vanguard_app' THEN
        RAISE EXCEPTION 'Run this script logged in as vanguard_app (session_user = %)', session_user;
    END IF;

    -- name, SQL, expected SQLSTATE ('' = must succeed)
    FOR v_test IN
        SELECT * FROM (VALUES
            -- approved read functions work on empty data
            ('fn_get_dashboard_summary', 'SELECT * FROM public.fn_get_dashboard_summary()', ''),
            ('fn_get_risk_distribution', 'SELECT * FROM public.fn_get_risk_distribution()', ''),
            ('fn_get_recent_transactions', 'SELECT * FROM public.fn_get_recent_transactions(10)', ''),
            ('fn_get_recent_alerts', 'SELECT * FROM public.fn_get_recent_alerts(10)', ''),
            ('fn_get_transactions', 'SELECT * FROM public.fn_get_transactions(NULL, NULL, NULL, NULL, NULL, NULL)', ''),
            ('fn_search_transactions', $q$SELECT * FROM public.fn_search_transactions('ACC', NULL, NULL)$q$, ''),
            ('fn_get_transaction_details', 'SELECT * FROM public.fn_get_transaction_details(1)', ''),
            ('fn_get_transaction_signals', 'SELECT * FROM public.fn_get_transaction_signals(1)', ''),
            ('fn_get_alerts', 'SELECT * FROM public.fn_get_alerts(NULL, NULL, NULL, NULL)', ''),
            ('fn_search_alerts', $q$SELECT * FROM public.fn_search_alerts('1', NULL, NULL)$q$, ''),
            ('fn_get_alert_details', 'SELECT * FROM public.fn_get_alert_details(1)', ''),
            ('fn_get_alert_evidence', 'SELECT * FROM public.fn_get_alert_evidence(1)', ''),
            ('fn_get_alert_status_history', 'SELECT * FROM public.fn_get_alert_status_history(1)', ''),
            ('fn_get_investigation_cases', 'SELECT * FROM public.fn_get_investigation_cases(NULL, NULL, NULL, NULL, NULL)', ''),
            ('fn_get_case_details', 'SELECT * FROM public.fn_get_case_details(1)', ''),
            ('fn_get_case_action_history', 'SELECT * FROM public.fn_get_case_action_history(1)', ''),
            ('fn_get_analysts', 'SELECT * FROM public.fn_get_analysts()', ''),
            ('fn_get_customers', 'SELECT * FROM public.fn_get_customers(NULL, NULL)', ''),
            ('fn_get_accounts', 'SELECT * FROM public.fn_get_accounts(NULL, NULL, NULL)', ''),
            ('fn_get_merchants', 'SELECT * FROM public.fn_get_merchants(NULL, NULL)', ''),
            ('sp_create_customer executable (blank name -> 22023)',
             $q$CALL public.sp_create_customer('  ', NULL, NULL, NULL)$q$, '22023'),
            ('sp_create_account executable (missing customer -> 22023)',
             $q$CALL public.sp_create_account(NULL, 'X', 'SAVINGS', NULL, NULL, NULL)$q$, '22023'),
            ('sp_create_analyst executable (bad email -> 22023)',
             $q$CALL public.sp_create_analyst('x', 'not-an-email', NULL, NULL, NULL)$q$, '22023'),
            ('sp_create_merchant executable (blank name -> 22023)',
             $q$CALL public.sp_create_merchant('', NULL, NULL)$q$, '22023'),
            -- approved procedures are executable (validation errors, no writes)
            ('sp_process_transaction executable (missing reference -> 22023)',
             $q$CALL public.sp_process_transaction(1, 2, NULL, 10, NULL, 'TRANSFER', NULL, 'COMPLETED', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '22023'),
            ('sp_process_transaction blocks DEPOSIT (0A000)',
             $q$CALL public.sp_process_transaction(1, 2, NULL, 10, NULL, 'DEPOSIT', NULL, 'COMPLETED', 'R', NULL, NULL, NULL, NULL, NULL, NULL, NULL)$q$, '0A000'),
            ('sp_update_alert_status executable (missing alert -> P0002)',
             $q$CALL public.sp_update_alert_status(-1, 'CLOSED', NULL, NULL, NULL, NULL)$q$, 'P0002'),
            ('sp_create_investigation_case executable (missing analyst -> P0002)',
             $q$CALL public.sp_create_investigation_case(-1, -1, 'HIGH', NULL, NULL, NULL)$q$, 'P0002'),
            ('sp_assign_analyst executable (missing analyst -> P0002)',
             $q$CALL public.sp_assign_analyst(-1, -1, -1, NULL, NULL, NULL)$q$, 'P0002'),
            ('sp_add_investigation_action executable (missing analyst -> P0002)',
             $q$CALL public.sp_add_investigation_action(-1, -1, 'NOTE_ADDED', 'x', NULL)$q$, 'P0002'),
            ('sp_update_case_status executable (missing analyst -> P0002)',
             $q$CALL public.sp_update_case_status(-1, 'CLOSED', -1, NULL, NULL)$q$, 'P0002'),
            -- direct business SQL is denied
            ('deny SELECT customer', 'SELECT * FROM public.customer', '42501'),
            ('deny SELECT "TRANSACTION"', 'SELECT * FROM public."TRANSACTION"', '42501'),
            ('deny SELECT alert_status_history', 'SELECT * FROM public.alert_status_history', '42501'),
            ('deny SELECT view vw_transaction_risk_summary', 'SELECT * FROM public.vw_transaction_risk_summary', '42501'),
            ('deny INSERT analyst', $q$INSERT INTO public.analyst (full_name, email) VALUES ('x', 'x@x')$q$, '42501'),
            ('deny UPDATE account', 'UPDATE public.account SET balance = 0', '42501'),
            ('deny DELETE risk_rule', 'DELETE FROM public.risk_rule', '42501'),
            ('deny internal sp_assess_transaction', 'CALL public.sp_assess_transaction(1, NULL, NULL, NULL, NULL, NULL, NULL)', '42501'),
            ('deny internal fn_evaluate_rule', 'SELECT * FROM public.fn_evaluate_rule(1, 1)', '42501'),
            ('deny CREATE TABLE', 'CREATE TABLE public.x (i INT)', '42501'),
            ('deny CREATE TEMP TABLE', 'CREATE TEMP TABLE x (i INT)', '42501')
        ) AS t(name, sql, expected)
    LOOP
        BEGIN
            EXECUTE v_test.sql;
            v_state := '';
        EXCEPTION WHEN OTHERS THEN
            v_state := SQLSTATE;
        END;
        v_ok := v_state = v_test.expected;
        IF v_ok THEN v_pass := v_pass + 1; ELSE v_fail := v_fail + 1; END IF;
        RAISE NOTICE '% | % | expected % got %', CASE WHEN v_ok THEN 'PASS' ELSE 'FAIL' END,
            v_test.name, COALESCE(NULLIF(v_test.expected, ''), 'success'), COALESCE(NULLIF(v_state, ''), 'success');
    END LOOP;

    -- genuine empty state (application DB holds no business records)
    v_ok := (SELECT total_transactions = 0 AND assessed_transactions = 0 AND suspicious_transactions = 0
                    AND open_alerts = 0 AND high_critical_alerts = 0 AND open_cases = 0
             FROM public.fn_get_dashboard_summary());
    IF v_ok THEN v_pass := v_pass + 1; ELSE v_fail := v_fail + 1; END IF;
    RAISE NOTICE '% | dashboard is all zeros', CASE WHEN v_ok THEN 'PASS' ELSE 'FAIL' END;

    v_ok := (SELECT COUNT(*) = 5 AND SUM(assessment_count) = 0 FROM public.fn_get_risk_distribution());
    IF v_ok THEN v_pass := v_pass + 1; ELSE v_fail := v_fail + 1; END IF;
    RAISE NOTICE '% | risk distribution = 5 levels, all zero', CASE WHEN v_ok THEN 'PASS' ELSE 'FAIL' END;

    v_ok := NOT EXISTS (SELECT 1 FROM public.fn_get_transactions(NULL, NULL, NULL, NULL, NULL, NULL))
        AND NOT EXISTS (SELECT 1 FROM public.fn_get_alerts(NULL, NULL, NULL, NULL))
        AND NOT EXISTS (SELECT 1 FROM public.fn_get_investigation_cases(NULL, NULL, NULL, NULL, NULL))
        AND NOT EXISTS (SELECT 1 FROM public.fn_get_analysts(FALSE))
        AND NOT EXISTS (SELECT 1 FROM public.fn_get_customers(NULL, NULL))
        AND NOT EXISTS (SELECT 1 FROM public.fn_get_accounts(NULL, NULL, NULL))
        AND NOT EXISTS (SELECT 1 FROM public.fn_get_merchants(NULL, NULL));
    IF v_ok THEN v_pass := v_pass + 1; ELSE v_fail := v_fail + 1; END IF;
    RAISE NOTICE '% | lists return zero rows', CASE WHEN v_ok THEN 'PASS' ELSE 'FAIL' END;

    RAISE NOTICE 'TOTAL % | PASS % | FAIL %', v_pass + v_fail, v_pass, v_fail;
END
$$;
