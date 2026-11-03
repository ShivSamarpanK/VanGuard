-- ============================================================================
-- VanGuard demo data
-- Source: VanGuard_Data.docx
--
-- Loads the sample CUSTOMER, ACCOUNT, MERCHANT, ANALYST and TRANSACTION rows.
-- Row counts after this script:
--   CUSTOMER    10
--   ACCOUNT     10
--   MERCHANT     7
--   ANALYST      4
--   TRANSACTION 15
--
-- The script REPLACES the existing business/demo data. It leaves RISK_RULE
-- (the detection configuration) untouched. The data is written to the
-- database with ordinary INSERT statements, so deleting this file later does
-- not remove any rows from the database.
--
-- Run with:
--   psql -U postgres -h localhost -d VanGuard -v ON_ERROR_STOP=1 ^
--        -f database/seed/01_sample_data.sql
-- ============================================================================

BEGIN;

SET search_path = public;

-- Remove the previous demo data (and anything derived from it) so the entity
-- tables stay within the 15-row limit. RESTART IDENTITY makes a rerun start
-- from a clean sequence state; the sample IDs are then inserted explicitly.
TRUNCATE TABLE
    public.alert_status_history,
    public.investigation_action,
    public.investigation_case,
    public.evidence,
    public.aml_alert,
    public.risk_signal,
    public.risk_assessment,
    public."TRANSACTION",
    public.account,
    public.customer,
    public.merchant,
    public.analyst
RESTART IDENTITY CASCADE;


-- ----------------------------------------------------------------------------
-- CUSTOMER (10 rows)
-- ----------------------------------------------------------------------------
INSERT INTO public.customer (customer_id, full_name, email, phone)
OVERRIDING SYSTEM VALUE
VALUES
    (101, 'Rahul Sharma',   'rahul.sharma@gmail.com',   '9876543210'),
    (102, 'Arjun Kumar',    'arjun.kumar@gmail.com',    '9876543211'),
    (103, 'Priya Nair',     'priya.nair@gmail.com',     '9876543212'),
    (104, 'Sneha Das',      'sneha.das@gmail.com',      '9876543213'),
    (105, 'Vikram Reddy',   'vikram.reddy@gmail.com',   '9876543214'),
    (106, 'Ananya Iyer',    'ananya.iyer@gmail.com',    '9876543215'),
    (107, 'Karthik Menon',  'karthik.menon@gmail.com',  '9876543216'),
    (108, 'Meera Krishnan', 'meera.krishnan@gmail.com', '9876543217'),
    (109, 'Aditya Verma',   'aditya.verma@gmail.com',   '9876543218'),
    (110, 'Divya Rao',      'divya.rao@gmail.com',      '9876543219');


-- ----------------------------------------------------------------------------
-- ACCOUNT (10 rows)
-- ----------------------------------------------------------------------------
INSERT INTO public.account
    (account_id, customer_id, account_number, account_type, balance, currency_code)
OVERRIDING SYSTEM VALUE
VALUES
    (201, 101, 'VG1001', 'SAVINGS',  100000.00, 'INR'),
    (202, 102, 'VG1002', 'SAVINGS',   80000.00, 'INR'),
    (203, 103, 'VG1003', 'CURRENT',  150000.00, 'INR'),
    (204, 104, 'VG1004', 'SAVINGS',   90000.00, 'INR'),
    (205, 105, 'VG1005', 'BUSINESS', 250000.00, 'INR'),
    (206, 106, 'VG1006', 'SAVINGS',  120000.00, 'INR'),
    (207, 107, 'VG1007', 'CURRENT',  175000.00, 'INR'),
    (208, 108, 'VG1008', 'SAVINGS',   65000.00, 'INR'),
    (209, 109, 'VG1009', 'BUSINESS', 300000.00, 'INR'),
    (210, 110, 'VG1010', 'SAVINGS',  110000.00, 'INR');


-- ----------------------------------------------------------------------------
-- MERCHANT (7 rows)
-- ----------------------------------------------------------------------------
INSERT INTO public.merchant (merchant_id, merchant_name, merchant_category)
OVERRIDING SYSTEM VALUE
VALUES
    (301, 'Amazon India',     'E-COMMERCE'),
    (302, 'Reliance Digital', 'ELECTRONICS'),
    (303, 'Apollo Pharmacy',  'HEALTHCARE'),
    (304, 'BigBasket',        'GROCERY'),
    (305, 'MakeMyTrip',       'TRAVEL'),
    (306, 'Swiggy',           'FOOD'),
    (307, 'Flipkart',         'E-COMMERCE');


-- ----------------------------------------------------------------------------
-- ANALYST (4 rows)
-- ----------------------------------------------------------------------------
INSERT INTO public.analyst (analyst_id, full_name, email, role)
OVERRIDING SYSTEM VALUE
VALUES
    (401, 'Anil Mehta',  'anil.mehta@vanguard-demo.com',  'AML_ANALYST'),
    (402, 'Kavya Nair',  'kavya.nair@vanguard-demo.com',  'SENIOR_ANALYST'),
    (403, 'Rohit Kapoor', 'rohit.kapoor@vanguard-demo.com', 'AML_ANALYST'),
    (404, 'Neha Menon',  'neha.menon@vanguard-demo.com',  'SENIOR_ANALYST');


-- ----------------------------------------------------------------------------
-- TRANSACTION (15 rows)
--
-- The source file does not specify transaction_time or reference_code, so
-- timestamps are staggered by 10 minutes (oldest first) to keep the demo
-- realistic, and each row gets a readable reference code.
-- ----------------------------------------------------------------------------
INSERT INTO public."TRANSACTION"
    (transaction_id, sender_account_id, receiver_account_id, merchant_id,
     amount, currency_code, transaction_type, transaction_time, status,
     reference_code)
OVERRIDING SYSTEM VALUE
VALUES
    (501, 201, 202, NULL,  1500.00, 'INR', 'TRANSFER', CURRENT_TIMESTAMP - INTERVAL '140 minutes', 'COMPLETED', 'VG-TXN-501'),
    (502, 202, 203, NULL,  5000.00, 'INR', 'TRANSFER', CURRENT_TIMESTAMP - INTERVAL '130 minutes', 'COMPLETED', 'VG-TXN-502'),
    (503, 203, 201, NULL,  4500.00, 'INR', 'TRANSFER', CURRENT_TIMESTAMP - INTERVAL '120 minutes', 'COMPLETED', 'VG-TXN-503'),
    (504, 201, 202, NULL,  4000.00, 'INR', 'TRANSFER', CURRENT_TIMESTAMP - INTERVAL '110 minutes', 'COMPLETED', 'VG-TXN-504'),
    (505, 204, 201, NULL,  1000.00, 'INR', 'TRANSFER', CURRENT_TIMESTAMP - INTERVAL '100 minutes', 'COMPLETED', 'VG-TXN-505'),
    (506, 204, 202, NULL,  1200.00, 'INR', 'TRANSFER', CURRENT_TIMESTAMP - INTERVAL '90 minutes',  'COMPLETED', 'VG-TXN-506'),
    (507, 204, 203, NULL,  1500.00, 'INR', 'TRANSFER', CURRENT_TIMESTAMP - INTERVAL '80 minutes',  'COMPLETED', 'VG-TXN-507'),
    (508, 204, 205, NULL,  1800.00, 'INR', 'TRANSFER', CURRENT_TIMESTAMP - INTERVAL '70 minutes',  'COMPLETED', 'VG-TXN-508'),
    (509, 204, 206, NULL,  2000.00, 'INR', 'TRANSFER', CURRENT_TIMESTAMP - INTERVAL '60 minutes',  'COMPLETED', 'VG-TXN-509'),
    (510, 205, 201, NULL, 25000.00, 'INR', 'TRANSFER', CURRENT_TIMESTAMP - INTERVAL '50 minutes',  'COMPLETED', 'VG-TXN-510'),
    (511, 206, 207, NULL,   750.00, 'INR', 'TRANSFER', CURRENT_TIMESTAMP - INTERVAL '40 minutes',  'COMPLETED', 'VG-TXN-511'),
    (512, 207, 208, NULL,  2200.00, 'INR', 'TRANSFER', CURRENT_TIMESTAMP - INTERVAL '30 minutes',  'COMPLETED', 'VG-TXN-512'),
    (513, 208, 209, NULL,  3500.00, 'INR', 'TRANSFER', CURRENT_TIMESTAMP - INTERVAL '20 minutes',  'PENDING',   'VG-TXN-513'),
    (514, 209, 210, NULL,   500.00, 'INR', 'PAYMENT',  CURRENT_TIMESTAMP - INTERVAL '10 minutes',  'COMPLETED', 'VG-TXN-514'),
    (515, 210, 201, NULL,   950.00, 'INR', 'TRANSFER', CURRENT_TIMESTAMP,                             'FAILED',    'VG-TXN-515');


-- ----------------------------------------------------------------------------
-- Keep future identity values above the explicitly inserted sample IDs.
-- ----------------------------------------------------------------------------
ALTER TABLE public.customer    ALTER COLUMN customer_id    RESTART WITH 111;
ALTER TABLE public.account     ALTER COLUMN account_id     RESTART WITH 211;
ALTER TABLE public.merchant    ALTER COLUMN merchant_id    RESTART WITH 308;
ALTER TABLE public.analyst     ALTER COLUMN analyst_id     RESTART WITH 405;
ALTER TABLE public."TRANSACTION" ALTER COLUMN transaction_id RESTART WITH 516;

COMMIT;
