-- Apply only after the compliance migration, first in an isolated staging project.
-- Production policies, answer schema and template definitions must be reviewed.
BEGIN;

CREATE OR REPLACE FUNCTION public.require_failure_comments()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  definition jsonb;
  section jsonb;
  item jsonb;
  answer_value jsonb;
  answer_comment text;
  lower_limit numeric;
  upper_limit numeric;
  missing_items jsonb := '[]'::jsonb;
BEGIN
  IF OLD.status::text <> 'in_progress' OR NEW.status::text <> 'completed' THEN
    RETURN NEW;
  END IF;

  SELECT json_definition INTO definition
  FROM public.checklist_templates WHERE id = NEW.template_id;
  IF definition IS NULL OR pg_catalog.jsonb_typeof(definition -> 'sections') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'Checklist definition is unavailable' USING ERRCODE = '23514';
  END IF;

  FOR section IN SELECT value FROM pg_catalog.jsonb_array_elements(definition -> 'sections')
  LOOP
    FOR item IN SELECT value FROM pg_catalog.jsonb_array_elements(COALESCE(section -> 'items', '[]'::jsonb))
    LOOP
      SELECT value, comment INTO answer_value, answer_comment
      FROM public.checklist_answers
      WHERE run_id = NEW.id AND section_id = section ->> 'id' AND item_id = item ->> 'id';
      lower_limit := NULL;
      upper_limit := NULL;
      IF item ->> 'type' = 'numeric' THEN
        lower_limit := NULLIF(COALESCE(item ->> 'minValue', item ->> 'min_value'), '')::numeric;
        upper_limit := NULLIF(COALESCE(item ->> 'maxValue', item ->> 'max_value'), '')::numeric;
      END IF;
      IF (
        (item ->> 'type' = 'yes_no' AND answer_value = 'false'::jsonb)
        OR (
          item ->> 'type' = 'numeric'
          AND pg_catalog.jsonb_typeof(answer_value) = 'number'
          AND lower_limit IS NOT NULL AND upper_limit IS NOT NULL
          AND ((answer_value #>> '{}')::numeric < lower_limit OR (answer_value #>> '{}')::numeric > upper_limit)
        )
      ) AND pg_catalog.length(pg_catalog.regexp_replace(COALESCE(answer_comment, ''), '[[:space:]]', '', 'g')) < 3 THEN
        missing_items := missing_items || pg_catalog.jsonb_build_array(
          pg_catalog.jsonb_build_object('sectionId', section ->> 'id', 'itemId', item ->> 'id')
        );
      END IF;
    END LOOP;
  END LOOP;

  IF pg_catalog.jsonb_array_length(missing_items) > 0 THEN
    RAISE EXCEPTION 'Failed checklist items require comments'
      USING ERRCODE = '23514', DETAIL = 'failure_comment_required:' || missing_items::text;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.require_failure_comments() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS stage2_require_failure_comments ON public.checklist_runs;
CREATE TRIGGER stage2_require_failure_comments
BEFORE UPDATE OF status ON public.checklist_runs
FOR EACH ROW EXECUTE FUNCTION public.require_failure_comments();

COMMIT;
