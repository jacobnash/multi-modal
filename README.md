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
- `GTFS_MODIFICATION_PARAM` is empty. Do **not** set `--bikes-allowed True`: it would mark every trip as bike friendly, including Muni Metro, streetcars and cable cars, which do not take bikes.
- `Makefile`: Pelias scratch directory is world-writable, because current Pelias images no longer run as UID 1000.

## Status

Built and run once, on 2026-12-01, with **BART's public GTFS feed standing in for the 511 regional feed** (no 511 key was available in the build session). Everything below marked done was observed on that build.

Verified:

- [x] OSM extract download, crop to the bounding box and tag filter
- [x] USGS 3DEP elevation download and merge (8 tiles, one ocean tile skipped)
- [x] OpenTripPlanner 2.4.0 graph build: about 24 minutes with `JAVA_BUILD_OPTS=-Xmx10G` on a 16 GB machine, no out-of-memory
- [x] Bay Wheels GBFS updater on OTP 2.4.0: 661 stations loaded
- [x] Who's On First ID `85688637` is California; download and import work
- [x] Pelias import: about 1.25 M addresses, 172 k venues, 101 k streets, plus GTFS stops and stations
- [x] Background map build (needs tilemaker 2.4.0, see `tilemaker/Dockerfile`)
- [x] Digitransit UI build
- [x] All nine containers start healthy, so all `HEALTHCHECK_*` values in `.env` pass (with BART data)
- [x] Geocoding "Embarcadero", "Potrero Hill" and a street address
- [x] Routing by own bike, own bike + BART, and Bay Wheels + BART, through the OTP API and the web UI

Still open:

- [ ] Run `./scripts/fetch-gtfs.sh` with a 511 key and rebuild. Never run so far.
- [ ] Confirm `HEALTHCHECK_OPENTRIPPLANNER` (`Bay Area Rapid Transit`) and `HEALTHCHECK_API_RESPONSE` (`"name":"Embarcadero"`) against the 511 feed with `./scripts/suggest-healthchecks.sh`. 511 may spell them differently.
- [ ] Check `bikes_allowed` in the 511 feed (the same script prints it per agency and route type). If Muni Metro, streetcars or cable cars are not marked `2`, they need a per-route fix; the upstream GTFS modification tool can only set the value for all trips at once.
- [ ] Memory with the full regional feed. If the graph build runs out of memory, raise `JAVA_BUILD_OPTS`, or set `GTFS_FILTER=true`.
- [ ] Caltrain, Muni, bus and ferry routing (not in the BART stand-in feed).
- [ ] `make build` and `make start` as single commands. The steps were run one by one with the same commands.
- [ ] `download.geofabrik.de` was unreachable from the build environment, so the Geofabrik alternative in `.env` is untested.
- [ ] The web UI has no bikeshare toggle and no per-operator filter (it filters by vehicle type), and shows distances in kilometres. Bay Wheels works in the routing API only.
