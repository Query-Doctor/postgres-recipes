-- Smoke test: the extension loads, its index builds, and the planner CHOOSES it.
--
-- The last part is the whole point. A vector.so compiled against stock Postgres
-- loads here without complaint, builds both index types and returns correct rows;
-- only the plan reveals that its cost estimates are garbage. See docs/abi.md.
--
-- Deliberately uses FORMAT TEXT rather than JSON: a mismatched extension emits
-- bare NaN into the plan, which is not valid JSON, so a jsonb cast fails before
-- any assertion runs and the diagnostic points at the parser instead of the bug.
create extension if not exists vector;

drop table if exists smoke_vec cascade;
create table smoke_vec (id serial primary key, embedding vector(3));
insert into smoke_vec (embedding)
  select array[i, i * 2, i * 3]::vector from generate_series(1, 2000) i;

create index smoke_vec_hnsw on smoke_vec using hnsw (embedding vector_l2_ops);
vacuum analyze smoke_vec;

do $$
declare
  plan text := '';
  line text;
begin
  for line in
    execute 'explain select id from smoke_vec order by embedding <-> ''[10,20,30]'' limit 5'
  loop
    plan := plan || line || E'\n';
  end loop;

  -- A non-finite cost is the direct signature: amcostestimate wrote through a
  -- struct it disagrees with the server about.
  if plan ~ '(NaN|Infinity)' then
    raise exception E'vector: non-finite cost in plan - extension ABI does not match this build.\n%', plan;
  end if;

  -- And the consequence: an index the planner will not touch.
  if plan not like '%smoke_vec_hnsw%' then
    raise exception E'vector: planner did not choose the hnsw index.\n%', plan;
  end if;
end $$;

-- Correct rows are necessary but not sufficient - a mismatched build returns
-- these perfectly well, off a sequential scan.
do $$
declare
  got text;
begin
  select string_agg(id::text, ',' order by id) into got
    from (select id from smoke_vec order by embedding <-> '[10,20,30]' limit 3) t;
  if got is null or got = '' then
    raise exception 'vector: similarity query returned no rows';
  end if;
end $$;

drop table smoke_vec cascade;
