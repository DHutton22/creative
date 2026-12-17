-- Incident-only fallback after pausing writers and rolling back the application.
-- Preserves all existing snapshots and forces new snapshots to Unknown.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE FUNCTION public.unknown_work_centre_snapshot()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  IF TG_WHEN = 'BEFORE' THEN
    NEW.work_centre_id := NULL;
  ELSIF NEW.work_centre_id IS NOT NULL THEN
    RAISE EXCEPTION 'New ownership must be Unknown during rollback' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER checklist_run_work_centre_snapshot ON public.checklist_runs;
DROP TRIGGER checklist_run_work_centre_guard ON public.checklist_runs;
CREATE TRIGGER checklist_run_work_centre_unknown
  BEFORE INSERT ON public.checklist_runs
  FOR EACH ROW EXECUTE FUNCTION public.unknown_work_centre_snapshot();
CREATE TRIGGER checklist_run_work_centre_unknown_guard
  AFTER INSERT ON public.checklist_runs
  FOR EACH ROW EXECUTE FUNCTION public.unknown_work_centre_snapshot();
CREATE TRIGGER checklist_run_work_centre_guard
  AFTER UPDATE ON public.checklist_runs
  FOR EACH ROW EXECUTE FUNCTION public.snapshot_checklist_work_centre();

DROP TRIGGER compliance_obligation_work_centre_snapshot ON public.compliance_obligations;
DROP TRIGGER compliance_obligation_work_centre_guard ON public.compliance_obligations;
CREATE TRIGGER compliance_obligation_work_centre_unknown
  BEFORE INSERT ON public.compliance_obligations
  FOR EACH ROW EXECUTE FUNCTION public.unknown_work_centre_snapshot();
CREATE TRIGGER compliance_obligation_work_centre_unknown_guard
  AFTER INSERT ON public.compliance_obligations
  FOR EACH ROW EXECUTE FUNCTION public.unknown_work_centre_snapshot();
CREATE TRIGGER compliance_obligation_work_centre_guard
  AFTER UPDATE ON public.compliance_obligations
  FOR EACH ROW EXECUTE FUNCTION public.snapshot_obligation_work_centre();
COMMIT;
