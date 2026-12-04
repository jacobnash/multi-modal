# multi-modal for Android

A native Android client (Kotlin, Jetpack Compose) for the trip planner in this repository. It talks to the same backend as the web UI: the trip-proxy (GraphQL), the Pelias geocoder and the map tile server, as described in [docs/API.md](../docs/API.md). It needs no API keys and has no Google Play services dependency.

**Status: it compiles and its JVM tests pass, but it has never been run on a phone or an emulator.** See [What was verified](#what-was-verified) before relying on it.

## What it does

- Search: start and destination with suggestions while typing (addresses, places, stops and stations), current location as the start, swap, leave now / leave at / arrive by.
- Options: transit modes (bus, light rail & streetcar, train, BART, ferry, cable car), the operators that can be switched off, own bike, regular bike or e-bike, biking speed, Bay Wheels, walking speed, avoid walking, wheelchair, miles or kilometres. Choices are remembered.
- Results: each trip with times, duration, a strip of mode icons and line names in the lines' colours, a live delay where the backend has one, and the fare ("$12.20 · Clipper $12.05", one value when both are equal, "from $X" when a leg could not be priced).
- Trip details: map with the route and stops, every leg with times, stops, distance and its fare, and per leg "Change this part": bike / drive / walk this part instead, drive / bike to here. The trip is re-planned around the change and "Back to original" returns to the first suggestions.
- Map: MapLibre on the project's own raster tiles, Bay Wheels docks with the number of available bikes when zoomed in.
- Settings: the three backend addresses.

Not there: service alerts (the backend has none), stop departure boards (the client code and its test exist in `core`, there is no screen for it yet), turn-by-turn directions.

## Build

You need JDK 17 or newer and the Android SDK (platform 37.2 or newer; Android Studio installs it, or `sdkmanager "platforms;android-37.2"`). Tell Gradle where the SDK is, either with the `ANDROID_HOME` environment variable or a file `android/local.properties` containing `sdk.dir=/path/to/Android/sdk` (Android Studio writes it for you; it is not committed).

```shell
cd android
./gradlew assembleDebug
```

The APK ends up at `android/app/build/outputs/apk/debug/app-debug.apk`. It is about 70 MB because the debug build is not shrunk and carries the map library for four processor types.

Or open the `android` folder in Android Studio and press Run.

## Install on a phone

The debug APK is signed with a debug key, which is enough to install it yourself (not for the Play Store).

- With a cable: enable Developer options and USB debugging on the phone, then `adb install -r app/build/outputs/apk/debug/app-debug.apk` (or `./gradlew installDebug`).
- Without a cable: copy `app-debug.apk` to the phone (cloud drive, e-mail to yourself), tap it in the Files app and allow "Install unknown apps" for that app when Android asks.

## Point the app at a backend

Out of the box the app uses the hosted backend at **https://trip.nash.engineering**, which serves all three services from one host:

| Service | Address the app calls |
|---|---|
| Trip planning | `https://trip.nash.engineering/otp/routers/default/index/graphql` |
| Place search | `https://trip.nash.engineering/v1/...` |
| Map tiles | `https://trip.nash.engineering/styles/bicycle/{z}/{x}/{y}.png` |

These defaults come from [app/src/main/assets/config.json](app/src/main/assets/config.json): three base addresses, currently all the same.

To use a stack of your own instead (`make start` in the repository root), open Settings (the gear icon) and enter its addresses:

| Field | Emulator on the machine that runs the stack | Phone on the same Wi-Fi |
|---|---|---|
| Trip planning | `http://10.0.2.2:8085` | `http://<LAN address of the machine>:8085` |
| Place search | `http://10.0.2.2:4000` | `http://<LAN address of the machine>:4000` |
| Map tiles | `http://10.0.2.2:7070` | `http://<LAN address of the machine>:7070` |

The **Local stack** button fills in the emulator column; **Save** applies it.

Saved addresses win over the defaults, also after an app update that changes the defaults. To go back: Settings → **Defaults** → **Save** (or clear the app's storage in Android's settings). Going back to the defaults removes the saved addresses, so later changes of the defaults reach you again. Someone who never saved addresses gets new defaults automatically.

Two things to know for a local stack:

- `make start` publishes the services on localhost only. To reach them from a phone, the ports 8085, 4000 and 7070 must be published on the machine's LAN address (see the port mappings in `docker-compose.yml`), and its firewall must allow them.
- Unencrypted `http://` is accepted only for addresses on the local network (`10.x`, `172.16–31.x`, `192.168.x`, `localhost`, `*.local`, names without a dot). Anything else must be `https://`. Android can not express "local addresses only" in the network security config, so the manifest permits cleartext traffic and `CleartextGuard` in [AndroidBackend.kt](app/src/main/kotlin/org/baytrip/app/AndroidBackend.kt) refuses it for every other host, for the app's requests and for the map's tile requests.

## Tests

```shell
cd android
./gradlew :core:test :app:testDebugUnitTest
```

Add `-Dbaytrip.liveBackend=https://trip.nash.engineering` to the `core` tests to also run `LiveBackendTest` against a real backend (all three services on that one host); without it those tests are skipped. Use the two tasks above rather than plain `./gradlew test`, which would also run the UI tests against the release variant, where the test activity they need is not present.

- `core` (83 tests, plain JVM): decoding of every sample in [docs/api-samples](../docs/api-samples); request variables compared with the captured requests (walk + transit, own bike, e-bike only, Bay Wheels, without Muni, leg swap); the plan query compared with `plan-query.graphql`; leg swap cursor and menu; fare sums; polyline decoding; distance, duration and time texts; labels; the GraphQL and geocoder clients against a fake transport.
- `app` (35 tests, JVM with Robolectric): the view model, and the real Compose screens driven through the main flows with a fake backend that answers from the samples: search → list with the expected trips and fares; trip details; "Change this part" offers exactly the web UI's choices and sends the expected `pageCursor`; switching an operator, the bike type, Bay Wheels or modes changes the request; settings storage; the bundled operator list equals `OPERATOR_FILTERS` in `.env`.

The tests read `docs/api-samples` and `.env` from the repository, so they need a full checkout and fail with a clear message without one.

## Layout

| Path | Content |
|---|---|
| `core/` | Pure Kotlin, no Android: models, request building, leg swap, fares, formatting, presentation helpers, map data as GeoJSON, clients behind an `HttpTransport` interface |
| `app/` | The Android app: one activity, `TripViewModel` (StateFlow), Compose screens in `ui/`, MapLibre in `map/`, OkHttp, stored settings and location in `AndroidBackend.kt` |
| `app/src/main/assets/` | `config.json` (default backend addresses: the hosted backend), `operators.json` (copy of `OPERATOR_FILTERS`, kept equal by a test) |
| `gradle/libs.versions.toml` | All dependency versions |

Dependencies: Jetpack Compose with Material 3, AndroidX activity and lifecycle, kotlinx.serialization and coroutines, OkHttp, MapLibre Android. Minimum Android version: 8.0 (API 26).

## What was verified

Done on the Linux machine where this was written (no phone, no emulator: it has no hardware virtualization):

- `./gradlew assembleDebug` builds `app-debug.apk` with Gradle 9.9.3, Android Gradle Plugin 9.5.3, Kotlin 2.5.0, compile SDK 37.2, JDK 21.
- `./gradlew :core:test`: 83 tests pass (7 more, the live tests below, are skipped without a backend address).
- **Against the hosted backend** (2026-12-04): `./gradlew :core:test --tests '*LiveBackendTest*' -Dbaytrip.liveBackend=https://trip.nash.engineering`, 7 tests pass. They use the app's own clients, query, request variables and models over a plain JVM HTTP client: a walk + transit plan decodes and is priced ($12.20 · Clipper $12.05 for Stern Grove → San Mateo), switching Muni off removes Muni, own e-bike and Bay Wheels plans come back, a "Drive to here" leg swap built from a live itinerary is accepted (42 min instead of 1 h 27 min), walking speed and "avoid walking" are accepted, 655 Bay Wheels docks, stop departures and the 41 agencies decode, place search and reverse geocoding answer within the covered area, and both tile variants (`.png`, `@2x.png`) are PNG images.
- `./gradlew :app:testDebugUnitTest`: 35 tests pass, **with one deviation**: Maven Central refused (HTTP 429, rate limit on that machine's shared address) to serve Robolectric's native runtime (`org.robolectric:nativeruntime-dist-compat`), so the tests were run without it, with Robolectric's graphics and SQLite modes set to `LEGACY` from a local Gradle init script. On your machine the command above downloads that artifact and uses Robolectric's defaults; that exact configuration has not been run.

Not verified, because the app never ran on a device or emulator:

- That the app starts and the screens look right (layout, dark theme, keyboard, edge-to-edge insets, screen rotation).
- **The map.** `MapLibreTripMap.kt` compiles against MapLibre Android 13.8 but its code has never executed: tile loading from the tile server, route lines and stops, fitting the camera to the trip, dock markers, map lifecycle. In the tests the map is replaced by a stand-in that only records what it was asked to draw.
- Real network requests through OkHttp, to the hosted backend or to a local one (`http://10.0.2.2` from the emulator), and that the cleartext rule behaves as intended on a device. The hosted backend was reached from the JVM with the app's clients (see above), not from the Android app itself through OkHttp.
- The location permission prompt and getting a position from the platform location service.
- The date and time pickers, the dropdown menu and the snackbars on a real screen.
- **Wheelchair accessible trips** return nothing from the hosted backend (`NO_STOPS_IN_RANGE` for Stern Grove → San Mateo), although the request is accepted. That looks like missing accessibility data on the backend side; until it is sorted out, the switch in Options leads to an empty result.
- A release build (signing, shrinking), lint, and accessibility with TalkBack.

## First run checklist

1. Start an emulator or connect a phone, `./gradlew installDebug`, open the app. It uses https://trip.nash.engineering; for a local stack (`make start`) choose Settings → Local stack → Save on the emulator.
2. Type "Embarcadero" in From: suggestions appear, the BART station first. Choose it. Type "1825 S Grant" in To and choose the San Mateo address.
3. Find trips: a list with times, line badges in colour and fares appears. Compare one trip with the web UI for the same time.
4. Open a trip: the map shows the background tiles, the route in the lines' colours and the stops, zoomed to the trip. Zoom in on San Francisco: Bay Wheels docks show a number.
5. On a Caltrain leg choose Change this part → Drive to here: a new list appears under "Adjusted trip: drive from … to …". Back to original restores the first list at once.
6. Options: switch Muni off and search again (no Muni lines). Switch on "Bring my own bike", choose E-bike, search again. Switch on Bay Wheels without own bike, plan Potrero Hill → Ferry Building.
7. Tap the location icon in From: Android asks for permission, then the field says "Current location" (set the emulator's location to San Francisco first). Deny once to see the notice.
8. Leave at / Arrive by: pick a date and time, search, check the times.
9. Settings: press Local stack and Save, search (works with a local stack, otherwise read the error); press Defaults and Save, search again.
10. Rotate the screen and switch to dark theme on each screen.
11. For a local stack from a phone on the same Wi-Fi: enter the machine's LAN addresses in Settings and repeat steps 2 to 5.

## Open questions

- **Application id.** The app is called "multi-modal" (`app_name` in `app/src/main/res/values/strings.xml`). Its application id is still `org.baytrip.android`, chosen to go with the iOS project's `org.baytrip` prefix. The id can not be changed after publishing; say if you want another.
- **Minimum Android version** is 8.0 (API 26). Say if older phones matter.
- **Icon.** A placeholder (white route on green) is in `app/src/main/res/drawable/ic_launcher.xml`.
