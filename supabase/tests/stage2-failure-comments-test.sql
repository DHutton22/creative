-- Scratch database only. Never run this fixture against a real project.
\set ON_ERROR_STOP on
DO $$
BEGIN
  IF current_database() <> 'stage2_failure_test' THEN
    RAISE EXCEPTION 'This fixture requires the isolated stage2_failure_test database';
  END IF;
END;
$$;

CREATE TABLE public.checklist_templates (id uuid PRIMARY KEY, json_definition jsonb NOT NULL);
CREATE TABLE public.checklist_runs (id uuid PRIMARY KEY, template_id uuid NOT NULL, status text NOT NULL);
CREATE TABLE public.checklist_answers (
  run_id uuid NOT NULL, section_id text NOT NULL, item_id text NOT NULL,
  value jsonb, comment text, UNIQUE (run_id, item_id)
);
\ir ../stage2_failure_comments.sql

INSERT INTO public.checklist_templates VALUES (
  '00000000-0000-0000-0000-000000000001',
  '{"sections":[{"id":"s","items":[{"id":"yesno","type":"yes_no","critical":true},{"id":"number","type":"numeric","minValue":1,"maxValue":5}]}]}'
);
INSERT INTO public.checklist_runs VALUES
  ('00000000-0000-0000-0000-000000000010', '00000000-0000-0000-0000-000000000001', 'in_progress'),
  ('00000000-0000-0000-0000-000000000011', '00000000-0000-0000-0000-000000000001', 'in_progress'),
  ('00000000-0000-0000-0000-000000000012', '00000000-0000-0000-0000-000000000001', 'completed');
INSERT INTO public.checklist_answers VALUES
  ('00000000-0000-0000-0000-000000000010', 's', 'yesno', 'false', '   '),
  ('00000000-0000-0000-0000-000000000010', 's', 'number', '6', 'a b'),
  ('00000000-0000-0000-0000-000000000011', 's', 'yesno', 'false', NULL),
  ('00000000-0000-0000-0000-000000000012', 's', 'yesno', 'false', NULL);

DO $$
DECLARE details text;
BEGIN
  BEGIN
    UPDATE public.checklist_runs SET status = 'completed' WHERE id = '00000000-0000-0000-0000-000000000010';
    RAISE EXCEPTION 'Missing comments were accepted';
  EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS details = PG_EXCEPTION_DETAIL;
    IF details NOT LIKE 'failure_comment_required:%yesno%number%' THEN
      RAISE EXCEPTION 'Unexpected validation details: %', details;
    END IF;
  END;
END;
$$;
UPDATE public.checklist_answers SET comment = 'fault' WHERE item_id = 'yesno' AND run_id = '00000000-0000-0000-0000-000000000010';
UPDATE public.checklist_answers SET comment = 'a b c' WHERE item_id = 'number' AND run_id = '00000000-0000-0000-0000-000000000010';
UPDATE public.checklist_runs SET status = 'completed' WHERE id = '00000000-0000-0000-0000-000000000010';
UPDATE public.checklist_runs SET status = 'aborted' WHERE id = '00000000-0000-0000-0000-000000000011';
UPDATE public.checklist_runs SET status = 'completed' WHERE id = '00000000-0000-0000-0000-000000000012';
