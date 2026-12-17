-- Synthetic grants and policies; production must be reviewed independently.
CREATE TABLE public.checklist_answers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), run_id uuid NOT NULL REFERENCES public.checklist_runs(id),
  section_id text, item_id text NOT NULL, value jsonb, photo_url text
);
ALTER TABLE public.checklist_answers ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.users, public.machines, public.work_centres, public.checklist_templates TO authenticated;
GRANT UPDATE ON public.machines TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.checklist_runs TO authenticated;
GRANT SELECT ON public.checklist_answers TO authenticated;
CREATE POLICY fixture_users ON public.users FOR SELECT TO authenticated USING (id = auth.uid());
CREATE POLICY fixture_machines ON public.machines FOR SELECT TO authenticated USING (work_centre_id = 'a1000000-0000-4000-8000-000000000001');
CREATE POLICY fixture_centres ON public.work_centres FOR SELECT TO authenticated USING (id = 'a1000000-0000-4000-8000-000000000001');
CREATE POLICY fixture_templates ON public.checklist_templates FOR SELECT TO authenticated USING (true);
CREATE POLICY fixture_runs_select ON public.checklist_runs FOR SELECT TO authenticated USING (user_id = auth.uid());
CREATE POLICY fixture_runs_insert ON public.checklist_runs FOR INSERT TO authenticated WITH CHECK (user_id = auth.uid());
CREATE POLICY fixture_runs_update ON public.checklist_runs FOR UPDATE TO authenticated USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());
CREATE POLICY fixture_runs_delete ON public.checklist_runs FOR DELETE TO authenticated USING (user_id = auth.uid());
CREATE POLICY fixture_answers_select ON public.checklist_answers FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.checklist_runs WHERE id = run_id AND user_id = auth.uid()));
INSERT INTO auth.users(id) VALUES ('a0000000-0000-4000-8000-000000000001'), ('a0000000-0000-4000-8000-000000000002');
INSERT INTO public.users(id,email,name,role) VALUES
  ('a0000000-0000-4000-8000-000000000001','operator@example.invalid','Operator','operator'),
  ('a0000000-0000-4000-8000-000000000002','maintenance@example.invalid','Maintenance','maintenance');
INSERT INTO public.work_centres(id,name,created_at,updated_at) VALUES
  ('a1000000-0000-4000-8000-000000000001','North',now(),now()),
  ('a1000000-0000-4000-8000-000000000002','South',now(),now());
INSERT INTO public.machines(id,name,work_centre_id) VALUES
  ('a2000000-0000-4000-8000-000000000001','Machine A','a1000000-0000-4000-8000-000000000001'),
  ('a2000000-0000-4000-8000-000000000002','Machine B','a1000000-0000-4000-8000-000000000002');
INSERT INTO public.checklist_templates(id,name,type,status,json_definition,version,created_at,updated_at) VALUES
  ('a3000000-0000-4000-8000-000000000001','Safety','safety','active','{"sections":[]}',1,now(),now()),
  ('a3000000-0000-4000-8000-000000000002','Legacy','safety','active','{"sections":[]}',1,now(),now());
INSERT INTO public.checklist_runs(id,template_id,machine_id,user_id,status,started_at,work_centre_id) VALUES
  ('a4000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000002','a2000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000001','completed',now()-interval '1 year',NULL),
  ('a4000000-0000-4000-8000-000000000002','a3000000-0000-4000-8000-000000000002','a2000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000001','completed',now()-interval '1 year','a1000000-0000-4000-8000-000000000002');
INSERT INTO public.checklist_answers(run_id,section_id,item_id,value)
VALUES ('a4000000-0000-4000-8000-000000000001','section','item','true');
