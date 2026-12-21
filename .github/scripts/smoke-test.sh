#!/usr/bin/env bash
# Smoke test of the app image in the real deploy stack (deploy/compose.yaml: app, Postgres 16,
# Caddy), the way the demo runs it: production settings, no Aspire, health checks on.
#
#   smoke-test.sh <candidate-image> [previous-image]
#
# With a previous image (the one deployed now, e.g. ghcr.io/...:latest), the stack first starts
# on it, then switches to the candidate on the same database. That runs the candidate's
# migrations against last version's schema, as every deploy does. If the previous image can't be
# pulled or doesn't start, it warns and tests the candidate on a fresh database.
#
# Passes when `docker compose up --wait` gets every container healthy, /health answers "Healthy"
# through Caddy over HTTPS, the sign-in page and the CSS load, and the app logged no error. Caddy is published on a free local
# port, not 80 and 443, so a runner that already uses those doesn't matter.
set -euo pipefail

candidate=${1:?usage: smoke-test.sh <candidate-image> [previous-image]}
previous=${2:-}
repo=$(cd "$(dirname "$0")/../.." && pwd)

# Work on a copy of the deploy files so nothing lands in the checkout.
work=$(mktemp -d)
cp "$repo/deploy/compose.yaml" "$repo/deploy/Caddyfile" "$work/"
cat > "$work/.env" <<EOF
POSTGRES_PASSWORD=smoke-$(openssl rand -hex 12)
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

check_no_errors() {
  # ASP.NET Core's console logger starts error lines with "fail:" or "crit:".
  local errors
  errors=$(compose logs --no-color --no-log-prefix app | grep -E '^(fail|crit):' || true)
  if [ -n "$errors" ]; then
    echo "::error::The app logged errors:"
    echo "$errors"
    return 1
  fi
}

if [ -n "$previous" ]; then
  echo "== Previous image: $previous"
  if { docker pull -q "$previous" || docker image inspect "$previous" >/dev/null 2>&1; } && start "$previous" && check_health; then
    echo "== Upgrading the same database to the candidate"
  else
    echo "::warning::The previous image ($previous) didn't start; testing the candidate on a fresh database only."
    reset_data
  fi
fi

echo "== Candidate image: $candidate"
start "$candidate"
check_health
check_pages
check_no_errors
echo "Smoke test passed."
