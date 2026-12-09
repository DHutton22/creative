-- CREATIVE COMPOSITES: AUTHENTICATED COMPLETION FUNCTION CANDIDATE
-- REVIEW ONLY. DO NOT EXECUTE IN PRODUCTION OR TEST DB UNTIL APPROVED.
-- Requires the *approved* checklist_obligations and checklist_runs.obligation_id migration.
-- This is a design candidate, not a deployable migration. Intentionally commented out.
-- PostgreSQL functions run atomically within the caller transaction.
-- A production implementation MUST be reviewed for exact table/column and RLS behavior.

/*
CREATE OR REPLACE FUNCTION public.complete_checklist_run_with_compliance(
  p_run_id uuid,
  p_status text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $function$
DECLARE
  v_actor uuid := (SELECT auth.uid());
  v_run public.checklist_runs%ROWTYPE;
  v_obligation public.checklist_obligations%ROWTYPE;
  v_now timestamptz;
  v_allowed boolean;
BEGIN
  IF v_actor IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE='28000'; END IF;
  IF p_status NOT IN ('completed','aborted','in_progress') OR p_status IS NULL THEN
    RAISE EXCEPTION 'Invalid status' USING ERRCODE='22023';
  END IF;

  SELECT * INTO v_run FROM public.checklist_runs WHERE id=p_run_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Run not found or inaccessible' USING ERRCODE='42501'; END IF;
  -- IMPORTANT: Verify the actual production policy for supervisor completion.
  v_allowed := v_run.user_id=v_actor OR
    (SELECT public.get_user_role(v_actor)::text IN ('admin','supervisor'));
  IF NOT coalesce(v_allowed,false) THEN RAISE EXCEPTION 'Forbidden' USING ERRCODE='42501'; END IF;

  IF v_run.status IN ('completed','aborted') THEN
    IF v_run.status=p_status THEN
      RETURN jsonb_build_object('run',to_jsonb(v_run));
    END IF;
    RAISE EXCEPTION 'Run already terminal' USING ERRCODE='23514';
  END IF;

  IF p_status='in_progress' THEN
    RETURN jsonb_build_object('run',to_jsonb(v_run));
  END IF;

  v_now := clock_timestamp();
  -- Never accept due date or obligation ID from the browser.
  -- A run may be unscheduled: in that case update run only.
  IF v_run.obligation_id IS NOT NULL THEN
    SELECT * INTO v_obligation FROM public.checklist_obligations
      WHERE id=v_run.obligation_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Linked obligation missing'; END IF;
    IF v_obligation.template_id<>v_run.template_id OR v_obligation.machine_id<>v_run.machine_id THEN
      RAISE EXCEPTION 'Obligation mismatch';
    END IF;
    IF v_obligation.status <> 'outstanding' THEN RAISE EXCEPTION 'Obligation not open'; END IF;
    IF EXISTS (SELECT 1 FROM public.checklist_obligations
      WHERE completed_run_id=v_run.id AND id<>v_obligation.id) THEN
      RAISE EXCEPTION 'Run linked to another obligation';
    END IF;
  END IF;

  UPDATE public.checklist_runs
    SET status=p_status,completed_at=v_now
    WHERE id=v_run.id RETURNING * INTO v_run;

  IF p_status='completed' AND v_run.obligation_id IS NOT NULL THEN
    UPDATE public.checklist_obligations
      SET completed_run_id=v_run.id,completed_at=v_now,
          status=CASE WHEN v_now<=due_at THEN 'completed_on_time' ELSE 'completed_late' END,
          updated_at=v_now
      WHERE id=v_run.obligation_id;
    -- A separate, approved append-only audit mechanism must record this link.
  END IF;
  -- Aborted runs are never counted as completed.
  RETURN jsonb_build_object('run',to_jsonb(v_run));
END;
$function$;
*/

-- SECURITY REVIEW REQUIRED:
-- 1. SECURITY INVOKER cannot write obligation rows if operator RLS denies updates.
--    Prefer a narrowly scoped, audited SECURITY DEFINER function with explicit
--    verified caller checks and fixed search_path, or a dedicated trusted backend.
-- 2. The existing production get_user_role signature, ownership and grants must be checked.
-- 3. Add audit event creation in the same transaction.
-- 4. Verify that all completions have a deterministic obligation association
--    before using this function; do not infer an occurrence from client dueDate.
-- 5. Test concurrent start/completion, retries, aborts and unscheduled runs.
-- 6. Ensure response shape matches the Next.js route and all existing RLS.
-- DO NOT GRANT EXECUTE OR ENABLE COMPLIANCE_COMPLETION_RPC_ENABLED.
