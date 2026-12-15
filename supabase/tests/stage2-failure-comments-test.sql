-- Scratch database only. Never run this fixture against a real project.
\set ON_ERROR_STOP on
\if :{?failure_cases}
\else
\echo 'Pass the shared JSON fixture in psql variable failure_cases'
DO $$ BEGIN
  RAISE EXCEPTION 'Missing required failure_cases fixture';
END $$;
\endif

DO $$
BEGIN
  IF current_database() NOT LIKE 'stage2_failure_test_%' THEN
    RAISE EXCEPTION 'This fixture requires a disposable stage2_failure_test database';
  END IF;
END;
$$;

CREATE TABLE public.checklist_templates (
  id uuid PRIMARY KEY,
  json_definition jsonb NOT NULL
);
CREATE TABLE public.checklist_runs (
  id uuid PRIMARY KEY,
  template_id uuid NOT NULL,
  status text NOT NULL
);
CREATE TABLE public.checklist_answers (
  run_id uuid NOT NULL,
  section_id text NOT NULL,
  item_id text NOT NULL,
  value jsonb,
  comment text,
  UNIQUE (run_id, item_id)
);

\ir ../stage2_failure_comments.sql

CREATE TEMP TABLE failure_cases AS
SELECT value AS test_case
FROM jsonb_array_elements(:'failure_cases'::jsonb);

BEGIN;

DO $default_off$
DECLARE
  setting_enabled boolean;
  template_id uuid := gen_random_uuid();
  run_id uuid := gen_random_uuid();
BEGIN
  SELECT enabled INTO setting_enabled
  FROM public.stage2_feature_settings
  WHERE name = 'require_failure_comments';
  IF setting_enabled IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'Failure-comment enforcement must default off';
  END IF;

  INSERT INTO public.checklist_templates VALUES (
    template_id,
    '{"sections":[{"id":"s","items":[{"id":"q","type":"yes_no"}]}]}'
  );
  INSERT INTO public.checklist_runs VALUES (run_id, template_id, 'in_progress');
  INSERT INTO public.checklist_answers VALUES (run_id, 's', 'q', 'false', NULL);
  UPDATE public.checklist_runs SET status = 'completed' WHERE id = run_id;
  IF (SELECT status FROM public.checklist_runs WHERE id = run_id) <> 'completed' THEN
    RAISE EXCEPTION 'A disabled guard changed completion behavior';
  END IF;
END;
$default_off$;

UPDATE public.stage2_feature_settings
SET enabled = true, updated_at = now()
WHERE name = 'require_failure_comments';

DO $parity$
DECLARE
  test_case jsonb;
  template_id uuid;
  run_id uuid;
  item_definition jsonb;
  should_reject boolean;
  was_rejected boolean;
  details text;
  probe_comment text;
  probe_label text;
BEGIN
  FOR test_case IN SELECT failure_cases.test_case FROM pg_temp.failure_cases
  LOOP
    item_definition := test_case -> 'item' || jsonb_build_object('id', 'q');
    template_id := gen_random_uuid();
    INSERT INTO public.checklist_templates VALUES (
      template_id,
      jsonb_build_object('sections', jsonb_build_array(jsonb_build_object(
        'id', 's', 'items', jsonb_build_array(item_definition)
      )))
    );

    FOR probe_label, probe_comment, should_reject IN
      SELECT 'blank-comment failure semantics', NULL::text,
             (test_case ->> 'expectedFailed')::boolean
      UNION ALL
      SELECT 'provided-comment requirement semantics',
             test_case ->> 'comment',
             (test_case ->> 'expectedCommentRequired')::boolean
    LOOP
      run_id := gen_random_uuid();
      INSERT INTO public.checklist_runs VALUES (run_id, template_id, 'in_progress');
      INSERT INTO public.checklist_answers (run_id, section_id, item_id, value, comment)
      VALUES (run_id, 's', 'q', test_case -> 'value', probe_comment);

      was_rejected := false;
      BEGIN
        UPDATE public.checklist_runs SET status = 'completed' WHERE id = run_id;
      EXCEPTION WHEN check_violation THEN
        was_rejected := true;
        GET STACKED DIAGNOSTICS details = PG_EXCEPTION_DETAIL;
        IF details NOT LIKE 'failure_comment_required:%q%' THEN
          RAISE EXCEPTION 'Unexpected validation detail for %: %', test_case ->> 'name', details;
        END IF;
      END;

      IF was_rejected IS DISTINCT FROM should_reject THEN
        RAISE EXCEPTION '%: expected rejection %, got %',
          test_case ->> 'name', should_reject, was_rejected;
      END IF;
    END LOOP;
  END LOOP;
  RAISE NOTICE 'PASS: shared TypeScript/SQL failure parity cases';
END;
$parity$;

UPDATE public.stage2_feature_settings
SET enabled = false, updated_at = now()
WHERE name = 'require_failure_comments';

ROLLBACK;
