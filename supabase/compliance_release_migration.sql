-- ============================================================
-- CREATIVE COMPOSITES
-- CONSOLIDATED COMPLIANCE RELEASE MIGRATION
--
-- Branch: release/compliance-live
-- Environment: Supabase Local validation first
--
-- DO NOT EXECUTE IN PRODUCTION UNTIL VALIDATED.
-- ============================================================

BEGIN;

-- ============================================================
-- 1. VERIFY DATABASE DEPENDENCIES
-- ============================================================

DO $$
BEGIN

    IF to_regclass('public.compliance_obligations') IS NULL
    OR to_regclass('public.compliance_schedule_versions') IS NULL
    OR to_regclass('public.compliance_schedule_machines') IS NULL
    OR to_regclass('public.compliance_obligation_events') IS NULL
    OR to_regclass('public.checklist_answers') IS NULL
    THEN
        RAISE EXCEPTION
        'Required compliance/checklist tables missing';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = 'public'
        AND table_name = 'checklist_templates'
        AND column_name = 'json_definition'
    ) THEN
        RAISE EXCEPTION
        'checklist_templates.json_definition missing';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = 'public'
        AND table_name = 'checklist_answers'
        AND column_name = 'photo_url'
    ) THEN
        RAISE EXCEPTION
        'checklist_answers.photo_url missing';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conrelid =
            'public.compliance_obligations'::regclass
        AND contype = 'u'
        AND pg_get_constraintdef(oid)
            LIKE '%schedule_version_id%machine_id%occurrence_key%'
    ) THEN
        RAISE EXCEPTION
        'Expected compliance obligation unique constraint missing';
    END IF;

END $$;

-- ============================================================
-- 2. PREVENT DUPLICATE ACTIVE OBLIGATION CLAIMS
-- ============================================================

CREATE UNIQUE INDEX IF NOT EXISTS
compliance_release_one_active_claim

ON public.checklist_runs(obligation_id)
