-- =====================================================================
-- VanGuard — database/rule_config.sql : approved RISK_RULE configuration
--
-- This is CONFIGURATION, not demo data (Section 20.4). Every value below
-- was approved by the project owner on 21 Oct 2026:
--   weights 35 / 25 / 20 / 20 (Section 3), and the rule spec recorded in
--   docs/development/IMPLEMENTATION_AUDIT.md entry P2-T0.
-- Idempotent: an existing rule with the same name is left unchanged.
-- =====================================================================

BEGIN;

INSERT INTO public.risk_rule
    (rule_name, rule_type, description, weight, threshold, time_window_minutes, minimum_history_count)
VALUES
    ('Circular transaction (3 accounts)',
     'CIRCULAR_TRANSACTION',
     'Fires when the assessed transfer A->B closes a cycle A->B->C->A with completed B->C and C->A transactions inside the time window.',
     35, NULL, 1440, 0),

    ('Rapid fund movement',
     'RAPID_MOVEMENT',
     'Fires when the sender made at least "threshold" completed outgoing transactions (including this one) inside the time window.',
     25, 5, 60, 0),

    ('Unusual transaction amount',
     'AMOUNT_ANOMALY',
     'Fires when the amount is at least "threshold" times the average of the sender''s earlier completed outgoing amounts. Not evaluated without minimum_history_count earlier transactions.',
     20, 3.0, NULL, 5),

    ('Unusual account relationships',
     'UNUSUAL_RELATIONSHIPS',
     'Fires when the sender paid at least "threshold" distinct new counterparties inside the time window (never paid before the window began).',
     20, 3, 1440, 0)
ON CONFLICT (rule_name) DO NOTHING;

COMMIT;
