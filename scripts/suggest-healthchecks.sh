#!/usr/bin/env bash
# Print agency and station names from ./gtfs-data/gtfs.zip (or the zip given as
# first argument) that are suitable for the HEALTHCHECK_* values in .env,
# plus a summary of the bikes_allowed values per agency and route type.
set -euo pipefail
zip="${1:-$(cd "$(dirname "$0")/.." && pwd)/gtfs-data/gtfs.zip}"
exec python3 "$(dirname "$0")/gtfs_summary.py" "${zip}"
