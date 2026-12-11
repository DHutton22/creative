-- FUNCTIONAL TRANSACTION TEST
-- Isolated Supabase Local ONLY.
-- All synthetic records are rolled back.
-- Authentication claims are simulated.

BEGIN;

-- Create synthetic test records.

DO $$
DECLARE
    v_actor uuid := '91000000-0000-4000-8000-000000000001';
    v_template uuid := '92000000-0000-4000-8000-000000000001';
    v_machine uuid := '93000000-0000-4000-8000-000000000001';
    v_schedule uuid := '94000000-0000-4000-8000-000000000001';
    v_assignment uuid := '95000000-0000-4000-8000-000000000001';
    v_obligation uuid := '96000000-0000-4000-8000-000000000001';

    v_today date :=
        (now() AT TIME ZONE 'Europe/London')::date;

    v_due timestamptz;

BEGIN

    -- Synthetic Supabase Auth user.

    INSERT INTO auth.users (
        id,
        instance_id,
        aud,
        role,
        email,
        encrypted_password,
        created_at,
        updated_at
    )
    VALUES (
        v_actor,
        '00000000-0000-0000-0000-000000000000',
        'authenticated',
        'authenticated',
        'synthetic-compliance@example.invalid',
        '',
        now(),
        now()
    );

    -- Synthetic application user.

    INSERT INTO public.users (
        id,
        email,
        name,
        role,
        created_at,
        updated_at
    )
    VALUES (
        v_actor,
        'synthetic-compliance@example.invalid',
        'Synthetic Compliance Operator',
        'operator',
        now(),
        now()
    );

    -- Synthetic machine.
    -- All required machine fields supplied.

    INSERT INTO public.machines (
        id,
        name,
        status,
        risk_category
    )
    VALUES (
        v_machine,
        'Synthetic JunAir Test Machine',
        'available',
        'normal'
    );

    -- Synthetic checklist template.

    INSERT INTO public.checklist_templates (
        id,
        name,
        type,
        status,
        json_definition,
        machine_id
    )
    VALUES (
        v_template,
        'Synthetic Daily Test',
        'safety',
        'active',
        '{}'::jsonb,
        v_machine
    );

    -- Synthetic daily schedule.

    INSERT INTO public.compliance_schedule_versions (
        id,
        template_id,
        version,
        frequency,
        anchor_date,
        due_local_time,
        effective_from,
        schedule_mode,
        operating_weekdays
    )
    VALUES (
        v_schedule,
        v_template,
        1,
        'daily',
        v_today,
        '16:00',
        v_today,
        'fixed_schedule',
        ARRAY[1,2,3,4,5]::smallint[]
    );

    -- Synthetic machine assignment.

    INSERT INTO public.compliance_schedule_machines (
        id,
        schedule_version_id,
        machine_id,
        effective_from
    )
    VALUES (
        v_assignment,
        v_schedule,
        v_machine,
        v_today
    );

    -- Official deadline.

    v_due := (
        v_today::timestamp + TIME '16:00'
    ) AT TIME ZONE 'Europe/London';

    -- Create required obligation.

    INSERT INTO public.compliance_obligations (
        id,
        schedule_version_id,
        template_id,
        schedule_machine_id,
        machine_id,
        occurrence_key,
        nominal_date,
        due_at
    )
    VALUES (
        v_obligation,
        v_schedule,
        v_template,
        v_assignment,
        v_machine,
        'synthetic-daily',
        v_today,
        v_due
    );

END $$;

-- Simulate an authenticated database request.
-- This is not a signed JWT test.

SET LOCAL ROLE authenticated;

SELECT set_config(
    'request.jwt.claim.sub',
    '91000000-0000-4000-8000-000000000001',
    true
);

SELECT set_config(
    'request.jwt.claim.role',
    'authenticated',
    true
);

-- Test checklist start and completion.

DO $$
DECLARE
    v_start jsonb;
    v_done jsonb;
    v_run uuid;
    v_status text;

BEGIN

    -- Start checklist.

    v_start :=
        public.start_checklist_run_with_compliance(
            '92000000-0000-4000-8000-000000000001',
            '93000000-0000-4000-8000-000000000001',
            NULL
        );

    v_run := (v_start->>'runId')::uuid;

    IF v_run IS NULL THEN
        RAISE EXCEPTION
            'Start did not return runId';
    END IF;

    -- Verify obligation association.

    IF (
        SELECT obligation_id
        FROM public.checklist_runs
        WHERE id = v_run
    ) IS DISTINCT FROM
        '96000000-0000-4000-8000-000000000001'::uuid
    THEN
        RAISE EXCEPTION
            'Start failed to link obligation';
    END IF;

    -- Complete checklist.

    v_done :=
        public.complete_checklist_run_with_compliance(
            v_run,
            'completed'
        );

    IF v_done->'run'->>'status' <> 'completed' THEN
        RAISE EXCEPTION
            'Completion did not update run';
    END IF;

    -- Verify compliance classification.

    SELECT status
    INTO v_status
    FROM public.compliance_obligations
    WHERE id =
        '96000000-0000-4000-8000-000000000001';

    IF v_status NOT IN (
        'completed_on_time',
        'completed_late'
    ) THEN
        RAISE EXCEPTION
            'Completion did not update obligation';
    END IF;

    -- Repeat completion.
    -- Must not create another completion event.

    PERFORM public.complete_checklist_run_with_compliance(
        v_run,
        'completed'
    );

    IF (
        SELECT COUNT(*)
        FROM public.compliance_obligation_events
        WHERE obligation_id =
            '96000000-0000-4000-8000-000000000001'
    ) <> 1 THEN
        RAISE EXCEPTION
            'Duplicate completion event';
    END IF;

    RAISE NOTICE
        'PASS: checklist start, obligation link, completion and idempotence';

END $$;

RESET ROLE;

-- Remove all synthetic test records.

ROLLBACK;
