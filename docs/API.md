# API reference for client apps

This is what a client (the web UI, or a native app) talks to. All of it is plain HTTP and JSON, no authentication. Real requests and responses captured from a running instance are in [api-samples/](api-samples/); when this text and a sample disagree, the sample is right.

## Services

| Service | Local URL | What for |
|---|---|---|
| Trip planning (GraphQL) | `http://localhost:8085/otp/routers/default/index/graphql` | Plan trips, stops, departures, bikeshare stations. This is the trip-proxy, which passes everything on to OpenTripPlanner 2.4 and adds leg swap. |
| Geocoder (Pelias) | `http://localhost:4000/v1/` | Autocomplete, search, reverse geocoding |
| Background map | `http://localhost:7070/styles/bicycle/{z}/{x}/{y}.png` (`@2x.png` for retina) | Raster map tiles, 512 px or 256 px (`/styles/bicycle/256/{z}/{x}/{y}.png`). Style JSON for vector rendering: `/styles/bicycle/style.json` |
| Stop and bikeshare map layers | `http://localhost:8080/otp/routers/default/vectorTiles/{layers}/{z}/{x}/{y}.pbf` | Mapbox vector tiles. Layers: `stops`, `stations`, `rentalStations`, `realtimeRentalStations` (comma separated) |

When deployed, each service gets its own host name behind HTTPS (see `deployment/`); a client should take the four base URLs from configuration.

Covered area: longitude -123.1 to -121.5, latitude 36.9 to 38.6. Time zone: `America/Los_Angeles`. Feed id: `1`, so ids look like `1:BA` (agency), `1:901901` (stop).

## Planning a trip

`POST` the GraphQL endpoint with `{"query": ..., "variables": ...}`. A complete query is in [api-samples/plan-query.graphql](api-samples/plan-query.graphql). The schema is OpenTripPlanner 2.4's GTFS GraphQL API (introspection works; documentation: https://docs.opentripplanner.org/en/v2.4.0/sandbox/GtfsGraphQlApi/).

Arguments of `plan` that matter here:

| Argument | Value |
|---|---|
| `fromPlace`, `toPlace` | `"Name::lat,lon"`. The name is echoed back as the name of the first and last place. A stop can be given as `"Name::1:901901"`. |
| `date`, `time` | `"2026-12-03"`, `"08:30:00"` in local time |
| `arriveBy` | `false`: leave at that time. `true`: arrive by that time |
| `numItineraries` | The UI asks for 3 to 5 |
| `transportModes` | List of `{mode, qualifier}`, see below |
| `banned` | `{agencies: "1:SF,1:BA"}` leaves operators out (comma separated agency ids) |
| `bikeSpeed`, `optimize`, `triangle` | Regular bike: `bikeSpeed: 5.55` (m/s), `optimize: GREENWAYS`. E-bike: `bikeSpeed: 6.94`, `optimize: TRIANGLE`, `triangle: {safetyFactor: 0.5, slopeFactor: 0.1, timeFactor: 0.4}` |
| `walkSpeed`, `walkReluctance`, `wheelchair` | Optional rider settings |
| `allowedVehicleRentalNetworks` | `["lyft_bay"]` when Bay Wheels is switched on |
| `pageCursor` | Leg swap, see below |

Mode combinations:

| Trip | `transportModes` |
|---|---|
| Walk + transit | `WALK` plus the transit modes the rider allows: `BUS`, `TRAM` (light rail, streetcar), `RAIL` (Caltrain, SMART, ACE, Capitol Corridor), `SUBWAY` (BART), `FERRY`, `CABLE_CAR` |
| Own bike + transit | `BICYCLE` plus the transit modes. Vehicles that do not take bikes are left out by the router (Muni light rail, streetcars, cable cars). |
| Bay Wheels + transit | `{mode: BICYCLE, qualifier: RENT}`, `WALK`, the transit modes, and `allowedVehicleRentalNetworks` |
| Own bike only, walk only, car only | `BICYCLE`, `WALK` or `CAR` alone |

Response: `plan.itineraries[]`, each with `startTime`/`endTime` (epoch milliseconds), `duration` (seconds), `walkDistance` (metres) and `legs[]`. A leg has `mode`, `startTime`, `endTime`, `distance` (metres), `from`/`to` (`name`, `lat`, `lon`, `stop { gtfsId }` for transit stops, `bikeRentalStation` for docks), `route` (`shortName`, `longName`, `color`, `agency { gtfsId name }`) for transit legs, `rentedBike`, `realTime` with `departureDelay`/`arrivalDelay` (seconds) when live data is applied, and `legGeometry.points` (Google encoded polyline, precision 5). `plan.routingErrors[]` explains an empty result.

Samples: [walk + transit](api-samples/plan-walk-transit.json), [own bike + transit](api-samples/plan-bike-transit.json), [e-bike only](api-samples/plan-ebike-only.json), [Bay Wheels](api-samples/plan-bikeshare.json), [without Muni](api-samples/plan-without-muni.json). Geometries and step lists in the samples are shortened.

Do not select `trip { bikesAllowed }`: that field is broken in OpenTripPlanner 2.4 (it answers with an error and `null`). Whether a bike may come along is already applied by the router when `BICYCLE` is among the modes.

Not available: service alerts.

## Fares

Select `fareProducts` on legs, as in the sample query:

```graphql
fareProducts { id product { id name ... on DefaultFareProduct { price { amount currency { code digits } } } medium { id name } riderCategory { id name } } }
```

The trip-proxy fills this in (OpenTripPlanner itself returns nothing here). It only does so if the query also selects `transitLeg`, `startTime`, `endTime`, `route { gtfsId }` and `from`/`to { stop { gtfsId } }` on legs.

- Each transit leg that could be priced has one entry per fare medium: `medium.id` is `cash` (cash or paper ticket) or `clipper`.
- `price.amount` is the regular adult single-ride amount charged at that leg, in dollars. It is `0` when the leg is covered by a free transfer or is part of the same ride as the previous leg (for example a change between BART trains); `product.name` then says why.
- The price of an itinerary for a medium is the sum over its legs.
- A transit leg (`transitLeg: true`) with no entry for a medium could not be priced; the sum is then a lower bound ("from $X").
- Legs that are not transit have an empty list.
- Ids are opaque and derived from the content, so equal ids mean equal objects.

Passes, youth and senior fares, and fare capping are not covered. Where an operator does not sell a fare for a medium (BART has no cash fare), the other medium's price is used. Details and limits: [trip-proxy/FARES.md](../trip-proxy/FARES.md).

## Leg swap

The rider picks one part of a suggested trip and changes how it is done: "bike this part instead", "drive to here". The client sends the same plan query with

```
pageCursor = "legswap:" + base64url(JSON)        (URL-safe base64, no padding)
JSON = {"a": {"name": "...", "lat": 37.7, "lon": -122.4, "stop": "1:901901"},
        "b": {"name": "...", "lat": 37.6, "lon": -122.3},
        "mode": "BICYCLE" | "CAR" | "WALK"}
```

`a` is where the changed part starts and `b` where it ends. `stop` is optional but must be set to the stop's `gtfsId` when that end is a transit stop, because platforms are often not reachable from the street by their coordinates. The trip-proxy plans origin → `a` and `b` → destination with the modes of the request, `a` → `b` by `mode`, and returns complete itineraries in the usual shape. If `mode` is `BICYCLE`, the other parts are planned with a bike too. A part without transit is timed so that it arrives just before the next part leaves.

- "Do this leg differently": `a` = `leg.from`, `b` = `leg.to`.
- "Drive to here" / "Bike to here": `a` = the trip origin, `b` = `leg.from`.

Sample: [drive to Millbrae, then Caltrain](api-samples/plan-leg-swap-drive-to-millbrae.json). Implementation: [trip-proxy/proxy.py](../trip-proxy/proxy.py). An invalid value answers HTTP 400 with `{"errors": [{"message": ...}]}`.

## Where the vehicles are

The router attaches 511's live vehicle positions to trip patterns. For the vehicles of one trip's line and direction:

```graphql
{ trip(id: "1:SC:4044303") { pattern { vehiclePositions {
    vehicleId label lat lon heading speed lastUpdated
    trip { gtfsId }
    stopRelationship { status stop { gtfsId name } }
} } } }
```

`routes { patterns { vehiclePositions { ... } } }` gives all of them ([sample](api-samples/vehicle-positions.json)); `route(id:)` or `pattern(id:)` narrow it down.

- `lastUpdated` is in epoch seconds. `heading` is often `null`. `stopRelationship` is missing for about one vehicle in fourteen.
- **Refresh interval: the server fetches positions from 511 every 150 seconds** (and arrival predictions every 120 seconds), so a reading can be up to 2.5 minutes old plus whatever delay 511 adds. Asking more often than every 30 seconds gains nothing. A client that shows a countdown to the next reading should count 150 seconds from the moment the set of readings it receives changes, not from `lastUpdated`, which is when the vehicle reported.
- Covered: buses and light rail of Muni, AC Transit, VTA, SamTrans and about twenty smaller operators, Caltrain, SMART, Capitol Corridor, SF Bay Ferry. Not covered: BART (511's feed has no positions matched to BART trips), and vehicles that are not on a scheduled trip.
- The list is empty when the server was started without `API_511_KEY`.

## Other GraphQL queries

- Bikeshare docks with live counts: `{ bikeRentalStations { stationId name lat lon bikesAvailable spacesAvailable capacity networks state } }` ([sample](api-samples/bikeshare-stations.json)); one dock: `bikeRentalStation(id: "<stationId>")`.
- Departures of a stop with live predictions (refreshed from 511 every 120 seconds): [sample](api-samples/stop-departures.json). `scheduledDeparture` and `realtimeDeparture` are seconds after midnight of `serviceDay` (epoch seconds).
- Operators: `{ agencies { gtfsId name } }` ([sample](api-samples/agencies.json)).
- Stops near a point: `stopsByRadius(lat:, lon:, radius:)`; by name: `stops(name: "...")`.

## Geocoder

Pelias (https://github.com/pelias/documentation). GeoJSON responses; `geometry.coordinates` is `[lon, lat]`.

- `GET /v1/autocomplete?text=...&focus.point.lat=..&focus.point.lon=..&size=..` while typing ([address sample](api-samples/geocode-autocomplete.json), [station sample](api-samples/geocode-autocomplete-station.json)). Transit stops and stations come from source `gtfs1`, layers `stop` and `station`; their `id` is `GTFS:` followed by the stop's `gtfsId`.
- `GET /v1/search?text=...` for a full query.
- `GET /v1/reverse?point.lat=..&point.lon=..` for "what is here" ([sample](api-samples/geocode-reverse.json)).

Restrict results to the covered area with `boundary.rect.min_lat`, `boundary.rect.max_lat`, `boundary.rect.min_lon`, `boundary.rect.max_lon`.

## Rider settings the web UI offers

A native client should offer the same choices: transit modes (bus, light rail & streetcar, train, BART, ferry, cable car), operators to leave out (the list is `OPERATOR_FILTERS` in `.env`), own bike on or off, regular bike or e-bike, biking speed, Bay Wheels on or off, walking speed, avoid walking, wheelchair, leave at / arrive by, miles or kilometres.
