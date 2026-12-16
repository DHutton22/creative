-- creative-compliance-readiness.sql
-- READ-ONLY diagnostic for the Creative Composites compliance release.
-- Safe to run in the production Supabase SQL Editor: it is a single SELECT
-- statement and changes nothing. Supabase shows only the last result, which is
-- why everything is returned as one table: section | check_name | status | detail.
-- status: OK = as expected, ATTENTION = look at this, INFO = just a number.

WITH expected_functions(fn) AS (
  VALUES ('generate_compliance_obligations'), ('claim_checklist_run_obligation'),
         ('start_checklist_run_with_compliance'), ('complete_checklist_run_with_compliance'),
         ('guard_compliance_run_write'), ('guard_compliance_answer_write'),
         ('require_failure_comments'), ('stage2_save_checklist_answer'),
         ('stage2_answer_revision'), ('protect_user_roles')
),
expected_triggers(trg, tbl) AS (
  VALUES ('compliance_guard_run_write', 'checklist_runs'),
         ('compliance_guard_answer_write', 'checklist_answers'),
         ('stage2_require_failure_comments', 'checklist_runs'),
         ('stage2_answer_revision', 'checklist_answers'),
         ('protect_user_roles', 'users')
),
expected_indexes(idx) AS (
  VALUES ('compliance_one_active_claim'), ('compliance_obligation_occurrence_unique'),
         ('checklist_answers_run_item_unique')
),
rows_out AS (
  -- 1. database objects --------------------------------------------------------
  SELECT 1 AS ord, 'objects' AS section, 'function ' || e.fn AS check_name,
         CASE WHEN EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = e.fn)
              THEN 'OK' ELSE 'ATTENTION' END AS status,
         CASE WHEN EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = e.fn)
              THEN 'present' ELSE 'MISSING - migration not fully applied' END AS detail
  FROM expected_functions e
  UNION ALL
  SELECT 2, 'objects', 'trigger ' || t.trg,
         CASE WHEN EXISTS (SELECT 1 FROM pg_trigger g WHERE NOT g.tgisinternal AND g.tgname = t.trg) THEN 'OK' ELSE 'ATTENTION' END,
         CASE WHEN EXISTS (SELECT 1 FROM pg_trigger g WHERE NOT g.tgisinternal AND g.tgname = t.trg)
              THEN 'present on ' || t.tbl ELSE 'MISSING' END
  FROM expected_triggers t
  UNION ALL
  SELECT 3, 'objects', 'index ' || i.idx,
         CASE WHEN EXISTS (SELECT 1 FROM pg_indexes x WHERE x.schemaname = 'public' AND x.indexname = i.idx) THEN 'OK' ELSE 'ATTENTION' END,
         CASE WHEN EXISTS (SELECT 1 FROM pg_indexes x WHERE x.schemaname = 'public' AND x.indexname = i.idx) THEN 'present' ELSE 'MISSING' END
  FROM expected_indexes i

  -- 2. feature switches --------------------------------------------------------
  UNION ALL
  SELECT 4, 'switches', 'database setting ' || s.name,
         'INFO', CASE WHEN s.enabled THEN 'ON' ELSE 'off (default)' END
  FROM public.stage2_feature_settings s

  -- 3. security ----------------------------------------------------------------
  UNION ALL
  SELECT 5, 'security', 'admins in public.users', 'INFO',
         (SELECT count(*)::text FROM public.users WHERE role::text = 'admin') || ' admin account(s) - confirm this is the expected number'
  UNION ALL
  SELECT 6, 'security', 'anon/authenticated direct grants on compliance ledger tables',
         CASE WHEN (SELECT count(*) FROM information_schema.role_table_grants
                    WHERE table_schema = 'public' AND table_name LIKE 'compliance\_%'
                      AND grantee IN ('anon', 'authenticated')) = 0 THEN 'OK' ELSE 'ATTENTION' END,
         (SELECT count(*) FROM information_schema.role_table_grants
          WHERE table_schema = 'public' AND table_name LIKE 'compliance\_%'
            AND grantee IN ('anon', 'authenticated'))::text || ' grant(s) (expected 0: ledger is service-role/RPC only)'
  UNION ALL
  SELECT 7, 'security', 'anon can run the obligation generator',
         CASE WHEN to_regprocedure('public.generate_compliance_obligations(date,date)') IS NULL THEN 'ATTENTION'
              WHEN has_function_privilege('anon', 'public.generate_compliance_obligations(date,date)', 'EXECUTE')
                OR has_function_privilege('authenticated', 'public.generate_compliance_obligations(date,date)', 'EXECUTE')
              THEN 'ATTENTION' ELSE 'OK' END,
         CASE WHEN to_regprocedure('public.generate_compliance_obligations(date,date)') IS NULL THEN 'function missing'
              WHEN has_function_privilege('anon', 'public.generate_compliance_obligations(date,date)', 'EXECUTE')
                OR has_function_privilege('authenticated', 'public.generate_compliance_obligations(date,date)', 'EXECUTE')
              THEN 'anon or authenticated CAN execute it (expected: service_role only)' ELSE 'no (service_role only)' END
  UNION ALL
  SELECT 8, 'security', 'policies on public.users', 'INFO',
         (SELECT count(*) FROM pg_policies WHERE schemaname = 'public' AND tablename = 'users')::text
         || ' polic(ies); role changes by ordinary users are blocked by the protect_user_roles trigger'

  -- 4. schedule data -----------------------------------------------------------
  UNION ALL
  SELECT 9, 'schedules', 'schedule versions', 'INFO',
         (SELECT count(*) FROM public.compliance_schedule_versions)::text || ' total, '
         || (SELECT count(*) FROM public.compliance_schedule_versions WHERE frequency = 'daily')::text || ' daily, '
         || (SELECT count(*) FROM public.compliance_schedule_versions WHERE frequency = 'weekly')::text || ' weekly'
  UNION ALL
  SELECT 10, 'schedules', 'machines assigned to schedules', 'INFO',
         (SELECT count(*) FROM public.compliance_schedule_machines)::text || ' assignment(s)'
  UNION ALL
  SELECT 11, 'schedules', 'active daily/weekly templates with NO schedule',
         CASE WHEN n = 0 THEN 'OK' ELSE 'ATTENTION' END,
         n::text || ' template(s) would never generate obligations (set a schedule before enabling the generator)'
  FROM (SELECT count(*) AS n FROM public.checklist_templates t
        WHERE t.status::text = 'active' AND t.frequency IN ('daily', 'weekly')
          AND NOT EXISTS (SELECT 1 FROM public.compliance_schedule_versions v WHERE v.template_id = t.id)) q
  UNION ALL
  SELECT 12, 'schedules', 'schedules with unsupported mode or weekdays',
         CASE WHEN n = 0 THEN 'OK' ELSE 'ATTENTION' END, n::text || ' row(s)'
  FROM (SELECT count(*) AS n FROM public.compliance_schedule_versions
        WHERE (frequency = 'daily' AND schedule_mode <> 'fixed_schedule')
           OR (frequency = 'weekly' AND schedule_mode <> 'previous_completion')
           OR frequency NOT IN ('daily', 'weekly')
           OR cardinality(operating_weekdays) = 0) q

  -- 5. obligations and runs ----------------------------------------------------
  UNION ALL
  SELECT 13, 'obligations', 'obligations by status', 'INFO',
         coalesce((SELECT string_agg(status || ': ' || c::text, ', ' ORDER BY status)
                   FROM (SELECT status, count(*) AS c FROM public.compliance_obligations GROUP BY status) s),
                  'none yet')
  UNION ALL
  SELECT 14, 'obligations', 'outstanding and already overdue',
         CASE WHEN n = 0 THEN 'OK' ELSE 'INFO' END, n::text || ' obligation(s)'
  FROM (SELECT count(*) AS n FROM public.compliance_obligations WHERE status = 'outstanding' AND due_at < now()) q
  UNION ALL
  SELECT 15, 'obligations', 'events recorded', 'INFO',
         (SELECT count(*) FROM public.compliance_obligation_events)::text || ' event(s)'
  UNION ALL
  SELECT 16, 'runs', 'checklist runs in progress', 'INFO',
         (SELECT count(*) FROM public.checklist_runs WHERE status::text = 'in_progress')::text
         || ' (check before switching start/complete flags on)'
  UNION ALL
  SELECT 17, 'runs', 'runs linked to an obligation', 'INFO',
         (SELECT count(*) FROM public.checklist_runs WHERE obligation_id IS NOT NULL)::text || ' run(s)'
  UNION ALL
  SELECT 18, 'runs', 'runs with two active claims on one obligation',
         CASE WHEN n = 0 THEN 'OK' ELSE 'ATTENTION' END, n::text || ' obligation(s)'
  FROM (SELECT count(*) AS n FROM (SELECT obligation_id FROM public.checklist_runs
        WHERE obligation_id IS NOT NULL AND status::text = 'in_progress'
        GROUP BY obligation_id HAVING count(*) > 1) d) q
  UNION ALL
  SELECT 19, 'answers', 'duplicate answers for one run and item',
         CASE WHEN n = 0 THEN 'OK' ELSE 'ATTENTION' END, n::text || ' duplicated pair(s)'
  FROM (SELECT count(*) AS n FROM (SELECT 1 FROM public.checklist_answers GROUP BY run_id, item_id HAVING count(*) > 1) d) q
  UNION ALL
  SELECT 20, 'answers', 'total answers / total runs', 'INFO',
         (SELECT count(*) FROM public.checklist_answers)::text || ' answers, '
         || (SELECT count(*) FROM public.checklist_runs)::text || ' runs'
)
SELECT section, check_name, status, detail
FROM rows_out
ORDER BY ord, check_name;
