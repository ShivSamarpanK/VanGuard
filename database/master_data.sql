-- =====================================================================
-- VanGuard — database/master_data.sql : master-data routines
--
-- Approved by the project owner on 21 Oct 2026 (audit entry P3-T0):
-- create customers, accounts, analysts and merchants, and list customers,
-- accounts and merchants for future form pick-lists.
--
-- Install order: after procedures.sql, BEFORE permissions.sql (which sets
-- ownership and grants). Same conventions as functions.sql/procedures.sql:
-- SECURITY DEFINER, fixed search_path, schema-qualified names, documented
-- SQLSTATEs (22023 invalid input, P0002 not found, 23505 duplicate).
--
-- These routines never change an existing balance: sp_create_account sets
-- the opening balance once, when the account row is created.
-- =====================================================================

BEGIN;

SET search_path = public;

-- ---------------------------------------------------------------------
-- WRITE: sp_create_customer
-- ---------------------------------------------------------------------
CREATE PROCEDURE public.sp_create_customer(
    IN  p_full_name   TEXT,
    IN  p_email       TEXT,
    IN  p_phone       TEXT,
    OUT p_customer_id BIGINT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_name  TEXT := btrim(p_full_name);
    v_email TEXT := NULLIF(btrim(p_email), '');
    v_phone TEXT := NULLIF(btrim(p_phone), '');
BEGIN
    IF v_name IS NULL OR v_name = '' THEN
        RAISE EXCEPTION 'Customer name is required' USING ERRCODE = '22023';
    END IF;
    IF length(v_name) > 150 THEN
        RAISE EXCEPTION 'Customer name must be at most 150 characters' USING ERRCODE = '22023';
    END IF;
    IF v_email IS NOT NULL AND (length(v_email) > 254 OR v_email NOT LIKE '_%@_%') THEN
        RAISE EXCEPTION 'Email must look like name@domain and be at most 254 characters' USING ERRCODE = '22023';
    END IF;
    IF v_phone IS NOT NULL AND length(v_phone) > 20 THEN
        RAISE EXCEPTION 'Phone must be at most 20 characters' USING ERRCODE = '22023';
    END IF;
    IF v_email IS NOT NULL AND EXISTS (SELECT 1 FROM public.customer c WHERE c.email = v_email) THEN
        RAISE EXCEPTION 'A customer with email % already exists', v_email USING ERRCODE = '23505';
    END IF;

    INSERT INTO public.customer (full_name, email, phone)
    VALUES (v_name, v_email, v_phone)
    RETURNING customer_id INTO p_customer_id;
END
$$;

-- ---------------------------------------------------------------------
-- WRITE: sp_create_account
-- p_opening_balance: NULL means 0; set once here and never changed later.
-- ---------------------------------------------------------------------
CREATE PROCEDURE public.sp_create_account(
    IN  p_customer_id     BIGINT,
    IN  p_account_number  TEXT,
    IN  p_account_type    TEXT,
    IN  p_currency_code   TEXT,
    IN  p_opening_balance NUMERIC,
    OUT p_account_id      BIGINT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_number   TEXT    := btrim(p_account_number);
    v_currency TEXT    := COALESCE(NULLIF(btrim(p_currency_code), ''), 'INR');
    v_balance  NUMERIC := COALESCE(p_opening_balance, 0);
BEGIN
    IF p_customer_id IS NULL THEN
        RAISE EXCEPTION 'Customer ID is required' USING ERRCODE = '22023';
    END IF;
    IF v_number IS NULL OR v_number = '' THEN
        RAISE EXCEPTION 'Account number is required' USING ERRCODE = '22023';
    END IF;
    IF length(v_number) > 34 THEN
        RAISE EXCEPTION 'Account number must be at most 34 characters' USING ERRCODE = '22023';
    END IF;
    IF p_account_type IS NULL OR p_account_type NOT IN ('SAVINGS', 'CURRENT', 'BUSINESS', 'OTHER') THEN
        RAISE EXCEPTION 'Invalid account type: %', p_account_type USING ERRCODE = '22023';
    END IF;
    IF length(v_currency) <> 3 THEN
        RAISE EXCEPTION 'Currency code must be exactly 3 characters' USING ERRCODE = '22023';
    END IF;
    IF v_balance < 0 OR v_balance <> round(v_balance, 2) OR v_balance >= 100000000000000000 THEN
        RAISE EXCEPTION 'Opening balance must be zero or positive, with at most 2 decimal places' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.customer c WHERE c.customer_id = p_customer_id) THEN
        RAISE EXCEPTION 'Customer % not found', p_customer_id USING ERRCODE = 'P0002';
    END IF;
    IF EXISTS (SELECT 1 FROM public.account a WHERE a.account_number = v_number) THEN
        RAISE EXCEPTION 'Account number % already exists', v_number USING ERRCODE = '23505';
    END IF;

    INSERT INTO public.account (customer_id, account_number, account_type, balance, currency_code)
    VALUES (p_customer_id, v_number, p_account_type, v_balance, v_currency)
    RETURNING account_id INTO p_account_id;
END
$$;

-- ---------------------------------------------------------------------
-- WRITE: sp_create_analyst  (application record only; no passwords)
-- ---------------------------------------------------------------------
CREATE PROCEDURE public.sp_create_analyst(
    IN  p_full_name  TEXT,
    IN  p_email      TEXT,
    IN  p_role       TEXT,
    IN  p_department TEXT,
    OUT p_analyst_id BIGINT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_name       TEXT := btrim(p_full_name);
    v_email      TEXT := btrim(p_email);
    v_role       TEXT := COALESCE(NULLIF(btrim(p_role), ''), 'AML_ANALYST');
    v_department TEXT := NULLIF(btrim(p_department), '');
BEGIN
    IF v_name IS NULL OR v_name = '' THEN
        RAISE EXCEPTION 'Analyst name is required' USING ERRCODE = '22023';
    END IF;
    IF length(v_name) > 150 THEN
        RAISE EXCEPTION 'Analyst name must be at most 150 characters' USING ERRCODE = '22023';
    END IF;
    IF v_email IS NULL OR v_email = '' OR length(v_email) > 254 OR v_email NOT LIKE '_%@_%' THEN
        RAISE EXCEPTION 'A valid analyst email (name@domain, at most 254 characters) is required' USING ERRCODE = '22023';
    END IF;
    IF v_role NOT IN ('AML_ANALYST', 'SENIOR_ANALYST', 'SUPERVISOR') THEN
        RAISE EXCEPTION 'Invalid analyst role: %', v_role USING ERRCODE = '22023';
    END IF;
    IF v_department IS NOT NULL AND length(v_department) > 100 THEN
        RAISE EXCEPTION 'Department must be at most 100 characters' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM public.analyst an WHERE an.email = v_email) THEN
        RAISE EXCEPTION 'An analyst with email % already exists', v_email USING ERRCODE = '23505';
    END IF;

    INSERT INTO public.analyst (full_name, email, role, department)
    VALUES (v_name, v_email, v_role, v_department)
    RETURNING analyst_id INTO p_analyst_id;
END
$$;

-- ---------------------------------------------------------------------
-- WRITE: sp_create_merchant
-- ---------------------------------------------------------------------
CREATE PROCEDURE public.sp_create_merchant(
    IN  p_merchant_name     TEXT,
    IN  p_merchant_category TEXT,
    OUT p_merchant_id       BIGINT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_name     TEXT := btrim(p_merchant_name);
    v_category TEXT := NULLIF(btrim(p_merchant_category), '');
BEGIN
    IF v_name IS NULL OR v_name = '' THEN
        RAISE EXCEPTION 'Merchant name is required' USING ERRCODE = '22023';
    END IF;
    IF length(v_name) > 150 THEN
        RAISE EXCEPTION 'Merchant name must be at most 150 characters' USING ERRCODE = '22023';
    END IF;
    IF v_category IS NOT NULL AND length(v_category) > 80 THEN
        RAISE EXCEPTION 'Merchant category must be at most 80 characters' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.merchant (merchant_name, merchant_category)
    VALUES (v_name, v_category)
    RETURNING merchant_id INTO p_merchant_id;
END
$$;

-- ---------------------------------------------------------------------
-- READ: fn_get_customers
-- ---------------------------------------------------------------------
CREATE FUNCTION public.fn_get_customers(p_limit INTEGER, p_offset INTEGER)
RETURNS TABLE (
    customer_id BIGINT, full_name VARCHAR, email VARCHAR, phone VARCHAR, status VARCHAR,
    created_at TIMESTAMPTZ, account_count BIGINT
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
    RETURN QUERY
    SELECT c.customer_id, c.full_name, c.email, c.phone, c.status, c.created_at,
           (SELECT COUNT(*) FROM public.account a WHERE a.customer_id = c.customer_id)
    FROM public.customer c
    ORDER BY c.full_name, c.customer_id
    LIMIT v_limit OFFSET v_offset;
END
$$;

-- ---------------------------------------------------------------------
-- READ: fn_get_accounts  (p_customer_id NULL = all customers)
-- ---------------------------------------------------------------------
CREATE FUNCTION public.fn_get_accounts(p_customer_id BIGINT, p_limit INTEGER, p_offset INTEGER)
RETURNS TABLE (
    account_id BIGINT, account_number VARCHAR, account_type VARCHAR, currency_code CHAR(3),
    balance NUMERIC, status VARCHAR, created_at TIMESTAMPTZ, customer_id BIGINT, customer_name VARCHAR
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
    RETURN QUERY
    SELECT a.account_id, a.account_number, a.account_type, a.currency_code,
           a.balance, a.status, a.created_at, c.customer_id, c.full_name
    FROM public.account a
    JOIN public.customer c ON c.customer_id = a.customer_id
    WHERE p_customer_id IS NULL OR a.customer_id = p_customer_id
    ORDER BY a.account_number, a.account_id
    LIMIT v_limit OFFSET v_offset;
END
$$;

-- ---------------------------------------------------------------------
-- READ: fn_get_merchants
-- ---------------------------------------------------------------------
CREATE FUNCTION public.fn_get_merchants(p_limit INTEGER, p_offset INTEGER)
RETURNS TABLE (
    merchant_id BIGINT, merchant_name VARCHAR, merchant_category VARCHAR, status VARCHAR, created_at TIMESTAMPTZ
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
    RETURN QUERY
    SELECT m.merchant_id, m.merchant_name, m.merchant_category, m.status, m.created_at
    FROM public.merchant m
    ORDER BY m.merchant_name, m.merchant_id
    LIMIT v_limit OFFSET v_offset;
END
$$;

COMMIT;
