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

See [STATUS.md](STATUS.md) for what has been built and verified, and what is still open.
