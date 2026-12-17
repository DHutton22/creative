-- Replace only the existing activity functions; the trigger and its payloads stay unchanged.
-- Compare the installed definitions with command-center-tables.sql before applying.
-- Apply both statements in one transaction.

CREATE OR REPLACE FUNCTION public.log_activity(
  p_user_id uuid,
  p_action_type text,
  p_entity_type text,
  p_entity_id uuid,
  p_machine_id uuid DEFAULT NULL,
  p_metadata jsonb DEFAULT '{}'
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_id uuid;
BEGIN
  INSERT INTO public.activity_log (user_id, action_type, entity_type, entity_id, machine_id, metadata)
  VALUES (p_user_id, p_action_type, p_entity_type, p_entity_id, p_machine_id, p_metadata)
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.trigger_log_checklist_activity()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM public.log_activity(
      NEW.user_id, 'checklist_started', 'checklist_run', NEW.id, NEW.machine_id,
      pg_catalog.jsonb_build_object('template_id', NEW.template_id)
    );
  ELSIF TG_OP = 'UPDATE' THEN
    IF OLD.status::text = 'in_progress' AND NEW.status::text = 'completed' THEN
      PERFORM public.log_activity(
        NEW.user_id, 'checklist_completed', 'checklist_run', NEW.id, NEW.machine_id,
        pg_catalog.jsonb_build_object('template_id', NEW.template_id, 'duration_minutes',
          EXTRACT(EPOCH FROM (NEW.completed_at - NEW.started_at)) / 60)
      );
    ELSIF OLD.status::text = 'in_progress' AND NEW.status::text = 'abandoned' THEN
      PERFORM public.log_activity(
        NEW.user_id, 'checklist_abandoned', 'checklist_run', NEW.id, NEW.machine_id,
        pg_catalog.jsonb_build_object('template_id', NEW.template_id)
      );
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
