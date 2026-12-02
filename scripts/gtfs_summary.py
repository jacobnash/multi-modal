#!/usr/bin/env python3
"""Summarise a GTFS zip: agencies, stations, bounding box and bikes_allowed coverage."""
import collections
import csv
import io
import sys
import zipfile

ROUTE_TYPES = {"0": "tram/light rail", "1": "subway", "2": "rail", "3": "bus", "4": "ferry",
               "5": "cable tram", "6": "aerial lift", "7": "funicular", "11": "trolleybus", "12": "monorail"}


def rows(z, name):
    if name not in z.namelist():
        return
    with z.open(name) as f:
        yield from csv.DictReader(io.TextIOWrapper(f, encoding="utf-8-sig"))


def main():
    z = zipfile.ZipFile(sys.argv[1])

    agencies = {r.get("agency_id", ""): r["agency_name"] for r in rows(z, "agency.txt")}
    print(f"== {len(agencies)} agencies (HEALTHCHECK_OPENTRIPPLANNER must be one agency_name, exactly)")
    print("   agency_id  agency_name   (OPERATOR_FILTERS in .env uses the id as \"1:<agency_id>\")")
    for agency_id, name in sorted(agencies.items(), key=lambda kv: kv[1].lower()):
        print(f"   {agency_id:<10} {name}")

    lats, lons, stations = [], [], []
    for r in rows(z, "stops.txt"):
        try:
            lats.append(float(r["stop_lat"])); lons.append(float(r["stop_lon"]))
        except (KeyError, ValueError):
            pass
        if r.get("location_type") == "1":
            stations.append(r["stop_name"])
    print(f"\n== stops: {len(lats)}, of which stations (location_type=1): {len(stations)}")
    print(f"   bounding box of all stops: MIN_LON={min(lons)} MAX_LON={max(lons)} MIN_LAT={min(lats)} MAX_LAT={max(lats)}")
    print("   station names containing 'Embarcadero', 'Caltrain' or '16th' (for HEALTHCHECK_API_RESPONSE):")
    for name in sorted(set(stations)):
        if any(k in name for k in ("Embarcadero", "Caltrain", "16th")):
            print(f"   {name}")

    routes = {r["route_id"]: r for r in rows(z, "routes.txt")}
    counts = collections.Counter()
    for r in rows(z, "trips.txt"):
        route = routes.get(r["route_id"], {})
        # agency_id is optional in routes.txt when the feed has a single agency.
        agency = agencies.get(route.get("agency_id", "")) or (next(iter(agencies.values())) if len(agencies) == 1 else "?")
        key = (agency,
               ROUTE_TYPES.get(route.get("route_type", ""), route.get("route_type", "?")))
        counts[key + (r.get("bikes_allowed", "") or "missing",)] += 1
    print("\n== bikes_allowed per agency and route type (trips; 1=allowed, 2=not allowed, 0/missing=unknown)")
    groups = sorted({k[:2] for k in counts})
    for g in groups:
        parts = ", ".join(f"{v}: {counts[g + (v,)]}" for v in ("1", "2", "0", "missing") if counts[g + (v,)])
        print(f"   {g[0]} / {g[1]}: {parts}")


if __name__ == "__main__":
    main()
