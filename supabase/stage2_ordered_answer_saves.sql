-- Apply after the compliance migration, before deploying the ordered-save client.
BEGIN;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_index AS idx
    JOIN pg_catalog.pg_attribute AS run_col
      ON run_col.attrelid = idx.indrelid AND run_col.attname = 'run_id'
    JOIN pg_catalog.pg_attribute AS item_col
      ON item_col.attrelid = idx.indrelid AND item_col.attname = 'item_id'
    WHERE idx.indrelid = 'public.checklist_answers'::regclass
      AND idx.indisunique AND idx.indisvalid AND idx.indpred IS NULL
      AND idx.indexprs IS NULL AND idx.indnkeyatts = 2
      AND ((idx.indkey[0] = run_col.attnum AND idx.indkey[1] = item_col.attnum)
        OR (idx.indkey[0] = item_col.attnum AND idx.indkey[1] = run_col.attnum))
  ) THEN
    RAISE EXCEPTION 'Ordered saves require a unique index on checklist_answers (run_id, item_id)';
  END IF;
END;
$$;

ALTER TABLE public.checklist_answers
  ADD COLUMN IF NOT EXISTS stage2_revision uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  ADD COLUMN IF NOT EXISTS stage2_write_id uuid;

CREATE OR REPLACE FUNCTION public.stage2_answer_revision()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  NEW.stage2_revision := pg_catalog.gen_random_uuid();
  IF TG_OP = 'UPDATE' AND NEW.stage2_write_id IS NOT DISTINCT FROM OLD.stage2_write_id THEN
    NEW.stage2_write_id := NULL;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.stage2_answer_revision() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS stage2_answer_revision ON public.checklist_answers;
CREATE TRIGGER stage2_answer_revision
BEFORE INSERT OR UPDATE ON public.checklist_answers
FOR EACH ROW EXECUTE FUNCTION public.stage2_answer_revision();

CREATE OR REPLACE FUNCTION public.stage2_save_checklist_answer(
  p_run_id uuid,
  p_section_id text,
  p_item_id text,
  p_value jsonb,
  p_comment text,
  p_photo_url text,
  p_expected_revision uuid,
  p_write_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE
  run_status text;
  existing public.checklist_answers%ROWTYPE;
  saved public.checklist_answers%ROWTYPE;
BEGIN
  IF (SELECT auth.uid()) IS NULL OR (SELECT auth.role()) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_run_id IS NULL OR NULLIF(p_section_id, '') IS NULL
     OR NULLIF(p_item_id, '') IS NULL OR p_write_id IS NULL THEN
    RAISE EXCEPTION 'Invalid answer save' USING ERRCODE = '22023';
  END IF;

  SELECT status::text INTO run_status
  FROM public.checklist_runs WHERE id = p_run_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Run not found or inaccessible' USING ERRCODE = '42501';
  END IF;
  IF run_status <> 'in_progress' THEN
    RAISE EXCEPTION 'Run is not in progress' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO existing FROM public.checklist_answers
  WHERE run_id = p_run_id AND item_id = p_item_id FOR UPDATE;
  IF FOUND THEN
    IF existing.stage2_revision IS DISTINCT FROM p_expected_revision THEN
      RAISE EXCEPTION 'Answer changed since it was loaded' USING ERRCODE = '40001';
    END IF;
    UPDATE public.checklist_answers
    SET section_id = p_section_id, value = COALESCE(p_value, 'null'::jsonb), comment = p_comment,
        photo_url = p_photo_url, answered_at = pg_catalog.now(), stage2_write_id = p_write_id
    WHERE id = existing.id
    RETURNING * INTO saved;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Answer is not writable' USING ERRCODE = '42501';
    END IF;
  ELSE
    IF p_expected_revision IS NOT NULL THEN
      RAISE EXCEPTION 'Answer changed since it was loaded' USING ERRCODE = '40001';
    END IF;
    INSERT INTO public.checklist_answers (run_id, section_id, item_id, value, comment, photo_url, stage2_write_id)
    VALUES (p_run_id, p_section_id, p_item_id, COALESCE(p_value, 'null'::jsonb), p_comment, p_photo_url, p_write_id)
    RETURNING * INTO saved;
  END IF;
  RETURN pg_catalog.to_jsonb(saved);
END;
$$;

REVOKE ALL ON FUNCTION public.stage2_save_checklist_answer(uuid, text, text, jsonb, text, text, uuid, uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.stage2_save_checklist_answer(uuid, text, text, jsonb, text, text, uuid, uuid)
  TO authenticated;

COMMIT;
