# Bay Area Trip Planner

**Mission: lower the barrier of entry to better, cheaper, and more environmentally friendly modes of transit.**

A self-hosted multimodal trip planner for the San Francisco Bay Area: your own bike, BART, Caltrain, Muni, buses, ferries, walking and Bay Wheels bikeshare in one planner.

This is a Bay Area configuration of [langbein-daniel/BikeTripPlanner](https://github.com/langbein-daniel/BikeTripPlanner): OpenTripPlanner (routing), Digitransit UI (web frontend), Pelias (geocoder) and Tileserver GL (background map), run with Docker Compose. The upstream documentation is kept in [UPSTREAM-README.md](UPSTREAM-README.md); it explains every build step and the deployment options in detail.

## Quick start

Prerequisites: `docker compose`, `jq`, `sudo`, `make`, `curl`, `unzip`, `python3`, about 16 GB RAM and 60 GB free disk.

```shell
# 1. Transit data. Needs a free token from https://511.org/open-data/token
export API_511_KEY=...          # never commit this
./scripts/fetch-gtfs.sh         # writes gtfs-data/gtfs.zip (ignored by git)
./scripts/suggest-healthchecks.sh   # agency/station names and bikes_allowed summary

# 2. Build all images (takes a few hours, most of it unattended)
make build

# 3. Run
make start
```

Then open:

| Service | URL |
|---|---|
| Trip planner UI | http://localhost:9090 |
| OpenTripPlanner (debug UI and API) | http://localhost:8080 |
| Geocoder (Pelias) | http://localhost:4000/v1/search?text=Embarcadero |
| Background map | http://localhost:7070 |

## Data sources

| Data | Source | Configured in |
|---|---|---|
| Transit timetables | [511 SF Bay Regional GTFS feed](https://511.org/open-data/transit) (`operator_id=RG`, all operators) | `scripts/fetch-gtfs.sh`, `GTFS_URL` |
| Streets, addresses, map | OpenStreetMap, California extract from openstreetmap.fr, cropped to the bounding box | `OSM_PBF_URL` |
| Elevation | [USGS 3DEP](https://www.usgs.gov/3d-elevation-program) 1 arc-second bare-earth tiles | `dem-data/` |
| Bikeshare | Bay Wheels (Lyft) GBFS, `https://gbfs.lyft.com/gbfs/2.3/bay/gbfs.json` | `opentripplanner/router-config.json` |
| Places | Who's On First, United States database limited to California (`85688637`) | `COUNTRY_CODE`, `WOF_IDS` |

## What differs from upstream

- `.env`: Bay Area bounding box (`-123.1,36.9` to `-121.5,38.6`), `America/Los_Angeles`, data sources and healthchecks above, plain Docker Hub image names.
- `scripts/fetch-gtfs.sh` downloads the 511 feed to a local file, because the feed needs an API key and a key in a build argument would be stored in the image.
- `dem-data/` replaces upstream's Europe-only elevation download.
- `opentripplanner/`: pinned to OTP 2.4.0 (the version the configuration and the UI fork target), config keys updated for 2.4, `osmTagMapping` `default`, Bay Wheels updater, bike rental API enabled, `maxAreaNodes` at the OTP default.
- `gtfs-modify/` replaces upstream's GTFS modification step, which can only mark every trip as bike friendly. It fills in unknown `bikes_allowed` values from `gtfs-modify/bikes-allowed-rules.json`: no bikes on Muni light rail, streetcars and cable cars; bikes allowed on rail, buses and ferries.
- `tilemaker/` builds tilemaker 2.4.0, the version the map style works with.
- `digitransit-ui/` builds the UI fork with `bay-area.patch` applied: a Bay Wheels switch in the trip settings, bikeshare stations with live bike counts on the map, and miles/feet/mph. Both are set in `.env` (`BIKESHARE_NETWORKS`, `DISTANCE_UNITS`).
- `Makefile`: Pelias scratch directory is world-writable, because current Pelias images no longer run as UID 1000.

## Status

Built and run on 2026-12-01 with the real 511 regional feed (41 agencies, 21,638 stops). Everything marked done was observed on that build.

Verified:

- [x] `./scripts/fetch-gtfs.sh` downloads the 511 regional feed (57 MB)
- [x] `bikes_allowed`: the feed leaves it empty for most operators, including all of Muni. `gtfs-modify/` fills it in: Muni light rail, streetcars and cable cars not allowed; rail, buses and ferries allowed; explicit values kept
- [x] OSM extract download, crop to the bounding box and tag filter
- [x] USGS 3DEP elevation download and merge (8 tiles, one ocean tile skipped)
- [x] OpenTripPlanner 2.4.0 graph build with the full feed: street graph 26 minutes, transit 6.5 minutes, `JAVA_BUILD_OPTS=-Xmx10G` on a 16 GB machine, no out-of-memory, `GTFS_FILTER` not needed
- [x] Bay Wheels GBFS updater: 661 stations loaded
- [x] Who's On First ID `85688637` is California; download and import work
- [x] Pelias import: about 1.25 M addresses, 172 k venues, 101 k streets, 19,715 stops and 506 stations
- [x] Background map build (needs tilemaker 2.4.0, see `tilemaker/Dockerfile`)
- [x] Digitransit UI build
- [x] All nine containers start healthy, so all `HEALTHCHECK_*` values in `.env` pass against the 511 data
- [x] Geocoding "Embarcadero" (returns the "Embarcadero BART" station first), "Potrero Hill", "Caltrain 4th", a street address
- [x] Routing through the OTP API and the web UI: own bike to Caltrain 4th & King; own bike + Caltrain to Palo Alto; own bike + Muni bus + BART to Berkeley; own bike + Golden Gate Ferry to Sausalito; Bay Wheels and walk + transit
- [x] Web UI: Bay Wheels switch in the trip settings (off by default), bikeshare trips ("Fetch a city bike" at one dock, "Return the bike" at another), stations with live bike counts on the front-page map, distances in miles and feet
- [x] With a bike, Embarcadero to West Portal avoids Muni Metro (BART + bus instead); on foot the same trip uses the L and M lines

Still open:

- [ ] `make build` and `make start` as single commands. The steps were run one by one with the same commands, because the build machine needed local workarounds.
- [ ] `download.geofabrik.de` was unreachable from the build machine, so the Geofabrik alternative in `.env` is untested.
- [ ] The web UI has no per-operator filter (BART vs. Caltrain vs. Muni); it filters by vehicle type.
- [ ] The OpenTripPlanner image has not been rebuilt since the bikeshare map layers were added to `router-config.json`; they were tested with that file mounted into the container. `make build` includes them.
- [ ] The bounding box excludes the far ends of some lines in the feed (for example ACE to Stockton and Capitol Corridor beyond Vacaville).

Notes:

- The 511 feed changes regularly. Re-run `./scripts/fetch-gtfs.sh` and `make build` to refresh; the build keeps service from two weeks back to three months ahead.
- After rebuilding the OpenTripPlanner image, start with `make start` (which removes the old containers first). Recreating the container in place keeps the previous graph in its data volume.
- The GTFS importer for the geocoder reports success even when Elasticsearch rejects its writes (for example on a nearly full disk). Check that the import log shows `stop=` and `station=` counts.
