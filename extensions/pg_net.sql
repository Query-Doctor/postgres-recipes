-- Smoke test: pg_net has no index AM and no planner hooks, so the surface is the
-- background worker and its queue tables. Prove it loads, accepts a request, and
-- that its own tables plan sanely.
create extension if not exists pg_net;

do $$
declare
  req_id bigint;
  plan text := '';
  line text;
begin
  -- No network call is awaited here; enqueueing is enough to show the worker
  -- registered and the queue is writable.
  select net.http_get('http://localhost/') into req_id;
  if req_id is null then
    raise exception 'pg_net: http_get returned no request id';
  end if;

  for line in execute 'explain select * from net._http_response where id = 1' loop
    plan := plan || line || E'\n';
  end loop;
  if plan ~ '(NaN|Infinity)' then
    raise exception E'pg_net: non-finite cost in plan.\n%', plan;
  end if;
end $$;
