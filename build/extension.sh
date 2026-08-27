#!/bin/bash
# Compile one extension from source against a fork image, then prove it works.
#
#   ./build/extension.sh <image> <extension> [more extensions...]
#
# Produces <image>-<ext1>[-<ext2>...] with each extension compiled against that
# exact image's pg_config. Never installs a package: an extension built against
# stock Postgres loads here without complaint and then emits NaN costs, so the
# planner silently refuses its index. See docs/abi.md.
set -euo pipefail

IMAGE="${1:?usage: extension.sh <image> <extension>...}"
shift
[ $# -gt 0 ] || { echo "no extensions named"; exit 1; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# The major decides which ref of each extension can build; ask the image itself
# rather than trusting a tag name.
MAJOR=$(docker run --rm --entrypoint sh "$IMAGE" -c \
  '/usr/local/pgsql/bin/pg_config --version' | sed -E 's/[^0-9]*([0-9]+).*/\1/')
echo "==> $IMAGE reports PostgreSQL $MAJOR"

TAG="$IMAGE"
PRELOADS=""
CONFS=""

for ext in "$@"; do
  recipe="$ROOT/extensions/$ext.recipe"
  [ -f "$recipe" ] || { echo "no recipe for '$ext' (expected $recipe)"; exit 1; }

  NAME= SOURCE= REF_DEFAULT= BUILD_DEPS= RUNTIME_DEPS= PRELOAD= CONF= BUILD= REQUIRES=
  # shellcheck disable=SC1090
  . "$recipe"

  # An extension whose control file requires another fails at CREATE EXTENSION with
  # a message about the missing extension rather than about the image. Check here,
  # where the fix is obvious.
  for need in ${REQUIRES:-}; do
    case " $* " in
      *" $need "*) ;;
      *) echo "$ext requires '$need'; name it before $ext in the argument list"; exit 1 ;;
    esac
  done

  # Per-major override wins; a single pinned ref does not build across seven majors.
  override="REF_pg${MAJOR}"
  ref="${!override:-$REF_DEFAULT}"
  [ -n "$ref" ] || { echo "$ext: no ref for pg-$MAJOR"; exit 1; }
  echo "==> $ext $ref"

  # Build stage tracks the base image, so a recipe needing a newer toolchain is a
  # base-image decision rather than a per-recipe escape hatch.
  BUILD_IMAGE_TAG="${BUILD_IMAGE_TAG:-3.22}"

  # A shared library needs its dependencies present at run time too, not only to
  # link against: pg_net.so links libcurl, and the runtime image carries none of
  # the build packages.
  if [ -n "${RUNTIME_DEPS:-}" ]; then
    runtime_install="RUN apk add --no-cache ${RUNTIME_DEPS}"
  else
    runtime_install="# no runtime packages"
  fi

  # Most extensions are PGXS. Those that are not declare BUILD themselves.
  build_cmd="${BUILD:-make OPTFLAGS=\"\" PG_CONFIG=\$PG_CONFIG && make install PG_CONFIG=\$PG_CONFIG}"

  out="${TAG}-${NAME}"
  cat > "$WORK/Dockerfile" <<DOCKERFILE
FROM alpine:${BUILD_IMAGE_TAG} AS build
# icu-dev unconditionally: the base is built --with-icu, so pg_locale.h includes
# <unicode/ucol.h> and every extension compiling against the server headers needs
# it. A property of the base image, not of any one recipe.
RUN apk add --no-cache icu-dev ${BUILD_DEPS:-build-base git}
ENV PG_CONFIG=/usr/local/pgsql/bin/pg_config
ENV PG_MAJOR=${MAJOR}
# Headers and pg_config come from the image itself, so the extension is compiled
# against exactly the tree it will be loaded into.
COPY --from=pgsrc /usr/local/pgsql /usr/local/pgsql
RUN git clone --branch ${ref} --depth 1 ${SOURCE} /src && \\
    cd /src && \\
    ${build_cmd}

FROM pgsrc
USER root
${runtime_install}
USER postgres
COPY --from=build /usr/local/pgsql/lib/ /usr/local/pgsql/lib/
COPY --from=build /usr/local/pgsql/share/extension/ /usr/local/pgsql/share/extension/
COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
DOCKERFILE
  cp "$ROOT/build/docker-entrypoint.sh" "$WORK/docker-entrypoint.sh"

  # Not --quiet: when a recipe breaks in CI the compiler output is the whole
  # diagnostic, and suppressing it leaves a failure that says only "exit code 2".
  #
  # Teed rather than redirected, so the output reaches whoever is reading this
  # script while the build runs. Compiling one extension can be twenty minutes
  # — VectorChord's Rust toolchain on PG 14 was — and between `==> $ext $ref`
  # and `built $out` a redirect leaves the reader nothing at all. Query
  # Doctor's platform called such a build stalled 44 seconds before it
  # succeeded (Query-Doctor/Site#4181). The log file stays: the failure tail
  # below is the diagnostic, and it reads better collected than scrolled back
  # to.
  if ! docker build --progress=plain \
       --build-context "pgsrc=docker-image://$TAG" \
       -t "$out" "$WORK" 2>&1 | tee "$WORK/build.log"; then
    echo "    $ext: BUILD FAILED"
    tail -40 "$WORK/build.log" | sed 's/^/      /'
    exit 1
  fi
  echo "    built $out"
  TAG="$out"
  [ -n "${PRELOAD:-}" ] && PRELOADS="${PRELOADS:+$PRELOADS,}$PRELOAD"
  [ -n "${CONF:-}" ] && CONFS="${CONFS:+$CONFS
}$CONF"
done

echo "==> smoke testing $TAG"
name="smoke-$$"
docker rm -f "$name" >/dev/null 2>&1 || true
docker run -d --name "$name" \
  -e QD_PRELOAD="$PRELOADS" -e QD_CONF="$CONFS" "$TAG" >/dev/null
trap 'docker rm -f "$name" >/dev/null 2>&1; rm -rf "$WORK"' EXIT

for _ in $(seq 1 40); do
  docker exec "$name" psql -U postgres -tAc 'select 1' >/dev/null 2>&1 && break
  sleep 1
done

failed=0
for ext in "$@"; do
  smoke="$ROOT/extensions/$ext.sql"
  [ -f "$smoke" ] || { echo "    $ext: NO SMOKE TEST - not proven"; failed=1; continue; }
  if docker exec -i "$name" psql -U postgres -v ON_ERROR_STOP=1 -q < "$smoke" >/tmp/smoke.log 2>&1; then
    echo "    $ext: ok"
  else
    echo "    $ext: FAILED"
    sed 's/^/      /' /tmp/smoke.log | head -12
    failed=1
  fi
done

[ "$failed" = 0 ] || exit 1
echo "$TAG"
