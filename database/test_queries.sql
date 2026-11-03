-- =====================================================================
-- VanGuard — database/test_queries.sql : READ-ONLY catalog verification
--
-- Safe to run against the application database: it contains only SELECT
-- statements against the catalogs and COUNT(*) on business tables.
-- Every "diff" query must return ZERO rows for PASS.
-- Expected values are transcribed from docs/project/RDBMS_MASTER_PLAN.md Section 5/6/7
-- plus the approved ALERT_STATUS_HISTORY design (Section 20.3.5).
--
-- Run: psql -d vanguard -v ON_ERROR_STOP=1 -f database/test_queries.sql
-- =====================================================================

SET search_path = public;
\pset footer on

-- ---------------------------------------------------------------------
-- V1: exactly the 13 approved tables in schema public (diff -> 0 rows)
-- ---------------------------------------------------------------------
\echo 'V1 table set diff (expect 0 rows)'
WITH expected(table_name) AS (
    VALUES ('customer'), ('account'), ('merchant'), ('TRANSACTION'), ('risk_rule'),
           ('risk_assessment'), ('risk_signal'), ('aml_alert'), ('evidence'), ('analyst'),
           ('investigation_case'), ('investigation_action'), ('alert_status_history')
),
actual AS (
    SELECT c.relname::text AS table_name
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p')
)
SELECT 'missing' AS problem, e.table_name FROM expected e
WHERE NOT EXISTS (SELECT 1 FROM actual a WHERE a.table_name = e.table_name)
UNION ALL
SELECT 'unapproved', a.table_name FROM actual a
WHERE NOT EXISTS (SELECT 1 FROM expected e WHERE e.table_name = a.table_name);

-- ---------------------------------------------------------------------
-- V2: every attribute — position, type/precision, NOT NULL, default,
--     identity (GENERATED ALWAYS = 'a').  diff -> 0 rows
-- ---------------------------------------------------------------------
\echo 'V2 column diff (expect 0 rows)'
WITH expected(table_name, column_name, ordinal, data_type, not_null, default_expr, identity) AS (
    VALUES
    -- 5.1 CUSTOMER
    ('customer','customer_id',1,'bigint',true,NULL,'a'),
    ('customer','full_name',2,'character varying(150)',true,NULL,''),
    ('customer','email',3,'character varying(254)',false,NULL,''),
    ('customer','phone',4,'character varying(20)',false,NULL,''),
    ('customer','created_at',5,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    ('customer','status',6,'character varying(20)',true,'''ACTIVE''::character varying',''),
    -- 5.2 ACCOUNT
    ('account','account_id',1,'bigint',true,NULL,'a'),
    ('account','customer_id',2,'bigint',true,NULL,''),
    ('account','account_number',3,'character varying(34)',true,NULL,''),
    ('account','account_type',4,'character varying(30)',true,NULL,''),
    ('account','balance',5,'numeric(19,2)',true,'0',''),
    ('account','currency_code',6,'character(3)',true,'''INR''::bpchar',''),
    ('account','created_at',7,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    ('account','status',8,'character varying(20)',true,'''ACTIVE''::character varying',''),
    -- 5.3 MERCHANT
    ('merchant','merchant_id',1,'bigint',true,NULL,'a'),
    ('merchant','merchant_name',2,'character varying(150)',true,NULL,''),
    ('merchant','merchant_category',3,'character varying(80)',false,NULL,''),
    ('merchant','status',4,'character varying(20)',true,'''ACTIVE''::character varying',''),
    ('merchant','created_at',5,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    -- 5.4 "TRANSACTION"
    ('TRANSACTION','transaction_id',1,'bigint',true,NULL,'a'),
    ('TRANSACTION','sender_account_id',2,'bigint',true,NULL,''),
    ('TRANSACTION','receiver_account_id',3,'bigint',true,NULL,''),
    ('TRANSACTION','merchant_id',4,'bigint',false,NULL,''),
    ('TRANSACTION','amount',5,'numeric(19,2)',true,NULL,''),
    ('TRANSACTION','currency_code',6,'character(3)',true,'''INR''::bpchar',''),
    ('TRANSACTION','transaction_type',7,'character varying(30)',true,NULL,''),
    ('TRANSACTION','transaction_time',8,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    ('TRANSACTION','status',9,'character varying(20)',true,'''PENDING''::character varying',''),
    ('TRANSACTION','reference_code',10,'character varying(100)',false,NULL,''),
    ('TRANSACTION','created_at',11,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    -- 5.5 RISK_RULE
    ('risk_rule','rule_id',1,'bigint',true,NULL,'a'),
    ('risk_rule','rule_name',2,'character varying(100)',true,NULL,''),
    ('risk_rule','rule_type',3,'character varying(50)',true,NULL,''),
    ('risk_rule','description',4,'text',true,NULL,''),
    ('risk_rule','weight',5,'numeric(5,2)',true,NULL,''),
    ('risk_rule','threshold',6,'numeric(19,4)',false,NULL,''),
    ('risk_rule','time_window_minutes',7,'integer',false,NULL,''),
    ('risk_rule','minimum_history_count',8,'integer',true,'0',''),
    ('risk_rule','is_enabled',9,'boolean',true,'true',''),
    ('risk_rule','created_at',10,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    ('risk_rule','updated_at',11,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    -- 5.6 RISK_ASSESSMENT
    ('risk_assessment','assessment_id',1,'bigint',true,NULL,'a'),
    ('risk_assessment','transaction_id',2,'bigint',true,NULL,''),
    ('risk_assessment','risk_score',3,'numeric(5,2)',true,NULL,''),
    ('risk_assessment','suspicion_level',4,'character varying(20)',true,NULL,''),
    ('risk_assessment','primary_pattern',5,'character varying(50)',false,NULL,''),
    ('risk_assessment','recommended_action',6,'character varying(100)',false,NULL,''),
    ('risk_assessment','assessed_at',7,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    ('risk_assessment','assessment_version',8,'integer',true,'1',''),
    ('risk_assessment','assessment_notes',9,'text',false,NULL,''),
    -- 5.7 RISK_SIGNAL
    ('risk_signal','signal_id',1,'bigint',true,NULL,'a'),
    ('risk_signal','assessment_id',2,'bigint',true,NULL,''),
    ('risk_signal','rule_id',3,'bigint',true,NULL,''),
    ('risk_signal','signal_type',4,'character varying(50)',true,NULL,''),
    ('risk_signal','description',5,'text',true,NULL,''),
    ('risk_signal','score_contribution',6,'numeric(5,2)',true,'0',''),
    ('risk_signal','detected_at',7,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    ('risk_signal','evidence_summary',8,'text',false,NULL,''),
    -- 5.8 AML_ALERT
    ('aml_alert','alert_id',1,'bigint',true,NULL,'a'),
    ('aml_alert','transaction_id',2,'bigint',true,NULL,''),
    ('aml_alert','assessment_id',3,'bigint',true,NULL,''),
    ('aml_alert','alert_type',4,'character varying(50)',true,NULL,''),
    ('aml_alert','severity',5,'character varying(20)',true,NULL,''),
    ('aml_alert','alert_status',6,'character varying(30)',true,'''OPEN''::character varying',''),
    ('aml_alert','title',7,'character varying(200)',true,NULL,''),
    ('aml_alert','description',8,'text',false,NULL,''),
    ('aml_alert','created_at',9,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    ('aml_alert','resolved_at',10,'timestamp with time zone',false,NULL,''),
    ('aml_alert','updated_at',11,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    -- 5.9 EVIDENCE
    ('evidence','evidence_id',1,'bigint',true,NULL,'a'),
    ('evidence','alert_id',2,'bigint',true,NULL,''),
    ('evidence','source_transaction_id',3,'bigint',true,NULL,''),
    ('evidence','evidence_type',4,'character varying(50)',true,NULL,''),
    ('evidence','description',5,'text',true,NULL,''),
    ('evidence','evidence_data',6,'jsonb',false,NULL,''),
    ('evidence','recorded_by',7,'bigint',false,NULL,''),
    ('evidence','created_at',8,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    -- 5.10 ANALYST
    ('analyst','analyst_id',1,'bigint',true,NULL,'a'),
    ('analyst','full_name',2,'character varying(150)',true,NULL,''),
    ('analyst','email',3,'character varying(254)',true,NULL,''),
    ('analyst','role',4,'character varying(50)',true,'''AML_ANALYST''::character varying',''),
    ('analyst','department',5,'character varying(100)',false,NULL,''),
    ('analyst','status',6,'character varying(20)',true,'''ACTIVE''::character varying',''),
    ('analyst','created_at',7,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    -- 5.11 INVESTIGATION_CASE
    ('investigation_case','case_id',1,'bigint',true,NULL,'a'),
    ('investigation_case','alert_id',2,'bigint',true,NULL,''),
    ('investigation_case','assigned_to',3,'bigint',false,NULL,''),
    ('investigation_case','case_status',4,'character varying(30)',true,'''OPEN''::character varying',''),
    ('investigation_case','priority',5,'character varying(20)',true,NULL,''),
    ('investigation_case','case_summary',6,'text',false,NULL,''),
    ('investigation_case','opened_at',7,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    ('investigation_case','closed_at',8,'timestamp with time zone',false,NULL,''),
    ('investigation_case','updated_at',9,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    -- 5.12 INVESTIGATION_ACTION
    ('investigation_action','action_id',1,'bigint',true,NULL,'a'),
    ('investigation_action','case_id',2,'bigint',true,NULL,''),
    ('investigation_action','performed_by',3,'bigint',true,NULL,''),
    ('investigation_action','action_type',4,'character varying(50)',true,NULL,''),
    ('investigation_action','remarks',5,'text',true,NULL,''),
    ('investigation_action','previous_status',6,'character varying(30)',false,NULL,''),
    ('investigation_action','new_status',7,'character varying(30)',false,NULL,''),
    ('investigation_action','action_time',8,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    -- ALERT_STATUS_HISTORY (approved 13th table)
    ('alert_status_history','history_id',1,'bigint',true,NULL,'a'),
    ('alert_status_history','alert_id',2,'bigint',true,NULL,''),
    ('alert_status_history','old_status',3,'character varying(30)',true,NULL,''),
    ('alert_status_history','new_status',4,'character varying(30)',true,NULL,''),
    ('alert_status_history','changed_at',5,'timestamp with time zone',true,'CURRENT_TIMESTAMP',''),
    ('alert_status_history','changed_by',6,'bigint',false,NULL,''),
    ('alert_status_history','reason',7,'text',false,NULL,'')
),
actual AS (
    SELECT c.relname::text AS table_name,
           a.attname::text AS column_name,
           a.attnum::int   AS ordinal,
           format_type(a.atttypid, a.atttypmod) AS data_type,
           a.attnotnull    AS not_null,
           pg_get_expr(d.adbin, d.adrelid) AS default_expr,
           a.attidentity::text AS identity
    FROM pg_attribute a
    JOIN pg_class c      ON c.oid = a.attrelid
    JOIN pg_namespace n  ON n.oid = c.relnamespace
    LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
    WHERE n.nspname = 'public' AND c.relkind = 'r'
      AND a.attnum > 0 AND NOT a.attisdropped
)
SELECT 'expected-but-different-or-missing' AS problem, e.*
FROM expected e
WHERE NOT EXISTS (
    SELECT 1 FROM actual a
    WHERE a.table_name = e.table_name AND a.column_name = e.column_name
      AND a.ordinal = e.ordinal AND a.data_type = e.data_type
      AND a.not_null = e.not_null
      AND a.default_expr IS NOT DISTINCT FROM e.default_expr
      AND a.identity = e.identity)
UNION ALL
SELECT 'actual-not-in-spec', a.*
FROM actual a
WHERE NOT EXISTS (
    SELECT 1 FROM expected e
    WHERE e.table_name = a.table_name AND e.column_name = a.column_name);

-- ---------------------------------------------------------------------
-- V3: primary keys and UNIQUE constraints (diff -> 0 rows)
-- ---------------------------------------------------------------------
\echo 'V3 PK/UNIQUE diff (expect 0 rows)'
WITH expected(table_name, contype, cols) AS (
    VALUES
    ('customer','p','customer_id'), ('customer','u','email'),
    ('account','p','account_id'), ('account','u','account_number'),
    ('merchant','p','merchant_id'),
    ('TRANSACTION','p','transaction_id'), ('TRANSACTION','u','reference_code'),
    ('risk_rule','p','rule_id'), ('risk_rule','u','rule_name'),
    ('risk_assessment','p','assessment_id'), ('risk_assessment','u','transaction_id'),
    ('risk_assessment','u','assessment_id,transaction_id'),
    ('risk_signal','p','signal_id'), ('risk_signal','u','assessment_id,rule_id'),
    ('aml_alert','p','alert_id'), ('aml_alert','u','assessment_id,alert_type'),
    ('evidence','p','evidence_id'),
    ('analyst','p','analyst_id'), ('analyst','u','email'),
    ('investigation_case','p','case_id'), ('investigation_case','u','alert_id'),
    ('investigation_action','p','action_id'),
    ('alert_status_history','p','history_id')
),
actual AS (
    SELECT c.relname::text AS table_name, k.contype::text AS contype,
           (SELECT string_agg(a.attname, ',' ORDER BY x.ord)
              FROM unnest(k.conkey) WITH ORDINALITY AS x(attnum, ord)
              JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = x.attnum) AS cols
    FROM pg_constraint k
    JOIN pg_class c     ON c.oid = k.conrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND k.contype IN ('p', 'u')
)
(SELECT 'missing' AS problem, * FROM expected EXCEPT SELECT 'missing', * FROM actual)
UNION ALL
(SELECT 'unexpected', * FROM actual EXCEPT SELECT 'unexpected', * FROM expected);

-- ---------------------------------------------------------------------
-- V4: foreign keys incl. referential action (r = RESTRICT) (diff -> 0 rows)
-- ---------------------------------------------------------------------
\echo 'V4 FK diff (expect 0 rows)'
WITH expected(table_name, cols, ref_table, ref_cols, on_delete) AS (
    VALUES
    ('account','customer_id','customer','customer_id','r'),
    ('TRANSACTION','sender_account_id','account','account_id','r'),
    ('TRANSACTION','receiver_account_id','account','account_id','r'),
    ('TRANSACTION','merchant_id','merchant','merchant_id','r'),
    ('risk_assessment','transaction_id','TRANSACTION','transaction_id','r'),
    ('risk_signal','assessment_id','risk_assessment','assessment_id','r'),
    ('risk_signal','rule_id','risk_rule','rule_id','r'),
    ('aml_alert','transaction_id','TRANSACTION','transaction_id','r'),
    ('aml_alert','assessment_id','risk_assessment','assessment_id','r'),
    ('aml_alert','assessment_id,transaction_id','risk_assessment','assessment_id,transaction_id','r'),
    ('evidence','alert_id','aml_alert','alert_id','r'),
    ('evidence','source_transaction_id','TRANSACTION','transaction_id','r'),
    ('evidence','recorded_by','analyst','analyst_id','r'),
    ('investigation_case','alert_id','aml_alert','alert_id','r'),
    ('investigation_case','assigned_to','analyst','analyst_id','r'),
    ('investigation_action','case_id','investigation_case','case_id','r'),
    ('investigation_action','performed_by','analyst','analyst_id','r'),
    ('alert_status_history','alert_id','aml_alert','alert_id','r'),
    ('alert_status_history','changed_by','analyst','analyst_id','r')
),
actual AS (
    SELECT c.relname::text AS table_name,
           (SELECT string_agg(a.attname, ',' ORDER BY x.ord)
              FROM unnest(k.conkey) WITH ORDINALITY AS x(attnum, ord)
              JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = x.attnum) AS cols,
           rc.relname::text AS ref_table,
           (SELECT string_agg(a.attname, ',' ORDER BY x.ord)
              FROM unnest(k.confkey) WITH ORDINALITY AS x(attnum, ord)
              JOIN pg_attribute a ON a.attrelid = k.confrelid AND a.attnum = x.attnum) AS ref_cols,
           k.confdeltype::text AS on_delete
    FROM pg_constraint k
    JOIN pg_class c     ON c.oid = k.conrelid
    JOIN pg_class rc    ON rc.oid = k.confrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND k.contype = 'f'
)
(SELECT 'missing' AS problem, * FROM expected EXCEPT SELECT 'missing', * FROM actual)
UNION ALL
(SELECT 'unexpected', * FROM actual EXCEPT SELECT 'unexpected', * FROM expected);

-- ---------------------------------------------------------------------
-- V5: CHECK constraints — name diff (-> 0 rows) and full definitions
--     (definitions printed for manual comparison with Section 5; their
--      behaviour is proven by the disposable negative tests).
-- ---------------------------------------------------------------------
\echo 'V5a CHECK name diff (expect 0 rows)'
WITH expected(table_name, conname) AS (
    VALUES
    ('customer','ck_customer_status'),
    ('account','ck_account_type'), ('account','ck_account_balance'), ('account','ck_account_status'),
    ('merchant','ck_merchant_status'),
    ('TRANSACTION','ck_transaction_amount'), ('TRANSACTION','ck_transaction_type'),
    ('TRANSACTION','ck_transaction_status'), ('TRANSACTION','ck_transaction_distinct_accounts'),
    ('risk_rule','ck_risk_rule_type'), ('risk_rule','ck_risk_rule_weight'),
    ('risk_rule','ck_risk_rule_threshold'), ('risk_rule','ck_risk_rule_time_window'),
    ('risk_rule','ck_risk_rule_min_history'),
    ('risk_assessment','ck_risk_assessment_score'), ('risk_assessment','ck_risk_assessment_level'),
    ('risk_assessment','ck_risk_assessment_pattern'), ('risk_assessment','ck_risk_assessment_version'),
    ('risk_signal','ck_risk_signal_contribution'),
    ('aml_alert','ck_aml_alert_severity'), ('aml_alert','ck_aml_alert_status'),
    ('aml_alert','ck_aml_alert_resolved_after_created'),
    ('evidence','ck_evidence_type'),
    ('analyst','ck_analyst_role'), ('analyst','ck_analyst_status'),
    ('investigation_case','ck_investigation_case_status'), ('investigation_case','ck_investigation_case_priority'),
    ('investigation_case','ck_investigation_case_closed_state'),
    ('investigation_case','ck_investigation_case_closed_after_opened'),
    ('investigation_action','ck_investigation_action_type'),
    ('alert_status_history','ck_alert_status_history_old_status'),
    ('alert_status_history','ck_alert_status_history_new_status'),
    ('alert_status_history','ck_alert_status_history_real_change')
),
actual AS (
    SELECT c.relname::text AS table_name, k.conname::text AS conname
    FROM pg_constraint k
    JOIN pg_class c     ON c.oid = k.conrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND k.contype = 'c'
)
(SELECT 'missing' AS problem, * FROM expected EXCEPT SELECT 'missing', * FROM actual)
UNION ALL
(SELECT 'unexpected', * FROM actual EXCEPT SELECT 'unexpected', * FROM expected);

\echo 'V5b CHECK definitions (for review)'
SELECT c.relname AS table_name, k.conname, pg_get_constraintdef(k.oid) AS definition
FROM pg_constraint k
JOIN pg_class c     ON c.oid = k.conrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND k.contype = 'c'
ORDER BY c.relname, k.conname;

-- ---------------------------------------------------------------------
-- V6: non-constraint indexes (diff -> 0 rows)
-- ---------------------------------------------------------------------
\echo 'V6 secondary index diff (expect 0 rows)'
WITH expected(index_name, table_name, cols) AS (
    VALUES
    ('ix_account_customer_id','account','customer_id'),
    ('ix_transaction_sender_time','TRANSACTION','sender_account_id,transaction_time'),
    ('ix_transaction_receiver_time','TRANSACTION','receiver_account_id,transaction_time'),
    ('ix_transaction_time','TRANSACTION','transaction_time'),
    ('ix_transaction_status_time','TRANSACTION','status,transaction_time'),
    ('ix_risk_signal_rule_id','risk_signal','rule_id'),
    ('ix_aml_alert_transaction_id','aml_alert','transaction_id'),
    ('ix_aml_alert_status_severity','aml_alert','alert_status,severity'),
    ('ix_evidence_alert_id','evidence','alert_id'),
    ('ix_evidence_source_transaction_id','evidence','source_transaction_id'),
    ('ix_investigation_case_status_priority','investigation_case','case_status,priority'),
    ('ix_investigation_case_assigned_to','investigation_case','assigned_to'),
    ('ix_investigation_action_case_time','investigation_action','case_id,action_time'),
    ('ix_alert_status_history_alert_time','alert_status_history','alert_id,changed_at')
),
actual AS (
    SELECT ic.relname::text AS index_name, tc.relname::text AS table_name,
           (SELECT string_agg(a.attname, ',' ORDER BY x.ord)
              FROM unnest(i.indkey::int2[]) WITH ORDINALITY AS x(attnum, ord)
              JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = x.attnum) AS cols
    FROM pg_index i
    JOIN pg_class ic    ON ic.oid = i.indexrelid
    JOIN pg_class tc    ON tc.oid = i.indrelid
    JOIN pg_namespace n ON n.oid = tc.relnamespace
    WHERE n.nspname = 'public'
      AND NOT EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conindid = i.indexrelid)
)
(SELECT 'missing' AS problem, * FROM expected EXCEPT SELECT 'missing', * FROM actual)
UNION ALL
(SELECT 'unexpected', * FROM actual EXCEPT SELECT 'unexpected', * FROM expected);

\echo 'V6b redundant-index check: index whose columns are a leading prefix of another index on the same table (expect 0 rows)'
WITH idx AS (
    SELECT i.indexrelid, i.indrelid, i.indkey::int2[] AS keys
    FROM pg_index i
    JOIN pg_class tc    ON tc.oid = i.indrelid
    JOIN pg_namespace n ON n.oid = tc.relnamespace
    WHERE n.nspname = 'public'
)
SELECT a.indexrelid::regclass AS redundant_index, b.indexrelid::regclass AS covered_by
FROM idx a
JOIN idx b ON a.indrelid = b.indrelid AND a.indexrelid <> b.indexrelid
WHERE cardinality(a.keys) <= cardinality(b.keys)
  AND b.keys[1:cardinality(a.keys)] = a.keys
  -- an index backing a PK/UNIQUE/FK-target constraint is never "redundant"
  AND NOT EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conindid = a.indexrelid);

-- ---------------------------------------------------------------------
-- V7: views and their column contracts (diff -> 0 rows)
-- ---------------------------------------------------------------------
\echo 'V7 view column diff (expect 0 rows)'
WITH expected(view_name, ordinal, column_name, data_type) AS (
    VALUES
    ('vw_transaction_risk_summary',1,'transaction_id','bigint'),
    ('vw_transaction_risk_summary',2,'reference_code','character varying(100)'),
    ('vw_transaction_risk_summary',3,'transaction_type','character varying(30)'),
    ('vw_transaction_risk_summary',4,'transaction_status','character varying(20)'),
    ('vw_transaction_risk_summary',5,'amount','numeric(19,2)'),
    ('vw_transaction_risk_summary',6,'currency_code','character(3)'),
    ('vw_transaction_risk_summary',7,'transaction_time','timestamp with time zone'),
    ('vw_transaction_risk_summary',8,'sender_account_id','bigint'),
    ('vw_transaction_risk_summary',9,'sender_account_number','character varying(34)'),
    ('vw_transaction_risk_summary',10,'receiver_account_id','bigint'),
    ('vw_transaction_risk_summary',11,'receiver_account_number','character varying(34)'),
    ('vw_transaction_risk_summary',12,'merchant_id','bigint'),
    ('vw_transaction_risk_summary',13,'merchant_name','character varying(150)'),
    ('vw_transaction_risk_summary',14,'assessment_id','bigint'),
    ('vw_transaction_risk_summary',15,'risk_score','numeric(5,2)'),
    ('vw_transaction_risk_summary',16,'suspicion_level','character varying(20)'),
    ('vw_transaction_risk_summary',17,'primary_pattern','character varying(50)'),
    ('vw_transaction_risk_summary',18,'assessment_version','integer'),
    ('vw_transaction_risk_summary',19,'assessed_at','timestamp with time zone'),
    ('vw_alert_overview',1,'alert_id','bigint'),
    ('vw_alert_overview',2,'alert_type','character varying(50)'),
    ('vw_alert_overview',3,'severity','character varying(20)'),
    ('vw_alert_overview',4,'alert_status','character varying(30)'),
    ('vw_alert_overview',5,'title','character varying(200)'),
    ('vw_alert_overview',6,'alert_created_at','timestamp with time zone'),
    ('vw_alert_overview',7,'resolved_at','timestamp with time zone'),
    ('vw_alert_overview',8,'alert_updated_at','timestamp with time zone'),
    ('vw_alert_overview',9,'transaction_id','bigint'),
    ('vw_alert_overview',10,'amount','numeric(19,2)'),
    ('vw_alert_overview',11,'currency_code','character(3)'),
    ('vw_alert_overview',12,'transaction_time','timestamp with time zone'),
    ('vw_alert_overview',13,'sender_account_id','bigint'),
    ('vw_alert_overview',14,'receiver_account_id','bigint'),
    ('vw_alert_overview',15,'assessment_id','bigint'),
    ('vw_alert_overview',16,'risk_score','numeric(5,2)'),
    ('vw_alert_overview',17,'suspicion_level','character varying(20)'),
    ('vw_alert_overview',18,'case_id','bigint'),
    ('vw_alert_overview',19,'case_status','character varying(30)'),
    ('vw_case_overview',1,'case_id','bigint'),
    ('vw_case_overview',2,'case_status','character varying(30)'),
    ('vw_case_overview',3,'priority','character varying(20)'),
    ('vw_case_overview',4,'case_summary','text'),
    ('vw_case_overview',5,'opened_at','timestamp with time zone'),
    ('vw_case_overview',6,'closed_at','timestamp with time zone'),
    ('vw_case_overview',7,'case_updated_at','timestamp with time zone'),
    ('vw_case_overview',8,'alert_id','bigint'),
    ('vw_case_overview',9,'alert_title','character varying(200)'),
    ('vw_case_overview',10,'alert_severity','character varying(20)'),
    ('vw_case_overview',11,'alert_status','character varying(30)'),
    ('vw_case_overview',12,'transaction_id','bigint'),
    ('vw_case_overview',13,'assigned_to','bigint'),
    ('vw_case_overview',14,'assigned_analyst_name','character varying(150)'),
    ('vw_case_overview',15,'assigned_analyst_status','character varying(20)'),
    ('vw_risk_distribution',1,'suspicion_level','text'),
    ('vw_risk_distribution',2,'level_order','integer'),
    ('vw_risk_distribution',3,'assessment_count','bigint')
),
actual AS (
    SELECT c.relname::text AS view_name, a.attnum::int AS ordinal,
           a.attname::text AS column_name, format_type(a.atttypid, a.atttypmod) AS data_type
    FROM pg_attribute a
    JOIN pg_class c     ON c.oid = a.attrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relkind = 'v' AND a.attnum > 0
)
(SELECT 'missing' AS problem, * FROM expected EXCEPT SELECT 'missing', * FROM actual)
UNION ALL
(SELECT 'unexpected', * FROM actual EXCEPT SELECT 'unexpected', * FROM expected);

-- ---------------------------------------------------------------------
-- V8: no application data — every business table must be empty
--     (risk_rule holds only the 4 approved configuration rows, rule_config.sql)
-- ---------------------------------------------------------------------
\echo 'V8 row counts (expect all 0, except risk_rule = 4 approved config rows)'
SELECT 'customer' AS table_name, COUNT(*) AS row_count FROM customer
UNION ALL SELECT 'account', COUNT(*) FROM account
UNION ALL SELECT 'merchant', COUNT(*) FROM merchant
UNION ALL SELECT 'TRANSACTION', COUNT(*) FROM "TRANSACTION"
UNION ALL SELECT 'risk_rule', COUNT(*) FROM risk_rule
UNION ALL SELECT 'risk_assessment', COUNT(*) FROM risk_assessment
UNION ALL SELECT 'risk_signal', COUNT(*) FROM risk_signal
UNION ALL SELECT 'aml_alert', COUNT(*) FROM aml_alert
UNION ALL SELECT 'evidence', COUNT(*) FROM evidence
UNION ALL SELECT 'analyst', COUNT(*) FROM analyst
UNION ALL SELECT 'investigation_case', COUNT(*) FROM investigation_case
UNION ALL SELECT 'investigation_action', COUNT(*) FROM investigation_action
UNION ALL SELECT 'alert_status_history', COUNT(*) FROM alert_status_history;

-- ---------------------------------------------------------------------
-- V9: empty-data view behaviour
-- ---------------------------------------------------------------------
\echo 'V9 empty-data view behaviour'
SELECT 'vw_transaction_risk_summary' AS view_name, COUNT(*) AS row_count FROM vw_transaction_risk_summary
UNION ALL SELECT 'vw_alert_overview', COUNT(*) FROM vw_alert_overview
UNION ALL SELECT 'vw_case_overview', COUNT(*) FROM vw_case_overview;
SELECT * FROM vw_risk_distribution ORDER BY level_order;

-- ---------------------------------------------------------------------
-- V10: routine inventory (Prompt 2) and no user triggers (diff -> 0 rows)
-- ---------------------------------------------------------------------
\echo 'V10 routine inventory diff + user triggers (expect 0 rows)'
WITH expected(kind, name) AS (
    VALUES
    -- internal helpers (not granted to the app role)
    ('f','fn_check_limit'), ('f','fn_check_offset'), ('f','fn_check_search'), ('f','fn_classify_risk_level'),
    ('f','fn_evaluate_rule'), ('f','fn_rule_amount_history'), ('f','fn_rule_circular'),
    ('f','fn_rule_rapid'), ('f','fn_rule_relationships'),
    -- approved read functions
    ('f','fn_get_alert_details'), ('f','fn_get_alert_evidence'), ('f','fn_get_alert_status_history'),
    ('f','fn_get_alerts'), ('f','fn_get_analysts'), ('f','fn_get_case_action_history'),
    ('f','fn_get_case_details'), ('f','fn_get_dashboard_summary'), ('f','fn_get_investigation_cases'),
    ('f','fn_get_recent_alerts'), ('f','fn_get_recent_transactions'), ('f','fn_get_risk_distribution'),
    ('f','fn_get_transaction_details'), ('f','fn_get_transaction_signals'), ('f','fn_get_transactions'),
    ('f','fn_search_alerts'), ('f','fn_search_transactions'),
    -- procedures (sp_assess_transaction and sp_generate_aml_alert are internal)
    ('p','sp_add_investigation_action'), ('p','sp_assess_transaction'), ('p','sp_assign_analyst'),
    ('p','sp_create_investigation_case'), ('p','sp_generate_aml_alert'), ('p','sp_process_transaction'),
    ('p','sp_update_alert_status'), ('p','sp_update_case_status'),
    -- master data (approved P3-T0, master_data.sql)
    ('p','sp_create_customer'), ('p','sp_create_account'), ('p','sp_create_analyst'), ('p','sp_create_merchant'),
    ('f','fn_get_customers'), ('f','fn_get_accounts'), ('f','fn_get_merchants')
),
actual AS (
    SELECT p.prokind::text AS kind, p.proname::text AS name
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
)
(SELECT 'missing' AS problem, * FROM expected EXCEPT SELECT 'missing', * FROM actual)
UNION ALL
(SELECT 'unexpected', * FROM actual EXCEPT SELECT 'unexpected', * FROM expected)
UNION ALL
SELECT 'trigger', 't', t.tgname::text
FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND NOT t.tgisinternal;
