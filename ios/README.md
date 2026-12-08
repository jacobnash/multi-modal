# Bay Area Trip Planner for iPhone

A native iPhone client (Swift, SwiftUI, iOS 17+) for the trip planner in this repository. It talks to the same backend as the web UI: trip planning through the trip-proxy (GraphQL) and the Pelias geocoder, as described in [docs/API.md](../docs/API.md). The map is Apple's (MapKit); the project's own tile server is not needed. No third-party dependencies, no API keys.

> **Status (2026-12-03):** builds and passes its tests on a Mac with Xcode 27.2 and the iOS 27.2 simulator: 155 package tests at the time (209 now; the 13 end-to-end ones are skipped without a backend), the unit tests on the simulator, and 3 UI tests that drive the app against the mock backend. The UI tests also pass on a real iPhone 17 Pro against the mock backend. It has **not** yet been run against the real backend. See [What is verified and what is not](#what-is-verified-and-what-is-not).

## What is where

| Path | What | State |
|---|---|---|
| `BayTripKit/Sources/BayTripKit` | Foundation only: models for the API responses, the plan query, building request variables from the rider's settings, leg swap, polyline decoding, formatting (miles/feet, durations, times), labels and colours, the GraphQL and geocoder clients | Built and unit-tested on Linux |
| `BayTripKit/Sources/BayTripAppModel` | The app's state as `@Observable` classes: search form, stored settings, planning, the leg swap flow, debounced autocomplete, Bay Wheels docks for the map, stop departures. Uses the toolchain's Observation module, no UI framework | Built and unit-tested on Linux |
| `BayTripKit/Sources/BayTripGuidance`, `BayTripRecording`, `BayTripWearables`, `BayTripVoice` | Turn-by-turn, ride recording with auto-pause, watch delivery, spoken prompts: see [Sub-projects](#sub-projects) | Logic built and unit-tested on Linux; device parts not started |
| `App/Sources` | SwiftUI views, MapKit map, CoreLocation. Thin: they bind to `BayTripAppModel` | Builds; driven by the UI tests on the simulator |
| `App/Resources` | `Config.plist` (default server addresses), `operators.json` (operators that can be switched off, a copy of `OPERATOR_FILTERS` in `.env`; a test keeps them equal), asset catalog | Parsed, files read by tests |
| `AppTests`, `AppUITests` | A few tests that need the app bundle; UI tests of the main flow, options and settings | Pass on the simulator (UI tests need the mock backend running) |
| `tools/mock_backend.py`, `scripts/e2e.sh` | A stand-in backend that answers from the samples, and the end-to-end test runner | Run on Linux |
| `project.yml` | XcodeGen definition: app target, the package as a local dependency, unit and UI test targets | Generates with XcodeGen 2.49.0 |

## Sub-projects

Four features beyond trip planning, each a target of its own in the `BayTripKit` package with its own tests. For each, the logic that needs no device is written and tested; the part that needs Xcode, an iPhone or a watch is not started. None of them is connected to the app's views yet.

| Target | Tested here | Still to do on a Mac and device |
|---|---|---|
| `BayTripGuidance` and `BayTripNavigation`: turn-by-turn | Words for every step the router returns ("Turn left onto Sloat Boulevard"), progress along a leg, the next turn and the distance to it, when to announce it (bike: 200 m ahead and at the turn; on foot: at the turn), boarding and "your stop is next" from the stops in between, off-route detection, arrival | Feed it from CoreLocation with background location; a guidance screen; re-planning when off the route; tune the distances on real rides |
| `BayTripRecording`: ride recording with auto-pause | Records the bike legs and pauses for the rest from the plan (waiting for and riding the ferry, train or bus; walking), pauses when standing still or moving too fast to be a bike, distance and riding time, GPX export with heart rate, cadence and power | Save to Apple Health (which Strava and others import); Bluetooth sensors; detect a trip that departs from the plan with the phone's motion data; direct Strava upload needs a registered Strava app and a small server piece for its secret |
| `BayTripWearables`: guidance on a watch | Notification texts that any watch mirroring phone notifications shows (Garmin, Apple Watch), "pause your watch" reminders for a watch that records by itself, course files (GPX) per bike leg with a point per turn, the message format and tap patterns for a companion Apple Watch app | Post the notifications; share the course file; check what a Garmin shows for an imported course; write the Apple Watch app itself |
| `BayTripVoice`: spoken prompts and Siri | Text as it should be spoken ("19th Ave & Sloat Blvd" becomes "19th Avenue and Sloat Boulevard"), what is said when the ride pauses and resumes, answers to "what's my next turn", "how far to the ferry", "when does my ride leave", "how far have I ridden" | Speak with the system voice over music and with the screen locked; App Intents so Siri and Shortcuts can ask the questions and pause or resume the ride |

`BayTripFixtures` is test support for these: a made-up bike → ferry → bus → walk trip with complete geometry, because the captured samples have theirs shortened.

## Prerequisites

- A Mac with Xcode 16 or later (iOS 17 SDK or later).
- XcodeGen: `brew install xcodegen`

## Build and run

```shell
cd ios
xcodegen                 # writes BayTrip.xcodeproj and App/Info.plist (both ignored by git)
open BayTrip.xcodeproj
```

Choose the `BayTrip` scheme and an iPhone simulator, then Run. Run `xcodegen` again whenever `project.yml` changes or files are added or removed.

### Which backend the app talks to

The default is the project's own server, set in `App/Resources/Config.plist`:

| Service | Default | The app adds |
|---|---|---|
| Trip planning | `https://trip.nash.engineering` | `/otp/routers/default/index/graphql` |
| Geocoder | `https://trip.nash.engineering` | `/v1` |

The server routes those two paths to the trip-proxy and the geocoder (see [docs/DEPLOY.md](../docs/DEPLOY.md)).

To use another backend: gear icon → Settings → enter the addresses → "Test connection" → Save.

- **A stack on the same Mac as the simulator** (`make start`, or `python3 ios/tools/mock_backend.py`): tap "Use a stack on this Mac", which fills in `http://localhost:8085` and `http://localhost:4000`. Plain HTTP is allowed for local addresses only (`NSAllowsLocalNetworking`).
- **A real iPhone** can not reach `localhost` on the Mac; it needs a server on the internet with an `https://` address.
- **A saved address wins over the default.** A phone that was pointed somewhere else keeps that address, also after an update of the app with a new default, until "Reset to defaults" is tapped. Nothing is stored while the default is in use.
- The UI tests (`-uiTesting`) always use the stack on the same Mac, never the public server.

### In the simulator

- "Current location" needs a simulated position inside the Bay Area: Features → Location → Custom Location, for example 37.7749, -122.4194.
- Times are shown in Pacific time whatever the device's time zone is, because that is what the timetables use.

## Tests

The package's tests do not need Xcode or a simulator:

```shell
cd ios/BayTripKit
swift test
```

They read the samples from `../../docs/api-samples` and the bundled configuration from `../App/Resources` by path, so run them from a checkout of the whole repository. In Xcode the same tests are part of the `BayTrip` scheme (Product → Test), together with `AppTests`.

On Linux: install a Swift toolchain from [swift.org](https://www.swift.org/install/linux/) (5.9 or later; 6.0.3 was used) and run the same command.

### End-to-end tests

Three layers, from what runs anywhere to what needs the simulator:

| What | Command | State |
|---|---|---|
| The real clients over real HTTP against the mock backend | `ios/scripts/e2e.sh --mock` | Runs and passes on Linux (11 tests) |
| The same tests against a real backend: a local stack, or a hosted one | `ios/scripts/e2e.sh` or `ios/scripts/e2e.sh https://trips.example.org https://geocoder.example.org` | Written to hold for live data; **never run against a real backend** |
| The app itself in the simulator (XCUITest): search, plan, change a part, back to original; options; settings | Start `python3 ios/tools/mock_backend.py`, then test the `BayTripUITests` scheme in Xcode | Passes on the simulator (3 tests) |

`ios/tools/mock_backend.py` stands in for the backend on the usual ports (8085 and 4000) and answers from `docs/api-samples`. It is also the quickest way to see the app work in the simulator without building the real stack: every search returns the sample trips of 2026-12-03, with shortened geometry on the map.

Without `e2e.sh` the end-to-end tests are skipped, so a plain `swift test` needs no backend.

## Turn-by-turn navigation

"Start" on a trip opens a navigation screen: a large arrow with the distance and the instruction, the map following the rider, the planned arrival time, a mute button and "End".

- **Voice:** prompts are spoken with the system voice. Music and podcasts are turned down while a prompt is spoken and come back afterwards.
- **Background:** navigation keeps following and speaking with the screen locked or another app in front ("location" and "audio" background modes). "While Using the App" location permission is enough; iOS shows its location indicator meanwhile. All of it stops when navigation ends.
- **Rerouting:** when the rider has been off the route for 8 seconds and at least 3 good position readings, the app asks the backend for a route from the current position to the same destination with the same options. At most one request every 30 seconds; readings with an uncertainty above 50 m do not count.
- **Transit legs:** "Board the 28 to Daly City BART", then "Get off at the next stop" from the stops in between.
- **Live arrival:** the arrival time is worked out again as the rider travels. For walking, biking and driving it is the plan's time for what is still ahead divided by how much faster or slower than the plan the rider moves (measured while moving, smoothed over two minutes, trusted fully after three minutes of riding). Transit legs keep the vehicle's times. With a vehicle to catch it shows the time to spare ("Arrive 6:52 PM · 4 min to spare"), and when the rider will not make it, "You'll miss the 5:45 PM Caltrain" with a "Find a new route" button. A new arrival time is spoken when it has moved by two minutes or more, at most every two minutes; a missed connection is said once.
- **Live delays:** once a minute the app asks the server for the current times of the vehicles still ahead (`trip { stoptimesForDate }`, one small request per vehicle). A delay moves the leg's times, shows as "LF ferry 8:43 AM · 3 min late" under the arrival and as "Leaves 8:43 AM · 3 min late" when waiting, and feeds the connection check: every vehicle still to catch is checked, so a late ferry that breaks the bus after it gives "You'll miss the 9:05 AM 30" and the new-route button. A change of two minutes or more is spoken ("The 8:40 AM LF ferry is now 3 minutes late"), as is a cancellation. In the results and trip details a live leg shows "+6 min" on its badge and "Leaves 6 min late · arrives 4 min late".
- **Bike lanes (waiting for the backend):** the trip-proxy is to add `bikeFacility` ("PATH", "LANE", "ROUTE", "ROAD", "UNKNOWN") and optionally `surface` to each step of a bike leg, and exact metres per facility per leg (`bikeFacilityMeters`). The app decodes them as optional and never asks for them in the query, because the router would reject fields it does not know. When they are present, a trip shows "72% on bike paths and lanes" in the results, each bike leg shows a coloured bar with the split, and its step list names the facility per step. Until then nothing is shown. Tested against answers written to the agreed contract; no real sample exists yet.
- **Where the vehicles are (waiting for the backend):** the maps on the trip details and navigation screens show the trip's own buses, trains and ferries as round markers in the line's colour with a ring that shows how fresh the position is: all blue right after a reading, turning white clockwise from the top until the next one is due (`VehiclePositionIntervalSeconds` in `Config.plist`, 150 seconds; keep it equal to the backend's polling). The ring is measured from the reading's own time, moves in eight steps with Reduce Motion, and VoiceOver reads "updated 40 seconds ago, next update in about 2 minutes". The app asks again every 20 to 30 seconds (`trip { pattern { vehiclePositions } }`). The public server accepts the query but answers with no vehicles, because the backend does not read a vehicle positions feed yet; 511 publishes one. Until it does, no markers appear. Readings older than five minutes are not shown.
- **Off the route:** a position beside the route no longer moves progress along it (a replayed ride showed turns being skipped), and turns are not announced until the rider is back on the route or has a new one. Turns within 40 m of each other are announced together ("Turn left onto Concar Drive, then turn right onto the path").

The logic is in the package and tested there (`BayTripGuidance`, `BayTripNavigation`): following the trip, what is announced when, mute, and the reroute rules. The screen, voice and background positions were built on a Mac and a ride was replayed in the simulator against the real backend (prompts, rerouting and arrival worked; that replay found the off-route bug fixed above). **Not yet compiled or tried:** the live arrival display and the "Find a new route" button. Announcement distances (bike: 200 m ahead and at 35 m) and the reroute thresholds are starting values to tune on real rides.

Every spoken prompt is also logged under the category `guidance` (`log stream --predicate 'category == "guidance"'`), and the launch arguments `-uiTesting -withLocation` give a clean start that keeps "Current location".

To try it in the simulator, feed positions with `xcrun simctl location <device> start ...` or a GPX file, after `xcrun simctl privacy <device> grant location <bundle id>`.

### Apple Watch companion

`Watch/` is a watchOS app (scheme `BayTripWatch`) that shows the next-turn arrow, the distance, the instruction and the arrival, and taps the wrist for every announcement. The phone does all the work and sends small updates over WatchConnectivity (`App/Sources/WatchLink.swift`).

| Announcement | Taps |
|---|---|
| Left turn (ahead and at the turn) | three quick pairs |
| Right turn | a steady run of six |
| Straight on / set off | one strong tap |
| Board, "your stop is next", off the route | two strong taps |
| Arrived | the success tap |

The patterns, the message format and which announcement gets which taps are in the package (`BayTripWearables`) and tested there, including a whole trip from first step to arrival. Every pattern is logged under the category `guidance` on the watch (`haptic left prompt=leg0-m1-approach`) and when it is sent from the phone, because a simulated watch can not buzz.

Both apps build (Xcode 27.2, watchOS 27.2 simulator), and on a replayed ride the phone chose the right taps for every turn. **The link itself has not worked yet:** with the watch app installed separately the phone never saw it as reachable, which is why it is now embedded. There is no real watch to test on, so how the taps feel is unknown. The watch app is embedded in the iPhone app; installed on its own it is not linked to it and never becomes reachable. Taps arrive straight away only while the watch app is in front; when it is not, the update waits until it is opened. Staying live with the wrist down needs a workout or navigation session on the watch, which is not built.

Not built yet: a Live Activity for the lock screen and Dynamic Island.

## What the app does

- Search: from / to with autocomplete from the geocoder (addresses, places, stops and stations), current location as the start, swap, leave now / leave at / arrive by.
- Options: transit modes (bus, light rail & streetcar, train, BART, ferry, cable car), operators, own bike (regular or e-bike, biking speed), Bay Wheels, walking speed, avoid walking, wheelchair, miles or kilometres. The choices are stored on the device.
- Fares: the price of each trip with cash and with Clipper ("$12.20 · Clipper $12.05", one value when they are equal, "from $X" when a leg could not be priced), and per transit leg in the details, including free transfers. Regular adult single-ride fares; passes and discounts are not included.
- Results: start and end time, duration, a strip of the legs with line names in the lines' colours, a live marker when the router applied real-time data.
- Trip details: map with the legs and Bay Wheels docks (live bike counts, when zoomed in), the legs with times, platforms, stops and distances, departures of a stop, and per leg "Change this part": bike / drive / walk this part instead, drive / bike to here. The adjusted trip is shown with "Adjusted trip: …" and "Back to original".
- Settings: server addresses with a connection test.

Not in the app because the backend does not offer it: service alerts.

## What is verified and what is not

Verified on a Mac (Xcode 27.2, iOS 27.2 simulator, 2026-12-03):

- `swift test`: 155 tests, 0 failures, 11 skipped (end-to-end, no backend set). The same result as on Linux.
- `xcodegen` accepts `project.yml`; the `BayTrip` scheme builds for the simulator without errors.
- Unit tests of the `BayTrip` scheme on the simulator pass.
- `BayTripUITests` pass against the mock backend: search with autocomplete, plan, open a trip, "Change this part" → "Drive this part instead", the adjusted-trip banner, "Back to original"; the options sheet; "Test connection" in Settings.
- Screens were captured by a test and all of them render: symbols, fares, leg strip, map with legs, the change menu, the banner.

Verified on a real iPhone 17 Pro (2026-12-03, a local signed build that was not committed):

- The same UI tests pass on the phone, with the mock backend reached over HTTPS through a temporary tunnel.
- The toolbar buttons sit in the navigation bar and Options opens as a sheet. On the "iPhone Duo" simulator, the only iPhone device type the iOS 27 simulator runtimes offer, the toolbar shows in a column beside the content and Options opens as a popover; that is the device, not the app, and the UI tests handle both.
- Base addresses with a path work (`https://host:10000/trip`), so both services can sit behind one host name.

Not verified yet:

1. **The app's screens against the public server.** The end-to-end suite passes 11 of 11 against `https://trip.nash.engineering` (2026-12-04) and against a real backend on the Mac, and a ride was replayed in the simulator against that local one. The screens themselves have not been checked against the public server yet.
2. **Use on a ride.** "Current location" with the permission prompt, behaviour in the background, and how the layout reads outdoors, with Dynamic Type and in dark mode, have not been tried by a person.
3. **Distribution.** `project.yml` still has the placeholder bundle identifier `org.baytrip.app` and no team, and the asset catalog has an empty `AppIcon` slot. A TestFlight upload needs all three, and the server at `https://trip.nash.engineering` (the default in `Config.plist`) has to be live.
4. **The three extra plan variables** (`walkSpeed`, `walkReluctance`, `wheelchair`) are only sent when the rider sets them and have never met the real router.

## Design notes

- The plan query is the one in `docs/api-samples/plan-query.graphql` plus the three rider settings above; `PlanRequestTests.testQueryIsTheSampleQueryPlusRiderSettings` compares them.
- OpenTripPlanner can answer `errors` for a single field next to complete itineraries (it did for `trip.bikesAllowed`, which is no longer requested). The client treats `errors` as fatal only when there is no data.
- Fares come from the trip-proxy in `fareProducts` on legs (see "Fares" in docs/API.md). Totals are computed in integer cents in `Fares.swift`; a trip without priced transit shows no fare at all rather than "free", because Bay Wheels rides are not priced.
- Places from the geocoder are sent to the router by coordinates, also stops and stations. Leg swaps carry the stop id where an end is a transit stop, as the proxy requires.
- With an own bike switched on, Bay Wheels is not used (own bike + transit is requested). "Leave now" is fixed to the moment of the search, so an adjusted trip is planned for the same time as the original.
- The walking speed picker has no value by default, which leaves the router's default (1.33 m/s) in place.
