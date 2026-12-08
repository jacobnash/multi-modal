# Bay Area Trip Planner

**Mission: lower the barrier of entry to better, cheaper, and more environmentally friendly modes of transit.**

A self-hosted multimodal trip planner for the San Francisco Bay Area: your own bike, BART, Caltrain, Muni, buses, ferries, walking and Bay Wheels bikeshare in one planner.

This is a Bay Area configuration of [langbein-daniel/BikeTripPlanner](https://github.com/langbein-daniel/BikeTripPlanner): OpenTripPlanner (routing), Digitransit UI (web frontend), Pelias (geocoder) and Tileserver GL (background map), run with Docker Compose. The upstream documentation is kept in [UPSTREAM-README.md](UPSTREAM-README.md); it explains every build step and the deployment options in detail.

## What it does

- Plans door-to-door trips that combine walking, your own bike, Bay Wheels bikeshare, BART, Caltrain, Muni, buses, ferries and cable cars, across 41 Bay Area operators.
- Knows where a bike may come along: not on Muni light rail, streetcars or cable cars; yes on BART, Caltrain and other trains, buses and ferries.
- Lets the rider choose: vehicle types (bus, light rail & streetcar, train, BART, ferry, cable car), individual operators (for example leave out Muni or BART), own bike, regular bike or e-bike, Bay Wheels, walking and biking speed.
- Lets the rider change one part of a suggested trip: "bike this part instead", "drive to here", and re-plans the rest around it.
- Uses live 511 arrival predictions, so suggested connections reflect delays.
- Knows where the buses and trains are right now (511 vehicle positions), for clients that show them on the map.
- Shows what each trip costs: regular adult single-ride fares for cash and for Clipper, including free transfers and Clipper transfer credits where the operators publish them.
- Shows Bay Wheels docks with live bike counts on the map and routes dock to dock.
- Uses bare-earth elevation, so bike routes account for San Francisco's hills.
- Searches addresses, places, stops and stations.
- Distances in miles and feet (or kilometres, one setting).
- Runs entirely on your own machine or server from open data; no third-party trackers.

## Quick start

Prerequisites: `docker compose`, `jq`, `sudo`, `make`, `curl`, `unzip`, `python3`, about 16 GB RAM and 60 GB free disk.

On macOS, use GNU make 4 (`brew install make`, then run `gmake` wherever this README says `make`): the `make` that ships with macOS is version 3.81, which ignores `.ONESHELL`, so the build steps lose their shell variables. With Docker Desktop, give it at least 16 GB of memory in its settings.

```shell
# 1. Transit data. Needs a free token from https://511.org/open-data/token
export API_511_KEY=...          # never commit this
make gtfs                       # writes gtfs-data/gtfs.zip (ignored by git)

# 2. Build all images (takes a few hours, most of it unattended)
make build

# 3. Run (with API_511_KEY still set, for live arrival times)
make start

# 4. Check that routing, geocoding, the map and the UI answer correctly
make smoke-test
```

Then open:

| Service | URL |
|---|---|
| Trip planner UI | http://localhost:9090 |
| OpenTripPlanner (debug UI and API) | http://localhost:8080 |
| Trip planning API as the UI uses it (trip-proxy, adds leg swap) | http://localhost:8085 |
| Geocoder (Pelias) | http://localhost:4000/v1/search?text=Embarcadero |
| Background map | http://localhost:7070 |

## Settings

Everything region specific is in [.env](.env). The ones you are most likely to touch:

| Setting | What it controls |
|---|---|
| `MIN_LON`, `MAX_LON`, `MIN_LAT`, `MAX_LAT` | Area covered by the map, the geocoder and the street network |
| `DISTANCE_UNITS` | `imperial` (mi, ft, mph) or `metric` |
| `BIKESHARE_NETWORKS` | Bikeshare systems offered in the trip settings and shown on the map |
| `OPERATOR_FILTERS` | Operators that can be switched off individually in the trip settings |
| `BIKE_TYPES_ENABLED` | Offer a choice between regular bike and e-bike |
| `LEG_SWAP_ENABLED` | Let the rider change one part of a trip (needs trip-proxy) |
| `FARES_ENABLED` | Show fares (computed by trip-proxy) |
| `APP_TITLE`, `APP_DESCRIPTION`, `FEEDBACK_URL` | Name, description and feedback link of the site |
| `JAVA_BUILD_OPTS`, `JAVA_OPTS` | Memory for building and running the router |
| `HEALTHCHECK_*` | Names from the data that the container healthchecks look for |

Which vehicles take bikes is decided in [gtfs-modify/bikes-allowed-rules.json](gtfs-modify/bikes-allowed-rules.json).

## Keeping it current

The 511 feed changes regularly and the build only keeps service from two weeks back to three months ahead, so rebuild about once a month:

```shell
export API_511_KEY=...
make update        # make gtfs, make build, make start, make smoke-test
```

On a server this can run from cron, for example at 3 am on the first of each month. Keep the key in the crontab's environment or the service's environment, not in the repository:

```
0 3 1 * * cd /path/to/this/repo && API_511_KEY=... make update >> update.log 2>&1
```

`./scripts/suggest-healthchecks.sh` prints the agencies (with the ids used by `OPERATOR_FILTERS`), station names and what the feed says about bikes, which is worth a look after a feed update.

## Putting it online

`make start` serves on localhost only. `make deploy` puts the whole planner behind one HTTPS address (by default `https://trip.nash.engineering`, set in `deployment/production.env`) with automatic certificates. [docs/DEPLOY.md](docs/DEPLOY.md) has the requirements and steps. The files from upstream for a multi-domain nginx setup are still in `deployment/` and described in [UPSTREAM-README.md](UPSTREAM-README.md#deployment).

## For app developers

[docs/API.md](docs/API.md) describes what a client talks to (trip planning, leg swap, geocoder, map layers), with captured sample requests and responses in [docs/api-samples/](docs/api-samples/).

## Data sources

| Data | Source | Configured in |
|---|---|---|
| Transit timetables | [511 SF Bay Regional GTFS feed](https://511.org/open-data/transit) (`operator_id=RG`, all operators) | `scripts/fetch-gtfs.sh`, `GTFS_URL` |
| Streets, addresses, map | OpenStreetMap, California extract from openstreetmap.fr, cropped to the bounding box | `OSM_PBF_URL` |
| Elevation | [USGS 3DEP](https://www.usgs.gov/3d-elevation-program) 1 arc-second bare-earth tiles | `dem-data/` |
| Bikeshare | Bay Wheels (Lyft) GBFS, `https://gbfs.lyft.com/gbfs/2.3/bay/gbfs.json` | `opentripplanner/router-config.json` |
| Live arrivals and vehicle positions | 511 GTFS-Realtime trip updates (every 2 minutes) and vehicle positions (every 2.5 minutes), fetched with `API_511_KEY` from the environment. Together they use 54 of the key's 60 requests an hour. | `opentripplanner/router-config.json` |
| Places | Who's On First, United States database limited to California (`85688637`) | `COUNTRY_CODE`, `WOF_IDS` |

## What differs from upstream

- `.env`: Bay Area bounding box (`-123.1,36.9` to `-121.5,38.6`), `America/Los_Angeles`, data sources and healthchecks above, plain Docker Hub image names.
- `scripts/fetch-gtfs.sh` downloads the 511 feed to a local file, because the feed needs an API key and a key in a build argument would be stored in the image.
- `dem-data/` replaces upstream's Europe-only elevation download.
- `opentripplanner/`: pinned to OTP 2.4.0 (the version the configuration and the UI fork target), config keys updated for 2.4, `osmTagMapping` `default`, Bay Wheels updater, bike rental API enabled, `maxAreaNodes` at the OTP default.
- `gtfs-modify/` replaces upstream's GTFS modification step, which can only mark every trip as bike friendly. It fills in unknown `bikes_allowed` values from `gtfs-modify/bikes-allowed-rules.json`: no bikes on Muni light rail, streetcars and cable cars; bikes allowed on rail, buses and ferries.
- `tilemaker/` builds tilemaker 2.4.0, the version the map style works with.
- `digitransit-ui/` builds the UI fork at a fixed commit with `bay-area.patch` applied: bikeshare switch and stations on the map, operator switches, cable cars as a mode (the fork never asked the router for them), miles/feet/mph, Bay Area wording, configurable site name. All of it is driven by settings in `.env`.
- `trip-proxy/` is a small reverse proxy in front of OpenTripPlanner. It implements leg swap by planning the trip in pieces and joining them, and computes fares from the feed's Fares v2 tables, which OpenTripPlanner 2.4 can not do for this feed. Its fare engine has its own tests: `cd trip-proxy && python3 -I -m unittest`.
- `scripts/smoke-test.sh` (`make smoke-test`) checks a running instance end to end.
- `Makefile`: Pelias scratch directory is world-writable, because current Pelias images no longer run as UID 1000.

## Status

Last built and checked on 2026-12-02 with the 511 regional feed (41 agencies, 21,638 stops). `make smoke-test` passed all 26 checks, and the UI features were exercised in a headless browser.

Verified:

- [x] `make gtfs` downloads the 511 regional feed (57 MB)
- [x] `bikes_allowed`: the feed leaves it empty for most operators, including all of Muni. `gtfs-modify/` fills it in: Muni light rail, streetcars and cable cars not allowed; rail, buses and ferries allowed; explicit values kept
- [x] OSM extract download, crop to the bounding box and tag filter
- [x] USGS 3DEP elevation download and merge (8 tiles, one ocean tile skipped)
- [x] OpenTripPlanner 2.4.0 graph build with the full feed: street graph about 29 minutes, transit 6.5 minutes, `JAVA_BUILD_OPTS=-Xmx10G` on a 16 GB machine. It needs the machine to itself: running another large build at the same time got it killed for lack of memory
- [x] Bay Wheels GBFS updater: 661 stations loaded; station map layers served by the built image
- [x] Who's On First ID `85688637` is California; download and import work
- [x] Pelias import: about 1.25 M addresses, 172 k venues, 101 k streets, 19,715 stops and 506 stations
- [x] Background map build, Digitransit UI build with `bay-area.patch`
- [x] All nine containers start healthy, so all `HEALTHCHECK_*` values in `.env` pass against the 511 data
- [x] Geocoding: "Embarcadero" (returns the "Embarcadero BART" station first), "Potrero Hill", "Caltrain 4th", street addresses including 1825 S Grant St, San Mateo
- [x] Routing: own bike; bike + Caltrain; bike + Muni bus + BART; bike + ferry; cable car; Bay Wheels dock to dock; Stern Grove to 1825 S Grant St in San Mateo by Muni bus + BART + Caltrain
- [x] With a bike, Embarcadero to West Portal avoids Muni Metro (BART + bus instead); on foot the same trip uses the L and M lines
- [x] Leg swap, through the API and the web UI: Stern Grove to San Mateo drops from 88 to 45 minutes with "drive to Millbrae", 75 minutes with "bike to Daly City BART"
- [x] Fares: 74 engine tests against the feed (every BART station pair, Caltrain zones, Muni transfers, Clipper credits, ferries); Stern Grove to San Mateo by Muni, BART and Caltrain shows $12.20 cash, $12.05 Clipper in the list and per leg
- [x] Vehicle positions (checked 2026-12-08 on the build machine, not yet on the public server): 1,565 vehicles of 25 operators attached to trips, 77% of 511's readings; the rest have no trip id
- [x] Live arrivals: about 72% of 511's trip updates apply; departures show real delays
- [x] Web UI: mode switches including cable car, operator switches (switching Muni off removes Muni lines), Bay Wheels switch and docks with live bike counts on the map, regular bike / e-bike choice, miles and feet, site name

Still open:

- [ ] `make build` and `make start` as single commands. The steps were run one by one with the same commands, because the build machine needed local workarounds.
- [ ] `download.geofabrik.de` was unreachable from the build machine, so the Geofabrik alternative in `.env` is untested.
- [x] Online at https://trip.nash.engineering since 2026-12-05, behind the server's own reverse proxy (see "A server that already has a reverse proxy" in docs/DEPLOY.md). `make deploy` with its bundled Caddy and certificate issuing has only been tested with a local address.
- [ ] Fares cover regular adult single rides only: no passes, youth or senior fares, or fare capping. They follow the feed, which for example has a Clipper transfer credit from BART to Muni but none from Muni to BART. See `trip-proxy/FARES.md` for the full list of limits.
- [ ] No service alerts: OpenTripPlanner 2.4 rejects 511's alerts feed (some alerts refer to entities with an empty id). About 28% of 511's arrival predictions are rejected too, mostly for Muni (negative dwell times in the feed).
- [ ] The 511 key appears in OpenTripPlanner's start-up log, because it is part of the feed URL. Treat the container log as sensitive.
- [ ] A native iPhone app is being written on branch `ios-app`; it has not been compiled yet.
- [ ] The e-bike choice changes speed and hill avoidance for your own bike. Bay Wheels bikes are routed as one kind of bike, although the fleet has both classic and electric ones.
- [ ] Operators that are not listed in `OPERATOR_FILTERS` can not be switched off; 12 of the 41 are listed.
- [ ] The bounding box excludes the far ends of some lines in the feed (for example ACE to Stockton and Capitol Corridor beyond Vacaville).
- [ ] The German translation of the UI still carries the upstream wording and privacy link.

Notes:

- After rebuilding the OpenTripPlanner image, start with `make start` (which removes the old containers first) or `make deploy` (which renews the data volume). Recreating the container in place with plain `docker compose up` keeps the previous graph in its data volume.
- The GTFS importer for the geocoder reports success even when Elasticsearch rejects its writes (for example on a nearly full disk). Check that the import log shows `stop=` and `station=` counts.
- Browsers that used the planner before a mode was added keep their stored mode selection; a new mode such as cable car is off for them until switched on in the settings.
