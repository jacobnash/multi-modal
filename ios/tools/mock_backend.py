#!/usr/bin/env python3
"""A stand-in for the backend that answers from docs/api-samples.

For running the iPhone app in the simulator and the end-to-end tests without
the real stack (which takes hours to build and 16 GB of RAM to run). It serves
the trip planning endpoint and the geocoder on the same ports as `make start`:

    python3 ios/tools/mock_backend.py            # ports 8085 and 4000
    python3 ios/tools/mock_backend.py --trip-port 18085 --geocoder-port 14000

What it is not: a router. Every answer is one of the captured samples, chosen
by the kind of request, so the trips are always the sample trips of
2026-12-03 whatever is asked, and their geometry is shortened.

Only the Python standard library is used.
"""
import argparse
import base64
import json
import pathlib
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

SAMPLES = pathlib.Path(__file__).resolve().parents[2] / "docs" / "api-samples"


def sample(name):
    return json.loads((SAMPLES / name).read_text())["response"]


def valid_leg_swap(cursor):
    """The same checks as trip-proxy/proxy.py makes."""
    payload = cursor[len("legswap:"):]
    try:
        swap = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
        for key in ("a", "b"):
            float(swap[key]["lat"]), float(swap[key]["lon"])
        return swap["mode"] in ("BICYCLE", "CAR", "WALK")
    except (ValueError, KeyError, TypeError, AttributeError):
        return False


def plan_sample(variables):
    cursor = variables.get("pageCursor")
    if isinstance(cursor, str) and cursor.startswith("legswap:"):
        if not valid_leg_swap(cursor):
            return 400, {"errors": [{"message": "Invalid leg swap"}]}
        return 200, sample("plan-leg-swap-drive-to-millbrae.json")
    modes = [m.get("mode") for m in variables.get("modes") or []]
    qualifiers = [m.get("qualifier") for m in variables.get("modes") or []]
    if "RENT" in qualifiers:
        return 200, sample("plan-bikeshare.json")
    if modes == ["BICYCLE"]:
        return 200, sample("plan-ebike-only.json")
    if "BICYCLE" in modes:
        return 200, sample("plan-bike-transit.json")
    if (variables.get("banned") or {}).get("agencies"):
        return 200, sample("plan-without-muni.json")
    return 200, sample("plan-walk-transit.json")


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        if self.server.verbose:
            super().log_message(fmt, *args)

    def reply(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if not self.path.split("?")[0].endswith("/graphql"):
            return self.reply(404, {"errors": [{"message": "Not found"}]})
        try:
            request = json.loads(body)
            query = request["query"]
            variables = request.get("variables") or {}
        except (ValueError, KeyError, TypeError):
            return self.reply(400, {"errors": [{"message": "Can not read the request"}]})
        if "bikeRentalStations" in query:
            return self.reply(200, sample("bikeshare-stations.json"))
        if "stoptimesWithoutPatterns" in query:
            return self.reply(200, sample("stop-departures.json"))
        if "agencies" in query and "plan(" not in query:
            return self.reply(200, sample("agencies.json"))
        if "plan(" in query:
            return self.reply(*plan_sample(variables))
        self.reply(200, {"errors": [{"message": "The mock backend has no sample for this query"}], "data": None})

    def do_GET(self):
        url = urlparse(self.path)
        text = (parse_qs(url.query).get("text") or [""])[0].lower()
        if url.path == "/trip-proxy/health":
            return self.reply(200, "ok")
        if url.path in ("/v1/autocomplete", "/v1/search"):
            # One sample has an address, the other a station; anything else finds nothing.
            if "embarcadero" in text or "bart" in text or "station" in text:
                return self.reply(200, sample("geocode-autocomplete-station.json"))
            if text.strip() and "zzz" not in text:
                return self.reply(200, sample("geocode-autocomplete.json"))
            return self.reply(200, {"type": "FeatureCollection", "features": []})
        if url.path == "/v1/reverse":
            return self.reply(200, sample("geocode-reverse.json"))
        self.reply(404, {"error": "Not found"})


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--trip-port", type=int, default=8085)
    parser.add_argument("--geocoder-port", type=int, default=4000)
    parser.add_argument("--quiet", action="store_true")
    args = parser.parse_args()
    servers = []
    for port in {args.trip_port, args.geocoder_port}:
        server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
        server.verbose = not args.quiet
        servers.append(server)
        threading.Thread(target=server.serve_forever, daemon=True).start()
    print(f"Mock backend: trip planning on http://localhost:{args.trip_port}, "
          f"geocoder on http://localhost:{args.geocoder_port} (Ctrl-C to stop)", flush=True)
    try:
        threading.Event().wait()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
