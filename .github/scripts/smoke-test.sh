#!/usr/bin/env bash
# Smoke test of the app image in the real deploy stack (deploy/compose.yaml: app, Postgres 16,
# Caddy), the way the demo runs it: production settings, no Aspire, health checks on.
#
#   smoke-test.sh <candidate-image> [previous-image]
#
# With a previous image (the one deployed now, e.g. ghcr.io/...:latest), the stack first starts
# on it, then switches to the candidate on the same database. That runs the candidate's
# migrations against last version's schema, as every deploy does. The previous image runs with
# the deploy files of its own commit (its revision label), since those change too (0018). If it
# can't be pulled or doesn't start, it warns and tests the candidate on a fresh database.
#
# Passes when `docker compose up --wait` gets every container healthy, /health answers "Healthy"
# through Caddy over HTTPS, the sign-in page and the CSS load, the app connects as its own
# database user, which owns nothing (0018), and neither the app nor the migrations logged an
# error. Caddy is published on a free local port, not 80 and 443, so a runner that already uses
# those doesn't matter.
set -euo pipefail

candidate=${1:?usage: smoke-test.sh <candidate-image> [previous-image]}
previous=${2:-}
repo=$(cd "$(dirname "$0")/../.." && pwd)

# Work on a copy of the deploy files so nothing lands in the checkout.
work=$(mktemp -d)
deploy_files() { cp "$1"/* "$work/"; }
cat > "$work/.env" <<EOF
POSTGRES_PASSWORD=smoke-$(openssl rand -hex 12)
MIGRATOR_PASSWORD=smoke-$(openssl rand -hex 12)
APP_PASSWORD=smoke-$(openssl rand -hex 12)
SITE_ADDRESS=localhost
DATA_DIR=$work/data
EOF
# Publish Caddy's HTTPS on a free port on 127.0.0.1 instead of the deploy file's 80 and 443.
cat > "$work/smoke.override.yaml" <<'EOF'
services:
  caddy:
    ports: !override
      - "127.0.0.1::443"
EOF
compose() {
  docker compose --project-directory "$work" -p fooddrivehq-smoke \
    -f "$work/compose.yaml" -f "$work/smoke.override.yaml" "$@"
}

cleanup() {
  status=$?
  if [ "$status" -ne 0 ]; then
    echo "::group::Container status and logs"
    compose ps -a || true
    compose logs --no-color || true
    echo "::endgroup::"
  fi
  compose down -v --remove-orphans >/dev/null 2>&1 || true
  # Postgres owns its data folder; remove it from inside a container.
  docker run --rm -v "$work:/w" postgres:16 rm -rf /w/data >/dev/null 2>&1 || true
  rm -rf "$work"
  exit "$status"
}
trap cleanup EXIT

reset_data() {
  compose down -v --remove-orphans >/dev/null 2>&1 || true
  docker run --rm -v "$work:/w" postgres:16 rm -rf /w/data >/dev/null 2>&1 || true
}

# Start (or switch to) an image; true when every container is healthy.
start() {
  APP_IMAGE=$1 compose up -d --wait --wait-timeout 180
}

# The deploy files of the commit an image was built from, into $work.
deploy_files_of() {
  local revision
  revision=$(docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$1") || return 1
  [ -n "$revision" ] || return 1
  git -C "$repo" cat-file -e "$revision^{commit}" 2>/dev/null \
    || git -C "$repo" fetch --quiet --depth=1 origin "$revision" || return 1
  mkdir -p "$work/previous"
  git -C "$repo" archive "$revision" deploy | tar -x -C "$work/previous" || return 1
  deploy_files "$work/previous/deploy"
  echo "Deploy files from commit $revision"
}

check_health() {
  local answer=""
  for _ in $(seq 1 30); do
    port=$(compose port caddy 443 2>/dev/null | cut -d: -f2 || true)
    [ -n "$port" ] && answer=$(curl -sk --max-time 5 "https://localhost:$port/health" || true)
    [ "$answer" = "Healthy" ] && { echo "/health through Caddy: Healthy"; return 0; }
    sleep 1
  done
  echo "::error::/health through Caddy answered '${answer:-nothing}', expected 'Healthy'"
  return 1
}

# The pages work in production settings: a page renders (its form token needs the Data
# Protection keys in Postgres) and the built CSS is in the image.
check_pages() {
  local port page css
  port=$(compose port caddy 443 | cut -d: -f2)
  page=$(curl -sk --max-time 10 "https://localhost:$port/sign-in" || true)
  if ! grep -q "Email me a code" <<<"$page" || ! grep -q "__RequestVerificationToken" <<<"$page"; then
    echo "::error::/sign-in didn't show the sign-in form"
    return 1
  fi
  css=$(curl -sk --max-time 10 -o /dev/null -w '%{http_code} %{content_type}' "https://localhost:$port/css/app.css" || true)
  if [[ "$css" != "200 text/css"* ]]; then
    echo "::error::/css/app.css answered '$css', expected 200 text/css"
    return 1
  fi
  echo "/sign-in and /css/app.css through Caddy: OK"
}

# 0018 D2: every connection of the app is its own user's, and that user owns nothing.
check_database_user() {
  local answer
  answer=$(compose exec -T postgres psql -U fooddrivehq -d fooddrivehq -At -c "
    SELECT (SELECT string_agg(DISTINCT usename, ',') FROM pg_stat_activity
            WHERE backend_type = 'client backend' AND pid <> pg_backend_pid())
      || ' owns ' || (SELECT count(*) FROM pg_shdepend WHERE deptype = 'o' AND refobjid = 'fooddrivehq_app'::regrole)
      || ', superuser owns ' || (SELECT count(*) FROM pg_namespace n JOIN pg_class c ON c.relnamespace = n.oid
            WHERE n.nspname IN ('fooddrives', 'signin', 'messaging') AND c.relowner <> 'fooddrivehq_migrator'::regrole)" </dev/null)
  if [ "$answer" != "fooddrivehq_app owns 0, superuser owns 0" ]; then
    echo "::error::Database users: '$answer', expected 'fooddrivehq_app owns 0, superuser owns 0'"
    return 1
  fi
  echo "The app connects as fooddrivehq_app, which owns nothing"
}

check_no_errors() {
  # ASP.NET Core's console logger starts error lines with "fail:" or "crit:".
  local errors
  errors=$(compose logs --no-color --no-log-prefix app migrate | grep -E '^(fail|crit):' || true)
  if [ -n "$errors" ]; then
    echo "::error::The app logged errors:"
    echo "$errors"
    return 1
  fi
}

if [ -n "$previous" ]; then
  echo "== Previous image: $previous"
  if { docker pull -q "$previous" || docker image inspect "$previous" >/dev/null 2>&1; } \
    && deploy_files_of "$previous" && start "$previous" && check_health; then
    echo "== Upgrading the same database to the candidate"
  else
    echo "::warning::The previous image ($previous) didn't start; testing the candidate on a fresh database only."
    reset_data
  fi
fi

echo "== Candidate image: $candidate"
deploy_files "$repo/deploy"
start "$candidate"
check_health
check_pages
check_database_user
check_no_errors
echo "Smoke test passed."
