BEGIN;

SET search_path = public;


CREATE OR REPLACE FUNCTION public.fn_record_alert_status_history()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_changed_by BIGINT;
    v_reason     TEXT;
    v_history_id BIGINT;
    v_changed_by_text TEXT := current_setting('vanguard.alert_changed_by', true);
BEGIN
    IF OLD.alert_status IS DISTINCT FROM NEW.alert_status THEN
        IF v_changed_by_text ~ '^[0-9]+$' THEN
            v_changed_by := v_changed_by_text::BIGINT;
        END IF;

        v_reason := NULLIF(current_setting('vanguard.alert_change_reason', true), '');

        INSERT INTO public.alert_status_history
            (alert_id, old_status, new_status, changed_by, reason)
        VALUES
            (NEW.alert_id, OLD.alert_status, NEW.alert_status, v_changed_by, v_reason)
        RETURNING history_id INTO v_history_id;

        PERFORM set_config('vanguard.alert_history_id', v_history_id::TEXT, true);
    END IF;

    RETURN NEW;
END
$$;


CREATE OR REPLACE FUNCTION public.fn_reject_investigation_action_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    RAISE EXCEPTION
        'Investigation actions are immutable. Existing investigation history cannot be modified or deleted.'
        USING ERRCODE = '55000';
END
$$;


DROP TRIGGER IF EXISTS trg_alert_status_history ON public.aml_alert;
CREATE TRIGGER trg_alert_status_history
AFTER UPDATE OF alert_status ON public.aml_alert
FOR EACH ROW
WHEN (OLD.alert_status IS DISTINCT FROM NEW.alert_status)
EXECUTE FUNCTION public.fn_record_alert_status_history();


DROP TRIGGER IF EXISTS trg_investigation_action_immutable ON public.investigation_action;
CREATE TRIGGER trg_investigation_action_immutable
BEFORE UPDATE OR DELETE ON public.investigation_action
FOR EACH ROW
EXECUTE FUNCTION public.fn_reject_investigation_action_change();

COMMIT;
