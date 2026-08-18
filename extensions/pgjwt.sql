-- Smoke test: pgjwt is SQL functions over pgcrypto, so there is no ABI surface at
-- all. What can break is the dependency - it is useless without pgcrypto - and the
-- round trip.
create extension if not exists pgcrypto;
create extension if not exists pgjwt;

do $$
declare
  token text;
  payload json;
begin
  token := sign('{"sub":"smoke","role":"tester"}'::json, 'secret');
  if token is null or token = '' then
    raise exception 'pgjwt: sign() produced nothing';
  end if;

  -- verify() declares OUT params, so no column definition list is allowed.
  select v.payload into payload from verify(token, 'secret') v;
  if payload->>'sub' is distinct from 'smoke' then
    raise exception 'pgjwt: round trip lost the payload, got %', payload;
  end if;

  if not (select v.valid from verify(token, 'secret') v) then
    raise exception 'pgjwt: token did not verify against its own secret';
  end if;
end $$;
