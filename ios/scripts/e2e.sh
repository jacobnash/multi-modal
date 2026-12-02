#!/usr/bin/env bash
# End-to-end tests of the package against a backend over real HTTP.
#
#   ios/scripts/e2e.sh --mock        start the mock backend (answers from docs/api-samples) and test against it
#   ios/scripts/e2e.sh               test against a stack on this machine (make start): localhost:8085 and :4000
#   ios/scripts/e2e.sh https://trips.example.org https://geocoder.example.org
#                                    test against a hosted backend
set -euo pipefail
cd "$(dirname "$0")/../BayTripKit"

if [[ "${1:-}" == "--mock" ]]; then
  trip_port=18085
  geocoder_port=14000
  python3 ../tools/mock_backend.py --quiet --trip-port "$trip_port" --geocoder-port "$geocoder_port" &
  mock=$!
  trap 'kill "$mock" 2>/dev/null || true' EXIT
  for _ in $(seq 1 50); do
    curl -fsS --noproxy localhost "http://localhost:$trip_port/trip-proxy/health" >/dev/null 2>&1 && break
    sleep 0.1
  done
  export BAYTRIP_E2E_TRIP_URL="http://localhost:$trip_port"
  export BAYTRIP_E2E_GEOCODER_URL="http://localhost:$geocoder_port"
  export BAYTRIP_E2E_MOCK=1
else
  export BAYTRIP_E2E_TRIP_URL="${1:-http://localhost:8085}"
  export BAYTRIP_E2E_GEOCODER_URL="${2:-http://localhost:4000}"
fi

echo "End-to-end tests against $BAYTRIP_E2E_TRIP_URL and $BAYTRIP_E2E_GEOCODER_URL"
# Local addresses must not go through a proxy that the environment may have configured.
export NO_PROXY="${NO_PROXY:+$NO_PROXY,}localhost,127.0.0.1" no_proxy="${no_proxy:+$no_proxy,}localhost,127.0.0.1"
swift test --filter BayTripE2ETests
