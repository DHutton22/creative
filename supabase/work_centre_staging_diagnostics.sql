-- Read-only preflight for an authorized DBA on independently verified
-- production or isolated staging. Never use a project link to select a target.
-- Confirm the required run/work-centre tables and columns exist before running.
-- The orphan count requires complete SELECT visibility despite RLS; otherwise
-- it is not reliable. The count may scan a large table: plan its execution.
-- Output can contain sensitive schema, policy and function definitions.
-- Capture and store it only in an approved restricted location.
BEGIN TRANSACTION READ ONLY;

-- Connection identity; independently verify the project and host in the
-- provider console. A database name or address alone does not prove isolation.
SELECT current_database() AS database_name, current_user AS executing_role,
       inet_server_addr() AS server_address, inet_server_port() AS server_port,
       current_setting('server_version') AS postgres_version;

-- Required relations and candidate new-column collisions.
WITH expected(name) AS (VALUES
  ('users'), ('user_work_centres'), ('work_centres'), ('machines'),
  ('checklist_templates'), ('checklist_runs'), ('checklist_answers'),
  ('compliance_schedule_versions'), ('compliance_schedule_machines'),
  ('compliance_obligations'), ('compliance_obligation_events'))
SELECT e.name, c.relkind, c.relrowsecurity AS rls_enabled,
       c.relforcerowsecurity AS rls_forced, pg_get_userbyid(c.relowner) AS owner
FROM expected e
LEFT JOIN pg_catalog.pg_namespace n ON n.nspname = 'public'
LEFT JOIN pg_catalog.pg_class c ON c.relnamespace = n.oid AND c.relname = e.name
ORDER BY e.name;

SELECT c.relname AS table_name, a.attname AS column_name,
       pg_catalog.format_type(a.atttypid, a.atttypmod) AS data_type,
       a.attnotnull, pg_catalog.pg_get_expr(d.adbin, d.adrelid) AS default_expression
FROM pg_catalog.pg_class c
JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
JOIN pg_catalog.pg_attribute a ON a.attrelid = c.oid
LEFT JOIN pg_catalog.pg_attrdef d ON d.adrelid = c.oid AND d.adnum = a.attnum
WHERE n.nspname = 'public' AND c.relname IN
  ('users', 'user_work_centres', 'work_centres', 'machines',
   'checklist_templates', 'checklist_runs', 'checklist_answers',
   'compliance_schedule_versions', 'compliance_schedule_machines',
   'compliance_obligations', 'compliance_obligation_events')
  AND a.attnum > 0 AND NOT a.attisdropped
ORDER BY c.relname, a.attnum;

-- All public RLS policies and RLS-disabled tables, including indirect
-- dependencies on machines, work centres, and user roles.
SELECT schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
FROM pg_catalog.pg_policies
WHERE schemaname = 'public'
ORDER BY tablename, policyname;

SELECT n.nspname AS schema_name, c.relname AS table_name, c.relrowsecurity,
       c.relforcerowsecurity, pg_get_userbyid(c.relowner) AS owner
FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p')
ORDER BY c.relname;

-- ACLs include PUBLIC and default ACLs. Column grants are additional to table
-- grants; inherited roles, ownership and BYPASSRLS also affect effective access.
SELECT n.nspname AS schema_name,
       CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(acl.grantee) END AS grantee,
       pg_get_userbyid(acl.grantor) AS grantor, acl.privilege_type, acl.is_grantable
FROM pg_catalog.pg_namespace n
CROSS JOIN LATERAL pg_catalog.aclexplode(
  coalesce(n.nspacl, pg_catalog.acldefault('n', n.nspowner))) AS acl
WHERE n.nspname IN ('public', 'auth')
ORDER BY n.nspname, grantee, acl.privilege_type;

SELECT c.relname AS relation_name, c.relkind,
       CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(acl.grantee) END AS grantee,
       pg_get_userbyid(acl.grantor) AS grantor, acl.privilege_type, acl.is_grantable
FROM pg_catalog.pg_class c
JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
CROSS JOIN LATERAL pg_catalog.aclexplode(
  coalesce(c.relacl, pg_catalog.acldefault('r', c.relowner))) AS acl
WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
ORDER BY c.relname, grantee, acl.privilege_type;

SELECT c.relname AS relation_name, a.attname AS column_name,
       CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(acl.grantee) END AS grantee,
       pg_get_userbyid(acl.grantor) AS grantor, acl.privilege_type, acl.is_grantable
FROM pg_catalog.pg_class c
JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
JOIN pg_catalog.pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
CROSS JOIN LATERAL pg_catalog.aclexplode(a.attacl) AS acl
WHERE n.nspname = 'public'
ORDER BY c.relname, a.attname, grantee, acl.privilege_type;

SELECT r.rolname, r.rolsuper, r.rolbypassrls, r.rolinherit
FROM pg_catalog.pg_roles r
ORDER BY r.rolname;

SELECT pg_get_userbyid(m.roleid) AS granted_role,
       pg_get_userbyid(m.member) AS member, m.admin_option
FROM pg_catalog.pg_auth_members m
ORDER BY granted_role, member;

SELECT pg_get_userbyid(d.defaclrole) AS object_owner,
       n.nspname AS schema_name, d.defaclobjtype, d.defaclacl
FROM pg_catalog.pg_default_acl d
LEFT JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace
ORDER BY object_owner, schema_name, d.defaclobjtype;

-- Existing non-internal triggers, including ordering, enabled state and body.
SELECT c.relname AS relation_name, t.tgname, t.tgenabled,
       pg_catalog.pg_get_triggerdef(t.oid, true) AS trigger_definition,
       p.oid::regprocedure AS trigger_function,
       pg_catalog.pg_get_functiondef(p.oid) AS function_definition
FROM pg_catalog.pg_trigger t
JOIN pg_catalog.pg_class c ON c.oid = t.tgrelid
JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
JOIN pg_catalog.pg_proc p ON p.oid = t.tgfoid
WHERE n.nspname = 'public' AND NOT t.tgisinternal
ORDER BY c.relname, t.tgname;

-- All foreign keys touching relevant tables in either direction, including
-- cascades and SET NULL; compare convalidated and exact referenced columns.
SELECT n.nspname AS source_schema, c.relname AS source_table, k.conname,
       rn.nspname AS target_schema, rc.relname AS target_table,
       k.convalidated, pg_catalog.pg_get_constraintdef(k.oid, true) AS definition
FROM pg_catalog.pg_constraint k
JOIN pg_catalog.pg_class c ON c.oid = k.conrelid
JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
JOIN pg_catalog.pg_class rc ON rc.oid = k.confrelid
JOIN pg_catalog.pg_namespace rn ON rn.oid = rc.relnamespace
WHERE k.contype = 'f' AND (
  (n.nspname = 'public' AND c.relname IN
    ('users', 'user_work_centres', 'work_centres', 'machines', 'checklist_templates',
     'checklist_runs', 'checklist_answers', 'compliance_schedule_versions',
     'compliance_schedule_machines', 'compliance_obligations', 'compliance_obligation_events'))
  OR (rn.nspname = 'public' AND rc.relname IN
    ('users', 'work_centres', 'machines', 'checklist_templates', 'checklist_runs',
     'compliance_obligations')))
ORDER BY source_schema, source_table, k.conname;

-- Other constraints and indexes reveal collisions and compliance dependencies.
SELECT c.relname AS relation_name, k.conname, k.contype, k.convalidated,
       pg_catalog.pg_get_constraintdef(k.oid, true) AS definition
FROM pg_catalog.pg_constraint k
JOIN pg_catalog.pg_class c ON c.oid = k.conrelid
JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relname IN
  ('work_centres', 'machines', 'checklist_templates', 'checklist_runs',
   'checklist_answers', 'compliance_schedule_versions', 'compliance_schedule_machines',
   'compliance_obligations', 'compliance_obligation_events')
ORDER BY c.relname, k.conname;

SELECT tablename, indexname, indexdef
FROM pg_catalog.pg_indexes
WHERE schemaname = 'public' AND tablename IN
  ('work_centres', 'machines', 'checklist_templates', 'checklist_runs',
   'checklist_answers', 'compliance_schedule_versions', 'compliance_schedule_machines',
   'compliance_obligations', 'compliance_obligation_events')
ORDER BY tablename, indexname;

-- The migration's lookup must match exactly one validated single-column FK.
SELECT count(*) AS matching_validated_run_centre_fks
FROM pg_catalog.pg_constraint k
JOIN pg_catalog.pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = k.conkey[1]
JOIN pg_catalog.pg_attribute ra ON ra.attrelid = k.confrelid AND ra.attnum = k.confkey[1]
WHERE k.contype = 'f' AND k.convalidated AND cardinality(k.conkey) = 1
  AND k.conrelid = to_regclass('public.checklist_runs')
  AND k.confrelid = to_regclass('public.work_centres')
  AND a.attname = 'work_centre_id' AND ra.attname = 'id';

-- Expected: zero. NULL snapshots are intentionally not treated as orphans.
-- This does not verify whether a non-NULL historical assignment was correct.
SELECT count(*) AS orphaned_run_work_centre_ids
FROM public.checklist_runs r
LEFT JOIN public.work_centres w ON w.id = r.work_centre_id
WHERE r.work_centre_id IS NOT NULL AND w.id IS NULL;

-- Function signatures, ownership, effective configuration and ACLs; compare
-- complete definitions against the reviewed release, not just function names.
SELECT p.oid::regprocedure AS signature, pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef AS security_definer, p.proconfig AS function_settings,
       p.proacl, pg_catalog.pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public' AND p.prokind IN ('f', 'p')
  AND (p.proname IN ('generate_compliance_obligations',
    'claim_checklist_run_obligation', 'start_checklist_run_with_compliance',
    'complete_checklist_run_with_compliance', 'guard_compliance_run_write',
    'guard_compliance_answer_write', 'protect_user_roles', 'get_user_role')
    OR p.proname IN ('snapshot_checklist_work_centre', 'snapshot_obligation_work_centre',
      'prevent_checklist_history_erasure', 'unknown_work_centre_snapshot')
    OR p.prosecdef
    OR CASE WHEN p.prokind IN ('f', 'p') THEN pg_catalog.pg_get_functiondef(p.oid)
       ELSE '' END ~* '(delete[[:space:]]+from|truncate|checklist_runs|checklist_templates|checklist_answers|compliance_obligations|work_centres|machines)')
ORDER BY p.oid::regprocedure::text;

-- Effective EXECUTE is the union of these explicit/default grants and
-- inherited role memberships above. Owners and superusers have extra rights.
SELECT p.oid::regprocedure AS signature,
       CASE WHEN acl.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(acl.grantee) END AS grantee,
       pg_get_userbyid(acl.grantor) AS grantor, acl.privilege_type, acl.is_grantable
FROM pg_catalog.pg_proc p
JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
CROSS JOIN LATERAL pg_catalog.aclexplode(
  coalesce(p.proacl, pg_catalog.acldefault('f', p.proowner))) AS acl
WHERE n.nspname = 'public' AND p.prokind IN ('f', 'p')
ORDER BY p.oid::regprocedure::text, grantee;

-- Public views and materialized views can expose data through owner rights
-- or depend on policies whose results change after maintenance read access.
SELECT n.nspname AS schema_name, c.relname AS view_name, c.relkind,
       pg_get_userbyid(c.relowner) AS owner, c.reloptions,
       pg_catalog.pg_get_viewdef(c.oid, true) AS definition
FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind IN ('v', 'm')
ORDER BY c.relname;

-- Identify optional scheduler metadata without assuming its schema exists.
-- If installed, an authorized owner must separately inspect jobs and external
-- schedulers; job commands can contain secrets and are intentionally not dumped.
SELECT extname, extversion FROM pg_catalog.pg_extension WHERE extname = 'pg_cron';
SELECT n.nspname AS schema_name, c.relname, c.relkind
FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'cron' AND c.relname IN ('job', 'job_run_details');

COMMIT;
