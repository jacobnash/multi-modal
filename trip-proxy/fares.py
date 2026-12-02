"""GTFS Fares V2 fare engine for regular adult single-ride travel.

    engine = FareEngine.load("fares.json")      # file written by build_fare_data.py
    result = engine.price(legs)                 # legs: router itinerary legs (dicts)

`legs` are the itinerary's legs in travel order.  Only these fields are read,
and every one of them may be missing:

    mode                      "WALK", "BICYCLE", "BUS", "SUBWAY", "RAIL", ...
    transitLeg                bool
    startTime / endTime       epoch milliseconds
    route.gtfsId              "1:BA:Red-S"   (feed prefix up to the first ":" is dropped)
    from.stop.gtfsId          "1:901901"
    to.stop.gtfsId

Result (all money as integer cents plus a decimal string, never floats):

    {
      "currency": "USD",
      "fares": {
        "cash":    {"amount": "5.85", "cents": 585, "currency": "USD",
                    "complete": True, "exactMedium": True, "legs": [...]},
        "clipper": {...}
      }
    }

`fares[m]["legs"]` has one entry per input leg, in the same order:

    None                                   non-transit leg (costs nothing)
    {"priced": False, "reason": "..."}     transit leg whose fare is unknown
    {"priced": True, "cents": 285, "amount": "2.85",
     "productId": ..., "productName": ...,  the leg product of the fare leg
     "medium": "clipper",                   medium whose price was used
     "mediumSubstituted": False,            True: no price for the requested medium
     "networkId": "SF", "legGroupId": "SF",
     "fareLeg": 0,                          index of the effective fare leg
     "transferProductId"/"transferProductName": ... (only when a transfer rule applied)
     "reason": "single ride"}

`complete` is False when at least one transit leg could not be priced; the
total then covers the priced legs only.  `exactMedium` is False when at least
one leg had no product for the requested medium and the price of another
medium was used instead (e.g. "cash" on BART, which only sells Clipper and
contactless fares in the feed).

No I/O except FareEngine.load().  Standard library only.  See NOTES.md for the
modelling decisions and the list of unsupported cases.
"""
import json
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

__all__ = ["FareEngine", "format_cents"]

NON_TRANSIT_MODES = frozenset({
    "WALK", "BICYCLE", "BIKE", "CAR", "SCOOTER", "BICYCLE_RENT", "BIKE_RENTAL",
    "CAR_PARK", "BIKE_PARK", "BICYCLE_PARK", "SCOOTER_RENT", "CAR_RENT",
    "CAR_PICKUP", "CAR_HAIL", "FLEX", "FLEXIBLE",
})

# For a requested medium: the media whose price counts as that medium, in
# order of preference.  "" is a product without fare medium (valid for all).
# "cash" also accepts the paper "ticket" (SF Bay Ferry sells no "cash" product).
MEDIA_EQUIVALENTS = {"cash": ("cash", "ticket", "")}
# If none of the above exists for a leg product, the price of one of these is
# substituted and flagged (mediumSubstituted / exactMedium).
SUBSTITUTE_ORDER = ("clipper", "contactless", "cash", "ticket", "munimobile")


def format_cents(cents):
    sign = "-" if cents < 0 else ""
    cents = abs(int(cents))
    return "%s%d.%02d" % (sign, cents // 100, cents % 100)


def _strip_feed(gtfs_id):
    """'1:BA:Red-S' -> 'BA:Red-S'.  The router always prefixes '<feedId>:'."""
    if not isinstance(gtfs_id, str) or ":" not in gtfs_id:
        return gtfs_id if isinstance(gtfs_id, str) and gtfs_id else None
    return gtfs_id.split(":", 1)[1] or None


def _gtfs_id(obj):
    if isinstance(obj, str):
        return _strip_feed(obj)
    if isinstance(obj, dict):
        return _strip_feed(obj.get("gtfsId"))
    return None


def _stop_id(place):
    if not isinstance(place, dict):
        return None
    return _gtfs_id(place.get("stop"))


def _ms(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    return int(value)


class _FareLeg:
    """An effective fare leg: one transit leg or several joined ones."""

    __slots__ = ("indexes", "network", "from_stop", "to_stop", "start", "end", "problem")

    def __init__(self, index, network, from_stop, to_stop, start, end, problem):
        self.indexes = [index]
        self.network = network
        self.from_stop = from_stop
        self.to_stop = to_stop
        self.start = start
        self.end = end
        self.problem = problem


class FareEngine:
    def __init__(self, data):
        if data.get("formatVersion") != 1:
            raise ValueError("unsupported fare data formatVersion %r" % data.get("formatVersion"))
        self.currency = data.get("currency", "")
        self.tz = ZoneInfo(data.get("timezone") or "America/Los_Angeles")
        self.products = data["products"]                  # [id, name, {medium: cents}]
        self.areas = data["areas"]
        self.universal = frozenset(data.get("universalAreas", ()))
        self.area_sets = [frozenset(s) for s in data["areaSets"]]
        self.stops = data["stops"]
        self.stations = data.get("stations", {})
        self.stations_known = bool(data.get("stationsKnown"))
        self.routes = data["routes"]
        self.network_names = data.get("networkNames", {})
        self.leg_groups = data["legGroups"]
        self.has_priority = bool(data.get("hasRulePriority"))
        self.listed_networks = frozenset(data.get("listedNetworks", ()))
        area_idx = {a: i for i, a in enumerate(self.areas)}
        self.listed_from = frozenset(area_idx[a] for a in data.get("listedFromAreas", ()) if a in area_idx)
        self.listed_to = frozenset(area_idx[a] for a in data.get("listedToAreas", ()) if a in area_idx)
        self.leg_rules = data["legRules"]                 # network -> [[fa, ta, grp, prod, ftf, ttf, prio]]
        self.join_rules = [tuple(r) for r in data.get("joinRules", ())]
        self.transfer_rules = data.get("transferRules", [])
        self.tr_listed_from = frozenset(data.get("transferListedFrom", ()))
        self.tr_listed_to = frozenset(data.get("transferListedTo", ()))
        self.timeframes = data.get("timeframes", {})
        self.calendar_known = bool(data.get("calendarKnown"))
        self.services = data.get("services", {})

    @classmethod
    def load(cls, path):
        with open(path, encoding="utf-8") as fh:
            return cls(json.load(fh))

    # ------------------------------------------------------------------ API

    def price(self, legs, media=("cash", "clipper")):
        legs = list(legs or ())
        fare_legs, kinds = self._fare_legs(legs)
        fares = {}
        for medium in media:
            fares[medium] = self._price_medium(legs, fare_legs, kinds, medium)
        return {"currency": self.currency, "fares": fares}

    # -------------------------------------------------------- leg analysis

    @staticmethod
    def _is_transit(leg):
        if not isinstance(leg, dict):
            return True                       # garbage: an unknown leg, not a free one
        flag = leg.get("transitLeg")
        if flag is True:
            return True
        if flag is False:
            return False
        if leg.get("route"):
            return True
        mode = leg.get("mode")
        if isinstance(mode, str) and mode.upper() in NON_TRANSIT_MODES:
            return False
        return True                           # transit mode without route, or nothing known

    def _name(self, network):
        return self.network_names.get(network) or network or "unknown operator"

    def _station(self, stop):
        return self.stations.get(stop, stop)

    def _joins(self, prev, network, from_stop):
        """fare_leg_join_rules.txt: is the transfer prev -> (network, from_stop) joined?"""
        if prev.problem or not network:
            return False
        for f_net, t_net, f_stop, t_stop in self.join_rules:
            if f_net and f_net != prev.network:
                continue
            if t_net and t_net != network:
                continue
            if f_stop or t_stop:
                if f_stop and f_stop not in (prev.to_stop, self._station(prev.to_stop)):
                    continue
                if t_stop and t_stop not in (from_stop, self._station(from_stop)):
                    continue
                return True
            # Spec: unless stops are given, the last station of the pre-transfer
            # leg and the first station of the post-transfer leg must be the same.
            if not self.stations_known:
                return True                   # cannot check without stops.txt
            if prev.to_stop and from_stop and self._station(prev.to_stop) == self._station(from_stop):
                return True
        return False

    def _fare_legs(self, legs):
        """Group transit legs into effective fare legs.  kinds[i] is None for a
        non-transit leg, else the index of its fare leg."""
        fare_legs, kinds = [], []
        for i, leg in enumerate(legs):
            if not self._is_transit(leg):
                kinds.append(None)
                continue
            route = _gtfs_id(leg.get("route")) if isinstance(leg, dict) else None
            network = self.routes.get(route) if route else None
            problem = None
            if not route:
                problem = "no route id on transit leg"
            elif not network:
                problem = "route %s has no fare network in the feed" % route
            from_stop = _stop_id(leg.get("from")) if isinstance(leg, dict) else None
            to_stop = _stop_id(leg.get("to")) if isinstance(leg, dict) else None
            start = _ms(leg.get("startTime")) if isinstance(leg, dict) else None
            end = _ms(leg.get("endTime")) if isinstance(leg, dict) else None
            prev = fare_legs[-1] if fare_legs else None
            if prev is not None and not problem and self._joins(prev, network, from_stop):
                prev.indexes.append(i)
                prev.to_stop = to_stop
                prev.end = end
            else:
                fare_legs.append(_FareLeg(i, network, from_stop, to_stop, start, end, problem))
            kinds.append(len(fare_legs) - 1)
        return fare_legs, kinds

    # --------------------------------------------------------- timeframes

    def _service_active(self, service_id, ymd, weekday):
        if not self.calendar_known:
            return True                       # no calendar in the source: assume in effect
        s = self.services.get(service_id)
        if not s:
            return False
        if ymd in s.get("remove", ()):
            return False
        if ymd in s.get("add", ()):
            return True
        return bool(s.get("start")) and s["start"] <= ymd <= s["end"] and bool(s["days"][weekday])

    def _in_timeframe(self, group, epoch_ms):
        if epoch_ms is None:
            return False
        local = datetime.fromtimestamp(epoch_ms / 1000, timezone.utc).astimezone(self.tz)
        ymd = local.strftime("%Y%m%d")
        tod = local.hour * 3600 + local.minute * 60 + local.second
        for start, end, service_id in self.timeframes.get(group, ()):
            if start <= tod < end and self._service_active(service_id, ymd, local.weekday()):
                return True
        return False

    # ----------------------------------------------------------- leg rules

    def _price_for(self, product, medium):
        """(cents, medium used, substituted?) or None."""
        prices = self.products[product][2]
        for m in MEDIA_EQUIVALENTS.get(medium, (medium, "")):
            if m in prices:
                return prices[m], m, False
        for m in SUBSTITUTE_ORDER:
            if m in prices:
                return prices[m], m, True
        for m in sorted(prices):
            return prices[m], m, True
        return None

    def _areas_of(self, stop):
        idx = self.stops.get(stop) if stop else None
        if idx is None and stop in self.stations:
            idx = self.stops.get(self.stations[stop])
        return self.area_sets[idx] if idx is not None else frozenset()

    def _match_leg(self, fl, medium):
        """Select the leg rule for an effective fare leg.

        Returns (rule, cents, medium_used, substituted) or a reason string.
        """
        if fl.problem:
            return fl.problem
        if self.has_priority:
            # empty network_id = the network does not affect matching
            rules = list(self.leg_rules.get(fl.network, ())) + list(self.leg_rules.get("", ()))
        elif fl.network in self.listed_networks:
            rules = self.leg_rules.get(fl.network, ())
        else:
            # empty network_id = all networks not listed in fare_leg_rules
            rules = self.leg_rules.get("", ())
        if not rules:
            return "no adult single-ride fare rule for network %s" % fl.network
        if not fl.from_stop or not fl.to_stop:
            return "boarding or alighting stop missing"
        fa, ta = self._areas_of(fl.from_stop), self._areas_of(fl.to_stop)
        if not fa or not ta:
            missing = fl.from_stop if not fa else fl.to_stop
            return "stop %s is not in any fare area" % missing

        def area_ok(rule_area, stop_areas, listed):
            if rule_area >= 0:
                return rule_area in stop_areas
            if self.has_priority:
                return True                   # empty = does not affect matching
            return not (stop_areas & listed)  # empty = areas not listed in that column

        cands = []
        for rule in rules:
            r_fa, r_ta, _grp, prod, ftf, ttf, prio = rule
            if not area_ok(r_fa, fa, self.listed_from) or not area_ok(r_ta, ta, self.listed_to):
                continue
            if ftf and not self._in_timeframe(ftf, fl.start):
                continue
            if ttf and not self._in_timeframe(ttf, fl.end):
                continue
            price = self._price_for(prod, medium)
            if price is None:
                continue
            specificity = (sum(1 for a in (r_fa, r_ta) if a >= 0 and a not in self.universal)
                           + sum(1 for t in (ftf, ttf) if t))
            # Order: rule_priority (spec), then the more specific rule, then a
            # product sold for the requested medium, then the cheapest.
            cands.append(((-prio, -specificity, price[2], price[0], self.products[prod][0]), rule, price))
        if not cands:
            return "no fare rule of network %s matches stops %s -> %s" % (
                fl.network, fl.from_stop, fl.to_stop)
        cands.sort(key=lambda c: c[0])
        _key, rule, price = cands[0]
        return rule, price[0], price[1], price[2]

    # ------------------------------------------------------ transfer rules

    def _transfer_candidates(self, from_group, to_group):
        exact = [r for r in self.transfer_rules if r["from"] == from_group and r["to"] == to_group]
        if exact:
            return exact
        # Spec: an empty leg group stands for all leg groups not listed in that column.
        out = []
        for r in self.transfer_rules:
            f_ok = r["from"] == from_group or (not r["from"] and from_group not in self.tr_listed_from)
            t_ok = r["to"] == to_group or (not r["to"] and to_group not in self.tr_listed_to)
            if f_ok and t_ok:
                out.append(r)
        return out

    def _transfer_price(self, rule, medium):
        """Cents of the transfer product for the medium, or None if the rider
        cannot use it with this medium.  No substitution here: a Clipper-only
        transfer credit is not given to a cash rider."""
        if rule["product"] is None:
            return 0
        prices = self.products[rule["product"]][2]
        for m in MEDIA_EQUIVALENTS.get(medium, (medium, "")):
            if m in prices:
                return prices[m]
        return None

    @staticmethod
    def _duration_ok(rule, first, last):
        limit = rule["limit"]
        if limit is None:
            return True
        t0 = first.start if rule["limitType"] in (0, 1) else first.end
        t1 = last.end if rule["limitType"] in (0, 3) else last.start
        if t0 is None or t1 is None:
            return False                      # cannot prove the transfer is in time
        return (t1 - t0) <= limit * 1000

    # ------------------------------------------------------------ pricing

    def _price_medium(self, legs, fare_legs, kinds, medium):
        out = [None] * len(legs)
        total = 0
        complete = True
        exact = True
        prev = None           # state of the previous effective fare leg
        for n, fl in enumerate(fare_legs):
            match = self._match_leg(fl, medium)
            if isinstance(match, str):
                complete = False
                for i in fl.indexes:
                    out[i] = {"priced": False, "reason": match, "fareLeg": n}
                prev = None   # a transfer across an unknown leg is not evaluated
                continue
            rule, base, used_medium, substituted = match
            group = self.leg_groups[rule[2]]
            product = self.products[rule[3]]
            charge = base
            if len(fl.indexes) > 1:
                reason = "single ride, %d %s legs joined (%s to %s)" % (
                    len(fl.indexes), self._name(fl.network), fl.from_stop, fl.to_stop)
            else:
                reason = "single ride"
            if substituted:
                exact = False
                reason += "; no %s fare in the feed, %s fare used" % (medium, used_medium)
            state = {"fl": fl, "group": group, "chain_rule": None, "chain_first": None,
                     "chain_count": 0, "entry": None}
            transfer = None
            if prev is not None:
                transfer = self._apply_transfer(prev, state, medium)
            extra = {}
            if transfer is not None:
                t_rule, t_cents, first, count = transfer
                state.update(chain_rule=t_rule, chain_first=first, chain_count=count)
                from_name = self._name(prev["fl"].network)
                within = " within %d min" % (t_rule["limit"] // 60) if t_rule["limit"] else ""
                t_prod = self.products[t_rule["product"]] if t_rule["product"] is not None else None
                t_name = t_prod[1] if t_prod else "transfer"
                if t_prod:
                    extra = {"transferProductId": t_prod[0], "transferProductName": t_prod[1]}
                ttype = t_rule["type"]
                if ttype == 2:
                    # AB replaces both fares: the from-leg charge is taken back.
                    back = prev["entry"]["cents"]
                    prev["entry"]["cents"] = 0
                    prev["entry"]["amount"] = format_cents(0)
                    prev["entry"]["reason"] += "; replaced by the transfer fare of the next leg"
                    total -= back
                    charge = t_cents
                    reason = "%s from %s%s (covers both legs)" % (t_name, from_name, within)
                elif ttype == 0 and t_cents >= 0:
                    # A + AB: the to-leg costs only the transfer product.
                    charge = t_cents
                    if t_cents == 0:
                        reason = "free transfer from %s%s" % (from_name, within)
                    else:
                        reason = "%s from %s%s" % (t_name, from_name, within)
                else:
                    # A + AB + B.  (A negative AB with type 0 is treated the same
                    # way, as a credit against B - see NOTES.md.)
                    charge = base + t_cents
                    if charge < 0:
                        charge = 0            # a credit never exceeds the fare it discounts
                    if t_cents < 0:
                        reason = "%s (-%s) after %s%s" % (
                            t_name, format_cents(-t_cents), from_name, within)
                    elif t_cents == 0:
                        reason = "single ride; %s from %s%s" % (t_name, from_name, within)
                    else:
                        reason = "single ride plus %s (+%s) from %s%s" % (
                            t_name, format_cents(t_cents), from_name, within)
                if substituted:
                    reason += "; no %s fare in the feed, %s fare used" % (medium, used_medium)
            entry = {
                "priced": True, "cents": charge, "amount": format_cents(charge),
                "productId": product[0], "productName": product[1],
                "medium": used_medium, "mediumSubstituted": substituted,
                "networkId": fl.network, "legGroupId": group, "fareLeg": n,
                "reason": reason,
            }
            entry.update(extra)
            out[fl.indexes[0]] = entry
            for i in fl.indexes[1:]:
                out[i] = {
                    "priced": True, "cents": 0, "amount": format_cents(0),
                    "productId": product[0], "productName": product[1],
                    "medium": used_medium, "mediumSubstituted": substituted,
                    "networkId": fl.network, "legGroupId": group, "fareLeg": n,
                    "reason": "joined with previous %s leg" % self._name(fl.network),
                }
            total += charge
            state["entry"] = entry
            prev = state
        return {"amount": format_cents(total), "cents": total, "currency": self.currency,
                "complete": complete, "exactMedium": exact, "legs": out}

    def _apply_transfer(self, prev, cur, medium):
        """Pick the transfer rule between two consecutive effective fare legs.

        Returns (rule, transfer cents, first leg of the chain, transfer count) or None.
        """
        best = None
        for rule in self._transfer_candidates(prev["group"], cur["group"]):
            t_cents = self._transfer_price(rule, medium)
            if t_cents is None:
                continue
            # Spec: a rule matched several times consecutively counts its
            # transfers, and its duration limit runs from the first matched leg.
            if rule["from"] == rule["to"] and prev["chain_rule"] is rule:
                first, count = prev["chain_first"], prev["chain_count"] + 1
            else:
                first, count = prev["fl"], 1
            limit_count = rule["count"]
            if limit_count is not None and limit_count != -1 and count > limit_count:
                continue
            if not self._duration_ok(rule, first, cur["fl"]):
                continue
            # Spec: among rules with different transfer_counts take the minimum
            # one that still covers the current count; then the cheapest.
            order = (limit_count if limit_count not in (None, -1) else 10 ** 9, t_cents)
            if best is None or order < best[0]:
                best = (order, (rule, t_cents, first, count))
        return best[1] if best else None
