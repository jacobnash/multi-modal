# Bay Area Trip Planner for iPhone

A native iPhone client (Swift, SwiftUI, iOS 17+) for the trip planner in this repository. It talks to the same backend as the web UI: trip planning through the trip-proxy (GraphQL) and the Pelias geocoder, as described in [docs/API.md](../docs/API.md). The map is Apple's (MapKit); the project's own tile server is not needed. No third-party dependencies, no API keys.

> **Status: the app itself has never been compiled.** It was written on Linux, where there is no Xcode, iOS SDK or simulator. What *is* verified: all logic lives in the Swift package `BayTripKit/`, which builds on Linux and passes its unit tests there (144 unit tests against the captured requests and responses in `docs/api-samples/`). The SwiftUI views in `App/` and the XcodeGen project definition were only checked for syntax. Expect to fix a few things on the first build; see the [first build checklist](#first-build-checklist).

## What is where

| Path | What | State |
|---|---|---|
| `BayTripKit/Sources/BayTripKit` | Foundation only: models for the API responses, the plan query, building request variables from the rider's settings, leg swap, polyline decoding, formatting (miles/feet, durations, times), labels and colours, the GraphQL and geocoder clients | Built and unit-tested on Linux |
| `BayTripKit/Sources/BayTripAppModel` | The app's state as `@Observable` classes: search form, stored settings, planning, the leg swap flow, debounced autocomplete, Bay Wheels docks for the map, stop departures. Uses the toolchain's Observation module, no UI framework | Built and unit-tested on Linux |
| `BayTripKit/Sources/BayTripGuidance`, `BayTripRecording`, `BayTripWearables`, `BayTripVoice` | Turn-by-turn, ride recording with auto-pause, watch delivery, spoken prompts: see [Sub-projects](#sub-projects) | Logic built and unit-tested on Linux; device parts not started |
| `App/Sources` | SwiftUI views, MapKit map, CoreLocation. Thin: they bind to `BayTripAppModel` | **Not compiled** |
| `App/Resources` | `Config.plist` (default server addresses), `operators.json` (operators that can be switched off, a copy of `OPERATOR_FILTERS` in `.env`; a test keeps them equal), asset catalog | Parsed, files read by tests |
| `AppTests`, `AppUITests` | A few tests that need the app bundle; a UI test of the main flow | **Not compiled** |
| `tools/mock_backend.py`, `scripts/e2e.sh` | A stand-in backend that answers from the samples, and the end-to-end test runner | Run on Linux |
| `project.yml` | XcodeGen definition: app target, the package as a local dependency, unit test target | **Never run through XcodeGen** |

## Sub-projects

Four features beyond trip planning, each a target of its own in the `BayTripKit` package with its own tests. For each, the logic that needs no device is written and tested; the part that needs Xcode, an iPhone or a watch is not started. None of them is connected to the app's views yet.

| Target | Tested here | Still to do on a Mac and device |
|---|---|---|
| `BayTripGuidance`: turn-by-turn | Words for every step the router returns ("Turn left onto Sloat Boulevard"), progress along a leg, the next turn and the distance to it, when to announce it (bike: 200 m ahead and at the turn; on foot: at the turn), boarding and "your stop is next" from the stops in between, off-route detection, arrival | Feed it from CoreLocation with background location; a guidance screen; re-planning when off the route; tune the distances on real rides |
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

### Against a backend on the same Mac

Start the stack as described in the [root README](../README.md) (`make start`, then `make smoke-test`). The app's defaults are

| Service | Default | Served by |
|---|---|---|
| Trip planning | `http://localhost:8085` | trip-proxy (`/otp/routers/default/index/graphql` is added by the app) |
| Geocoder | `http://localhost:4000` | Pelias (`/v1` is added by the app) |

The simulator shares the Mac's network, so `localhost` just works. Plain HTTP is allowed for local addresses only (`NSAllowsLocalNetworking` in the generated Info.plist).

A real iPhone is a different machine: `localhost` is the phone itself, and `docker-compose.yml` publishes the ports on `127.0.0.1` only, so the stack is not reachable from the phone as it is. Use a hosted backend for a real device.

### Against a hosted backend

In the app: gear icon → Settings → enter the two `https://` base addresses → "Test connection" → Save. To change the defaults that ship with the app, edit `App/Resources/Config.plist`.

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
| The app itself in the simulator (XCUITest): search, plan, change a part, back to original | Start `python3 ios/tools/mock_backend.py`, then test the `BayTripUITests` scheme in Xcode | **Scaffold, not compiled** |

`ios/tools/mock_backend.py` stands in for the backend on the usual ports (8085 and 4000) and answers from `docs/api-samples`. It is also the quickest way to see the app work in the simulator without building the real stack: every search returns the sample trips of 2026-12-03, with shortened geometry on the map.

Without `e2e.sh` the end-to-end tests are skipped, so a plain `swift test` needs no backend.

## What the app does

- Search: from / to with autocomplete from the geocoder (addresses, places, stops and stations), current location as the start, swap, leave now / leave at / arrive by.
- Options: transit modes (bus, light rail & streetcar, train, BART, ferry, cable car), operators, own bike (regular or e-bike, biking speed), Bay Wheels, walking speed, avoid walking, wheelchair, miles or kilometres. The choices are stored on the device.
- Fares: the price of each trip with cash and with Clipper ("$12.20 · Clipper $12.05", one value when they are equal, "from $X" when a leg could not be priced), and per transit leg in the details, including free transfers. Regular adult single-ride fares; passes and discounts are not included.
- Results: start and end time, duration, a strip of the legs with line names in the lines' colours, a live marker when the router applied real-time data.
- Trip details: map with the legs and Bay Wheels docks (live bike counts, when zoomed in), the legs with times, platforms, stops and distances, departures of a stop, and per leg "Change this part": bike / drive / walk this part instead, drive / bike to here. The adjusted trip is shown with "Adjusted trip: …" and "Back to original".
- Settings: server addresses with a connection test.

Not in the app because the backend does not offer it: service alerts.

## First build checklist

Things most likely to need a fix when this is compiled for the first time, roughly in the order you will meet them:

1. **`xcodegen` rejects `project.yml`.** Most likely candidates: the two `- package: BayTripKit/...Tests` lines under `schemes.BayTrip.test.targets` (delete them; the package tests still run with `swift test`), and the app depending on two products of the same local package (if needed, use one dependency with `products: [BayTripKit, BayTripAppModel]`).
2. **Actor isolation errors.** Views that create a model in `init` are marked `@MainActor` (`PlacePickerView`, `TripMapView`, `StopDeparturesView`, `BackendSettingsView`, `BayTripApp`). `DeviceLocation` is a `@MainActor` class with `nonisolated` CoreLocation delegate methods that hop back to the main actor. With a newer compiler or stricter settings these are the places that may need `@preconcurrency`, `nonisolated` or `Sendable` adjustments.
3. **MapKit for SwiftUI details** in `TripMapView.swift`: `MapPolyline(coordinates:).stroke(_:style:)`, `Annotation` with `.annotationTitles(.hidden)`, `ForEach` inside the map content, `Circle().fill(...).stroke(...)`, `onMapCameraChange(frequency:)`.
4. **Small type-inference spots:** `.contains(_:in:inverted:)` (a helper on `Binding` in `Bridging.swift`, used for the switches in `OptionsView`), the optional `Double` tags of the walking speed picker, `if case .place(let other)? = ...` in `PlacePickerView`.
5. **SF Symbol names** are strings and not checked by the compiler. A wrong name shows an empty space: `tram.fill.tunnel` (BART), `train.side.front.car` (train), `cablecar.fill`, `ferry.fill`, `figure.walk.departure`, `flag.checkered`, `ticket`, `arrow.triangle.swap`, `dot.radiowaves.left.and.right`. They are in `LegPresentation.symbolName` (package) and the views.
6. **App icon:** the asset catalog has an empty `AppIcon` slot, which gives a warning and a blank icon until a 1024×1024 image is added.
7. **Signing:** fine for the simulator. For a real iPhone set your team in Signing & Capabilities (or `DEVELOPMENT_TEAM` in `project.yml`) and change the bundle identifier `org.baytrip.app` to one of your own.
8. **Layout has never been seen.** Check the search form, the leg strip of trips with many legs (it falls back to icons only), the leg rows with their two buttons, Dynamic Type and dark mode.
9. **First run against the real backend:** use Settings → "Test connection". If trip planning answers but results stay empty, compare the request with `docs/api-samples` (the package builds exactly those variables, see `PlanRequestTests`). The app sends three variables the samples do not have, and only when the rider sets them: `walkSpeed`, `walkReluctance` (avoid walking) and `wheelchair`. They are arguments of `plan` in OpenTripPlanner 2.4 according to docs/API.md, but no captured sample exercises them.
10. **Location permission:** the prompt appears the first time a trip is planned from "Current location". If it was denied, the app says so and asks to type the start.

## Design notes

- The plan query is the one in `docs/api-samples/plan-query.graphql` plus the three rider settings above; `PlanRequestTests.testQueryIsTheSampleQueryPlusRiderSettings` compares them.
- OpenTripPlanner can answer `errors` for a single field next to complete itineraries (it did for `trip.bikesAllowed`, which is no longer requested). The client treats `errors` as fatal only when there is no data.
- Fares come from the trip-proxy in `fareProducts` on legs (see "Fares" in docs/API.md). Totals are computed in integer cents in `Fares.swift`; a trip without priced transit shows no fare at all rather than "free", because Bay Wheels rides are not priced.
- Places from the geocoder are sent to the router by coordinates, also stops and stations. Leg swaps carry the stop id where an end is a transit stop, as the proxy requires.
- With an own bike switched on, Bay Wheels is not used (own bike + transit is requested). "Leave now" is fixed to the moment of the search, so an adjusted trip is planned for the same time as the original.
- The walking speed picker has no value by default, which leaves the router's default (1.33 m/s) in place.
