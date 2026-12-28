#!/usr/bin/env bash
# smoke-test.sh slot <blue|green> <tag>   test one colour directly, without user traffic
# smoke-test.sh url  <base-url>   <tag>   test what users get through the Ingress
set -euo pipefail

mode=$1
where=$2
version=${3%-*}   # 1.0.5-ab12cd3 -> 1.0.5 (the version printed on the page)

if [ "$mode" = "slot" ]; then
  # A temporary tunnel from the agent to the slot's Service, through the Kubernetes API.
  kubectl port-forward -n "$NAMESPACE" "service/shopflow-$where" 18080:80 >/dev/null &
  tunnel=$!
  trap 'kill "$tunnel" 2>/dev/null || true' EXIT
  base=http://127.0.0.1:18080
else
  base=$where
fi

fail() { echo "SMOKE TEST FAILED: $*" >&2; exit 1; }
# The demo user cookie skips the login page.
get() { curl -sS -m 10 -H 'Cookie: shopflow_user=asha' "$@"; }

# Retry: the tunnel needs a moment to open, and Traefik a moment to see a change.
for attempt in $(seq 1 20); do
  page=$(get -f "$base/" 2>/dev/null || true)
  if [[ "$page" == *">Version $version<"* ]]; then break; fi
  [ "$attempt" -lt 20 ] || fail "$base does not serve version $version"
  sleep 3
done

get -f -o /dev/null "$base/shopflow/health" || fail "readiness URL"
get -f -o /dev/null "$base/shopflow/isalive" || fail "liveness URL"
code=$(get -o /dev/null -w '%{http_code}' "$base/books")
[ "$code" = "404" ] || fail "unknown page returned $code, expected 404"

echo "Smoke test passed: $base serves version $version"
