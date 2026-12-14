-- ============================================================
-- CREATIVE COMPOSITES
-- COMPLIANCE RELEASE MIGRATION  (canonical - the single source of truth)
--
-- Branch: release/compliance-live
--
-- Validated first against an isolated Supabase Local database by
-- supabase/tests/run-functional-test.sh. DO NOT run this against
-- production until the deployment checklist in docs/RELEASE.md is complete.
--
-- Everything is one transaction: if any statement fails, nothing is applied.
-- It is idempotent (CREATE OR REPLACE / IF NOT EXISTS) and ADDITIVE ONLY:
-- it creates one index and four functions. It does not alter or delete
-- any table, column, row or existing policy.
--
-- Functions created
--   generate_compliance_obligations(date,date)        service_role only
--   start_checklist_run_with_compliance(...)          authenticated
--   complete_checklist_run_with_compliance(uuid,text) authenticated
--   compliance_ensure_weekly_chain(uuid,date)         internal (owner only)
--   compliance_missing_required_items(uuid)           internal (owner only)
--
-- Authorization mirrors the existing checklist_runs RLS in supabase/schema.sql:
--   * any authenticated, provisioned user may start a run
--   * only the run's owner, or an admin/supervisor, may update/complete it
-- The start/complete functions are SECURITY DEFINER only because the
-- compliance tables are deliberately closed to browser roles; every caller
-- check is made explicitly inside the function.
-- ============================================================

BEGIN;

-- ============================================================
-- 1. PREFLIGHT: fail fast, with a complete list, before changing anything
-- ============================================================
DO $preflight$
DECLARE
    v_missing text[] := ARRAY[]::text[];
    v_item record;
BEGIN
    FOR v_item IN
        SELECT t AS tbl FROM unnest(ARRAY[
            'users', 'machines', 'checklist_templates', 'checklist_runs',
            'checklist_answers', 'compliance_schedule_versions',
            'compliance_schedule_machines', 'compliance_obligations',
            'compliance_obligation_events'
        ]) AS t
    LOOP
        IF to_regclass('public.' || v_item.tbl) IS NULL THEN
            v_missing := v_missing || ('table public.' || v_item.tbl);
        END IF;
    END LOOP;

    FOR v_item IN
        SELECT * FROM (VALUES
            ('checklist_templates', 'json_definition'),
            ('checklist_templates', 'status'),
            ('checklist_runs', 'obligation_id'),
            ('checklist_runs', 'due_date'),
            ('checklist_answers', 'run_id'),
            ('checklist_answers', 'item_id'),
            ('checklist_answers', 'value'),
            ('checklist_answers', 'photo_url'),
            ('compliance_schedule_versions', 'frequency'),
            ('compliance_schedule_versions', 'schedule_mode'),
            ('compliance_schedule_versions', 'operating_weekdays'),
            ('compliance_schedule_versions', 'due_local_time'),
            ('compliance_obligations', 'status'),
            ('compliance_obligations', 'completed_at'),
            ('compliance_obligations', 'completed_run_id'),
            ('compliance_obligations', 'decided_at'),
            ('compliance_obligations', 'created_at'),
            ('compliance_obligation_events', 'obligation_id'),
            ('compliance_obligation_events', 'action'),
            ('compliance_obligation_events', 'reason'),
            ('compliance_obligation_events', 'actor_id')
        ) AS c(tbl, col)
    LOOP
        IF to_regclass('public.' || v_item.tbl) IS NOT NULL
           AND NOT EXISTS (
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public'
                  AND table_name = v_item.tbl
                  AND column_name = v_item.col
           ) THEN
            v_missing := v_missing || ('column public.' || v_item.tbl || '.' || v_item.col);
        END IF;
    END LOOP;

    IF to_regclass('public.compliance_obligations') IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public.compliance_obligations'::regclass
          AND contype = 'u'
          AND pg_get_constraintdef(oid) LIKE '%schedule_version_id%machine_id%occurrence_key%'
    ) THEN
        v_missing := v_missing ||
            'unique constraint on compliance_obligations(schedule_version_id, machine_id, occurrence_key)';
    END IF;

    IF array_length(v_missing, 1) IS NOT NULL THEN
        RAISE EXCEPTION 'Compliance release preflight failed. Missing: %',
            array_to_string(v_missing, '; ');
    END IF;
END
$preflight$;

-- ============================================================
-- 2. ONE ACTIVE CLAIM PER OBLIGATION
--    A run in progress or completed owns its obligation. An aborted run
--    releases the claim, so the check can be started again.
-- ============================================================
CREATE UNIQUE INDEX IF NOT EXISTS compliance_release_one_active_claim
    ON public.checklist_runs (obligation_id)
    WHERE obligation_id IS NOT NULL AND status IN ('in_progress', 'completed');

-- ============================================================
-- 3. ROLLING WEEKLY CHAIN (internal)
--    A weekly "previous_completion" requirement always has exactly one open
--    obligation. When the open one is completed, the next is due 7 London
--    calendar days later. The chain is also repaired if the last obligation
--    was closed some other way (excluded / resolved), so it can never die
--    silently. Safe to call repeatedly.
-- ============================================================
CREATE OR REPLACE FUNCTION public.compliance_ensure_weekly_chain(
    p_assignment_id uuid,
    p_horizon date
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
    s record;
    last_o record;
    v_next date;
    v_inserted integer := 0;
BEGIN
    SELECT v.id AS version_id, v.template_id, v.due_local_time, v.anchor_date,
           v.effective_from, v.effective_until,
           a.id AS assignment_id, a.machine_id,
           a.effective_from AS machine_from, a.effective_until AS machine_until
    INTO s
    FROM public.compliance_schedule_machines a
    JOIN public.compliance_schedule_versions v ON v.id = a.schedule_version_id
    WHERE a.id = p_assignment_id
      AND v.frequency = 'weekly'
      AND v.schedule_mode = 'previous_completion';

    IF NOT FOUND THEN
        RETURN 0;
    END IF;

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('compliance-weekly:' || p_assignment_id::text, 0));

    -- An open obligation (even an overdue one) means the chain is alive.
    IF EXISTS (
        SELECT 1 FROM public.compliance_obligations
        WHERE schedule_machine_id = p_assignment_id AND status = 'outstanding'
    ) THEN
        RETURN 0;
    END IF;

    SELECT o.completed_at, o.decided_at, o.due_at, o.nominal_date
    INTO last_o
    FROM public.compliance_obligations o
    WHERE o.schedule_machine_id = p_assignment_id
    ORDER BY o.nominal_date DESC, o.created_at DESC
    LIMIT 1;

    IF NOT FOUND THEN
        -- First obligation of the chain.
        v_next := GREATEST(s.anchor_date, s.effective_from, s.machine_from);
        IF v_next > p_horizon THEN
            RETURN 0;
        END IF;
    ELSE
        -- 7 London days after the previous one was closed, and never on or
        -- before the previous nominal date (an obligation closed early must
        -- not collide with its own occurrence key).
        v_next := GREATEST(
            (COALESCE(last_o.completed_at, last_o.decided_at, last_o.due_at)
                AT TIME ZONE 'Europe/London')::date + 7,
            last_o.nominal_date + 1);
    END IF;

    IF v_next < s.effective_from OR v_next < s.machine_from
       OR (s.effective_until IS NOT NULL AND v_next > s.effective_until)
       OR (s.machine_until IS NOT NULL AND v_next > s.machine_until) THEN
        RETURN 0;
    END IF;

    INSERT INTO public.compliance_obligations
        (schedule_version_id, template_id, schedule_machine_id, machine_id,
         occurrence_key, nominal_date, due_at)
    VALUES
        (s.version_id, s.template_id, s.assignment_id, s.machine_id,
         s.version_id::text || ':' || s.machine_id::text || ':' || v_next::text,
         v_next,
         (v_next::timestamp + s.due_local_time) AT TIME ZONE 'Europe/London')
    ON CONFLICT (schedule_version_id, machine_id, occurrence_key) DO NOTHING;

    GET DIAGNOSTICS v_inserted = ROW_COUNT;
    RETURN v_inserted;
END
$fn$;

REVOKE ALL ON FUNCTION public.compliance_ensure_weekly_chain(uuid, date)
    FROM PUBLIC, anon, authenticated, service_role;

-- ============================================================
-- 4. DAILY / WEEKLY OBLIGATION GENERATOR
--    Service role only. Idempotent: safe to re-run for overlapping windows,
--    which is how a missed scheduler run is repaired.
--      daily  + fixed_schedule        one per operating weekday
--      weekly + fixed_schedule        every 7 days from the anchor date
--      weekly + previous_completion   rolling chain (see above)
-- ============================================================
CREATE OR REPLACE FUNCTION public.generate_compliance_obligations(
    p_from date,
    p_to date
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
    s record;
    d date;
    n integer;
    v_total integer := 0;
BEGIN
    IF (SELECT auth.role()) IS DISTINCT FROM 'service_role' THEN
        RAISE EXCEPTION 'Service role required' USING ERRCODE = '42501';
    END IF;
    IF p_from IS NULL OR p_to IS NULL OR p_to < p_from OR p_to - p_from > 31 THEN
        RAISE EXCEPTION 'Invalid generation range' USING ERRCODE = '22023';
    END IF;

    FOR s IN
        SELECT v.id AS version_id, v.template_id, v.frequency, v.schedule_mode,
               v.anchor_date, v.due_local_time, v.operating_weekdays,
               v.effective_from, v.effective_until,
               a.id AS assignment_id, a.machine_id,
               a.effective_from AS machine_from, a.effective_until AS machine_until
        FROM public.compliance_schedule_versions v
        JOIN public.compliance_schedule_machines a ON a.schedule_version_id = v.id
        ORDER BY v.id, a.id
    LOOP
        IF s.frequency = 'weekly' AND s.schedule_mode = 'previous_completion' THEN
            v_total := v_total + public.compliance_ensure_weekly_chain(s.assignment_id, p_to);
            CONTINUE;
        END IF;

        IF NOT (
            (s.frequency = 'daily' AND s.schedule_mode = 'fixed_schedule')
            OR (s.frequency = 'weekly' AND s.schedule_mode = 'fixed_schedule')
        ) THEN
            RAISE WARNING 'compliance: unsupported schedule % (% / %) generates nothing',
                s.version_id, s.frequency, s.schedule_mode;
            CONTINUE;
        END IF;

        FOR d IN
            SELECT g::date
            FROM pg_catalog.generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') AS g
        LOOP
            IF d < s.anchor_date OR d < s.effective_from OR d < s.machine_from
               OR (s.effective_until IS NOT NULL AND d > s.effective_until)
               OR (s.machine_until IS NOT NULL AND d > s.machine_until) THEN
                CONTINUE;
            END IF;

            IF s.frequency = 'daily' THEN
                IF NOT (EXTRACT(ISODOW FROM d)::integer = ANY (s.operating_weekdays)) THEN
                    CONTINUE;
                END IF;
            ELSE
                IF (d - s.anchor_date) % 7 <> 0 THEN
                    CONTINUE;
                END IF;
            END IF;

            INSERT INTO public.compliance_obligations
                (schedule_version_id, template_id, schedule_machine_id, machine_id,
                 occurrence_key, nominal_date, due_at)
            VALUES
                (s.version_id, s.template_id, s.assignment_id, s.machine_id,
                 s.version_id::text || ':' || s.machine_id::text || ':' || d::text,
                 d,
                 (d::timestamp + s.due_local_time) AT TIME ZONE 'Europe/London')
            ON CONFLICT (schedule_version_id, machine_id, occurrence_key) DO NOTHING;

            GET DIAGNOSTICS n = ROW_COUNT;
            v_total := v_total + n;
        END LOOP;
    END LOOP;

    RETURN v_total;
END
$fn$;

REVOKE ALL ON FUNCTION public.generate_compliance_obligations(date, date)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.generate_compliance_obligations(date, date)
    TO service_role;

-- ============================================================
-- 5. REQUIRED-ANSWER CHECK (internal)
--    Mirrors the live run page: every item must be answered unless the
--    template explicitly marks it "required": false, and an item marked
--    "photoRequired": true also needs a photograph. A boolean false and a
--    numeric 0 are valid answers; null and blank text are not.
--    Returns the ids of the items that are still missing.
-- ============================================================
CREATE OR REPLACE FUNCTION public.compliance_missing_required_items(p_run_id uuid)
RETURNS text[]
LANGUAGE sql
STABLE
SET search_path = ''
AS $fn$
    SELECT COALESCE(pg_catalog.array_agg(i.item_id ORDER BY i.sec_ord, i.item_ord), ARRAY[]::text[])
    FROM (
        SELECT item.value ->> 'id' AS item_id,
               item.value AS item,
               sec.ord AS sec_ord,
               item.ord AS item_ord
        FROM public.checklist_runs r
        JOIN public.checklist_templates t ON t.id = r.template_id
        CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
            CASE WHEN pg_catalog.jsonb_typeof(t.json_definition -> 'sections') = 'array'
                 THEN t.json_definition -> 'sections' ELSE '[]'::jsonb END
        ) WITH ORDINALITY AS sec(value, ord)
        CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(
            CASE WHEN pg_catalog.jsonb_typeof(sec.value -> 'items') = 'array'
                 THEN sec.value -> 'items' ELSE '[]'::jsonb END
        ) WITH ORDINALITY AS item(value, ord)
        WHERE r.id = p_run_id
    ) i
    LEFT JOIN public.checklist_answers a
           ON a.run_id = p_run_id AND a.item_id = i.item_id
    WHERE i.item_id IS NOT NULL
      AND (
            ( (i.item -> 'required') IS DISTINCT FROM 'false'::jsonb
              AND ( a.item_id IS NULL
                    OR a.value IS NULL
                    OR a.value = 'null'::jsonb
                    OR (pg_catalog.jsonb_typeof(a.value) = 'string'
                        AND pg_catalog.btrim(a.value #>> '{}') = '') ) )
         OR ( (i.item -> 'photoRequired') = 'true'::jsonb
              AND ( a.item_id IS NULL
                    OR pg_catalog.btrim(COALESCE(a.photo_url, '')) = '' ) )
          )
$fn$;

REVOKE ALL ON FUNCTION public.compliance_missing_required_items(uuid)
    FROM PUBLIC, anon, authenticated, service_role;

-- ============================================================
-- 6. START A CHECKLIST RUN AND CLAIM ITS OBLIGATION (atomic)
--    A run claims at most one outstanding obligation for the same
--    template + machine:
--      daily   obligations  today's (London date)
--      weekly  obligations  the oldest one now due (late is still claimed,
--                           and is reported as completed_late)
--    Otherwise the run is simply unscheduled, exactly as before.
--    Returns {"runId": uuid, "obligationId": uuid|null}.
-- ============================================================
-- The earlier candidate scripts created a 3-argument version. Drop it so a
-- 3-argument call can never be ambiguous with the 4-argument version below.
DROP FUNCTION IF EXISTS public.start_checklist_run_with_compliance(uuid, uuid, text);

CREATE OR REPLACE FUNCTION public.start_checklist_run_with_compliance(
    p_template_id uuid,
    p_machine_id uuid,
    p_job_number text DEFAULT NULL,
    p_due_date timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
    v_actor uuid := (SELECT auth.uid());
    v_today date := (pg_catalog.clock_timestamp() AT TIME ZONE 'Europe/London')::date;
    v_claim uuid;
    v_claim_due timestamptz;
    v_run uuid;
BEGIN
    IF v_actor IS NULL OR (SELECT auth.role()) IS DISTINCT FROM 'authenticated' THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.users WHERE id = v_actor) THEN
        RAISE EXCEPTION 'User not provisioned' USING ERRCODE = '42501';
    END IF;
    IF p_template_id IS NULL OR p_machine_id IS NULL THEN
        RAISE EXCEPTION 'Template and machine are required' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (
            SELECT 1 FROM public.checklist_templates t
            WHERE t.id = p_template_id AND t.status = 'active'
              AND (t.machine_id IS NULL OR t.machine_id = p_machine_id))
       OR NOT EXISTS (SELECT 1 FROM public.machines WHERE id = p_machine_id) THEN
        RAISE EXCEPTION 'Template or machine invalid' USING ERRCODE = '42501';
    END IF;

    -- Serialise concurrent starts for the same template + machine.
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('compliance-start:' || p_template_id::text || ':' || p_machine_id::text, 0));

    SELECT o.id, o.due_at
    INTO v_claim, v_claim_due
    FROM public.compliance_obligations o
    JOIN public.compliance_schedule_versions v ON v.id = o.schedule_version_id
    WHERE o.template_id = p_template_id
      AND o.machine_id = p_machine_id
      AND o.status = 'outstanding'
      AND NOT EXISTS (
            SELECT 1 FROM public.checklist_runs r
            WHERE r.obligation_id = o.id AND r.status IN ('in_progress', 'completed'))
      AND ( (v.frequency = 'daily'  AND o.nominal_date = v_today)
         OR (v.frequency = 'weekly' AND o.nominal_date <= v_today) )
    ORDER BY o.nominal_date, o.due_at, o.id
    LIMIT 1
    FOR UPDATE OF o;

    INSERT INTO public.checklist_runs
        (template_id, machine_id, user_id, status, started_at, job_number, due_date, obligation_id)
    VALUES
        (p_template_id, p_machine_id, v_actor, 'in_progress', pg_catalog.clock_timestamp(),
         p_job_number, COALESCE(p_due_date, v_claim_due), v_claim)
    RETURNING id INTO v_run;

    RETURN pg_catalog.jsonb_build_object('runId', v_run, 'obligationId', v_claim);
END
$fn$;

REVOKE ALL ON FUNCTION public.start_checklist_run_with_compliance(uuid, uuid, text, timestamptz)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.start_checklist_run_with_compliance(uuid, uuid, text, timestamptz)
    TO authenticated;

-- ============================================================
-- 7. COMPLETE / ABORT A CHECKLIST RUN AND UPDATE ITS OBLIGATION (atomic)
--    * caller must own the run, or be admin/supervisor
--    * completing requires every required answer (and photo) to be present;
--      a rejected completion changes nothing
--    * idempotent: repeating a finished run's own status returns it unchanged
--    * completed on/before due_at -> completed_on_time, otherwise completed_late
--    * aborting never completes an obligation; it releases the claim
--    * rolling weekly chains schedule their next obligation
-- ============================================================
CREATE OR REPLACE FUNCTION public.complete_checklist_run_with_compliance(
    p_run_id uuid,
    p_status text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
    v_actor uuid := (SELECT auth.uid());
    v_role text;
    r public.checklist_runs%ROWTYPE;
    o public.compliance_obligations%ROWTYPE;
    v_missing text[];
    v_finished timestamptz;
BEGIN
    IF v_actor IS NULL OR (SELECT auth.role()) IS DISTINCT FROM 'authenticated' THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
    END IF;
    IF p_run_id IS NULL OR p_status IS NULL
       OR p_status NOT IN ('completed', 'aborted', 'in_progress') THEN
        RAISE EXCEPTION 'Invalid run or status' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO r FROM public.checklist_runs WHERE id = p_run_id FOR UPDATE;
    IF NOT FOUND THEN
        -- Same error as "not yours": do not reveal which run ids exist.
        RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
    END IF;

    SELECT u.role::text INTO v_role FROM public.users u WHERE u.id = v_actor;
    IF r.user_id IS DISTINCT FROM v_actor
       AND COALESCE(v_role, '') NOT IN ('admin', 'supervisor') THEN
        RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
    END IF;

    IF r.status::text IN ('completed', 'aborted') THEN
        IF r.status::text = p_status THEN
            RETURN pg_catalog.jsonb_build_object('run', pg_catalog.to_jsonb(r));
        END IF;
        RAISE EXCEPTION 'Run already finished' USING ERRCODE = '23514';
    END IF;

    IF p_status = 'in_progress' THEN
        RETURN pg_catalog.jsonb_build_object('run', pg_catalog.to_jsonb(r));
    END IF;

    IF p_status = 'completed' THEN
        v_missing := public.compliance_missing_required_items(p_run_id);
        IF pg_catalog.cardinality(v_missing) > 0 THEN
            RAISE EXCEPTION 'Required checklist answers are missing'
                USING ERRCODE = '23514',
                      DETAIL = pg_catalog.array_to_string(v_missing[1:50], ',');
        END IF;
    END IF;

    v_finished := pg_catalog.clock_timestamp();

    UPDATE public.checklist_runs
    SET status = p_status::public.run_status, completed_at = v_finished
    WHERE id = p_run_id
    RETURNING * INTO r;

    IF r.obligation_id IS NOT NULL THEN
        SELECT * INTO o FROM public.compliance_obligations
        WHERE id = r.obligation_id FOR UPDATE;

        IF p_status = 'aborted' THEN
            INSERT INTO public.compliance_obligation_events (obligation_id, action, reason, actor_id)
            VALUES (r.obligation_id, 'run_aborted',
                    'Checklist run aborted; obligation remains open', v_actor);

        ELSIF FOUND AND o.status = 'outstanding'
              AND o.template_id = r.template_id AND o.machine_id = r.machine_id THEN
            UPDATE public.compliance_obligations
            SET completed_run_id = r.id,
                completed_at = v_finished,
                status = CASE WHEN v_finished <= o.due_at
                              THEN 'completed_on_time' ELSE 'completed_late' END
            WHERE id = o.id;

            INSERT INTO public.compliance_obligation_events (obligation_id, action, reason, actor_id)
            VALUES (o.id, 'completion_linked', 'Authenticated checklist completion', v_actor);

            PERFORM public.compliance_ensure_weekly_chain(
                o.schedule_machine_id,
                (v_finished AT TIME ZONE 'Europe/London')::date + 7);

        ELSE
            -- The obligation was closed (excluded / resolved) while the run was
            -- in progress. The operator's checklist still completes; the
            -- decision already taken on the obligation is left untouched.
            INSERT INTO public.compliance_obligation_events (obligation_id, action, reason, actor_id)
            VALUES (r.obligation_id, 'completion_not_linked',
                    'Run completed but obligation was no longer outstanding', v_actor);
        END IF;
    END IF;

    RETURN pg_catalog.jsonb_build_object('run', pg_catalog.to_jsonb(r));
END
$fn$;

REVOKE ALL ON FUNCTION public.complete_checklist_run_with_compliance(uuid, text)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.complete_checklist_run_with_compliance(uuid, text)
    TO authenticated;

COMMIT;
