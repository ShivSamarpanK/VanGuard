-- =====================================================================
-- VanGuard — database/permissions.sql : roles, ownership and grants
--
-- Run as an admin/superuser AFTER schema.sql, views.sql, functions.sql and
-- procedures.sql. Safe to re-run.
--
-- Security model (Sections 2 and 20.2):
--   vanguard_owner  NOLOGIN. Owns every table, view, sequence and routine.
--                   SECURITY DEFINER routines run with its rights.
--   vanguard_app    LOGIN runtime role for Flask. It gets CONNECT, schema
--                   USAGE and EXECUTE on the approved public routines ONLY.
--                   No table, view or sequence privileges at all.
--
-- The app role's password is NOT stored in this file. Set it separately,
-- e.g. in psql:  \password vanguard_app
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Roles (cluster-wide; created only if missing)
-- ---------------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'vanguard_owner') THEN
        CREATE ROLE vanguard_owner NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'vanguard_app') THEN
        CREATE ROLE vanguard_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
    END IF;
END
$$;

BEGIN;

-- ---------------------------------------------------------------------
-- 2. Database: only the app role (and admins) may connect
-- ---------------------------------------------------------------------
DO $$
BEGIN
    EXECUTE format('REVOKE ALL ON DATABASE %I FROM PUBLIC', current_database());
    EXECUTE format('GRANT CONNECT ON DATABASE %I TO vanguard_app', current_database());
END
$$;

-- ---------------------------------------------------------------------
-- 3. Schema: no CREATE for anyone but admins; USAGE only where needed
-- ---------------------------------------------------------------------
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO vanguard_owner;
GRANT USAGE ON SCHEMA public TO vanguard_app;

-- ---------------------------------------------------------------------
-- 4. Ownership: every VanGuard object belongs to vanguard_owner
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_obj RECORD;
BEGIN
    FOR v_obj IN
        SELECT c.oid::regclass AS name, c.relkind
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relkind IN ('r', 'v')
    LOOP
        IF v_obj.relkind = 'v' THEN
            EXECUTE format('ALTER VIEW %s OWNER TO vanguard_owner', v_obj.name);
        ELSE
            -- identity sequences follow their table automatically
            EXECUTE format('ALTER TABLE %s OWNER TO vanguard_owner', v_obj.name);
        END IF;
    END LOOP;

    FOR v_obj IN
        SELECT p.oid::regprocedure AS name, p.prokind
        FROM pg_proc p
        JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
    LOOP
        IF v_obj.prokind = 'p' THEN
            EXECUTE format('ALTER PROCEDURE %s OWNER TO vanguard_owner', v_obj.name);
        ELSE
            EXECUTE format('ALTER FUNCTION %s OWNER TO vanguard_owner', v_obj.name);
        END IF;
    END LOOP;
END
$$;

-- ---------------------------------------------------------------------
-- 5. Remove every default/implicit privilege
--    (PostgreSQL grants EXECUTE on new routines to PUBLIC by default.)
-- ---------------------------------------------------------------------
REVOKE ALL ON ALL TABLES    IN SCHEMA public FROM PUBLIC, vanguard_app;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, vanguard_app;
REVOKE ALL ON ALL ROUTINES  IN SCHEMA public FROM PUBLIC, vanguard_app;

-- Routines created later in this database must not be executable by
-- PUBLIC either. A per-schema (IN SCHEMA) revoke cannot remove the global
-- default, so the database-wide form is used for both creator roles.
ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON ROUTINES FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE vanguard_owner REVOKE EXECUTE ON ROUTINES FROM PUBLIC;

-- ---------------------------------------------------------------------
-- 6. The approved application interface (docs/database/DATABASE_ROUTINE_CONTRACT.md)
-- ---------------------------------------------------------------------
-- Read functions
GRANT EXECUTE ON FUNCTION public.fn_get_dashboard_summary()                                                   TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_recent_transactions(INTEGER)                                          TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_recent_alerts(INTEGER)                                                TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_risk_distribution()                                                   TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_transactions(TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, INTEGER, INTEGER)  TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_search_transactions(TEXT, INTEGER, INTEGER)                               TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_transaction_details(BIGINT)                                           TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_transaction_signals(BIGINT)                                           TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_alerts(TEXT, TEXT, INTEGER, INTEGER)                                  TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_search_alerts(TEXT, INTEGER, INTEGER)                                     TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_alert_details(BIGINT)                                                 TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_alert_evidence(BIGINT)                                                TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_alert_status_history(BIGINT)                                          TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_investigation_cases(TEXT, TEXT, BIGINT, INTEGER, INTEGER)             TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_case_details(BIGINT)                                                  TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_case_action_history(BIGINT)                                           TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_analysts(BOOLEAN)                                                     TO vanguard_app;

-- Write procedures (sp_assess_transaction and sp_generate_aml_alert stay internal)
GRANT EXECUTE ON PROCEDURE public.sp_process_transaction(BIGINT, BIGINT, BIGINT, NUMERIC, TEXT, TEXT, TIMESTAMPTZ, TEXT, TEXT) TO vanguard_app;
GRANT EXECUTE ON PROCEDURE public.sp_update_alert_status(BIGINT, TEXT, BIGINT, TEXT)         TO vanguard_app;
GRANT EXECUTE ON PROCEDURE public.sp_create_investigation_case(BIGINT, BIGINT, TEXT, TEXT)   TO vanguard_app;
GRANT EXECUTE ON PROCEDURE public.sp_assign_analyst(BIGINT, BIGINT, BIGINT, TEXT)            TO vanguard_app;
GRANT EXECUTE ON PROCEDURE public.sp_add_investigation_action(BIGINT, BIGINT, TEXT, TEXT)    TO vanguard_app;
GRANT EXECUTE ON PROCEDURE public.sp_update_case_status(BIGINT, TEXT, BIGINT, TEXT)          TO vanguard_app;

-- Master data (approved 21 Oct 2026, audit P3-T0; defined in master_data.sql)
GRANT EXECUTE ON PROCEDURE public.sp_create_customer(TEXT, TEXT, TEXT)                       TO vanguard_app;
GRANT EXECUTE ON PROCEDURE public.sp_create_account(BIGINT, TEXT, TEXT, TEXT, NUMERIC)       TO vanguard_app;
GRANT EXECUTE ON PROCEDURE public.sp_create_analyst(TEXT, TEXT, TEXT, TEXT)                  TO vanguard_app;
GRANT EXECUTE ON PROCEDURE public.sp_create_merchant(TEXT, TEXT)                             TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_customers(INTEGER, INTEGER)                          TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_accounts(BIGINT, INTEGER, INTEGER)                   TO vanguard_app;
GRANT EXECUTE ON FUNCTION public.fn_get_merchants(INTEGER, INTEGER)                          TO vanguard_app;

COMMIT;
