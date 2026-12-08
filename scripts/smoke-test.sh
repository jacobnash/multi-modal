#!/usr/bin/env bash
# End-to-end checks against a running instance (`make start`).
# Verifies that the services answer with Bay Area data and that the
# bikes-on-transit rules hold. Exits non-zero if any check fails.
#
# usage: ./scripts/smoke-test.sh [YYYY-MM-DD]     (trip date, default: tomorrow)
set -uo pipefail

OTP="${OTP_URL:-http://localhost:8080}/otp/routers/default/index/graphql"
PELIAS="${PELIAS_URL:-http://localhost:4000}"
TILES="${TILES_URL:-http://localhost:7070}"
UI="${UI_URL:-http://localhost:9090}"
DATE="${1:-$(date -d tomorrow +%F 2>/dev/null || date -v+1d +%F)}"

fail=0
ok()  { printf '  ok    %s\n' "$1"; }
bad() { printf '  FAIL  %s\n' "$1"; fail=1; }
check() { if [ "$2" = "true" ]; then ok "$1"; else bad "$1"; fi; }

gql() { curl -sS -m 120 -X POST "${OTP}" -H 'Content-Type: application/json' --data "$(jq -n --arg q "$1" '{query:$q}')"; }

# plan FROM_LAT FROM_LON TO_LAT TO_LON MODES -> JSON of the itineraries
plan() {
  gql "{plan(from:{lat:$1,lon:$2},to:{lat:$3,lon:$4},date:\"${DATE}\",time:\"08:30:00\",numItineraries:5,transportModes:[$5]){itineraries{duration legs{mode rentedBike route{shortName agency{name}}}}}}" \
    | jq -c '.data.plan.itineraries // []'
}
# has ITINERARIES JQ_FILTER_ON_LEG -> true if any leg of any itinerary matches
has() { jq -r "any(.[].legs[]; $2)" <<< "$1"; }

echo "Trip date: ${DATE}"

echo "OpenTripPlanner"
n="$(gql '{agencies{name}}' | jq '.data.agencies | length')"
check "transit agencies loaded (${n:-0})" "$([ "${n:-0}" -ge 30 ] && echo true || echo false)"
n="$(gql '{bikeRentalStations{stationId}}' | jq '.data.bikeRentalStations | length')"
check "Bay Wheels stations loaded (${n:-0})" "$([ "${n:-0}" -ge 100 ] && echo true || echo false)"

BIKE_TRANSIT='{mode:BICYCLE},{mode:BUS},{mode:TRAM},{mode:RAIL},{mode:SUBWAY},{mode:FERRY},{mode:CABLE_CAR}'
WALK_TRANSIT='{mode:WALK},{mode:BUS},{mode:TRAM},{mode:RAIL},{mode:SUBWAY},{mode:FERRY},{mode:CABLE_CAR}'

it="$(plan 37.7605 -122.4009 37.7765 -122.3948 '{mode:BICYCLE}')"
check "own bike: Potrero Hill -> Caltrain 4th & King" "$(has "$it" '.mode == "BICYCLE"')"

it="$(plan 37.7605 -122.4009 37.4439 -122.1650 "${BIKE_TRANSIT}")"
check "bike + Caltrain: Potrero Hill -> Palo Alto" "$(has "$it" '.route.agency.name == "Caltrain"')"

it="$(plan 37.7605 -122.4009 37.8701 -122.2681 "${BIKE_TRANSIT}")"
check "bike + BART: Potrero Hill -> Downtown Berkeley" "$(has "$it" '.route.agency.name == "Bay Area Rapid Transit"')"

it="$(plan 37.7955 -122.3937 37.8560 -122.4780 "${BIKE_TRANSIT}")"
check "bike + ferry: Ferry Building -> Sausalito" "$(has "$it" '.mode == "FERRY"')"

it="$(plan 37.7930 -122.3965 37.7409 -122.4660 "${WALK_TRANSIT}")"
check "on foot, Muni Metro is used: Embarcadero -> West Portal" "$(has "$it" '.mode == "TRAM"')"

it="$(plan 37.7930 -122.3965 37.7409 -122.4660 "${BIKE_TRANSIT}")"
check "with a bike, no Muni light rail or cable car: Embarcadero -> West Portal" \
  "$(jq -r 'length > 0 and (any(.[].legs[]; (.mode == "TRAM" or .mode == "CABLE_CAR") and .route.agency.name == "San Francisco Municipal Transportation Agency") | not)' <<< "$it")"

it="$(plan 37.7846 -122.4078 37.8066 -122.4205 "${WALK_TRANSIT}")"
check "cable car: Powell & Market -> Hyde & Beach" "$(has "$it" '.mode == "CABLE_CAR"')"

it="$(plan 37.7362 -122.4788 37.553958 -122.30001 "${WALK_TRANSIT}")"
check "three operators in one trip: Stern Grove -> 1825 S Grant St, San Mateo" \
  "$(jq -r 'any(.[]; ([.legs[] | select(.route) | .route.agency.name] | unique | length) >= 3)' <<< "$it")"

it="$(gql "{plan(from:{lat:37.7362,lon:-122.4788},to:{lat:37.553958,lon:-122.30001},date:\"${DATE}\",time:\"08:30:00\",transportModes:[{mode:BICYCLE}],bikeSpeed:6.94,optimize:TRIANGLE,triangle:{safetyFactor:0.5,slopeFactor:0.1,timeFactor:0.4}){itineraries{duration legs{mode}}}}" | jq -c '.data.plan.itineraries // []')"
check "e-bike profile is accepted by the router" "$(has "$it" '.mode == "BICYCLE"')"

it="$(plan 37.7605 -122.4009 37.7955 -122.3937 '{mode:BICYCLE,qualifier:RENT},{mode:WALK}')"
check "Bay Wheels: Potrero Hill -> Ferry Building" "$(has "$it" '.rentedBike == true')"

for layer in rentalStations realtimeRentalStations; do
  code="$(curl -s -o /dev/null -m 30 -w '%{http_code}' "${OTP%/index/graphql}/vectorTiles/${layer}/14/2621/6331.pbf")"
  check "map layer ${layer}" "$([ "${code}" = 200 ] && echo true || echo false)"
done

echo "Leg swap (trip-proxy)"
PROXY="${TRIP_PROXY_URL:-http://localhost:8085}/otp/routers/default/index/graphql"
swap="legswap:$(printf '%s' '{"a":{"name":"Stern Grove","lat":37.7362,"lon":-122.4788},"b":{"name":"Millbrae Caltrain","lat":37.600271,"lon":-122.386702,"stop":"1:70062"},"mode":"CAR"}' | base64 | tr -d '=\n' | tr '+/' '-_')"
q='query($fromPlace:String!,$toPlace:String!,$date:String!,$time:String!,$modes:[TransportMode!],$pageCursor:String){plan(fromPlace:$fromPlace,toPlace:$toPlace,date:$date,time:$time,numItineraries:2,transportModes:$modes,pageCursor:$pageCursor){itineraries{startTime endTime legs{mode startTime endTime route{shortName}}}}}'
vars="$(jq -n --arg c "$swap" --arg d "${DATE}" '{fromPlace:"Stern Grove::37.7362,-122.4788",toPlace:"1825 S Grant St::37.553958,-122.30001",date:$d,time:"08:30:00",modes:[{mode:"WALK"},{mode:"RAIL"},{mode:"SUBWAY"},{mode:"BUS"},{mode:"TRAM"}],pageCursor:$c}')"
it="$(curl -sS -m 180 -X POST "${PROXY}" -H 'Content-Type: application/json' --data "$(jq -n --arg q "$q" --argjson v "$vars" '{query:$q,variables:$v}')" | jq -c '.data.plan.itineraries // []')"
check "drive to Millbrae, then Caltrain: Stern Grove -> San Mateo" \
  "$(jq -r 'any(.[]; .legs[0].mode == "CAR" and any(.legs[]; .mode == "RAIL"))' <<< "$it")"
n="$(curl -sS -m 60 -X POST "${PROXY}" -H 'Content-Type: application/json' --data '{"query":"{agencies{name}}"}' | jq '.data.agencies | length')"
check "other queries pass through the proxy" "$([ "${n:-0}" -ge 30 ] && echo true || echo false)"

echo "Fares (trip-proxy)"
q='query($d:String!){plan(fromPlace:"Embarcadero::37.7930,-122.3965",toPlace:"West Portal::37.7409,-122.4660",date:$d,time:"08:30:00",numItineraries:1,transportModes:[{mode:WALK},{mode:TRAM}]){itineraries{legs{transitLeg startTime endTime route{gtfsId} from{stop{gtfsId}} to{stop{gtfsId}} fareProducts{id product{name ... on DefaultFareProduct{price{amount}} medium{id}}}}}}}'
r="$(curl -sS -m 120 -X POST "${PROXY}" -H 'Content-Type: application/json' --data "$(jq -n --arg q "$q" --arg d "${DATE}" '{query:$q,variables:{d:$d}}')")"
cash="$(jq -r '[.data.plan.itineraries[0].legs[].fareProducts[]? | select(.product.medium.id == "cash") | .product.price.amount] | add // empty' <<< "$r")"
clipper="$(jq -r '[.data.plan.itineraries[0].legs[].fareProducts[]? | select(.product.medium.id == "clipper") | .product.price.amount] | add // empty' <<< "$r")"
check "Muni ride is priced (cash ${cash:-?}, Clipper ${clipper:-?} dollars)" "$(jq -n --arg a "${cash:-0}" --arg b "${clipper:-0}" '($a|tonumber) > 0 and ($b|tonumber) > 0 and ($b|tonumber) <= ($a|tonumber)')"

echo "Live arrivals"
n="$(gql '{stop(id:"1:901901"){stoptimesWithoutPatterns(numberOfDepartures:20){realtime}}}' | jq '[.data.stop.stoptimesWithoutPatterns[] | select(.realtime)] | length')"
if [ "${n:-0}" -gt 0 ]; then ok "511 live predictions are applied (${n} of the next 20 departures at Daly City BART)"; else printf '  --    %s\n' "no live predictions right now (needs API_511_KEY at start; none at night)"; fi

n="$(gql '{routes{patterns{vehiclePositions{vehicleId}}}}' | jq '[.data.routes[].patterns[].vehiclePositions[]] | length')"
if [ "${n:-0}" -gt 0 ]; then ok "511 vehicle positions are applied (${n} vehicles)"; else printf '  --    %s\n' "no vehicle positions right now (needs API_511_KEY at start; first fetch can take 2.5 minutes)"; fi

echo "Geocoder"
r="$(curl -sS -m 30 "${PELIAS}/v1/autocomplete?text=Embarcadero&focus.point.lat=37.7749&focus.point.lon=-122.4194")"
check "\"Embarcadero\" finds a transit station" "$(jq -r 'any(.features[]; .properties.layer == "station")' <<< "$r")"
r="$(curl -sS -m 30 "${PELIAS}/v1/search?text=700%204th%20St%20San%20Francisco")"
check "street address search" "$(jq -r 'any(.features[]; .properties.layer == "address")' <<< "$r")"
r="$(curl -sS -m 30 "${PELIAS}/v1/search?text=1825%20S%20Grant%20St%2C%20San%20Mateo")"
check "address outside San Francisco: 1825 S Grant St, San Mateo" "$(jq -r 'any(.features[]; .properties.layer == "address" and (.properties.label | test("San Mateo")))' <<< "$r")"
r="$(curl -sS -m 30 "${PELIAS}/v1/reverse?point.lat=37.7955&point.lon=-122.3937")"
check "reverse geocoding" "$(jq -r '(.features | length) > 0' <<< "$r")"

echo "Map and UI"
code="$(curl -s -o /dev/null -m 30 -w '%{http_code}' "${TILES}/styles/bicycle/13/1310/3166.png")"
check "background map tile" "$([ "${code}" = 200 ] && echo true || echo false)"
code="$(curl -s -o /dev/null -m 30 -w '%{http_code}' "${UI}/")"
check "web UI" "$([ "${code}" = 200 ] && echo true || echo false)"

if [ "${fail}" = 0 ]; then echo "All checks passed."; else echo "Some checks failed."; fi
exit "${fail}"
