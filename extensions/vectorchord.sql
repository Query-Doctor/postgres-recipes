-- Smoke test: VectorChord is an index access method, the class where an ABI
-- mismatch does its damage - the index builds, rows come back correct, and the
-- planner quietly never uses it.
create extension if not exists vchord cascade;

drop table if exists smoke_vchord cascade;
create table smoke_vchord (id serial primary key, embedding vector(3));
insert into smoke_vchord (embedding)
  select array[i, i * 2, i * 3]::vector from generate_series(1, 2000) i;

create index smoke_vchord_idx on smoke_vchord
  using vchordrq (embedding vector_l2_ops);
vacuum analyze smoke_vchord;

do $$
declare
  plan text := '';
  line text;
begin
  for line in execute
    'explain select id from smoke_vchord order by embedding <-> ''[10,20,30]'' limit 5'
  loop
    plan := plan || line || E'\n';
  end loop;

  if plan ~ '(NaN|Infinity)' then
    raise exception E'vectorchord: non-finite cost in plan - extension ABI does not match this build.\n%', plan;
  end if;

  if plan not like '%smoke_vchord_idx%' then
    raise exception E'vectorchord: planner did not choose the vchordrq index.\n%', plan;
  end if;
end $$;

drop table smoke_vchord cascade;
