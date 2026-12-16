-- Creative Composites compliance ledger and runtime.
-- Validate against Supabase Local first; never run against production without
-- an approved backup, catalog review, and isolated rehearsal.
BEGIN;

DO $$
BEGIN
  IF to_regclass('public.users') IS NULL
     OR to_regclass('public.machines') IS NULL
     OR to_regclass('public.checklist_templates') IS NULL
     OR to_regclass('public.checklist_runs') IS NULL
     OR to_regclass('public.checklist_answers') IS NULL THEN
    RAISE EXCEPTION 'Required checklist tables are missing';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'checklist_runs' AND column_name = 'due_date'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'checklist_templates' AND column_name = 'json_definition'
  ) THEN
    RAISE EXCEPTION 'Required checklist due-date or definition columns are missing';
  END IF;
END
$$;

CREATE EXTENSION IF NOT EXISTS btree_gist;

ALTER TABLE public.checklist_answers
  ADD COLUMN IF NOT EXISTS photo_url text;

CREATE TABLE IF NOT EXISTS public.compliance_schedule_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  template_id uuid NOT NULL REFERENCES public.checklist_templates(id) ON DELETE RESTRICT,
  version integer NOT NULL CHECK (version > 0),
  frequency text NOT NULL CHECK (frequency IN ('daily', 'weekly')),
  schedule_mode text NOT NULL DEFAULT 'fixed_schedule'
    CHECK (schedule_mode IN ('fixed_schedule', 'previous_completion')),
  anchor_date date NOT NULL,
  due_local_time time NOT NULL,
  operating_weekdays smallint[] NOT NULL DEFAULT ARRAY[1, 2, 3, 4, 5]::smallint[],
  effective_from date NOT NULL,
  effective_until date,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (template_id, version),
  UNIQUE (id, template_id),
  CHECK (effective_until IS NULL OR effective_until >= effective_from),
  CHECK (
    (frequency = 'daily' AND schedule_mode = 'fixed_schedule')
    OR (frequency = 'weekly' AND schedule_mode = 'previous_completion')
  ),
  CHECK (
    cardinality(operating_weekdays) > 0
    AND operating_weekdays <@ ARRAY[1, 2, 3, 4, 5, 6, 7]::smallint[]
  )
);

CREATE TABLE IF NOT EXISTS public.compliance_schedule_machines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  schedule_version_id uuid NOT NULL
    REFERENCES public.compliance_schedule_versions(id) ON DELETE RESTRICT,
  machine_id uuid NOT NULL REFERENCES public.machines(id) ON DELETE RESTRICT,
  effective_from date NOT NULL,
  effective_until date,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (id, schedule_version_id, machine_id),
  CHECK (effective_until IS NULL OR effective_until >= effective_from)
);

CREATE TABLE IF NOT EXISTS public.compliance_obligations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  schedule_version_id uuid NOT NULL,
  template_id uuid NOT NULL,
  schedule_machine_id uuid NOT NULL,
  machine_id uuid NOT NULL,
  occurrence_key text NOT NULL CHECK (length(btrim(occurrence_key)) > 0),
  nominal_date date NOT NULL,
  due_at timestamptz NOT NULL,
  status text NOT NULL DEFAULT 'outstanding'
    CHECK (status IN ('outstanding', 'completed_on_time', 'completed_late', 'excluded', 'resolved')),
  completed_at timestamptz,
  completed_run_id uuid REFERENCES public.checklist_runs(id) ON DELETE SET NULL,
  decision_reason text,
  decided_by uuid REFERENCES public.users(id) ON DELETE RESTRICT,
  decided_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (schedule_version_id, template_id)
    REFERENCES public.compliance_schedule_versions(id, template_id) ON DELETE RESTRICT,
  FOREIGN KEY (schedule_machine_id, schedule_version_id, machine_id)
    REFERENCES public.compliance_schedule_machines(id, schedule_version_id, machine_id) ON DELETE RESTRICT,
  UNIQUE (schedule_version_id, machine_id, occurrence_key),
  CHECK (status NOT IN ('completed_on_time', 'completed_late') OR completed_at IS NOT NULL),
  CHECK (
    status NOT IN ('excluded', 'resolved')
    OR (
      decided_at IS NOT NULL AND decided_by IS NOT NULL
      AND length(btrim(coalesce(decision_reason, ''))) > 0
    )
  )
);

CREATE TABLE IF NOT EXISTS public.compliance_obligation_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  obligation_id uuid NOT NULL
    REFERENCES public.compliance_obligations(id) ON DELETE RESTRICT,
  action text NOT NULL,
  reason text,
  actor_id uuid REFERENCES public.users(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.compliance_schedule_versions
  ADD COLUMN IF NOT EXISTS schedule_mode text NOT NULL DEFAULT 'fixed_schedule',
  ADD COLUMN IF NOT EXISTS operating_weekdays smallint[] NOT NULL DEFAULT ARRAY[1, 2, 3, 4, 5]::smallint[];
ALTER TABLE public.compliance_obligations
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE public.checklist_runs
  ADD COLUMN IF NOT EXISTS obligation_id uuid
    REFERENCES public.compliance_obligations(id) ON DELETE RESTRICT;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint
    WHERE conrelid = 'public.compliance_schedule_versions'::regclass
      AND conname = 'compliance_schedule_versions_no_overlap'
  ) THEN
    ALTER TABLE public.compliance_schedule_versions
      ADD CONSTRAINT compliance_schedule_versions_no_overlap
      EXCLUDE USING gist (
        template_id WITH =,
        daterange(effective_from, effective_until, '[]') WITH &&
      );
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint
    WHERE conrelid = 'public.compliance_schedule_machines'::regclass
      AND conname = 'compliance_schedule_machines_no_overlap'
  ) THEN
    ALTER TABLE public.compliance_schedule_machines
      ADD CONSTRAINT compliance_schedule_machines_no_overlap
      EXCLUDE USING gist (
        schedule_version_id WITH =,
        machine_id WITH =,
        daterange(effective_from, effective_until, '[]') WITH &&
      );
  END IF;
END
$$;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM public.compliance_schedule_versions
    WHERE (frequency = 'daily' AND schedule_mode <> 'fixed_schedule')
       OR (frequency = 'weekly' AND schedule_mode <> 'previous_completion')
       OR frequency NOT IN ('daily', 'weekly')
       OR cardinality(operating_weekdays) = 0
       OR NOT (operating_weekdays <@ ARRAY[1, 2, 3, 4, 5, 6, 7]::smallint[])
  ) THEN
    RAISE EXCEPTION 'Compliance schedules contain unsupported modes or weekdays';
  END IF;
END
$$;

CREATE UNIQUE INDEX IF NOT EXISTS compliance_obligation_occurrence_unique
  ON public.compliance_obligations(schedule_version_id, machine_id, occurrence_key);
CREATE UNIQUE INDEX IF NOT EXISTS compliance_one_active_claim
  ON public.checklist_runs(obligation_id)
  WHERE obligation_id IS NOT NULL AND status IN ('in_progress', 'completed');
CREATE INDEX IF NOT EXISTS compliance_obligations_due_idx
  ON public.compliance_obligations(due_at, status);
CREATE INDEX IF NOT EXISTS compliance_obligations_machine_idx
  ON public.compliance_obligations(machine_id, due_at);
-- Production's events table records its timestamp in recorded_at; the repo
-- fixtures use created_at. Index whichever the existing table actually has.
DO $$
DECLARE
  ts_col text;
BEGIN
  SELECT column_name INTO ts_col
  FROM information_schema.columns
  WHERE table_schema = 'public'
    AND table_name = 'compliance_obligation_events'
    AND column_name IN ('recorded_at', 'created_at')
  ORDER BY (column_name = 'recorded_at') DESC
  LIMIT 1;
  IF ts_col IS NULL THEN
    RAISE EXCEPTION 'compliance_obligation_events has neither recorded_at nor created_at';
  END IF;
  EXECUTE pg_catalog.format(
    'CREATE INDEX IF NOT EXISTS compliance_events_obligation_idx ON public.compliance_obligation_events(obligation_id, %I)',
    ts_col);
END
$$;

ALTER TABLE public.compliance_schedule_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.compliance_schedule_machines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.compliance_obligations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.compliance_obligation_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.compliance_schedule_versions,
  public.compliance_schedule_machines,
  public.compliance_obligations,
  public.compliance_obligation_events FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.compliance_obligations TO service_role;

CREATE OR REPLACE FUNCTION public.generate_compliance_obligations(p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  schedule record;
  occurrence_date date;
  inserted_count integer;
  total_inserted integer := 0;
BEGIN
  IF (SELECT auth.role()) IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'Service role required' USING ERRCODE = '42501';
  END IF;
  IF p_from IS NULL OR p_to IS NULL OR p_to < p_from OR p_to - p_from > 31 THEN
    RAISE EXCEPTION 'Invalid generation range' USING ERRCODE = '22023';
  END IF;

  FOR schedule IN
    SELECT version.*, assignment.id AS assignment_id, assignment.machine_id,
           assignment.effective_from AS machine_from,
           assignment.effective_until AS machine_until
    FROM public.compliance_schedule_versions AS version
    JOIN public.compliance_schedule_machines AS assignment
      ON assignment.schedule_version_id = version.id
  LOOP
    IF schedule.frequency = 'weekly' AND schedule.schedule_mode = 'previous_completion' THEN
      occurrence_date := greatest(schedule.anchor_date, schedule.effective_from, schedule.machine_from);
      IF occurrence_date <= p_to
         AND (schedule.effective_until IS NULL OR occurrence_date <= schedule.effective_until)
         AND (schedule.machine_until IS NULL OR occurrence_date <= schedule.machine_until)
         AND NOT EXISTS (
           SELECT 1 FROM public.compliance_obligations AS existing
           WHERE existing.schedule_machine_id = schedule.assignment_id
         ) THEN
        INSERT INTO public.compliance_obligations (
          schedule_version_id, template_id, schedule_machine_id, machine_id,
          occurrence_key, nominal_date, due_at
        )
        VALUES (
          schedule.id, schedule.template_id, schedule.assignment_id, schedule.machine_id,
          schedule.id::text || ':' || schedule.machine_id::text || ':' || occurrence_date::text,
          occurrence_date,
          (occurrence_date::timestamp + schedule.due_local_time) AT TIME ZONE 'Europe/London'
        )
        ON CONFLICT (schedule_version_id, machine_id, occurrence_key) DO NOTHING;
        GET DIAGNOSTICS inserted_count = ROW_COUNT;
        total_inserted := total_inserted + inserted_count;
      END IF;
      CONTINUE;
    END IF;

    FOR occurrence_date IN
      SELECT generated_day::date
      FROM pg_catalog.generate_series(
        p_from::timestamp,
        p_to::timestamp,
        interval '1 day'
      ) AS days(generated_day)
    LOOP
      IF occurrence_date < schedule.anchor_date
         OR occurrence_date < schedule.effective_from
         OR occurrence_date < schedule.machine_from
         OR (schedule.effective_until IS NOT NULL AND occurrence_date > schedule.effective_until)
         OR (schedule.machine_until IS NOT NULL AND occurrence_date > schedule.machine_until) THEN
        CONTINUE;
      END IF;

      IF schedule.frequency = 'daily'
         AND schedule.schedule_mode = 'fixed_schedule' THEN
        IF NOT (EXTRACT(ISODOW FROM occurrence_date)::smallint = ANY(schedule.operating_weekdays)) THEN
          CONTINUE;
        END IF;
      ELSE
        CONTINUE;
      END IF;

      INSERT INTO public.compliance_obligations (
        schedule_version_id, template_id, schedule_machine_id, machine_id,
        occurrence_key, nominal_date, due_at
      )
      VALUES (
        schedule.id, schedule.template_id, schedule.assignment_id, schedule.machine_id,
        schedule.id::text || ':' || schedule.machine_id::text || ':' || occurrence_date::text,
        occurrence_date,
        (occurrence_date::timestamp + schedule.due_local_time) AT TIME ZONE 'Europe/London'
      )
      ON CONFLICT (schedule_version_id, machine_id, occurrence_key) DO NOTHING;
      GET DIAGNOSTICS inserted_count = ROW_COUNT;
      total_inserted := total_inserted + inserted_count;
    END LOOP;
  END LOOP;

  RETURN total_inserted;
END
$function$;
REVOKE ALL ON FUNCTION public.generate_compliance_obligations(date, date)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.generate_compliance_obligations(date, date) TO service_role;

CREATE OR REPLACE FUNCTION public.claim_checklist_run_obligation(p_run_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  actor_id uuid := (SELECT auth.uid());
  run_row public.checklist_runs%ROWTYPE;
  run_local_date date;
  claimed_obligation uuid;
  obligation_due_at timestamptz;
BEGIN
  IF actor_id IS NULL OR (SELECT auth.role()) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO run_row
  FROM public.checklist_runs
  WHERE id = p_run_id
  FOR UPDATE;
  IF NOT FOUND OR run_row.user_id IS DISTINCT FROM actor_id
     OR run_row.status::text <> 'in_progress' THEN
    RAISE EXCEPTION 'Run is not owned by caller or is not in progress' USING ERRCODE = '42501';
  END IF;
  IF run_row.obligation_id IS NOT NULL THEN
    RETURN;
  END IF;
  run_local_date := (pg_catalog.clock_timestamp() AT TIME ZONE 'Europe/London')::date;
  IF (run_row.started_at AT TIME ZONE 'Europe/London')::date <> run_local_date THEN
    RETURN;
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(run_row.template_id::text || ':' || run_row.machine_id::text, 0)
  );
  SELECT obligation.id, obligation.due_at
  INTO claimed_obligation, obligation_due_at
  FROM public.compliance_obligations AS obligation
  JOIN public.compliance_schedule_versions AS schedule
    ON schedule.id = obligation.schedule_version_id
  WHERE obligation.template_id = run_row.template_id
    AND obligation.machine_id = run_row.machine_id
    AND obligation.status = 'outstanding'
    AND (
      (schedule.frequency = 'daily' AND obligation.nominal_date = run_local_date)
      OR (
        schedule.frequency = 'weekly'
        AND schedule.schedule_mode = 'previous_completion'
        AND (
          obligation.nominal_date <= run_local_date
          OR EXISTS (
            SELECT 1 FROM public.compliance_obligations AS previous
            WHERE previous.schedule_machine_id = obligation.schedule_machine_id
              AND previous.status IN ('completed_on_time', 'completed_late')
              AND previous.completed_at IS NOT NULL
              AND (previous.completed_at AT TIME ZONE 'Europe/London')::date < run_local_date
              AND (previous.completed_at AT TIME ZONE 'Europe/London')::date + 7 = obligation.nominal_date
          )
        )
      )
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.checklist_runs AS existing_run
      WHERE existing_run.obligation_id = obligation.id
        AND existing_run.status IN ('in_progress', 'completed')
    )
  ORDER BY obligation.due_at, obligation.id
  LIMIT 1
  FOR UPDATE OF obligation;

  IF claimed_obligation IS NOT NULL THEN
    UPDATE public.checklist_runs
    SET obligation_id = claimed_obligation, due_date = obligation_due_at
    WHERE id = run_row.id;
  END IF;
END
$function$;
REVOKE ALL ON FUNCTION public.claim_checklist_run_obligation(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_checklist_run_obligation(uuid) TO authenticated;

DROP FUNCTION IF EXISTS public.start_checklist_run_with_compliance(uuid, uuid, text);
CREATE OR REPLACE FUNCTION public.start_checklist_run_with_compliance(
  p_template_id uuid,
  p_machine_id uuid,
  p_job_number text DEFAULT NULL,
  p_due_date timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $function$
DECLARE
  actor_id uuid := (SELECT auth.uid());
  new_run_id uuid;
BEGIN
  IF actor_id IS NULL OR (SELECT auth.role()) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  INSERT INTO public.checklist_runs (
    template_id, machine_id, user_id, status, started_at, due_date, job_number
  )
  VALUES (
    p_template_id, p_machine_id, actor_id, 'in_progress',
    pg_catalog.clock_timestamp(), p_due_date, p_job_number
  )
  RETURNING id INTO new_run_id;
  PERFORM public.claim_checklist_run_obligation(new_run_id);
  RETURN pg_catalog.jsonb_build_object('runId', new_run_id);
END
$function$;
REVOKE ALL ON FUNCTION public.start_checklist_run_with_compliance(uuid, uuid, text, timestamptz)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.start_checklist_run_with_compliance(uuid, uuid, text, timestamptz)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.complete_checklist_run_with_compliance(
  p_run_id uuid,
  p_status text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  actor_id uuid := (SELECT auth.uid());
  actor_role text;
  run_row public.checklist_runs%ROWTYPE;
  obligation public.compliance_obligations%ROWTYPE;
  schedule public.compliance_schedule_versions%ROWTYPE;
  template_definition jsonb;
  section jsonb;
  item jsonb;
  answer_value jsonb;
  answer_photo text;
  finished_at timestamptz;
  next_date date;
  next_due_at timestamptz;
BEGIN
  IF actor_id IS NULL OR (SELECT auth.role()) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_status IS NULL OR p_status NOT IN ('completed', 'aborted', 'in_progress') THEN
    RAISE EXCEPTION 'Invalid run status' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO run_row
  FROM public.checklist_runs
  WHERE id = p_run_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Run not found' USING ERRCODE = '42501';
  END IF;

  SELECT profile.role::text INTO actor_role
  FROM public.users AS profile
  WHERE profile.id = actor_id;
  IF run_row.user_id IS DISTINCT FROM actor_id
     AND coalesce(actor_role, '') NOT IN ('admin', 'supervisor') THEN
    RAISE EXCEPTION 'Run is not owned by caller' USING ERRCODE = '42501';
  END IF;

  IF run_row.status IN ('completed', 'aborted') THEN
    IF run_row.status::text = p_status THEN
      RETURN pg_catalog.jsonb_build_object('run', pg_catalog.to_jsonb(run_row));
    END IF;
    RAISE EXCEPTION 'Run is already terminal' USING ERRCODE = '23514';
  END IF;
  IF run_row.status::text <> 'in_progress' THEN
    RAISE EXCEPTION 'Run cannot be completed from its current status' USING ERRCODE = '23514';
  END IF;
  IF p_status = 'in_progress' THEN
    RETURN pg_catalog.jsonb_build_object('run', pg_catalog.to_jsonb(run_row));
  END IF;

  IF p_status = 'completed' THEN
    SELECT template.json_definition INTO template_definition
    FROM public.checklist_templates AS template
    WHERE template.id = run_row.template_id;

    FOR section IN
      SELECT section_value
      FROM pg_catalog.jsonb_array_elements(
        coalesce(template_definition -> 'sections', '[]'::jsonb)
      ) AS sections(section_value)
    LOOP
      FOR item IN
        SELECT item_value
        FROM pg_catalog.jsonb_array_elements(
          coalesce(section -> 'items', '[]'::jsonb)
        ) AS items(item_value)
      LOOP
        IF coalesce((item ->> 'required')::boolean, false)
           OR coalesce((item ->> 'photoRequired')::boolean, false) THEN
          IF nullif(item ->> 'id', '') IS NULL THEN
            RAISE EXCEPTION 'Required checklist item or photograph has no id' USING ERRCODE = '23514';
          END IF;
          SELECT answer.value, answer.photo_url
          INTO answer_value, answer_photo
          FROM public.checklist_answers AS answer
          WHERE answer.run_id = run_row.id
            AND answer.section_id = section ->> 'id'
            AND answer.item_id = item ->> 'id';
          IF coalesce((item ->> 'required')::boolean, false)
             AND (
               NOT FOUND
               OR answer_value IS NULL
               OR answer_value = 'null'::jsonb
               OR (jsonb_typeof(answer_value) = 'string'
                   AND length(btrim(answer_value #>> '{}')) = 0)
               OR (item ->> 'type' = 'yes_no' AND jsonb_typeof(answer_value) <> 'boolean')
               OR (item ->> 'type' = 'numeric' AND jsonb_typeof(answer_value) <> 'number')
               OR (item ->> 'type' = 'text' AND jsonb_typeof(answer_value) <> 'string')
             ) THEN
            RAISE EXCEPTION 'Required checklist answer is missing' USING ERRCODE = '23514';
          END IF;
          IF coalesce((item ->> 'photoRequired')::boolean, false)
             AND nullif(btrim(answer_photo), '') IS NULL THEN
            RAISE EXCEPTION 'Required checklist photograph is missing' USING ERRCODE = '23514';
          END IF;
        END IF;
      END LOOP;
    END LOOP;
  END IF;

  IF run_row.obligation_id IS NOT NULL THEN
    SELECT * INTO obligation
    FROM public.compliance_obligations
    WHERE id = run_row.obligation_id
    FOR UPDATE;
    IF NOT FOUND
       OR obligation.template_id IS DISTINCT FROM run_row.template_id
       OR obligation.machine_id IS DISTINCT FROM run_row.machine_id
       OR obligation.status <> 'outstanding' THEN
      RAISE EXCEPTION 'Run obligation does not match an outstanding occurrence' USING ERRCODE = '23514';
    END IF;
  END IF;

  finished_at := pg_catalog.clock_timestamp();
  UPDATE public.checklist_runs
  SET status = p_status::public.run_status, completed_at = finished_at
  WHERE id = run_row.id
  RETURNING * INTO run_row;

  IF p_status = 'completed' AND run_row.obligation_id IS NOT NULL THEN
    UPDATE public.compliance_obligations
    SET completed_run_id = run_row.id,
        completed_at = finished_at,
        status = CASE WHEN finished_at <= due_at
          THEN 'completed_on_time' ELSE 'completed_late' END,
        updated_at = finished_at
    WHERE id = run_row.obligation_id;

    INSERT INTO public.compliance_obligation_events (
      obligation_id, action, reason, actor_id
    )
    VALUES (
      run_row.obligation_id, 'completion_linked',
      'Authenticated checklist completion', actor_id
    );

    SELECT * INTO schedule
    FROM public.compliance_schedule_versions
    WHERE id = obligation.schedule_version_id;
    IF schedule.frequency = 'weekly'
       AND schedule.schedule_mode = 'previous_completion' THEN
      next_date := (finished_at AT TIME ZONE 'Europe/London')::date + 7;
      next_due_at := (next_date::timestamp + schedule.due_local_time) AT TIME ZONE 'Europe/London';
      IF next_date >= schedule.effective_from
         AND (schedule.effective_until IS NULL OR next_date <= schedule.effective_until)
         AND EXISTS (
           SELECT 1 FROM public.compliance_schedule_machines AS assignment
           WHERE assignment.id = obligation.schedule_machine_id
             AND assignment.effective_from <= next_date
             AND (assignment.effective_until IS NULL OR assignment.effective_until >= next_date)
         ) THEN
        INSERT INTO public.compliance_obligations (
          schedule_version_id, template_id, schedule_machine_id, machine_id,
          occurrence_key, nominal_date, due_at
        )
        VALUES (
          schedule.id, obligation.template_id, obligation.schedule_machine_id,
          obligation.machine_id,
          schedule.id::text || ':' || obligation.machine_id::text || ':' || next_date::text,
          next_date, next_due_at
        )
        ON CONFLICT (schedule_version_id, machine_id, occurrence_key) DO NOTHING;
      END IF;
    END IF;
  ELSIF p_status = 'aborted' AND run_row.obligation_id IS NOT NULL THEN
    INSERT INTO public.compliance_obligation_events (
      obligation_id, action, reason, actor_id
    )
    VALUES (run_row.obligation_id, 'run_aborted', 'Checklist run aborted', actor_id);
  END IF;

  RETURN pg_catalog.jsonb_build_object('run', pg_catalog.to_jsonb(run_row));
END
$function$;
REVOKE ALL ON FUNCTION public.complete_checklist_run_with_compliance(uuid, text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.complete_checklist_run_with_compliance(uuid, text)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.guard_compliance_run_write()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  IF current_user IN ('authenticated', 'anon') THEN
    IF TG_OP = 'INSERT' AND NEW.obligation_id IS NOT NULL THEN
      RAISE EXCEPTION 'Obligations must be claimed by the compliance runtime' USING ERRCODE = '42501';
    ELSIF TG_OP = 'DELETE' AND OLD.obligation_id IS NOT NULL THEN
      RAISE EXCEPTION 'A linked checklist run cannot be deleted' USING ERRCODE = '42501';
    ELSIF TG_OP = 'UPDATE' AND (
      NEW.obligation_id IS DISTINCT FROM OLD.obligation_id
      OR (
        OLD.obligation_id IS NOT NULL AND (
          NEW.status IS DISTINCT FROM OLD.status
          OR NEW.completed_at IS DISTINCT FROM OLD.completed_at
          OR NEW.started_at IS DISTINCT FROM OLD.started_at
          OR NEW.due_date IS DISTINCT FROM OLD.due_date
          OR NEW.template_id IS DISTINCT FROM OLD.template_id
          OR NEW.machine_id IS DISTINCT FROM OLD.machine_id
          OR NEW.user_id IS DISTINCT FROM OLD.user_id
        )
      )
    ) THEN
      RAISE EXCEPTION 'Linked checklist status must be changed by the compliance runtime' USING ERRCODE = '42501';
    END IF;
  END IF;
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END
$function$;
DROP TRIGGER IF EXISTS compliance_guard_run_write ON public.checklist_runs;
CREATE TRIGGER compliance_guard_run_write
BEFORE INSERT OR UPDATE OR DELETE ON public.checklist_runs
FOR EACH ROW EXECUTE FUNCTION public.guard_compliance_run_write();

CREATE OR REPLACE FUNCTION public.guard_compliance_answer_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  candidate_run_id uuid;
  run_row public.checklist_runs%ROWTYPE;
BEGIN
  FOR candidate_run_id IN
    SELECT DISTINCT run_id
    FROM pg_catalog.unnest(
      CASE TG_OP
        WHEN 'INSERT' THEN ARRAY[NEW.run_id]
        WHEN 'DELETE' THEN ARRAY[OLD.run_id]
        ELSE ARRAY[OLD.run_id, NEW.run_id]
      END
    ) AS runs(run_id)
  LOOP
    SELECT * INTO run_row FROM public.checklist_runs
    WHERE id = candidate_run_id FOR UPDATE;
    IF FOUND AND run_row.obligation_id IS NOT NULL
       AND run_row.status::text <> 'in_progress' THEN
      RAISE EXCEPTION 'Answers for a closed compliance run cannot be changed' USING ERRCODE = '23514';
    END IF;
  END LOOP;
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END
$function$;
DROP TRIGGER IF EXISTS compliance_guard_answer_write ON public.checklist_answers;
CREATE TRIGGER compliance_guard_answer_write
BEFORE INSERT OR UPDATE OR DELETE ON public.checklist_answers
FOR EACH ROW EXECUTE FUNCTION public.guard_compliance_answer_write();

COMMIT;
