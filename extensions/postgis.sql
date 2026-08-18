-- Smoke test: postgis contributes types and a GiST opclass, so the thing to prove
-- is that a spatial index gets built AND chosen. A mismatched build returns correct
-- geometry answers off a sequential scan.
create extension if not exists postgis;

drop table if exists smoke_geo cascade;
create table smoke_geo (id serial primary key, geom geometry(Point, 4326));
-- A 100x100 grid over (-10,-10)..(10,10), so the envelope below really does
-- contain points. Both axes have to span the range - collapsing one is easy to do
-- by accident and leaves the predicate matching nothing.
insert into smoke_geo (geom)
  select st_setsrid(st_makepoint((i % 100) * 0.2 - 10, ((i / 100) % 100) * 0.2 - 10), 4326)
  from generate_series(1, 10000) i;

create index smoke_geo_gist on smoke_geo using gist (geom);
vacuum analyze smoke_geo;

do $$
declare
  plan text := '';
  line text;
begin
  for line in execute
    'explain select id from smoke_geo
       where geom && st_makeenvelope(0, 0, 10, 10, 4326)'
  loop
    plan := plan || line || E'\n';
  end loop;

  if plan ~ '(NaN|Infinity)' then
    raise exception E'postgis: non-finite cost in plan - extension ABI does not match this build.\n%', plan;
  end if;

  if plan not like '%smoke_geo_gist%' then
    raise exception E'postgis: planner did not choose the gist index.\n%', plan;
  end if;
end $$;

do $$
declare
  n int;
begin
  select count(*) into n from smoke_geo
    where st_within(geom, st_makeenvelope(0, 0, 10, 10, 4326));
  if n = 0 then
    raise exception 'postgis: spatial predicate matched nothing';
  end if;
end $$;

drop table smoke_geo cascade;
