-- Persistent checklist folder organization. Additive only.
-- Existing templates remain unfiled and existing history is not rewritten.
-- Review before execution. This migration is not executed by this change.
BEGIN;

CREATE TABLE IF NOT EXISTS public.checklist_folders (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL CHECK (length(trim(name)) > 0),
  parent_id UUID REFERENCES public.checklist_folders(id) ON DELETE RESTRICT,
  created_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.checklist_templates
  ADD COLUMN IF NOT EXISTS folder_id UUID;

ALTER TABLE public.checklist_templates
  DROP CONSTRAINT IF EXISTS checklist_templates_folder_id_fkey;
ALTER TABLE public.checklist_templates
  ADD CONSTRAINT checklist_templates_folder_id_fkey
  FOREIGN KEY (folder_id)
  REFERENCES public.checklist_folders(id)
  ON DELETE RESTRICT;

CREATE INDEX IF NOT EXISTS idx_checklist_folders_parent
  ON public.checklist_folders(parent_id);
CREATE INDEX IF NOT EXISTS idx_checklist_templates_folder
  ON public.checklist_templates(folder_id);

ALTER TABLE public.checklist_folders ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Authenticated users can view checklist folders"
  ON public.checklist_folders;
CREATE POLICY "Authenticated users can view checklist folders"
  ON public.checklist_folders
  FOR SELECT TO authenticated
  USING (true);

DROP POLICY IF EXISTS "Admins and supervisors manage checklist folders"
  ON public.checklist_folders;
CREATE POLICY "Admins and supervisors manage checklist folders"
  ON public.checklist_folders
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.users
      WHERE id = auth.uid() AND role::text IN ('admin', 'supervisor')
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.users
      WHERE id = auth.uid() AND role::text IN ('admin', 'supervisor')
    )
  );

-- Preserve existing checklist_templates RLS policies. This trigger protects only
-- non-null folder assignments and leaves normal create/edit operations unchanged.
CREATE OR REPLACE FUNCTION public.guard_checklist_template_folder_assignment()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.folder_id IS NOT DISTINCT FROM OLD.folder_id THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' AND NEW.folder_id IS NULL THEN
    RETURN NEW;
  END IF;

  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1
    FROM public.users
    WHERE id = auth.uid() AND role::text IN ('admin', 'supervisor')
  ) THEN
    RAISE EXCEPTION 'Only administrators and supervisors may change checklist folder assignments'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_checklist_template_folder_assignment() FROM PUBLIC;

DROP TRIGGER IF EXISTS guard_checklist_template_folder_assignment_insert
  ON public.checklist_templates;
CREATE TRIGGER guard_checklist_template_folder_assignment_insert
  BEFORE INSERT ON public.checklist_templates
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_checklist_template_folder_assignment();

DROP TRIGGER IF EXISTS guard_checklist_template_folder_assignment_update
  ON public.checklist_templates;
CREATE TRIGGER guard_checklist_template_folder_assignment_update
  BEFORE UPDATE OF folder_id ON public.checklist_templates
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_checklist_template_folder_assignment();

-- Prevent self and descendant relationships. Advisory locking is omitted: the
-- recursive check is transactional and a table or row-level lock is unnecessary.
CREATE OR REPLACE FUNCTION public.prevent_checklist_folder_cycle()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  creates_cycle BOOLEAN;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.parent_id IS NOT DISTINCT FROM OLD.parent_id THEN
    RETURN NEW;
  END IF;

  IF NEW.parent_id IS NULL THEN
    RETURN NEW;
  END IF;

  IF NEW.id = NEW.parent_id THEN
    RAISE EXCEPTION 'A checklist folder cannot be its own parent'
      USING ERRCODE = '23514';
  END IF;

  WITH RECURSIVE ancestors(id, parent_id) AS (
    SELECT folder.id, folder.parent_id
    FROM public.checklist_folders AS folder
    WHERE folder.id = NEW.parent_id
    UNION
    SELECT parent.id, parent.parent_id
    FROM public.checklist_folders AS parent
    JOIN ancestors AS child ON parent.id = child.parent_id
  )
  SELECT EXISTS (SELECT 1 FROM ancestors WHERE id = NEW.id)
    INTO creates_cycle;

  IF creates_cycle THEN
    RAISE EXCEPTION 'Moving a checklist folder under one of its descendants would create a cycle'
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.prevent_checklist_folder_cycle() FROM PUBLIC;

DROP TRIGGER IF EXISTS prevent_checklist_folder_cycle
  ON public.checklist_folders;
CREATE TRIGGER prevent_checklist_folder_cycle
  BEFORE INSERT OR UPDATE ON public.checklist_folders
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_checklist_folder_cycle();

COMMIT;
