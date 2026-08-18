-- Smoke test: pgsodium is libsodium bindings - no index AM, no planner hooks - so
-- the surface is that the .so loads with its runtime dependency present and the
-- primitives round-trip.
create extension if not exists pgsodium;

do $$
declare
  key bytea;
  nonce bytea;
  cipher bytea;
  plain bytea;
begin
  key := pgsodium.crypto_secretbox_keygen();
  nonce := pgsodium.crypto_secretbox_noncegen();
  cipher := pgsodium.crypto_secretbox('smoke test'::bytea, nonce, key);
  if cipher is null then
    raise exception 'pgsodium: encryption produced nothing';
  end if;

  plain := pgsodium.crypto_secretbox_open(cipher, nonce, key);
  if convert_from(plain, 'utf8') is distinct from 'smoke test' then
    raise exception 'pgsodium: round trip did not return the plaintext';
  end if;
end $$;
