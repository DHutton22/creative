-- Candidate for separately approved manual deployment. Review live writers,
-- definer functions, triggers, role protection and ACLs before running.
BEGIN;
SET LOCAL lock_timeout = '5s';

DO $$
DECLARE
  target oid := to_regclass('public.user_work_centres');
  client record;
BEGIN
  IF target IS NULL OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_class
    WHERE oid = target AND relkind = 'r' AND NOT relrowsecurity
  ) OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_inherits WHERE inhparent = target
  ) THEN
    RAISE EXCEPTION 'Expected an unpartitioned membership table without children and with RLS disabled';
  END IF;

  IF (SELECT count(*) FROM pg_catalog.pg_roles
      WHERE rolname IN ('anon', 'authenticated')) <> 2 THEN
    RAISE EXCEPTION 'Expected both Supabase client roles';
  END IF;

  FOR client IN SELECT oid, rolname FROM pg_catalog.pg_roles
                WHERE rolname IN ('anon', 'authenticated')
  LOOP
    -- Require the documented table-level grants and no grant options. This
    -- makes the supplied rollback restore the known direct client privileges.
    IF (SELECT count(*)
        FROM pg_catalog.pg_class c
        CROSS JOIN LATERAL pg_catalog.aclexplode(
          coalesce(c.relacl, pg_catalog.acldefault('r', c.relowner))
        ) acl
        WHERE c.oid = target AND acl.grantee = client.oid
          AND acl.privilege_type IN ('INSERT', 'UPDATE', 'DELETE')
          AND NOT acl.is_grantable) <> 3
       OR EXISTS (
        SELECT 1 FROM pg_catalog.pg_class c
        CROSS JOIN LATERAL pg_catalog.aclexplode(
          coalesce(c.relacl, pg_catalog.acldefault('r', c.relowner))
        ) acl
        WHERE c.oid = target AND acl.grantee = client.oid
          AND acl.privilege_type IN ('INSERT', 'UPDATE', 'DELETE')
          AND acl.is_grantable
       )
       OR EXISTS (
        SELECT 1 FROM pg_catalog.pg_attribute a
        CROSS JOIN LATERAL pg_catalog.aclexplode(a.attacl) acl
        WHERE a.attrelid = target AND a.attnum > 0 AND NOT a.attisdropped
          AND acl.grantee = client.oid
          AND acl.privilege_type IN ('INSERT', 'UPDATE')
       ) THEN
      RAISE EXCEPTION 'Unexpected direct write grants for %; review ACLs', client.rolname;
    END IF;

    -- Direct client TRUNCATE is safe to revoke below. A grant option may
    -- have downstream grants, so fail rather than cascade through other roles.
    IF EXISTS (
      SELECT 1
      FROM pg_catalog.pg_class c
      CROSS JOIN LATERAL pg_catalog.aclexplode(
        coalesce(c.relacl, pg_catalog.acldefault('r', c.relowner))
      ) acl
      WHERE c.oid = target
        AND acl.grantee = client.oid
        AND acl.privilege_type = 'TRUNCATE'
        AND acl.is_grantable
    ) THEN
      RAISE EXCEPTION 'Client % has grantable TRUNCATE; review downstream grants', client.rolname;
    END IF;
  END LOOP;

  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'service_role') THEN
    RAISE EXCEPTION 'Expected service_role';
  END IF;
  IF NOT pg_catalog.has_schema_privilege('service_role', 'public', 'USAGE')
     OR NOT pg_catalog.has_table_privilege('service_role', target, 'SELECT')
     OR NOT pg_catalog.has_table_privilege('service_role', target, 'INSERT')
     OR NOT pg_catalog.has_table_privilege('service_role', target, 'UPDATE')
     OR NOT pg_catalog.has_table_privilege('service_role', target, 'DELETE') THEN
    RAISE EXCEPTION 'Expected service_role membership management privileges';
  END IF;
END;
$$;

REVOKE INSERT, UPDATE, DELETE, TRUNCATE
  ON public.user_work_centres FROM anon, authenticated;

DO $$
DECLARE
  target oid := 'public.user_work_centres'::regclass;
  client record;
  inherited record;
BEGIN
  -- Include reachable NOINHERIT roles: a SQL-capable caller may SET ROLE.
  FOR client IN SELECT oid, rolname FROM pg_catalog.pg_roles
                WHERE rolname IN ('anon', 'authenticated')
  LOOP
    FOR inherited IN
      SELECT r.oid, r.rolname FROM pg_catalog.pg_roles r
      WHERE pg_catalog.pg_has_role(client.oid, r.oid, 'MEMBER')
    LOOP
      IF pg_catalog.has_table_privilege(inherited.oid, target, 'INSERT')
         OR pg_catalog.has_table_privilege(inherited.oid, target, 'UPDATE')
         OR pg_catalog.has_table_privilege(inherited.oid, target, 'DELETE')
         OR pg_catalog.has_table_privilege(inherited.oid, target, 'TRUNCATE')
         OR pg_catalog.has_any_column_privilege(inherited.oid, target, 'INSERT')
         OR pg_catalog.has_any_column_privilege(inherited.oid, target, 'UPDATE') THEN
        RAISE EXCEPTION 'Client % retains write access through role % or PUBLIC',
          client.rolname, inherited.rolname;
      END IF;
    END LOOP;
  END LOOP;
END;
$$;

COMMIT;
