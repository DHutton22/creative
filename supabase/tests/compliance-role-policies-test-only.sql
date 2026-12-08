-- ISOLATED TEST DATABASE ONLY. NOT A PRODUCTION MIGRATION.
-- Run AFTER compliance-baseline-test-only.sql and compliance-test-schema.sql.
-- Synthetic role mapping; no production users or credentials.
BEGIN;
CREATE TABLE public.compliance_test_role_map (
  user_id uuid PRIMARY KEY,
  app_role text NOT NULL CHECK (app_role IN ('admin','supervisor','operator','quality','maintenance'))
);
REVOKE ALL ON public.compliance_test_role_map FROM PUBLIC, anon, authenticated;

-- SECURITY DEFINER role lookup is used only in this disposable test database.
-- Auth identity comes from the test JWT claim; never accept user ID from request body.
CREATE FUNCTION public.compliance_test_role() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT r.app_role FROM public.compliance_test_role_map r
  WHERE r.user_id = (SELECT auth.uid())
$$;
REVOKE ALL ON FUNCTION public.compliance_test_role() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.compliance_test_role() TO authenticated;

-- Schedule versions: read by admin, supervisor, quality and maintenance.
-- Configuration writes by admin/supervisor only.
GRANT SELECT, INSERT, UPDATE ON public.compliance_schedule_versions TO authenticated;
CREATE POLICY compliance_versions_read ON public.compliance_schedule_versions
  FOR SELECT TO authenticated USING (
    (SELECT public.compliance_test_role()) IN ('admin','supervisor','quality','maintenance'));
CREATE POLICY compliance_versions_insert ON public.compliance_schedule_versions
  FOR INSERT TO authenticated WITH CHECK (
    (SELECT public.compliance_test_role()) IN ('admin','supervisor'));
CREATE POLICY compliance_versions_update ON public.compliance_schedule_versions
  FOR UPDATE TO authenticated USING (
    (SELECT public.compliance_test_role()) IN ('admin','supervisor'))
  WITH CHECK ((SELECT public.compliance_test_role()) IN ('admin','supervisor'));

GRANT SELECT, INSERT, UPDATE ON public.compliance_schedule_machines TO authenticated;
CREATE POLICY compliance_machines_read ON public.compliance_schedule_machines
  FOR SELECT TO authenticated USING (
    (SELECT public.compliance_test_role()) IN ('admin','supervisor','quality','maintenance'));
CREATE POLICY compliance_machines_insert ON public.compliance_schedule_machines
  FOR INSERT TO authenticated WITH CHECK (
    (SELECT public.compliance_test_role()) IN ('admin','supervisor'));
CREATE POLICY compliance_machines_update ON public.compliance_schedule_machines
  FOR UPDATE TO authenticated USING (
    (SELECT public.compliance_test_role()) IN ('admin','supervisor'))
  WITH CHECK ((SELECT public.compliance_test_role()) IN ('admin','supervisor'));

-- Obligation records: read-only to management, quality and maintenance.
-- No browser role may insert/update/delete obligations or approve exclusions.
GRANT SELECT ON public.compliance_obligations TO authenticated;
CREATE POLICY compliance_obligations_read ON public.compliance_obligations
  FOR SELECT TO authenticated USING (
    (SELECT public.compliance_test_role()) IN ('admin','supervisor','quality','maintenance'));
COMMIT;
