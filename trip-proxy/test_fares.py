"""Tests for build_fare_data.py + fares.py against the REAL 511 SF Bay feed.

Run:  python3 -I -m unittest -v            (from this directory)

Expected amounts are read from the feed's own fare_products.txt, never from
memory.  Where a real-world published fare is well known it is mentioned in a
comment next to what the feed says.

Environment overrides:
  FARES_GTFS_ZIP   full GTFS zip (default ../gtfs-data/gtfs.zip, which
                   `make gtfs` downloads); the tests that need the feed are
                   skipped when it does not exist.
  FARES_GTFS_DIR   optional directory with extracted GTFS files to test the
                   directory reader as well (default: the zip is used twice)
  FARES_TABLE=1    print the scenario table after the run
"""
import csv
import io
import json
import os
import sys
import tempfile
import unittest
import zipfile
from datetime import datetime
from decimal import Decimal
from zoneinfo import ZoneInfo

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)          # needed because of `python3 -I`

import build_fare_data  # noqa: E402
from fares import FareEngine, format_cents  # noqa: E402

GTFS_ZIP = os.environ.get("FARES_GTFS_ZIP") or os.path.join(os.path.dirname(HERE), "gtfs-data", "gtfs.zip")
GTFS_DIR = os.environ.get("FARES_GTFS_DIR") or GTFS_ZIP
LA = ZoneInfo("America/Los_Angeles")
FEED = "1:"                       # the router's feed id prefix


def at(hh, mm=0, day=7, month=12, year=2026):
    """Epoch ms of a local time; default date Monday 2026-12-07."""
    return int(datetime(year, month, day, hh, mm, tzinfo=LA).timestamp() * 1000)


def ride(mode, route, frm, to, start, end):
    """A transit leg in the router's response shape."""
    return {
        "mode": mode, "transitLeg": True, "startTime": start, "endTime": end,
        "route": {"gtfsId": FEED + route},
        "from": {"name": "x", "stop": {"gtfsId": FEED + frm}},
        "to": {"name": "y", "stop": {"gtfsId": FEED + to}},
    }


def walk(start, end, mode="WALK"):
    return {"mode": mode, "transitLeg": False, "startTime": start, "endTime": end,
            "from": {"name": "a"}, "to": {"name": "b"}}


def read_csv(source, name):
    if os.path.isdir(source):
        fh = open(os.path.join(source, name), encoding="utf-8-sig", newline="")
    else:
        with zipfile.ZipFile(source) as z:
            return list(csv.DictReader(io.StringIO(z.read(name).decode("utf-8-sig"), newline="")))
    with fh:
        return list(csv.DictReader(fh))


# Real ids taken from routes.txt / stop_areas.txt / stops.txt / stop_times.txt.
BART_24TH = "901602"         # 24th Street / Mission   (area 901609)
BART_ROCKRIDGE = "903101"    # Rockridge               (area 903109)
BART_MACARTHUR_A = "900302"  # MacArthur platform      (area mtc:macarthur-bart)
BART_MACARTHUR_B = "900301"  # MacArthur, other platform, same parent station
BART_BERKELEY = "904201"     # Downtown Berkeley       (area 904209)
BART_EMBARCADERO = "901162"  # Embarcadero             (area mtc:embarcadero-bart)
CT_SF, CT_22ND = "70012", "70022"          # Caltrain zone 1 (southbound platforms)
CT_PALO_ALTO, CT_DIRIDON = "70172", "70262"  # zone 3, zone 4
MUNI14_A, MUNI14_B = "16498", "15572"      # Steuart & Mission, Mission & 30th (route SF:14)
MUNI38_A, MUNI38_B = "17916", "14758"      # Transit Center Bay D, Geary & Presidio (SF:38)
CABLE_A, CABLE_B = "13860", "17142"        # California & Drumm, California & Van Ness (SF:CA)
AC51_A, AC51_B, AC51_C = "54327", "51551", "51333"   # AC 51A, all in AC:local
ACF_LOCAL, ACF_SF = "52848", "50032"       # AC F: Berkeley (AC:local) -> Salesforce TC (AC:transbay)
FERRY_SF_G, FERRY_ALAMEDA = "72012", "7208"  # SF Bay Ferry Oakland & Alameda (SB:OA)
GGF_SF, GGF_LARKSPUR = "GF:43000", "GF:43004"  # Golden Gate Ferry Larkspur (GF:LSSF)


@unittest.skipUnless(os.path.exists(GTFS_DIR), "GTFS feed not available, run `make gtfs`")
class RealDataTests(unittest.TestCase):
    """Fare data generated from the extracted fare files (no stops.txt/calendar.txt)."""

    SOURCE = GTFS_DIR
    table = []

    @classmethod
    def setUpClass(cls):
        if not os.path.exists(cls.SOURCE):
            raise unittest.SkipTest("GTFS source %s not found" % cls.SOURCE)
        # scratch files next to the tests when possible, system temp otherwise
        try:
            cls.tmp = tempfile.TemporaryDirectory(prefix=".test-tmp-", dir=HERE)
        except OSError:
            cls.tmp = tempfile.TemporaryDirectory()
        cls.json_path = os.path.join(cls.tmp.name, "fares.json")
        cls.build_log = io.StringIO()
        data, cls.stats = build_fare_data.build(cls.SOURCE, log=cls.build_log)
        with open(cls.json_path, "w", encoding="utf-8") as fh:
            fh.write(build_fare_data.dump(data))
        cls.json_size = os.path.getsize(cls.json_path)
        cls.engine = FareEngine.load(cls.json_path)
        cls.products = {}
        for p in read_csv(cls.SOURCE, "fare_products.txt"):
            cls.products.setdefault(p["fare_product_id"], []).append(p)
        cls.leg_rules = read_csv(cls.SOURCE, "fare_leg_rules.txt")
        cls.table = []

    @classmethod
    def tearDownClass(cls):
        if hasattr(cls, "tmp"):
            cls.tmp.cleanup()
        if os.environ.get("FARES_TABLE") and cls.table:
            print("\n%s scenarios (source %s, JSON %d bytes)" % (cls.__name__, cls.SOURCE, cls.json_size))
            for name, r in sorted(cls.table):
                c, k = r["fares"]["cash"], r["fares"]["clipper"]
                print("| %-58s | %6s%s | %6s%s | %s |" % (
                    name, c["amount"], "" if c["exactMedium"] else "*",
                    k["amount"], "" if k["exactMedium"] else "*",
                    "yes" if c["complete"] and k["complete"] else "NO"))

    # -- helpers ------------------------------------------------------------

    def feed_cents(self, product_id, medium):
        """Adult single-ride amount of a product+medium straight from fare_products.txt."""
        rows = [p for p in self.products[product_id]
                if p["fare_media_id"] == medium and p["rider_category_id"] in ("adult", "")
                and not p["duration_amount"]]
        self.assertEqual(len(rows), 1, "%s/%s rows in fare_products.txt" % (product_id, medium))
        return int(Decimal(rows[0]["amount"]) * 100)

    def bart_product(self, from_area, to_area):
        rows = [r["fare_product_id"] for r in self.leg_rules
                if r["network_id"] == "BA" and r["from_area_id"] == from_area
                and r["to_area_id"] == to_area and r["fare_product_id"].startswith("BA:matrix:")]
        self.assertEqual(len(rows), 1)
        return rows[0]

    def price(self, name, legs):
        r = self.engine.price(legs)
        self.table.append((name, r))
        self.assertEqual(set(r["fares"]), {"cash", "clipper"})
        for f in r["fares"].values():
            self.assertEqual(len(f["legs"]), len(legs))
            self.assertEqual(f["currency"], "USD")
            self.assertEqual(f["amount"], format_cents(f["cents"]))
            self.assertEqual(f["cents"], sum(x["cents"] for x in f["legs"] if x and x["priced"]))
        return r["fares"]["cash"], r["fares"]["clipper"]

    # -- build output -------------------------------------------------------

    def test_build_is_small_and_deterministic(self):
        again, _ = build_fare_data.build(self.SOURCE, log=io.StringIO())
        with open(self.json_path, encoding="utf-8") as fh:
            self.assertEqual(fh.read(), build_fare_data.dump(again))
        self.assertLess(self.json_size, 3_000_000)
        with open(self.json_path, encoding="utf-8") as fh:
            data = json.load(fh)
        self.assertEqual(data["currency"], "USD")
        # no pass survives the reduction
        for pid, _name, _prices in data["products"]:
            for row in self.products[pid]:
                if row["rider_category_id"] in ("adult", ""):
                    self.assertFalse(row["duration_amount"], pid)

    def test_cli(self):
        import subprocess
        out = os.path.join(self.tmp.name, "cli.json")
        p = subprocess.run([sys.executable, "-I", os.path.join(HERE, "build_fare_data.py"),
                            self.SOURCE, out], capture_output=True, text=True)
        self.assertEqual(p.returncode, 0, p.stderr)
        with open(out, encoding="utf-8") as a, open(self.json_path, encoding="utf-8") as b:
            self.assertEqual(a.read(), b.read())

    # -- BART ---------------------------------------------------------------

    def test_bart_single_ride(self):
        pid = self.bart_product("901609", "903109")       # BA:matrix:903109-901609
        expected = self.feed_cents(pid, "clipper")
        cash, clipper = self.price("BART 24th St Mission -> Rockridge", [
            walk(at(8, 0), at(8, 5)),
            ride("SUBWAY", "BA:Yellow-N", BART_24TH, BART_ROCKRIDGE, at(8, 5), at(8, 35)),
            walk(at(8, 35), at(8, 40)),
        ])
        self.assertEqual(clipper["cents"], expected)
        self.assertTrue(clipper["complete"] and clipper["exactMedium"])
        self.assertIsNone(clipper["legs"][0])
        self.assertEqual(clipper["legs"][1]["productId"], pid)
        self.assertEqual(clipper["legs"][1]["medium"], "clipper")
        # The feed has no cash (or medium-less) BART product at all: only
        # clipper and contactless.  "cash" therefore reports the Clipper price,
        # flagged as substituted.  (Real world: BART is Clipper-only too.)
        self.assertEqual({p["fare_media_id"] for p in self.products[pid]}, {"clipper", "contactless"})
        self.assertEqual(cash["cents"], expected)
        self.assertTrue(cash["complete"])
        self.assertFalse(cash["exactMedium"])
        self.assertTrue(cash["legs"][1]["mediumSubstituted"])

    def test_bart_train_change_is_one_fare(self):
        through = self.feed_cents(self.bart_product("901609", "904209"), "clipper")
        first = self.feed_cents(self.bart_product("901609", "mtc:macarthur-bart"), "clipper")
        second = self.feed_cents(self.bart_product("mtc:macarthur-bart", "904209"), "clipper")
        cash, clipper = self.price("BART 24th St -> MacArthur (change) -> Downtown Berkeley", [
            ride("SUBWAY", "BA:Yellow-N", BART_24TH, BART_MACARTHUR_A, at(8, 5), at(8, 30)),
            walk(at(8, 30), at(8, 32)),
            ride("SUBWAY", "BA:Orange-N", BART_MACARTHUR_B, BART_BERKELEY, at(8, 34), at(8, 42)),
        ])
        self.assertEqual(clipper["cents"], through)
        self.assertNotEqual(through, first + second)       # joining really matters
        self.assertEqual(clipper["legs"][0]["cents"], through)
        self.assertEqual(clipper["legs"][2]["cents"], 0)
        self.assertEqual(clipper["legs"][2]["reason"], "joined with previous BART leg")
        self.assertEqual(clipper["legs"][0]["fareLeg"], clipper["legs"][2]["fareLeg"])
        self.assertTrue(clipper["complete"])

    def test_every_bart_station_pair_matches_the_matrix(self):
        # One platform stop per BART fare area (platform ids are 90xxxx), then
        # all 2450 directed pairs of fare_leg_rules.txt against fare_products.txt.
        import re
        platform = {}
        for r in read_csv(self.SOURCE, "stop_areas.txt"):
            if re.fullmatch(r"90\d{4}", r["stop_id"]) and r["stop_id"] != r["area_id"]:
                platform.setdefault(r["area_id"], r["stop_id"])
        checked = 0
        for r in self.leg_rules:
            if r["network_id"] != "BA" or not r["fare_product_id"].startswith("BA:matrix:"):
                continue
            leg = ride("SUBWAY", "BA:Red-S", platform[r["from_area_id"]], platform[r["to_area_id"]],
                       at(8, 0), at(8, 30))
            got = self.engine.price([leg], media=("clipper",))["fares"]["clipper"]
            self.assertEqual(got["legs"][0]["productId"], r["fare_product_id"])
            self.assertEqual(got["cents"], self.feed_cents(r["fare_product_id"], "clipper"))
            checked += 1
        self.assertEqual(checked, 2450)

    # -- Caltrain -----------------------------------------------------------

    def test_caltrain_within_one_zone(self):
        cash, clipper = self.price("Caltrain SF 4th&King -> 22nd St (zone 1)", [
            ride("RAIL", "CT:Local Weekday", CT_SF, CT_22ND, at(9, 0), at(9, 5))])
        pid = "CT:matrix:CT:zone1-CT:zone1"
        self.assertEqual(clipper["legs"][0]["productId"], pid)   # not a day/month pass
        self.assertEqual(clipper["cents"], self.feed_cents(pid, "clipper"))
        self.assertEqual(cash["cents"], self.feed_cents(pid, "cash"))
        self.assertTrue(cash["exactMedium"])

    def test_caltrain_across_zones(self):
        pid = "CT:matrix:CT:zone1-CT:zone4"
        cash, clipper = self.price("Caltrain SF -> San Jose Diridon (zone 1 -> 4)", [
            ride("RAIL", "CT:Express", CT_SF, CT_DIRIDON, at(9, 0), at(10, 0))])
        self.assertEqual(clipper["legs"][0]["productId"], pid)
        self.assertEqual(clipper["cents"], self.feed_cents(pid, "clipper"))
        self.assertEqual(cash["cents"], self.feed_cents(pid, "cash"))
        self.assertGreater(clipper["cents"], self.feed_cents("CT:matrix:CT:zone1-CT:zone1", "clipper"))

    def test_caltrain_train_change_is_one_fare(self):
        pid = "CT:matrix:CT:zone1-CT:zone4"
        cash, clipper = self.price("Caltrain SF -> Palo Alto (change) -> San Jose", [
            ride("RAIL", "CT:Express", CT_SF, CT_PALO_ALTO, at(9, 0), at(9, 40)),
            ride("RAIL", "CT:Local Weekday", CT_PALO_ALTO, CT_DIRIDON, at(9, 50), at(10, 20))])
        self.assertEqual(clipper["cents"], self.feed_cents(pid, "clipper"))
        self.assertEqual(cash["cents"], self.feed_cents(pid, "cash"))
        self.assertEqual(clipper["legs"][1]["reason"], "joined with previous Caltrain leg")

    # -- Muni ---------------------------------------------------------------

    def test_muni_bus_cash_vs_clipper(self):
        # Feed: SF:local:single adult = 3.00 cash, 2.85 clipper.  This matches
        # the well-known published Muni adult fares (USD 3.00 cash / 2.85
        # Clipper & MuniMobile) - but the assertion is against the feed.
        cash, clipper = self.price("Muni 14 single ride", [
            ride("BUS", "SF:14", MUNI14_A, MUNI14_B, at(10, 0), at(10, 30))])
        self.assertEqual(cash["cents"], self.feed_cents("SF:local:single", "cash"))
        self.assertEqual(clipper["cents"], self.feed_cents("SF:local:single", "clipper"))
        self.assertNotEqual(cash["cents"], clipper["cents"])
        self.assertEqual(cash["legs"][0]["medium"], "cash")
        self.assertEqual(clipper["legs"][0]["productId"], "SF:local:single")
        self.assertEqual(clipper["legs"][0]["reason"], "single ride")

    def test_muni_to_muni_inside_transfer_window_is_free(self):
        # fare_transfer_rules: SF,SF,-1,7200,1,0,SF:transfer:local-free (all media incl. cash)
        cash, clipper = self.price("Muni 14 -> Muni 38, 2nd boarding +60 min", [
            ride("BUS", "SF:14", MUNI14_B, MUNI14_A, at(10, 0), at(10, 30)),
            walk(at(10, 30), at(10, 40)),
            ride("BUS", "SF:38", MUNI38_A, MUNI38_B, at(11, 0), at(11, 20))])
        self.assertEqual(cash["cents"], self.feed_cents("SF:local:single", "cash"))
        self.assertEqual(clipper["cents"], self.feed_cents("SF:local:single", "clipper"))
        self.assertEqual(clipper["legs"][2]["cents"], 0)
        self.assertEqual(clipper["legs"][2]["reason"], "free transfer from Muni within 120 min")
        self.assertEqual(clipper["legs"][2]["transferProductId"], "SF:transfer:local-free")

    def test_muni_transfer_window_boundary_and_outside(self):
        single = self.feed_cents("SF:local:single", "clipper")
        first = ride("BUS", "SF:14", MUNI14_B, MUNI14_A, at(10, 0), at(10, 30))
        # duration_limit_type 1: first departure -> second departure, 7200 s
        _c, clipper = self.price("Muni -> Muni, 2nd boarding +120 min exactly", [
            first, ride("BUS", "SF:38", MUNI38_A, MUNI38_B, at(12, 0), at(12, 20))])
        self.assertEqual(clipper["cents"], single)
        cash, clipper = self.price("Muni -> Muni, 2nd boarding +121 min", [
            first, ride("BUS", "SF:38", MUNI38_A, MUNI38_B, at(12, 1), at(12, 20))])
        self.assertEqual(clipper["cents"], 2 * single)
        self.assertEqual(cash["cents"], 2 * self.feed_cents("SF:local:single", "cash"))
        self.assertEqual(clipper["legs"][1]["reason"], "single ride")

    def test_muni_chain_duration_runs_from_first_leg(self):
        single = self.feed_cents("SF:local:single", "clipper")
        _c, clipper = self.price("Muni x3: +60 min free, +130 min pays again", [
            ride("BUS", "SF:14", MUNI14_B, MUNI14_A, at(10, 0), at(10, 30)),
            ride("BUS", "SF:38", MUNI38_A, MUNI38_B, at(11, 0), at(11, 20)),
            ride("BUS", "SF:38", MUNI38_B, MUNI38_A, at(12, 10), at(12, 30))])
        self.assertEqual([x["cents"] for x in clipper["legs"]], [single, 0, single])

    def test_muni_transfer_needs_times(self):
        legs = [ride("BUS", "SF:14", MUNI14_B, MUNI14_A, at(10, 0), at(10, 30)),
                ride("BUS", "SF:38", MUNI38_A, MUNI38_B, at(11, 0), at(11, 20))]
        del legs[1]["startTime"]
        _c, clipper = self.price("Muni -> Muni, start time missing", legs)
        self.assertEqual(clipper["cents"], 2 * self.feed_cents("SF:local:single", "clipper"))
        self.assertTrue(clipper["complete"])

    # -- inter-agency ---------------------------------------------------------

    def test_bart_to_muni_clipper_credit(self):
        # fare_transfer_rules: BA,SF,,7200,1,1,transfer:clipper-interagency
        # fare_products: transfer:clipper-interagency = -2.85, medium clipper only.
        # fare_transfer_type 1 = A + AB + B.
        credit = self.feed_cents("transfer:clipper-interagency", "clipper")
        self.assertEqual(credit, -285)
        bart = self.feed_cents(self.bart_product("903109", "mtc:embarcadero-bart"), "clipper")
        muni_clipper = self.feed_cents("SF:local:single", "clipper")
        muni_cash = self.feed_cents("SF:local:single", "cash")
        cash, clipper = self.price("BART Rockridge -> Embarcadero, then Muni 14", [
            ride("SUBWAY", "BA:Yellow-S", BART_ROCKRIDGE, BART_EMBARCADERO, at(8, 0), at(8, 25)),
            walk(at(8, 25), at(8, 30)),
            ride("BUS", "SF:14", MUNI14_A, MUNI14_B, at(8, 35), at(9, 0))])
        self.assertEqual(clipper["cents"], bart + credit + muni_clipper)
        self.assertEqual(clipper["legs"][2]["cents"], max(0, muni_clipper + credit))
        self.assertEqual(clipper["legs"][2]["transferProductId"], "transfer:clipper-interagency")
        self.assertIn("Interagency Clipper transfer credit (-2.85) after BART within 120 min",
                      clipper["legs"][2]["reason"])
        # the credit product has no cash variant -> cash pays both fares in full
        self.assertEqual(cash["cents"], bart + muni_cash)
        self.assertEqual(cash["legs"][2]["reason"], "single ride")
        self.assertFalse(cash["exactMedium"])              # BART leg priced with the Clipper fare

    def test_bart_to_muni_credit_expires(self):
        bart = self.feed_cents(self.bart_product("903109", "mtc:embarcadero-bart"), "clipper")
        _c, clipper = self.price("BART -> Muni, boarding 121 min after BART departure", [
            ride("SUBWAY", "BA:Yellow-S", BART_ROCKRIDGE, BART_EMBARCADERO, at(8, 0), at(8, 25)),
            ride("BUS", "SF:14", MUNI14_A, MUNI14_B, at(10, 1), at(10, 30))])
        self.assertEqual(clipper["cents"], bart + self.feed_cents("SF:local:single", "clipper"))

    def test_muni_to_bart_has_no_rule_in_feed(self):
        # The feed has BA->SF but no SF->BA transfer rule (rules are directional
        # per spec), so Muni -> BART is two full fares with either medium.
        self.assertFalse([r for r in read_csv(self.SOURCE, "fare_transfer_rules.txt")
                          if r["from_leg_group_id"] == "SF" and r["to_leg_group_id"] == "BA"])
        bart = self.feed_cents(self.bart_product("mtc:embarcadero-bart", "903109"), "clipper")
        cash, clipper = self.price("Muni 14, then BART Embarcadero -> Rockridge", [
            ride("BUS", "SF:14", MUNI14_B, MUNI14_A, at(8, 0), at(8, 25)),
            walk(at(8, 25), at(8, 30)),
            ride("SUBWAY", "BA:Yellow-N", BART_EMBARCADERO, BART_ROCKRIDGE, at(8, 35), at(9, 0))])
        self.assertEqual(clipper["cents"], self.feed_cents("SF:local:single", "clipper") + bart)
        self.assertEqual(cash["cents"], self.feed_cents("SF:local:single", "cash") + bart)

    def test_bart_to_ac_credit_never_goes_negative(self):
        # AC local Clipper fare (2.75) is smaller than the 2.85 credit: the
        # engine charges 0.00 for the bus, not -0.10 (documented deviation
        # from the literal A + AB + B sum).
        ac = self.feed_cents("AC:local:single", "clipper")
        self.assertLess(ac, 285)
        bart = self.feed_cents(self.bart_product("901609", "903109"), "clipper")
        _c, clipper = self.price("BART 24th St -> Rockridge, then AC 51A", [
            ride("SUBWAY", "BA:Yellow-N", BART_24TH, BART_ROCKRIDGE, at(8, 5), at(8, 35)),
            ride("BUS", "AC:51A", AC51_A, AC51_B, at(8, 45), at(9, 10))])
        self.assertEqual(clipper["legs"][1]["cents"], 0)
        self.assertEqual(clipper["cents"], bart)

    # -- AC Transit ---------------------------------------------------------

    def test_ac_transit_local(self):
        cash, clipper = self.price("AC Transit 51A local", [
            ride("BUS", "AC:51A", AC51_A, AC51_B, at(13, 0), at(13, 30))])
        self.assertEqual(clipper["legs"][0]["productId"], "AC:local:single")
        self.assertEqual(clipper["legs"][0]["legGroupId"], "AC")
        self.assertEqual(cash["cents"], self.feed_cents("AC:local:single", "cash"))
        self.assertEqual(clipper["cents"], self.feed_cents("AC:local:single", "clipper"))

    def test_ac_transit_transbay(self):
        cash, clipper = self.price("AC Transit F transbay Berkeley -> Salesforce TC", [
            ride("BUS", "AC:F", ACF_LOCAL, ACF_SF, at(13, 0), at(13, 50))])
        self.assertEqual(clipper["legs"][0]["productId"], "AC:transbay:single")
        self.assertEqual(clipper["legs"][0]["legGroupId"], "AC:transbay")
        self.assertEqual(cash["cents"], self.feed_cents("AC:transbay:single", "cash"))
        self.assertEqual(clipper["cents"], self.feed_cents("AC:transbay:single", "clipper"))

    def test_ac_local_to_local_transfer_is_clipper_only(self):
        # AC,AC,-1,7200,1,0,AC:transfer ; AC:transfer exists for clipper/contactless only.
        cash, clipper = self.price("AC 51A -> AC 51A within 120 min", [
            ride("BUS", "AC:51A", AC51_A, AC51_B, at(13, 0), at(13, 30)),
            ride("BUS", "AC:51A", AC51_B, AC51_C, at(13, 40), at(14, 0))])
        self.assertEqual(clipper["cents"], self.feed_cents("AC:local:single", "clipper"))
        self.assertEqual(cash["cents"], 2 * self.feed_cents("AC:local:single", "cash"))

    def test_ac_local_to_transbay_upgrade(self):
        # AC,AC:transbay,,7200,1,0,AC:transfer:transbay-upgrade  (type 0: A + AB)
        cash, clipper = self.price("AC 51A -> AC F transbay (upgrade)", [
            ride("BUS", "AC:51A", AC51_A, AC51_B, at(13, 0), at(13, 30)),
            ride("BUS", "AC:F", ACF_LOCAL, ACF_SF, at(13, 40), at(14, 30))])
        self.assertEqual(clipper["cents"], self.feed_cents("AC:local:single", "clipper")
                         + self.feed_cents("AC:transfer:transbay-upgrade", "clipper"))
        self.assertEqual(cash["cents"], self.feed_cents("AC:local:single", "cash")
                         + self.feed_cents("AC:transfer:transbay-upgrade", "cash"))

    # -- ferries ------------------------------------------------------------

    def test_sf_bay_ferry(self):
        # SB:OA:single is sold as ticket / clipper / contactless; there is no
        # "cash" row, so the paper ticket is the cash equivalent.
        cash, clipper = self.price("SF Bay Ferry SF -> Alameda Main St", [
            ride("FERRY", "SB:OA", FERRY_SF_G, FERRY_ALAMEDA, at(17, 0), at(17, 25))])
        self.assertEqual(clipper["cents"], self.feed_cents("SB:OA:single", "clipper"))
        self.assertEqual(cash["cents"], self.feed_cents("SB:OA:single", "ticket"))
        self.assertEqual(cash["legs"][0]["medium"], "ticket")
        self.assertTrue(cash["exactMedium"])

    def test_golden_gate_ferry(self):
        cash, clipper = self.price("Golden Gate Ferry SF -> Larkspur", [
            ride("FERRY", "GF:LSSF", GGF_SF, GGF_LARKSPUR, at(17, 0), at(17, 35))])
        self.assertEqual(cash["cents"], self.feed_cents("GF:LSSF:single", "cash"))
        self.assertEqual(clipper["cents"], self.feed_cents("GF:LSSF:single", "clipper"))
        self.assertGreater(cash["cents"], clipper["cents"])

    def test_muni_to_sf_bay_ferry_credit(self):
        # SF,SB,,10800,1,1,SB:transfer:sf-credit (-0.50, clipper/contactless)
        cash, clipper = self.price("Muni 14 -> SF Bay Ferry (Clipper credit)", [
            ride("BUS", "SF:14", MUNI14_B, MUNI14_A, at(16, 0), at(16, 30)),
            ride("FERRY", "SB:OA", FERRY_SF_G, FERRY_ALAMEDA, at(17, 0), at(17, 25))])
        self.assertEqual(clipper["cents"], self.feed_cents("SF:local:single", "clipper")
                         + self.feed_cents("SB:OA:single", "clipper")
                         + self.feed_cents("SB:transfer:sf-credit", "clipper"))
        self.assertEqual(cash["cents"], self.feed_cents("SF:local:single", "cash")
                         + self.feed_cents("SB:OA:single", "ticket"))

    # -- cable car ------------------------------------------------------------

    def test_cable_car_inside_and_outside_discount_hours(self):
        # The feed's SF:cablecar-discount-hours timeframe (00:00-07:00 and
        # 21:00-24:00) only selects SF:cablecars:discount, and that product is
        # sold to rider category `smd` (seniors/disabled) only.  An adult pays
        # SF:cablecars:single (9.00 in the feed, also the published fare) at any hour.
        self.assertEqual({p["rider_category_id"] for p in self.products["SF:cablecars:discount"]}, {"smd"})
        expected = self.feed_cents("SF:cablecars:single", "clipper")
        for label, hour in (("06:00 (discount hours)", 6), ("12:00", 12), ("22:00 (discount hours)", 22)):
            cash, clipper = self.price("Cable car California St at " + label, [
                ride("CABLE_CAR", "SF:CA", CABLE_A, CABLE_B, at(hour, 0), at(hour, 15))])
            self.assertEqual(clipper["cents"], expected)
            self.assertEqual(cash["cents"], self.feed_cents("SF:cablecars:single", "cash"))
            self.assertEqual(clipper["legs"][0]["productId"], "SF:cablecars:single")

    def test_muni_bus_to_cable_car_no_free_transfer(self):
        # no transfer rule SF -> SF:cablecars in the feed
        _c, clipper = self.price("Muni 14 -> cable car", [
            ride("BUS", "SF:14", MUNI14_B, MUNI14_A, at(10, 0), at(10, 30)),
            ride("CABLE_CAR", "SF:CA", CABLE_A, CABLE_B, at(10, 40), at(10, 55))])
        self.assertEqual(clipper["cents"], self.feed_cents("SF:local:single", "clipper")
                         + self.feed_cents("SF:cablecars:single", "clipper"))

    # -- other operators ------------------------------------------------------

    def test_samtrans_and_vta(self):
        cash, clipper = self.price("SamTrans ECR Palo Alto -> Daly City", [
            ride("BUS", "SM:ECR", "347609", "332019", at(9, 0), at(11, 0))])
        self.assertEqual(cash["cents"], self.feed_cents("SM:local:single", "cash"))
        self.assertEqual(clipper["cents"], self.feed_cents("SM:local:single", "clipper"))
        cash, clipper = self.price("VTA 22 Palo Alto -> Eastridge", [
            ride("BUS", "SC:22", "60519", "65812", at(9, 0), at(11, 0))])
        self.assertEqual(cash["cents"], self.feed_cents("SC:local:single", "cash"))
        self.assertEqual(clipper["cents"], self.feed_cents("SC:local:single", "clipper"))

    def test_vta_airport_route_area_rules(self):
        # network SC:airport: SC:not-SJC -> any = SC:local:single, SC:SJC -> any = free
        _c, clipper = self.price("VTA 60 Winchester -> Milpitas BART", [
            ride("BUS", "SC:60", "65397", "65882", at(9, 0), at(10, 0))])
        self.assertEqual(clipper["cents"], self.feed_cents("SC:local:single", "clipper"))
        cash, clipper = self.price("VTA 60 from SJC Airport Terminal A (free)", [
            ride("BUS", "SC:60", "60008", "65882", at(9, 0), at(9, 30))])
        self.assertEqual((cash["cents"], clipper["cents"]), (0, 0))
        self.assertEqual(clipper["legs"][0]["productId"], "free")
        self.assertTrue(cash["complete"] and cash["exactMedium"])

    def test_cash_only_operator_substitutes_for_clipper(self):
        # Treasure Island Ferry: TF:local:single exists for cash only.
        cash, clipper = self.price("Treasure Island Ferry", [
            ride("FERRY", "TF:TISF", "TF:1", "TF:2", at(9, 0), at(9, 10))])
        self.assertEqual(cash["cents"], self.feed_cents("TF:local:single", "cash"))
        self.assertTrue(cash["exactMedium"])
        self.assertEqual(clipper["cents"], cash["cents"])
        self.assertFalse(clipper["exactMedium"])

    # -- unknown / degenerate input -------------------------------------------

    def test_unpriceable_transit_leg(self):
        muni = self.feed_cents("SF:local:single", "clipper")
        cash, clipper = self.price("Muni 14 + transit leg on unknown route", [
            ride("BUS", "SF:14", MUNI14_A, MUNI14_B, at(10, 0), at(10, 30)),
            walk(at(10, 30), at(10, 35)),
            ride("BUS", "ZZ:does-not-exist", MUNI14_B, MUNI14_A, at(10, 40), at(11, 0))])
        self.assertFalse(clipper["complete"])
        self.assertFalse(cash["complete"])
        self.assertEqual(clipper["cents"], muni)            # covers the priced leg only
        self.assertEqual(clipper["legs"][2]["priced"], False)
        self.assertIn("ZZ:does-not-exist", clipper["legs"][2]["reason"])
        self.assertIsNone(clipper["legs"][1])

    def test_missing_fields_make_the_leg_unknown(self):
        good = ride("BUS", "SF:14", MUNI14_A, MUNI14_B, at(10, 0), at(10, 30))
        variants = {
            "no route": {k: v for k, v in good.items() if k != "route"},
            "no from": {k: v for k, v in good.items() if k != "from"},
            "no to stop": dict(good, to={"name": "street corner"}),
            "unknown stop": dict(good, to={"stop": {"gtfsId": "1:no-such-stop"}}),
            "mode only": {"mode": "BUS"},
            "empty dict": {},
            "route None": dict(good, route=None, transitLeg=True),
        }
        for name, leg in variants.items():
            with self.subTest(name):
                r = self.engine.price([leg])
                for f in r["fares"].values():
                    self.assertFalse(f["complete"], name)
                    self.assertEqual(f["cents"], 0)
                    self.assertEqual(f["legs"][0]["priced"], False)
        # transitLeg absent but route present -> transit, priced normally
        leg = {k: v for k, v in good.items() if k != "transitLeg"}
        self.assertEqual(self.engine.price([leg])["fares"]["cash"]["cents"],
                         self.feed_cents("SF:local:single", "cash"))
        # times absent on a single ride: still priced
        leg = {k: v for k, v in good.items() if k not in ("startTime", "endTime", "mode")}
        self.assertTrue(self.engine.price([leg])["fares"]["cash"]["complete"])

    def test_walk_and_bike_only(self):
        cash, clipper = self.price("Walk + bike only", [
            walk(at(8, 0), at(8, 10)),
            walk(at(8, 10), at(8, 40), mode="BICYCLE"),
            {"mode": "WALK"},
            {"mode": "CAR", "startTime": at(9, 0)}])
        for f in (cash, clipper):
            self.assertEqual(f["cents"], 0)
            self.assertEqual(f["amount"], "0.00")
            self.assertTrue(f["complete"])
            self.assertEqual(f["legs"], [None, None, None, None])
        empty = self.engine.price([])
        self.assertEqual(empty["fares"]["clipper"]["amount"], "0.00")
        self.assertTrue(empty["fares"]["clipper"]["complete"])

    def test_other_media_can_be_requested(self):
        r = self.engine.price([ride("BUS", "SF:14", MUNI14_A, MUNI14_B, at(10, 0), at(10, 30))],
                              media=("munimobile", "contactless"))
        self.assertEqual(r["fares"]["munimobile"]["cents"], self.feed_cents("SF:local:single", "munimobile"))
        self.assertEqual(r["fares"]["contactless"]["cents"], self.feed_cents("SF:local:single", "contactless"))


@unittest.skipUnless(os.path.exists(GTFS_ZIP), "full GTFS zip not available")
class ZipDataTests(RealDataTests):
    """Same scenarios with data built straight from the GTFS zip.  The zip has
    stops.txt and calendar.txt, so the spec's same-station condition for joins
    and the service calendar of timeframes are enforced."""

    SOURCE = GTFS_ZIP

    def test_stations_and_calendar_loaded(self):
        self.assertTrue(self.engine.stations_known)
        self.assertTrue(self.engine.calendar_known)
        self.assertEqual(self.build_log.getvalue(), "")

    def test_bart_exit_and_reenter_at_another_station_is_two_fares(self):
        # Spec (fare_leg_join_rules): without from/to_stop_id the last station of
        # the first leg and the first station of the second must be the same.
        a = self.feed_cents(self.bart_product("901609", "mtc:embarcadero-bart"), "clipper")
        b = self.feed_cents(self.bart_product("mtc:macarthur-bart", "904209"), "clipper")
        _c, clipper = self.price("BART 24th -> Embarcadero, re-enter MacArthur -> Berkeley", [
            ride("SUBWAY", "BA:Yellow-N", BART_24TH, BART_EMBARCADERO, at(8, 5), at(8, 15)),
            walk(at(8, 15), at(9, 0)),
            ride("SUBWAY", "BA:Orange-N", BART_MACARTHUR_B, BART_BERKELEY, at(9, 5), at(9, 12))])
        self.assertEqual(clipper["cents"], a + b)

    def test_solano_express_free_only_while_timeframe_service_runs(self):
        # fare_leg_rules: SE,any,any,SE,free,tf:20260101-20261231 ; calendar.txt
        # runs that service from 2026-01-01 to 2026-12-31.
        leg26 = ride("BUS", "SE:30S", "SE:92001", "SE:92006", at(9, 0), at(10, 0))
        cash, _k = self.price("Solano Express 30S in 2026 (free by timeframe)", [leg26])
        self.assertEqual(cash["cents"], 0)
        self.assertTrue(cash["complete"])
        leg27 = ride("BUS", "SE:30S", "SE:92001", "SE:92006",
                     at(9, 0, day=4, month=1, year=2027), at(10, 0, day=4, month=1, year=2027))
        cash, _k = self.price("Solano Express 30S in 2027 (no rule matches)", [leg27])
        self.assertFalse(cash["complete"])


class SyntheticSpecTests(unittest.TestCase):
    """Spec mechanics the real adult data does not exercise (timeframe-selected
    products, fare_transfer_type 2, transfer_count)."""

    def engine(self, **over):
        data = {
            "formatVersion": 1, "currency": "USD", "timezone": "America/Los_Angeles",
            "products": [["std", "Standard", {"cash": 900, "clipper": 900}],
                         ["early", "Early/late", {"cash": 400, "clipper": 400}],
                         ["combo", "Combo ticket", {"clipper": 1000}],
                         ["xfer", "Free transfer", {"": 0}]],
            "areas": ["any"], "universalAreas": [0], "areaSets": [[0]],
            "stops": {"s1": 0, "s2": 0, "s3": 0}, "stations": {}, "stationsKnown": True,
            "routes": {"r1": "N1", "r2": "N2"}, "networkNames": {"N1": "One", "N2": "Two"},
            "legGroups": ["G1", "G2"], "hasRulePriority": True, "listedNetworks": ["N1", "N2"],
            "legRules": {"N1": [[0, 0, 0, 0, "", "", 0], [0, 0, 0, 1, "offpeak", "", 0]],
                         "N2": [[0, 0, 1, 0, "", "", 0]]},
            "joinRules": [], "transferRules": [],
            "timeframes": {"offpeak": [[0, 25200, "daily"], [75600, 86400, "daily"]]},
            "calendarKnown": True,
            "services": {"daily": {"days": [1, 1, 1, 1, 1, 0, 0], "start": "20260101",
                                   "end": "20261231", "add": ["20261212"], "remove": ["20261208"]}},
        }
        data.update(over)
        return FareEngine(data)

    def cents(self, engine, legs, medium="clipper"):
        return engine.price(legs)["fares"][medium]["cents"]

    def test_timeframe_selects_product(self):
        e = self.engine()
        leg = lambda *a, **k: [ride("BUS", "r1", "s1", "s2", at(*a, **k), at(*a, **k) + 600000)]
        self.assertEqual(self.cents(e, leg(6, 59)), 400)       # Mon 06:59 inside [00:00, 07:00)
        self.assertEqual(self.cents(e, leg(7, 0)), 900)        # end is exclusive
        self.assertEqual(self.cents(e, leg(21, 0)), 400)       # start is inclusive
        self.assertEqual(self.cents(e, leg(6, 0, day=8)), 900)   # removed by calendar_dates
        self.assertEqual(self.cents(e, leg(6, 0, day=12)), 400)  # Saturday added by calendar_dates
        self.assertEqual(self.cents(e, leg(6, 0, day=13)), 900)  # Sunday: service does not run
        self.assertEqual(self.cents(e, leg(6, 0, day=4, month=1, year=2027)), 900)  # after end_date

    def test_rule_priority_wins(self):
        e = self.engine(legRules={"N1": [[0, 0, 0, 1, "", "", 0], [0, 0, 0, 0, "", "", 5]]})
        self.assertEqual(self.cents(e, [ride("BUS", "r1", "s1", "s2", at(12), at(13))]), 900)

    def test_transfer_types(self):
        legs = [ride("BUS", "r1", "s1", "s2", at(12, 0), at(12, 30)),
                ride("BUS", "r2", "s2", "s3", at(12, 40), at(13, 0))]
        rule = {"from": "G1", "to": "G2", "count": None, "limit": 3600, "limitType": 1}
        e0 = self.engine(transferRules=[dict(rule, type=0, product=3)])
        self.assertEqual(self.cents(e0, legs), 900)                  # A + AB
        e1 = self.engine(transferRules=[dict(rule, type=1, product=3)])
        self.assertEqual(self.cents(e1, legs), 1800)                 # A + AB + B
        e2 = self.engine(transferRules=[dict(rule, type=2, product=2)])
        self.assertEqual(self.cents(e2, legs), 1000)                 # AB
        self.assertEqual(self.cents(e2, legs, "cash"), 1800)         # combo is clipper-only
        e_none = self.engine(transferRules=[dict(rule, type=0, product=None)])
        self.assertEqual(self.cents(e_none, legs), 900)              # empty product = cost 0

    def test_transfer_count_and_limit_types(self):
        legs = [ride("BUS", "r2", "s1", "s2", at(12, 0), at(12, 30)),
                ride("BUS", "r2", "s2", "s3", at(12, 40), at(13, 0)),
                ride("BUS", "r2", "s3", "s1", at(13, 5), at(13, 20))]
        rule = {"from": "G2", "to": "G2", "limit": None, "limitType": None, "type": 0, "product": 3}
        self.assertEqual(self.cents(self.engine(transferRules=[dict(rule, count=1)]), legs), 1800)
        self.assertEqual(self.cents(self.engine(transferRules=[dict(rule, count=2)]), legs), 900)
        self.assertEqual(self.cents(self.engine(transferRules=[dict(rule, count=-1)]), legs), 900)
        two = legs[:2]      # first: 12:00-12:30, second: 12:40-13:00
        for limit_type, seconds, expected in ((0, 3600, 900), (0, 3599, 1800),   # dep -> arr
                                              (1, 2400, 900), (1, 2399, 1800),   # dep -> dep
                                              (2, 600, 900), (2, 599, 1800),     # arr -> dep
                                              (3, 1800, 900), (3, 1799, 1800)):  # arr -> arr
            e = self.engine(transferRules=[dict(rule, count=-1, limit=seconds, limitType=limit_type)])
            self.assertEqual(self.cents(e, two), expected, (limit_type, seconds))

    def test_join_rule_with_explicit_stops(self):
        e = self.engine(joinRules=[["N2", "N2", "s2", "s3"]])
        legs = [ride("BUS", "r2", "s1", "s2", at(12, 0), at(12, 30)),
                ride("BUS", "r2", "s3", "s1", at(12, 40), at(13, 0))]
        self.assertEqual(self.cents(e, legs), 900)
        self.assertEqual(self.cents(self.engine(joinRules=[["N2", "N2", "", ""]]), legs), 1800)


if __name__ == "__main__":
    unittest.main()
