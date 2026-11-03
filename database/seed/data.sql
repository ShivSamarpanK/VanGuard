BEGIN;

SET search_path = public;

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

INSERT INTO public.analyst (analyst_id, full_name, email, role)
OVERRIDING SYSTEM VALUE
VALUES
    (401, 'Anil Mehta',  'anil.mehta@vanguard-demo.com',  'AML_ANALYST'),
    (402, 'Kavya Nair',  'kavya.nair@vanguard-demo.com',  'SENIOR_ANALYST'),
    (403, 'Rohit Kapoor', 'rohit.kapoor@vanguard-demo.com', 'AML_ANALYST'),
    (404, 'Neha Menon',  'neha.menon@vanguard-demo.com', 'SENIOR_ANALYST');

ALTER TABLE public."TRANSACTION" ALTER COLUMN transaction_id RESTART WITH 501;

CALL public.sp_process_transaction(201, 202, NULL,  1500.00, 'INR', 'TRANSFER',
    CURRENT_TIMESTAMP - INTERVAL '140 minutes', 'COMPLETED', 'VG-TXN-501',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(202, 203, NULL,  5000.00, 'INR', 'TRANSFER',
    CURRENT_TIMESTAMP - INTERVAL '130 minutes', 'COMPLETED', 'VG-TXN-502',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(203, 201, NULL,  4500.00, 'INR', 'TRANSFER',
    CURRENT_TIMESTAMP - INTERVAL '120 minutes', 'COMPLETED', 'VG-TXN-503',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(201, 202, NULL,  4000.00, 'INR', 'TRANSFER',
    CURRENT_TIMESTAMP - INTERVAL '110 minutes', 'COMPLETED', 'VG-TXN-504',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(204, 201, NULL,  1000.00, 'INR', 'TRANSFER',
    CURRENT_TIMESTAMP - INTERVAL '100 minutes', 'COMPLETED', 'VG-TXN-505',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(204, 202, NULL,  1200.00, 'INR', 'TRANSFER',
    CURRENT_TIMESTAMP - INTERVAL '90 minutes', 'COMPLETED', 'VG-TXN-506',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(204, 203, NULL,  1500.00, 'INR', 'TRANSFER',
    CURRENT_TIMESTAMP - INTERVAL '80 minutes', 'COMPLETED', 'VG-TXN-507',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(204, 205, NULL,  1800.00, 'INR', 'TRANSFER',
    CURRENT_TIMESTAMP - INTERVAL '70 minutes', 'COMPLETED', 'VG-TXN-508',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(204, 206, NULL,  5000.00, 'INR', 'TRANSFER',
    CURRENT_TIMESTAMP - INTERVAL '60 minutes', 'COMPLETED', 'VG-TXN-509',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(205, 201, NULL, 25000.00, 'INR', 'TRANSFER',
    CURRENT_TIMESTAMP - INTERVAL '50 minutes', 'COMPLETED', 'VG-TXN-510',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(206, 207, NULL,   750.00, 'INR', 'TRANSFER',
    CURRENT_TIMESTAMP - INTERVAL '40 minutes', 'COMPLETED', 'VG-TXN-511',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(207, 208, NULL,  2200.00, 'INR', 'TRANSFER',
    CURRENT_TIMESTAMP - INTERVAL '30 minutes', 'COMPLETED', 'VG-TXN-512',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(208, 209, NULL,  3500.00, 'INR', 'TRANSFER',
    CURRENT_TIMESTAMP - INTERVAL '20 minutes', 'PENDING', 'VG-TXN-513',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(209, 210, NULL,   500.00, 'INR', 'PAYMENT',
    CURRENT_TIMESTAMP - INTERVAL '10 minutes', 'COMPLETED', 'VG-TXN-514',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(210, 201, NULL,   950.00, 'INR', 'TRANSFER',
    CURRENT_TIMESTAMP, 'FAILED', 'VG-TXN-515',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);

CALL public.sp_process_transaction(201, 202, NULL, 1000.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 21:00:00+05:30', 'COMPLETED', 'VG-SC07-201',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(201, 202, NULL, 1100.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 21:05:00+05:30', 'COMPLETED', 'VG-SC07-202',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(201, 202, NULL, 1200.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 21:10:00+05:30', 'COMPLETED', 'VG-SC07-203',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(201, 202, NULL, 1300.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 21:15:00+05:30', 'COMPLETED', 'VG-SC07-204',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(202, 203, NULL,  700.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 21:20:00+05:30', 'COMPLETED', 'VG-SC07-205',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(203, 201, NULL,  800.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 21:25:00+05:30', 'COMPLETED', 'VG-SC07-206',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(201, 202, NULL, 1500.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 21:30:00+05:30', 'COMPLETED', 'VG-SC07-FINAL',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);

CALL public.sp_process_transaction(207, 201, NULL,  100.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 22:00:00+05:30', 'COMPLETED', 'VG-SC08-201',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(207, 202, NULL,  200.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 22:05:00+05:30', 'COMPLETED', 'VG-SC08-202',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(207, 203, NULL,  300.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 22:10:00+05:30', 'COMPLETED', 'VG-SC08-203',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(207, 204, NULL,  400.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 22:15:00+05:30', 'COMPLETED', 'VG-SC08-204',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(207, 205, NULL,  500.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 22:20:00+05:30', 'COMPLETED', 'VG-SC08-205',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(206, 208, NULL,  600.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 22:25:00+05:30', 'COMPLETED', 'VG-SC08-206',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(208, 207, NULL,  700.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 22:30:00+05:30', 'COMPLETED', 'VG-SC08-207',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CALL public.sp_process_transaction(207, 206, NULL, 10000.00, 'INR', 'TRANSFER',
    TIMESTAMPTZ '2026-11-03 22:35:00+05:30', 'COMPLETED', 'VG-SC08-FINAL',
    NULL, NULL, NULL, NULL, NULL, NULL, NULL);

ALTER TABLE public.customer    ALTER COLUMN customer_id    RESTART WITH 111;
ALTER TABLE public.account     ALTER COLUMN account_id     RESTART WITH 211;
ALTER TABLE public.merchant    ALTER COLUMN merchant_id    RESTART WITH 308;
ALTER TABLE public.analyst     ALTER COLUMN analyst_id     RESTART WITH 405;
ALTER TABLE public."TRANSACTION" ALTER COLUMN transaction_id RESTART WITH 531;

COMMIT;
