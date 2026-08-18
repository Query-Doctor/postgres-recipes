#!/bin/sh
# QD_PRELOAD  comma-separated shared_preload_libraries entries
# QD_CONF     newline-separated postgresql.conf lines
#
# Extensions that need either cannot be created without it - pg_cron refuses to
# install unless cron.database_name names the current database, and timescaledb
# needs preloading - so the recipe declares them and this honours them.
set -e

if [ ! -s "$PGDATA/PG_VERSION" ]; then
    initdb -D "$PGDATA" >/dev/null
    echo "listen_addresses = '0.0.0.0'" >> "$PGDATA/postgresql.conf"
    echo "host all all 0.0.0.0/0 trust" >> "$PGDATA/pg_hba.conf"

    preload="pg_stat_statements"
    [ -n "${QD_PRELOAD:-}" ] && preload="$preload,$QD_PRELOAD"
    echo "shared_preload_libraries = '$preload'" >> "$PGDATA/postgresql.conf"

    if [ -n "${QD_CONF:-}" ]; then
        printf '%s\n' "$QD_CONF" >> "$PGDATA/postgresql.conf"
    fi
fi

exec postgres -D "$PGDATA" "$@"
