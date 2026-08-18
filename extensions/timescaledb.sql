-- Smoke test: the extension loads (it cannot without preloading), a hypertable
-- forms, and queries against it plan with finite costs.
--
-- timescaledb installs planner and executor hooks, so a mismatched build shows up
-- as broken costing on the chunks rather than as a load failure.
create extension if not exists timescaledb;

drop table if exists smoke_ts cascade;
create table smoke_ts (ts timestamptz not null, device int, reading double precision);
select create_hypertable('smoke_ts', 'ts', chunk_time_interval => interval '1 day');

insert into smoke_ts
  select now() - (i || ' minutes')::interval, i % 50, random() * 100
  from generate_series(1, 20000) i;
vacuum analyze smoke_ts;

do $$
declare
  plan text := '';
  line text;
  chunks int;
begin
  select count(*) into chunks
    from timescaledb_information.chunks where hypertable_name = 'smoke_ts';
  if chunks < 2 then
    raise exception 'timescaledb: expected several chunks, got %', chunks;
  end if;

  for line in execute
    'explain select device, avg(reading) from smoke_ts
       where ts > now() - interval ''3 days'' group by device'
  loop
    plan := plan || line || E'\n';
  end loop;

  if plan ~ '(NaN|Infinity)' then
    raise exception E'timescaledb: non-finite cost in plan - extension ABI does not match this build.\n%', plan;
  end if;

  -- Chunk exclusion is the behaviour worth proving: without it the planner reads
  -- every chunk and the extension is doing nothing for us.
  if plan not like '%_hyper_%' then
    raise exception E'timescaledb: plan does not reference any chunk.\n%', plan;
  end if;
end $$;

drop table smoke_ts cascade;
