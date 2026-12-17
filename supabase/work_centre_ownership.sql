-- Apply only after the compliance release migration and an isolated rehearsal.
BEGIN;

SET LOCAL lock_timeout = '5s';

ALTER TABLE public.checklist_templates
  ADD COLUMN work_centre_id uuid;
ALTER TABLE public.checklist_templates
  ADD CONSTRAINT checklist_templates_work_centre_fkey FOREIGN KEY (work_centre_id)
  REFERENCES public.work_centres(id) ON DELETE RESTRICT NOT VALID;

-- Existing run assignments are preserved. An unrecorded historical assignment
-- cannot be reconstructed from today's machine or template configuration.
DO $$
DECLARE existing_fk name;
BEGIN
  SELECT c.conname INTO STRICT existing_fk
  FROM pg_catalog.pg_constraint c
  JOIN pg_catalog.pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
  WHERE c.conrelid = 'public.checklist_runs'::regclass
    AND c.confrelid = 'public.work_centres'::regclass
    AND c.contype = 'f' AND c.convalidated
    AND cardinality(c.conkey) = 1 AND a.attname = 'work_centre_id'
    AND c.confkey = ARRAY[(SELECT attnum FROM pg_catalog.pg_attribute
      WHERE attrelid = 'public.work_centres'::regclass AND attname = 'id')]::smallint[];
  EXECUTE format('ALTER TABLE public.checklist_runs DROP CONSTRAINT %I', existing_fk);
END;
$$;
ALTER TABLE public.checklist_runs ADD CONSTRAINT checklist_runs_work_centre_snapshot_fkey
  FOREIGN KEY (work_centre_id) REFERENCES public.work_centres(id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE public.compliance_obligations
  ADD COLUMN work_centre_id uuid;
ALTER TABLE public.compliance_obligations
  ADD CONSTRAINT compliance_obligations_work_centre_fkey FOREIGN KEY (work_centre_id)
  REFERENCES public.work_centres(id) ON DELETE RESTRICT NOT VALID;

-- SECURITY INVOKER deliberately retains the caller's existing RLS visibility.
CREATE FUNCTION public.snapshot_checklist_work_centre()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
DECLARE
  template_centre uuid;
  template_machine uuid;
  machine_centre uuid;
  expected_centre uuid;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.work_centre_id IS DISTINCT FROM OLD.work_centre_id
       OR NEW.template_id IS DISTINCT FROM OLD.template_id
       OR NEW.machine_id IS DISTINCT FROM OLD.machine_id THEN
      RAISE EXCEPTION 'Checklist ownership, template and machine are immutable'
        USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;

  SELECT work_centre_id, machine_id INTO template_centre, template_machine
  FROM public.checklist_templates WHERE id = NEW.template_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Checklist template is not accessible' USING ERRCODE = '42501';
  END IF;
  SELECT work_centre_id INTO machine_centre
  FROM public.machines WHERE id = NEW.machine_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Machine is not accessible' USING ERRCODE = '42501';
  END IF;

  -- Keep legacy schedules usable even where current assignments conflict.
  -- Such runs are unknown until the configuration is explicitly reconciled.
  expected_centre := CASE
    WHEN (template_machine IS NULL OR template_machine = NEW.machine_id)
      AND template_centre = machine_centre THEN template_centre
    ELSE NULL END;
  IF TG_WHEN = 'AFTER' THEN
    IF NEW.work_centre_id IS DISTINCT FROM expected_centre THEN
      RAISE EXCEPTION 'Checklist work-centre snapshot was altered' USING ERRCODE = '23514';
    END IF;
  ELSE
    NEW.work_centre_id := expected_centre;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER checklist_run_work_centre_snapshot
  BEFORE INSERT ON public.checklist_runs
  FOR EACH ROW EXECUTE FUNCTION public.snapshot_checklist_work_centre();
CREATE TRIGGER checklist_run_work_centre_guard
  AFTER INSERT OR UPDATE ON public.checklist_runs
  FOR EACH ROW EXECUTE FUNCTION public.snapshot_checklist_work_centre();

CREATE FUNCTION public.snapshot_obligation_work_centre()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
DECLARE expected_centre uuid;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.work_centre_id IS DISTINCT FROM OLD.work_centre_id
       OR NEW.template_id IS DISTINCT FROM OLD.template_id
       OR NEW.machine_id IS DISTINCT FROM OLD.machine_id THEN
      RAISE EXCEPTION 'Obligation ownership, template and machine are immutable'
        USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;
  -- Catch-up generation cannot establish the assignment on a past date.
  IF NEW.nominal_date >= (pg_catalog.statement_timestamp() AT TIME ZONE 'Europe/London')::date THEN
    SELECT t.work_centre_id INTO expected_centre
    FROM public.checklist_templates t
    JOIN public.machines m ON m.id = NEW.machine_id
    WHERE t.id = NEW.template_id
      AND t.work_centre_id = m.work_centre_id
      AND (t.machine_id IS NULL OR t.machine_id = m.id);
  END IF;
  IF TG_WHEN = 'AFTER' THEN
    IF NEW.work_centre_id IS DISTINCT FROM expected_centre THEN
      RAISE EXCEPTION 'Obligation work-centre snapshot was altered' USING ERRCODE = '23514';
    END IF;
  ELSE
    NEW.work_centre_id := expected_centre;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER compliance_obligation_work_centre_snapshot
  BEFORE INSERT ON public.compliance_obligations
  FOR EACH ROW EXECUTE FUNCTION public.snapshot_obligation_work_centre();
CREATE TRIGGER compliance_obligation_work_centre_guard
  AFTER INSERT OR UPDATE ON public.compliance_obligations
  FOR EACH ROW EXECUTE FUNCTION public.snapshot_obligation_work_centre();

-- A permissive pre-existing DELETE or TRUNCATE grant must not erase history.
CREATE FUNCTION public.prevent_checklist_history_erasure()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  RAISE EXCEPTION 'Checklist and obligation history cannot be deleted'
    USING ERRCODE = '23514';
END;
$$;
CREATE TRIGGER checklist_runs_no_delete
  BEFORE DELETE ON public.checklist_runs
  FOR EACH ROW EXECUTE FUNCTION public.prevent_checklist_history_erasure();
CREATE TRIGGER checklist_runs_no_truncate
  BEFORE TRUNCATE ON public.checklist_runs
  FOR EACH STATEMENT EXECUTE FUNCTION public.prevent_checklist_history_erasure();
CREATE TRIGGER compliance_obligations_no_delete
  BEFORE DELETE ON public.compliance_obligations
  FOR EACH ROW EXECUTE FUNCTION public.prevent_checklist_history_erasure();
CREATE TRIGGER compliance_obligations_no_truncate
  BEFORE TRUNCATE ON public.compliance_obligations
  FOR EACH STATEMENT EXECUTE FUNCTION public.prevent_checklist_history_erasure();

-- Additional SELECT policies do not grant writes or replace existing policies.
CREATE POLICY "Maintenance can view all machines" ON public.machines
  FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.users WHERE id = (SELECT auth.uid()) AND role::text = 'maintenance'));
CREATE POLICY "Maintenance can view all work centres" ON public.work_centres
  FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.users WHERE id = (SELECT auth.uid()) AND role::text = 'maintenance'));

COMMIT;
