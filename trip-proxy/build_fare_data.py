#!/usr/bin/env python3
"""Reduce the GTFS Fares V2 files of a feed to one compact JSON file for fares.py.

Usage:  python3 build_fare_data.py GTFS_DIR_OR_ZIP OUT.json

Only what is needed to price REGULAR ADULT SINGLE-RIDE travel is kept:

* fare products without a duration (passes are dropped) for the default rider
  category (rider_categories.is_default_fare_category = 1) or no rider category;
* fare leg rules that reference such a product;
* fare transfer rules without filter_fare_product_id (i.e. rules that do not
  require the rider to hold a pass) whose transfer product is available to
  the default rider category;
* the stop -> areas map, route -> network map, join rules, timeframes and the
  calendars the timeframes refer to.

Standard library only.  Output is deterministic (sorted keys, sorted lists).
See NOTES.md for the format.
"""
import csv
import io
import json
import os
import sys
import zipfile
from decimal import Decimal

FORMAT_VERSION = 1

# Short display names used in the human-readable "reason" strings.  Purely
# cosmetic; any network not listed falls back to agency.txt's agency_name.
SHORT_NAMES = {
    "BA": "BART", "SF": "Muni", "CT": "Caltrain", "AC": "AC Transit",
    "SM": "SamTrans", "SC": "VTA", "GG": "Golden Gate Transit",
    "GF": "Golden Gate Ferry", "SB": "SF Bay Ferry", "AM": "Capitol Corridor",
    "CE": "ACE", "SA": "SMART", "CC": "County Connection", "WH": "Wheels",
    "3D": "Tri Delta Transit", "WC": "WestCAT", "ST": "SolTrans",
    "DE": "Dumbarton Express", "MA": "Marin Transit", "UC": "Union City Transit",
    "SO": "Sonoma County Transit", "SR": "Santa Rosa CityBus",
}

# An area that contains at least this share of all stops listed in
# stop_areas.txt is a "universal" area (the feed's literal `any` area).  Rules
# on universal areas are less specific than rules on real zones.
UNIVERSAL_SHARE = 0.9


class Source:
    """Read GTFS tables from a directory or a .zip (members matched by basename)."""

    def __init__(self, path):
        self.path = path
        self.zip = None
        if os.path.isdir(path):
            self.names = {n: os.path.join(path, n) for n in os.listdir(path)}
        else:
            self.zip = zipfile.ZipFile(path)
            self.names = {}
            for n in self.zip.namelist():
                self.names.setdefault(os.path.basename(n), n)

    def has(self, name):
        return name in self.names

    def rows(self, name, required=False):
        if name not in self.names:
            if required:
                raise SystemExit("missing required file %s in %s" % (name, self.path))
            return
        if self.zip:
            raw = self.zip.open(self.names[name])
            fh = io.TextIOWrapper(raw, encoding="utf-8-sig", newline="")
        else:
            fh = open(self.names[name], encoding="utf-8-sig", newline="")
        with fh:
            for row in csv.DictReader(fh):
                yield {(k or "").strip(): (v or "").strip() for k, v in row.items()}

    def header(self, name):
        for row in self.rows(name):
            return list(row.keys())
        return []


def cents(amount):
    d = Decimal(amount) * 100
    if d != d.to_integral_value():
        raise SystemExit("amount with sub-cent precision: %r" % amount)
    return int(d)


def hms(value, default):
    if not value:
        return default
    h, m, s = (int(x) for x in value.split(":"))
    return h * 3600 + m * 60 + s


def build(src_path, log=sys.stderr):
    src = Source(src_path)
    warnings = []

    # ---- rider categories -------------------------------------------------
    default_riders = {r["rider_category_id"] for r in src.rows("rider_categories.txt")
                      if r.get("is_default_fare_category") == "1"}
    rider_ok = default_riders | {""}

    # ---- fare products ----------------------------------------------------
    by_id = {}
    for p in src.rows("fare_products.txt", required=True):
        by_id.setdefault(p["fare_product_id"], []).append(p)

    def is_pass(p):
        return bool(p.get("duration_amount") or p.get("duration_unit") or p.get("duration_type"))

    currencies = set()
    products = {}      # id -> {"name":..., "prices": {medium: cents}}
    odd_rider = []     # products priced through a non-default "adult" category
    for pid, rows in by_id.items():
        singles = [p for p in rows if not is_pass(p)]
        sel = [p for p in singles if p.get("rider_category_id", "") in rider_ok]
        if not sel and not any(p.get("rider_category_id", "") in rider_ok for p in rows):
            # Operator-specific rider categories only (Angel Island Tiburon
            # Ferry: AF:adult / AF:senior / ...).  Use the "*:adult" one.
            sel = [p for p in singles if p.get("rider_category_id", "").endswith(":adult")]
            if sel:
                odd_rider.append(pid)
        if not sel:
            continue
        prices = {}
        for p in sel:
            c = cents(p["amount"])
            m = p.get("fare_media_id", "")
            if m in prices and prices[m] != c:
                warnings.append("product %s medium %r has several amounts; keeping the lowest" % (pid, m))
                c = min(c, prices[m])
            prices[m] = c
            currencies.add(p["currency"])
        products[pid] = {"name": sel[0]["fare_product_name"], "prices": prices}

    # ---- leg rules --------------------------------------------------------
    leg_header = src.header("fare_leg_rules.txt")
    has_priority = "rule_priority" in leg_header
    raw_rules = list(src.rows("fare_leg_rules.txt", required=True))
    dropped_rules = 0
    kept = set()
    for r in raw_rules:
        if r.get("transfer_only") == "1":
            dropped_rules += 1     # not a leg fare (none in the 511 feed)
            continue
        pid = r["fare_product_id"]
        if pid not in products:
            dropped_rules += 1
            continue
        kept.add((r.get("network_id", ""), r.get("from_area_id", ""), r.get("to_area_id", ""),
                  r.get("leg_group_id", ""), pid,
                  r.get("from_timeframe_group_id", ""), r.get("to_timeframe_group_id", ""),
                  int(r.get("rule_priority") or 0)))
    used_products = {k[4] for k in kept}
    used_areas = {a for k in kept for a in (k[1], k[2]) if a}
    used_groups = {k[3] for k in kept}
    used_tf = {t for k in kept for t in (k[5], k[6]) if t}
    listed_networks = sorted({r.get("network_id", "") for r in raw_rules} - {""})
    listed_from = sorted({r.get("from_area_id", "") for r in raw_rules} - {""})
    listed_to = sorted({r.get("to_area_id", "") for r in raw_rules} - {""})

    # ---- transfer rules ---------------------------------------------------
    transfer_rules = []
    dropped_pass_transfers = 0
    listed_tr_from, listed_tr_to = set(), set()
    for r in src.rows("fare_transfer_rules.txt"):
        listed_tr_from.add(r.get("from_leg_group_id", ""))
        listed_tr_to.add(r.get("to_leg_group_id", ""))
        if r.get("filter_fare_product_id"):
            dropped_pass_transfers += 1      # only for holders of that product (a pass)
            continue
        f, t = r.get("from_leg_group_id", ""), r.get("to_leg_group_id", "")
        if (f and f not in used_groups) or (t and t not in used_groups):
            continue
        pid = r.get("fare_product_id", "")
        if pid and pid not in products:
            continue                         # transfer product not sold to adults
        count = r.get("transfer_count", "")
        limit = r.get("duration_limit", "")
        rule = {
            "from": f, "to": t,
            "count": int(count) if count else None,
            "limit": int(limit) if limit else None,
            "limitType": int(r["duration_limit_type"]) if r.get("duration_limit_type") else None,
            "type": int(r["fare_transfer_type"]),
            "product": pid or None,
        }
        if rule not in transfer_rules:
            transfer_rules.append(rule)
    transfer_rules.sort(key=lambda x: json.dumps(x, sort_keys=True))
    used_products |= {r["product"] for r in transfer_rules if r["product"]}

    # ---- stops / areas ----------------------------------------------------
    stop_info = {}
    for s in src.rows("stops.txt"):
        stop_info[s["stop_id"]] = (s.get("location_type", ""), s.get("parent_station", ""))
    stops_known = bool(stop_info)
    if not stops_known:
        warnings.append("stops.txt not found: parent stations unknown, so join rules are applied "
                        "without the spec's same-station check, and child stops do not inherit "
                        "the areas of their station")

    stop_areas_all = {}
    members = {}
    for r in src.rows("stop_areas.txt", required=True):
        stop_areas_all.setdefault(r["stop_id"], set()).add(r["area_id"])
        members.setdefault(r["area_id"], set()).add(r["stop_id"])
    # Spec: a station listed in stop_areas.txt includes its child stops.
    if stops_known:
        for sid, (_lt, parent) in stop_info.items():
            if parent and parent in stop_areas_all:
                stop_areas_all.setdefault(sid, set()).update(stop_areas_all[parent])
    n_stops = len(stop_areas_all) or 1
    universal = sorted(a for a, m in members.items()
                       if a in used_areas and len(m) >= UNIVERSAL_SHARE * n_stops)

    areas = sorted(used_areas)
    area_idx = {a: i for i, a in enumerate(areas)}
    area_sets, set_idx, stops = [], {}, {}
    for sid in sorted(stop_areas_all):
        if stops_known and stop_info.get(sid, ("", ""))[0] in ("2", "3", "4"):
            continue                 # entrances / generic nodes / boarding areas: never a leg end
        key = tuple(sorted(area_idx[a] for a in stop_areas_all[sid] if a in area_idx))
        if not key:
            continue
        if key not in set_idx:
            set_idx[key] = len(area_sets)
            area_sets.append(list(key))
        stops[sid] = set_idx[key]
    stations = {sid: parent for sid, (lt, parent) in stop_info.items()
                if parent and sid in stops and lt in ("", "0")}

    # ---- routes / networks ------------------------------------------------
    agency_names = {a.get("agency_id", ""): a.get("agency_name", "") for a in src.rows("agency.txt")}
    routes, net_agency = {}, {}
    for r in src.rows("routes.txt", required=True):
        net = r.get("network_id", "")
        if not net:
            continue
        routes[r["route_id"]] = net
        net_agency.setdefault(net, r.get("agency_id", ""))
    for r in src.rows("route_networks.txt"):          # alternative GTFS encoding, not in 511
        routes[r["route_id"]] = r["network_id"]
    network_names = {}
    for net in sorted(set(routes.values()) | set(listed_networks)):
        ag = net_agency.get(net, net.split(":")[0])
        network_names[net] = SHORT_NAMES.get(ag) or agency_names.get(ag) or net

    # ---- timeframes + calendars -------------------------------------------
    timeframes, services_needed = {}, set()
    for r in src.rows("timeframes.txt"):
        g = r["timeframe_group_id"]
        if g not in used_tf:
            continue
        timeframes.setdefault(g, []).append(
            [hms(r.get("start_time"), 0), hms(r.get("end_time"), 86400), r["service_id"]])
        services_needed.add(r["service_id"])
    for g in timeframes:
        timeframes[g].sort()
    calendar_known = src.has("calendar.txt") or src.has("calendar_dates.txt")
    services = {}
    if calendar_known:
        days = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
        for r in src.rows("calendar.txt"):
            if r["service_id"] in services_needed:
                services[r["service_id"]] = {
                    "days": [int(r[d] or 0) for d in days],
                    "start": r["start_date"], "end": r["end_date"], "add": [], "remove": []}
        for r in src.rows("calendar_dates.txt"):
            if r["service_id"] in services_needed:
                s = services.setdefault(r["service_id"], {"days": [0] * 7, "start": "", "end": "",
                                                          "add": [], "remove": []})
                s["add" if r["exception_type"] == "1" else "remove"].append(r["date"])
        for s in services.values():
            s["add"].sort()
            s["remove"].sort()
    elif services_needed:
        warnings.append("calendar.txt / calendar_dates.txt not found: timeframes are treated as "
                        "in effect on every day (%s)" % ", ".join(sorted(services_needed)))

    # ---- join rules -------------------------------------------------------
    join_rules = sorted(
        [r.get("from_network_id", ""), r.get("to_network_id", ""),
         r.get("from_stop_id", ""), r.get("to_stop_id", "")]
        for r in src.rows("fare_leg_join_rules.txt"))

    # ---- assemble ---------------------------------------------------------
    if len(currencies) > 1:
        raise SystemExit("several currencies in the kept products: %s" % sorted(currencies))
    prod_ids = sorted(used_products)
    prod_idx = {p: i for i, p in enumerate(prod_ids)}
    groups = sorted(used_groups)
    group_idx = {g: i for i, g in enumerate(groups)}
    leg_rules = {}
    for net, fa, ta, grp, pid, ftf, ttf, prio in sorted(kept):
        leg_rules.setdefault(net, []).append([
            area_idx[fa] if fa else -1, area_idx[ta] if ta else -1,
            group_idx[grp], prod_idx[pid], ftf, ttf, prio])
    for r in transfer_rules:
        if r["product"]:
            r["product"] = prod_idx[r["product"]]

    feed = {}
    for r in src.rows("feed_info.txt"):
        feed = {k: v for k, v in r.items() if v and k in (
            "feed_publisher_name", "feed_version", "feed_start_date", "feed_end_date")}
        break

    data = {
        "formatVersion": FORMAT_VERSION,
        "feed": feed,
        "currency": sorted(currencies)[0] if currencies else "",
        "timezone": "America/Los_Angeles",
        "defaultRiderCategories": sorted(default_riders),
        "media": sorted({m for p in prod_ids for m in products[p]["prices"]}),
        "products": [[p, products[p]["name"], products[p]["prices"]] for p in prod_ids],
        "areas": areas,
        "universalAreas": [area_idx[a] for a in universal],
        "areaSets": area_sets,
        "stops": stops,
        "stations": stations,
        "stationsKnown": stops_known,
        "routes": routes,
        "networkNames": network_names,
        "legGroups": groups,
        "hasRulePriority": has_priority,
        "listedNetworks": listed_networks,
        "listedFromAreas": [a for a in listed_from if not has_priority],
        "listedToAreas": [a for a in listed_to if not has_priority],
        "legRules": leg_rules,
        "joinRules": join_rules,
        "transferRules": transfer_rules,
        "transferListedFrom": sorted(listed_tr_from - {""}),
        "transferListedTo": sorted(listed_tr_to - {""}),
        "timeframes": timeframes,
        "calendarKnown": calendar_known,
        "services": services,
    }
    stats = {
        "products_total_ids": len(by_id), "products_kept": len(prod_ids),
        "leg_rules_total": len(raw_rules), "leg_rules_kept": len(kept),
        "leg_rules_dropped": dropped_rules,
        "transfer_rules_kept": len(transfer_rules),
        "transfer_rules_dropped_pass_holder": dropped_pass_transfers,
        "stops": len(stops), "area_sets": len(area_sets), "routes": len(routes),
        "non_default_adult_products": sorted(odd_rider),
    }
    for w in warnings:
        print("warning: " + w, file=log)
    return data, stats


def dump(data):
    return json.dumps(data, sort_keys=True, separators=(",", ":"), ensure_ascii=False)


def main(argv):
    if len(argv) != 3:
        print(__doc__.strip().split("\n\n")[0] + "\n\nUsage: python3 build_fare_data.py "
              "GTFS_DIR_OR_ZIP OUT.json", file=sys.stderr)
        return 2
    data, stats = build(argv[1])
    text = dump(data)
    with open(argv[2], "w", encoding="utf-8") as fh:
        fh.write(text)
    print("wrote %s: %d bytes" % (argv[2], len(text.encode("utf-8"))), file=sys.stderr)
    print(json.dumps(stats, sort_keys=True), file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
