-- Smoke test: pg_cron has no index AM, so the ABI surface it touches is the
-- background worker and the catalog, not the planner. Prove it loads, schedules,
-- and that its own table plans without non-finite costs.
create extension if not exists pg_cron;

do $$
declare
  v_jobid bigint;
  plan text := '';
  line text;
begin
  select cron.schedule('smoke-job', '5 seconds', 'select 1') into v_jobid;
  if v_jobid is null then
    raise exception 'pg_cron: schedule() returned no job id';
  end if;

  if not exists (select 1 from cron.job j where j.jobid = v_jobid) then
    raise exception 'pg_cron: scheduled job is not in cron.job';
  end if;

  for line in execute 'explain select * from cron.job where jobid = 1' loop
    plan := plan || line || E'\n';
  end loop;
  if plan ~ '(NaN|Infinity)' then
    raise exception E'pg_cron: non-finite cost in plan.\n%', plan;
  end if;

  perform cron.unschedule(v_jobid);
end $$;
