#!/usr/bin/env python3
"""Reverse proxy for OpenTripPlanner that adds "leg swap" to trip plans.

Every request is passed through to OpenTripPlanner unchanged, except GraphQL
plan queries whose `pageCursor` variable starts with "legswap:". The rest of
that value is base64url encoded JSON:

    {"a": {"name": "...", "lat": 37.7, "lon": -122.4, "stop": "1:901901"},
     "b": {"name": "...", "lat": 37.6, "lon": -122.3},
     "mode": "BICYCLE" | "CAR" | "WALK"}

It means: travel from `a` to `b` by `mode`, and plan the parts before and
after as usual. `stop` is optional: the id of the transit stop at that place.
Platforms are often not reachable from the street by their coordinates, but
OpenTripPlanner can route to and from a stop by its id. The proxy plans the pieces one after another with the client's
own query, so each piece comes back in exactly the shape the client asked for,
and joins them into complete itineraries.

Clients send the place variables as "Name::lat,lon" (`fromPlace`, `toPlace`),
`date` (YYYY-MM-DD), `time` (HH:mm:ss), `modes`, `arriveBy` and
`numItineraries`, as Digitransit UI does.

Only the Python standard library is used.
"""
import base64
import copy
import json
import math
import os
import sys
import urllib.error
import urllib.request
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from zoneinfo import ZoneInfo

UPSTREAM = os.environ.get("OTP_UPSTREAM", "http://opentripplanner:8080").rstrip("/")
TIMEZONE = ZoneInfo(os.environ.get("TIMEZONE", "America/Los_Angeles"))
PORT = int(os.environ.get("PORT", "8080"))
PREFIX = "legswap:"
SWAP_MODES = ("BICYCLE", "CAR", "WALK")
# Places closer than this are treated as the same place.
SAME_PLACE_METERS = 40
# Headers that must not be copied between the two connections.
HOP_HEADERS = {"connection", "keep-alive", "transfer-encoding", "content-length", "host",
               "accept-encoding", "content-encoding", "upgrade", "te", "trailer"}
TIME_FIELDS = ("startTime", "endTime", "arrivalTime", "departureTime")
SUMMED_FIELDS = ("walkDistance", "walkTime", "waitingTime", "elevationGained", "elevationLost", "generalizedCost")


class SwapError(Exception):
    pass


def decode_swap(cursor):
    payload = cursor[len(PREFIX):]
    try:
        swap = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
        for key in ("a", "b"):
            stop = swap[key].get("stop")
            swap[key] = {"name": str(swap[key].get("name") or "Place").replace("::", " "),
                         "lat": float(swap[key]["lat"]), "lon": float(swap[key]["lon"]),
                         "stop": str(stop) if stop else None}
        if swap["mode"] not in SWAP_MODES:
            raise ValueError("mode")
        return swap
    except (ValueError, KeyError, TypeError, AttributeError) as e:
        raise SwapError(f"Invalid leg swap: {e}")


def parse_place(value):
    """'Name::lat,lon' -> {'name', 'lat', 'lon'}"""
    name, _, coordinates = str(value).rpartition("::")
    try:
        lat, lon = (float(x) for x in coordinates.split(",")[:2])
    except ValueError:
        raise SwapError(f"Can not read place '{value}'")
    return {"name": name or "Place", "lat": lat, "lon": lon}


def format_place(place):
    if place.get("stop"):
        return f"{place['name']}::{place['stop']}"
    return f"{place['name']}::{place['lat']},{place['lon']}"


def same_place(p, q):
    dlat = math.radians(q["lat"] - p["lat"])
    dlon = math.radians(q["lon"] - p["lon"]) * math.cos(math.radians(p["lat"]))
    return 6371000 * math.hypot(dlat, dlon) < SAME_PLACE_METERS


def find_plan(node):
    """The first object in a GraphQL response that has a list of itineraries."""
    if isinstance(node, dict):
        if isinstance(node.get("itineraries"), list):
            return node
        for value in node.values():
            found = find_plan(value)
            if found is not None:
                return found
    elif isinstance(node, list):
        for value in node:
            found = find_plan(value)
            if found is not None:
                return found
    return None


def start_of(itinerary):
    legs = itinerary.get("legs") or []
    value = itinerary.get("startTime") or (legs[0].get("startTime") if legs else None)
    if value is None:
        raise SwapError("The query must select startTime and endTime of itineraries or legs")
    return int(value)


def end_of(itinerary):
    legs = itinerary.get("legs") or []
    value = itinerary.get("endTime") or (legs[-1].get("endTime") if legs else None)
    if value is None:
        raise SwapError("The query must select startTime and endTime of itineraries or legs")
    return int(value)


def date_time(epoch_ms):
    moment = datetime.fromtimestamp(epoch_ms / 1000, TIMEZONE)
    return moment.strftime("%Y-%m-%d"), moment.strftime("%H:%M:%S")


def shift(node, delta_ms):
    """Move all times in a piece of a response by delta_ms."""
    if isinstance(node, dict):
        for key, value in node.items():
            if key in TIME_FIELDS and isinstance(value, (int, float)) and not isinstance(value, bool):
                node[key] = value + delta_ms
            else:
                shift(value, delta_ms)
    elif isinstance(node, list):
        for value in node:
            shift(value, delta_ms)


def is_street_only(itinerary):
    return not any(leg.get("transitLeg") or leg.get("route") or leg.get("trip") for leg in itinerary.get("legs") or [])


def join_itineraries(pieces):
    """Join itineraries that follow each other into one."""
    pieces = [copy.deepcopy(piece) for piece in pieces]
    # Do not wait at a station for nothing: a part without transit starts as late as the next part allows.
    for index in range(len(pieces) - 2, -1, -1):
        gap = start_of(pieces[index + 1]) - end_of(pieces[index])
        if gap > 0 and is_street_only(pieces[index]):
            shift(pieces[index], gap)
    joined = copy.deepcopy(pieces[-1])
    joined["legs"] = [copy.deepcopy(leg) for piece in pieces for leg in piece.get("legs") or []]
    start, end = start_of(pieces[0]), end_of(pieces[-1])
    if "startTime" in joined:
        joined["startTime"] = start
    if "endTime" in joined:
        joined["endTime"] = end
    if "duration" in joined:
        joined["duration"] = (end - start) // 1000
    for field in SUMMED_FIELDS:
        if field in joined:
            values = [piece.get(field) for piece in pieces]
            joined[field] = sum(v for v in values if isinstance(v, (int, float)))
    return joined


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        pass

    # -- plain proxying ----------------------------------------------------

    def upstream(self, method, body, headers=None):
        """Returns (status, headers, body) of the upstream response."""
        request_headers = {k: v for k, v in (headers or self.headers).items() if k.lower() not in HOP_HEADERS}
        request = urllib.request.Request(UPSTREAM + self.path, data=body, headers=request_headers, method=method)
        try:
            with urllib.request.urlopen(request, timeout=120) as response:
                return response.status, response.headers, response.read()
        except urllib.error.HTTPError as e:
            return e.code, e.headers, e.read()

    def reply(self, status, headers, body):
        self.send_response(status)
        for key, value in headers.items():
            if key.lower() not in HOP_HEADERS:
                self.send_header(key, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def forward(self, body=None):
        try:
            self.reply(*self.upstream(self.command, body))
        except (urllib.error.URLError, OSError) as e:
            self.reply(502, {"Content-Type": "text/plain"}, f"OpenTripPlanner is not reachable: {e}".encode())

    def do_GET(self):
        # Answered by the proxy itself, so that its health does not depend on OpenTripPlanner.
        if self.path == "/trip-proxy/health":
            return self.reply(200, {"Content-Type": "text/plain"}, b"ok")
        self.forward()

    do_HEAD = do_OPTIONS = do_GET

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if self.path.split("?")[0].endswith("/graphql"):
            try:
                request = json.loads(body)
            except ValueError:
                request = None
            cursor = request.get("variables", {}).get("pageCursor") if isinstance(request, dict) and isinstance(request.get("variables"), dict) else None
            if isinstance(cursor, str) and cursor.startswith(PREFIX):
                return self.swap(request, cursor)
        self.forward(body)

    # -- leg swap ----------------------------------------------------------

    def plan(self, request, **changes):
        """Run the client's query with some variables changed. Returns (response headers, response JSON, plan object)."""
        variables = dict(request["variables"], pageCursor=None, **changes)
        body = json.dumps(dict(request, variables=variables)).encode()
        status, headers, raw = self.upstream("POST", body)
        if status != 200:
            raise SwapError(f"OpenTripPlanner answered with HTTP {status}")
        response = json.loads(raw)
        plan = find_plan(response.get("data"))
        if plan is None:
            raise SwapError("The query does not ask for itineraries")
        return headers, response, plan

    def swap(self, request, cursor):
        try:
            headers, response = self.stitch(request, decode_swap(cursor))
        except SwapError as e:
            return self.reply(400, {"Content-Type": "application/json", "Access-Control-Allow-Origin": "*"},
                              json.dumps({"errors": [{"message": str(e)}]}).encode())
        except (urllib.error.URLError, OSError) as e:
            return self.reply(502, {"Content-Type": "text/plain"}, f"OpenTripPlanner is not reachable: {e}".encode())
        self.reply(200, headers, json.dumps(response).encode())

    def stitch(self, request, swap):
        variables = request["variables"]
        origin, destination = parse_place(variables["fromPlace"]), parse_place(variables["toPlace"])
        a, b, mode = swap["a"], swap["b"], swap["mode"]
        arrive_by = bool(variables.get("arriveBy"))
        count = variables.get("numItineraries") or 3

        # Modes for the parts before and after the swapped part.
        modes = variables.get("modes") or [{"mode": "WALK"}, {"mode": "TRANSIT"}]
        if mode == "BICYCLE":
            # Riding one part means the bike comes along for the whole trip.
            modes = [m for m in modes if m.get("mode") not in ("WALK", "BICYCLE")] + [{"mode": "BICYCLE"}]

        # The parts of the trip, in travel order: (from, to, modes, number of alternatives wanted).
        parts = []
        if not same_place(origin, a):
            parts.append((origin, a, modes))
        parts.append((a, b, [{"mode": mode}]))
        if not same_place(b, destination):
            parts.append((b, destination, modes))

        # Plan them one after another: forwards from the departure time, or backwards from the arrival time.
        # The last part that is planned keeps all its alternatives, the others contribute their best one.
        order = list(reversed(parts)) if arrive_by else parts
        date, time = variables["date"], variables["time"]
        chosen, alternatives, base = [], [], None
        for index, (start, end, part_modes) in enumerate(order):
            last = index == len(order) - 1
            headers, response, plan = self.plan(
                request, fromPlace=format_place(start), toPlace=format_place(end), modes=part_modes,
                date=date, time=time, arriveBy=arrive_by, numItineraries=count if last else 3)
            itineraries = plan["itineraries"]
            base = (headers, response, plan)
            if not itineraries:
                plan["itineraries"] = []
                return headers, response
            if last:
                alternatives = itineraries
            else:
                best = max(itineraries, key=start_of) if arrive_by else min(itineraries, key=end_of)
                chosen.append(best)
                date, time = date_time(start_of(best) if arrive_by else end_of(best))

        headers, response, plan = base
        joined = []
        for alternative in alternatives:
            # `chosen` is in planning order, which is against travel order when planning backwards.
            pieces = [alternative] + list(reversed(chosen)) if arrive_by else chosen + [alternative]
            joined.append(join_itineraries(pieces))
        plan["itineraries"] = joined
        return headers, response


if __name__ == "__main__":
    print(f"Listening on port {PORT}, forwarding to {UPSTREAM}", file=sys.stderr, flush=True)
    ThreadingHTTPServer(("", PORT), Handler).serve_forever()
