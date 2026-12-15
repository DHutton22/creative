-- Apply after the compliance migration. The enforcement guard remains off
-- until an authorized database operator enables its settings row.
BEGIN;

CREATE TABLE IF NOT EXISTS public.stage2_feature_settings (
  name text PRIMARY KEY,
  enabled boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.stage2_feature_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.stage2_feature_settings FROM PUBLIC;

INSERT INTO public.stage2_feature_settings (name, enabled)
VALUES ('require_failure_comments', false)
ON CONFLICT (name) DO NOTHING;

CREATE OR REPLACE FUNCTION public.require_failure_comments()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  guard_enabled boolean;
  definition jsonb;
  section jsonb;
  item jsonb;
  answer_value jsonb;
  answer_comment text;
  value_text text;
  numeric_value numeric;
  lower_limit numeric;
  upper_limit numeric;
  item_failed boolean;
  missing_items jsonb := '[]'::jsonb;
BEGIN
  IF OLD.status::text <> 'in_progress' OR NEW.status::text <> 'completed' THEN
    RETURN NEW;
  END IF;

  SELECT enabled INTO guard_enabled
  FROM public.stage2_feature_settings
  WHERE name = 'require_failure_comments';
  IF COALESCE(guard_enabled, false) IS NOT TRUE THEN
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

      item_failed := false;
      IF item ->> 'type' = 'yes_no' THEN
        item_failed := answer_value = 'false'::jsonb;
      ELSIF item ->> 'type' = 'numeric' THEN
        lower_limit := NULLIF(COALESCE(item ->> 'minValue', item ->> 'min_value'), '')::numeric;
        upper_limit := NULLIF(COALESCE(item ->> 'maxValue', item ->> 'max_value'), '')::numeric;
        numeric_value := NULL;
        IF pg_catalog.jsonb_typeof(answer_value) IN ('number', 'string') THEN
          value_text := answer_value #>> '{}';
          IF pg_catalog.pg_input_is_valid(value_text, 'numeric') THEN
            numeric_value := value_text::numeric;
          END IF;
        END IF;
        item_failed := numeric_value IS NOT NULL AND (
          (lower_limit IS NOT NULL AND numeric_value < lower_limit)
          OR (upper_limit IS NOT NULL AND numeric_value > upper_limit)
        );
      END IF;

      IF item_failed
         AND pg_catalog.length(
           pg_catalog.regexp_replace(COALESCE(answer_comment, ''), '[[:space:]]', '', 'g')
         ) < 3 THEN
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
