#!/usr/bin/env python3
"""Fill in unknown bikes_allowed values in a GTFS feed from per-agency / per-route-type rules.

usage: fix_bikes_allowed.py RULES_JSON SRC_GTFS_ZIP DST_GTFS_ZIP
"""
import collections
import csv
import io
import json
import sys
import zipfile


def read_rows(z, name):
    with z.open(name) as f:
        yield from csv.DictReader(io.TextIOWrapper(f, encoding="utf-8-sig", newline=""))


def main():
    rules_path, src, dst = sys.argv[1:4]
    with open(rules_path) as f:
        rules = json.load(f)["rules"]

    with zipfile.ZipFile(src) as zin:
        agencies = {r.get("agency_id", ""): r["agency_name"] for r in read_rows(zin, "agency.txt")}
        only_agency = next(iter(agencies.values())) if len(agencies) == 1 else None
        # route_id -> (agency_name, route_type)
        routes = {}
        for r in read_rows(zin, "routes.txt"):
            agency = agencies.get(r.get("agency_id", "")) or only_agency
            routes[r["route_id"]] = (agency, int(r["route_type"]))

        def rule_for(route_id):
            agency, route_type = routes[route_id]
            for rule in rules:
                if "agency" in rule and rule["agency"] != agency:
                    continue
                if route_type in rule["route_types"]:
                    return rule
            return None

        stats = collections.Counter()
        out = io.StringIO(newline="")
        with zin.open("trips.txt") as f:
            reader = csv.DictReader(io.TextIOWrapper(f, encoding="utf-8-sig", newline=""))
            fields = list(reader.fieldnames)
            if "bikes_allowed" not in fields:
                fields.append("bikes_allowed")
            writer = csv.DictWriter(out, fieldnames=fields, lineterminator="\n")
            writer.writeheader()
            for row in reader:
                agency, route_type = routes[row["route_id"]]
                if (row.get("bikes_allowed") or "0") == "0":
                    rule = rule_for(row["route_id"])
                    if rule is not None:
                        row["bikes_allowed"] = str(rule["bikes_allowed"])
                        stats[(agency, route_type, f"set to {rule['bikes_allowed']}")] += 1
                    else:
                        row["bikes_allowed"] = row.get("bikes_allowed") or ""
                        stats[(agency, route_type, "left unknown")] += 1
                writer.writerow(row)

        with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as zout:
            for item in zin.infolist():
                if item.filename == "trips.txt":
                    zout.writestr("trips.txt", out.getvalue())
                else:
                    with zin.open(item) as fin, zout.open(item.filename, "w", force_zip64=True) as fout:
                        while chunk := fin.read(1 << 20):
                            fout.write(chunk)

    for (agency, route_type, action), n in sorted(stats.items(), key=lambda kv: (str(kv[0][0]), kv[0][1])):
        print(f"{agency} / route_type {route_type}: {n} trips {action}")


if __name__ == "__main__":
    main()
