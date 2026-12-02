# Putting the planner online

Everything is served from one address with HTTPS, by default `https://trip.nash.engineering` (set in [deployment/production.env](../deployment/production.env)):

| Path | Service |
|---|---|
| `/` | Web UI |
| `/otp/routers/default/...` | Trip planning API (trip-proxy in front of OpenTripPlanner), stop and bikeshare map layers |
| `/v1/...` | Geocoder |
| `/styles/...`, `/data/...`, `/fonts/...` | Background map |

[Caddy](https://caddyserver.com) sits in front and obtains and renews the certificate from Let's Encrypt by itself.

## What you need

- A Linux server with about 16 GB RAM, 4 CPU cores and 80 GB disk, with Docker, `make`, `jq`, `git`, `curl`, `unzip`, `python3`. The images are built on the server itself; building is what needs the memory and takes a few hours.
- Ports 80 and 443 open to the internet.
- A DNS record: `trip` → `A` → the server's IP address, in the DNS settings of `nash.engineering`. (Add an `AAAA` record too if the server has IPv6.) The certificate can only be issued once this record resolves.
- A 511.org API token in `API_511_KEY`.

## Steps

```shell
git clone https://github.com/jacobnash/multi-modal.git && cd multi-modal
git checkout bay-area

export API_511_KEY=...      # not stored anywhere; keep it in your shell or the service's environment
make gtfs                   # download the transit feed
make build                  # build all images (hours)
make deploy                 # start everything behind https://trip.nash.engineering
```

Then check it from the server:

```shell
OTP_URL=https://trip.nash.engineering PELIAS_URL=https://trip.nash.engineering \
TILES_URL=https://trip.nash.engineering UI_URL=https://trip.nash.engineering \
TRIP_PROXY_URL=https://trip.nash.engineering ./scripts/smoke-test.sh
```

`make deploy` again after a rebuild restarts with the new images. `make undeploy` stops it and keeps the certificate. The containers come back on their own after a reboot.

## Monthly update

```shell
export API_511_KEY=...
make gtfs && make build && make deploy
```

## Apps

Native apps use the same address for all three base URLs: trip planning `https://trip.nash.engineering` (path `/otp/routers/default/index/graphql`), geocoder `https://trip.nash.engineering/v1`, map tiles `https://trip.nash.engineering/styles/bicycle/{z}/{x}/{y}.png`.

## Things to know

- Tested without a domain: with `SITE_ADDRESS=http://localhost` and `PUBLIC_URL=http://localhost` the whole stack was started this way and the smoke test and the web UI were run through the single address. Certificate issuing for the real domain has not been tried, because it needs the DNS record and a public server.
- The service is open to anyone who knows the address. There is no login and no rate limit. Route planning is CPU heavy, so a public instance can be slowed down by automated requests.
- The 511 key appears in OpenTripPlanner's start-up log (it is part of the live feed's address). Treat `docker logs` output as sensitive.
- The web UI loads its fonts from Google Fonts.
- Without `API_511_KEY` in the environment of `make deploy`, the planner runs on timetables only, without live arrival times.
