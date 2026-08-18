-- Smoke test: PGroonga is an index AM for full-text search. Same failure shape as
-- any index AM under an ABI mismatch - correct rows, unused index.
create extension if not exists pgroonga;

drop table if exists smoke_fts cascade;
create table smoke_fts (id serial primary key, body text);
insert into smoke_fts (body)
  select case when i % 7 = 0 then 'the quick brown fox ' || i
              else 'lorem ipsum dolor ' || i end
  from generate_series(1, 5000) i;

create index smoke_fts_pgroonga on smoke_fts using pgroonga (body);
vacuum analyze smoke_fts;

do $$
declare
  plan text := '';
  line text;
  hits int;
begin
  for line in execute 'explain select id from smoke_fts where body &@ ''brown''' loop
    plan := plan || line || E'\n';
  end loop;

  if plan ~ '(NaN|Infinity)' then
    raise exception E'pgroonga: non-finite cost in plan - extension ABI does not match this build.\n%', plan;
  end if;

  if plan not like '%smoke_fts_pgroonga%' then
    raise exception E'pgroonga: planner did not choose the pgroonga index.\n%', plan;
  end if;

  select count(*) into hits from smoke_fts where body &@ 'brown';
  if hits = 0 then
    raise exception 'pgroonga: full-text match returned nothing';
  end if;
end $$;

drop table smoke_fts cascade;
