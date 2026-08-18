-- Smoke test: a hypothetical index must be created AND influence a plan.
-- hypopg hooks get_relation_info to inject indexes the planner then costs, so a
-- mismatched build shows up as an index that exists but never changes anything.
create extension if not exists hypopg;

drop table if exists smoke_hypo cascade;
create table smoke_hypo (id serial primary key, uid int, name text);
insert into smoke_hypo (uid, name)
  select i % 500, 'n' || i from generate_series(1, 20000) i;
vacuum analyze smoke_hypo;

do $$
declare
  plan text := '';
  line text;
  before_cost text := '';
begin
  for line in execute 'explain select * from smoke_hypo where uid = 42' loop
    before_cost := before_cost || line || E'\n';
  end loop;
  if before_cost not like '%Seq Scan%' then
    raise exception E'hypopg: expected a seq scan before the hypothetical index.\n%', before_cost;
  end if;

  perform hypopg_create_index('create index on smoke_hypo (uid)');

  for line in execute 'explain select * from smoke_hypo where uid = 42' loop
    plan := plan || line || E'\n';
  end loop;

  if plan ~ '(NaN|Infinity)' then
    raise exception E'hypopg: non-finite cost in plan - extension ABI does not match this build.\n%', plan;
  end if;

  -- The hypothetical index has to actually be picked, or hypopg is inert here.
  if plan not like '%<%>%' and plan not like '%Index Scan%' then
    raise exception E'hypopg: hypothetical index did not change the plan.\n%', plan;
  end if;
end $$;

select hypopg_reset();
drop table smoke_hypo cascade;
