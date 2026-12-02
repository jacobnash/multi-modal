# Fare engine for the 511 SF Bay GTFS feed (Fares V2)

Scope: **regular adult, single ride, no pass**, priced per itinerary for the
media `cash` and `clipper`. Python 3.11+ standard library only.

    python3 build_fare_data.py GTFS_DIR_OR_ZIP fares.json
    python3 -I -m unittest            # 74 tests, real feed data

    from fares import FareEngine
    result = FareEngine.load("fares.json").price(legs)   # media=("cash","clipper")

Generated JSON size: **479,820 bytes** from the full `gtfs.zip`, 483,939 bytes
from the extracted fare files only (no `stops.txt`). Build takes ~0.6 s; it
never reads `stop_times.txt`, `trips.txt` or `shapes.txt`.

Build from the **zip** (or a directory that also has `stops.txt`,
`calendar.txt`, `calendar_dates.txt`). Without them the tool still works but
prints two warnings: joins are then applied without the same-station check, and
timeframes are treated as in effect every day.

## How the feed models things (verified in the data)

* `areas.txt` has a literal area **`any`**; `stop_areas.txt` puts every stop of
  the feed in it except one (74269 Colfax). It is an ordinary area, not the
  spec's "empty area". No leg rule has an empty area or empty network.
  `rule_priority` exists as a column but is empty in all 3,610 rules.
* **Fare products** repeat one `fare_product_id` once per rider category and
  medium (2,930 ids in 11,545 rows). Media: `clipper`, `contactless`, `cash`,
  `ticket`, `munimobile`, or none. Passes are exactly the rows with
  `duration_amount/unit/type` set (222 rows); no id mixes pass and non-pass rows.
* **BART** (network `BA`): one area per station, 2,450 directed pairs, product
  `BA:matrix:<a>-<b>`, sold for `clipper` and `contactless` only. No cash row.
* **Caltrain** (`CT`): areas `CT:zone1..6`. Each zone pair lists the single
  ride `CT:matrix:CT:zoneA-CT:zoneB` (cash, clipper, contactless) next to day
  and month passes (`CT:1zone:*`, `CT:multizone:N:*`). Caltrain passes are also
  listed as valid on SamTrans and VTA.
* **Muni** (`SF`): `any -> any`, `SF:local:single` 3.00 cash / 2.85 clipper,
  contactless, munimobile, plus passes. Cable cars are network `SF:cablecars`,
  `SF:cablecars:single` 9.00 on every medium. The timeframe
  `SF:cablecar-discount-hours` (00:00-07:00, 21:00-24:00) selects
  `SF:cablecars:discount`, which exists **only for rider category `smd`** - an
  adult pays 9.00 at any hour.
* **AC Transit** (`AC`): areas `AC:local` (4,675 stops) and `AC:transbay`
  (27 stops, San Francisco side). local->local and transbay->transbay are leg
  group `AC` with `AC:local:single` (3.00 cash / 2.75 clipper); crossing is leg
  group `AC:transbay` with `AC:transbay:single` (6.50). Dumbarton Express
  (`DE`) is modelled the same way.
* **Ferries**: each SF Bay Ferry route and each Golden Gate Ferry route is its
  own network (`SB:OA`, `GF:LSSF`, ...) with one flat product. SF Bay Ferry is
  sold as `ticket`/`clipper`/`contactless` (no `cash` row); Golden Gate Ferry
  is 14.00 cash vs 9.50 clipper (Larkspur).
* **SamTrans** (`SM`, `SM:express`), **VTA** (`SC`, `SC:express`, `SC:airport`,
  `SC:shuttles`): flat. VTA route 60 is free when boarded at the SJC airport
  stops (`SC:SJC -> any`), otherwise the local fare (`SC:not-SJC -> any`).
* Zone/matrix operators: Capitol Corridor `AM` (cash only), ACE `CE` (cash
  only), SMART `SA` (clipper/contactless), Golden Gate Transit `GG`, Sonoma
  County Transit `SO`. Free networks use product `free` (no medium).
  Solano Express `SE` is `free` only inside timeframe `tf:20260101-20261231`.
* **Join rules**: `AM`, `BA`, `CT`, `GG`, `SO`, each network with itself, no stops.
* **Transfer rules** (228): 68 require a pass (`filter_fare_product_id`) and are
  dropped. Of the 160 left: same-agency free transfers are
  `fare_transfer_type` 0 with a 0.00 product (e.g. `SF,SF,-1,7200,1,0,
  SF:transfer:local-free`), upgrades are type 0 with a positive product
  (`AC -> AC:transbay`, 3.50 cash / 3.75 clipper), and inter-agency discounts
  are type 1 with a negative product. `transfer:clipper-interagency` is
  **-2.85, medium `clipper` only**, 7200 s measured departure to departure.
  Rules are directional: there is `BA -> SF` but **no `SF -> BA`**, and no
  rule at all whose to-leg is BART.

## Decisions

* **Single ride** = product row without any duration field, for rider category
  `adult` (the feed's default) or no category. Leg rules pointing only at
  passes or at products of other rider categories are dropped (487 of 3,610). Exception: Angel Island Tiburon Ferry
  only has `AF:*` categories; `AF:adult` is used.
* **"cash"** = medium `cash`, else `ticket` (SF Bay Ferry), else a product
  without medium (`free`). **"clipper"** = `clipper`, else no medium.
  If a leg has no such product the price of another medium is used and flagged
  (`mediumSubstituted` on the leg, `exactMedium: false` on the total); the fare
  still counts as `complete`. This happens for cash on BART, FAST and SMART and
  for Clipper on Capitol Corridor, ACE, Rio Vista, Treasure Island Ferry and
  Angel Island Tiburon Ferry. Any other medium id can be requested with
  `price(legs, media=(...))`.
* **Transfer products are never substituted**: a rule applies to a rider only
  if its product exists for the rider's medium (or has no medium). So the
  Clipper credit and AC Transit's free transfer are not given to cash riders,
  while Muni's free transfer is (it has a cash row).
* **Leg rule precedence** when several rules match: highest `rule_priority`
  (spec), then the rule naming more non-universal areas/timeframes, then a
  product sold for the requested medium, then the cheapest. Everything after
  `rule_priority` is my choice: the spec says all matching rules are valid
  alternatives. It decides Rio Vista (local vs express) and Dumbarton Express,
  where the same area pair lists both `DE:local:single` and
  `DE:transbay:single` (the cheaper local fare is chosen).
* **Joins**: consecutive transit legs (walking in between is ignored) that
  match a join rule become one fare leg from first boarding to last alighting.
  With `stops.txt` the spec's condition "same station" is enforced through
  `parent_station` (or identical stop id).
* **Transfers** are evaluated between consecutive effective fare legs. Type 0:
  the to-leg costs the transfer product; type 1: to-leg fare plus the transfer
  product; type 2: the transfer product replaces both. `transfer_count` and
  "duration runs from the first matched leg" follow the spec.
  `duration_limit_type` 0-3 are implemented.
* **Two deviations from the literal sums**, both to avoid negative fares:
  a credit never makes the to-leg cheaper than 0.00 (BART -> AC Transit local:
  2.75 - 2.85 gives 0.00, not -0.10), and a type 0 rule with a negative
  product (`CE -> SC:express`, -2.50) is treated as a credit on the to-leg fare
  instead of a fare of -2.50.
* A transfer with a duration limit is **not** applied when the needed leg times
  are missing (full fare is charged).
* Time zone is America/Los_Angeles for all timeframes (`stop_timezone` ignored).

## Not supported, and the effect

| Case | Effect |
|---|---|
| Passes, day passes, pass-holder transfer rules | Pass holders are quoted single-ride prices. |
| Youth, senior/disabled, child fares, incl. the cable car discount hours | Adult price always. |
| Cash on BART, FAST, SMART | Clipper price shown, `exactMedium: false`. |
| Clipper on Capitol Corridor, ACE, Rio Vista, Treasure Island Ferry, Angel Island Tiburon Ferry | Cash price shown, `exactMedium: false`. |
| Angel Island Tiburon Ferry | The only product is an 18.00 round-trip ticket; it is charged per leg, so a round trip shows 36.00. |
| Golden Gate "Triangle Ferry" (network `GF`) | Only a child rule exists: leg unpriced, `complete: false`. |
| Stop 74269 Colfax (Capitol Corridor) | In no area: leg unpriced. |
| Solano Express after 2026-12-31 | The only rule is tied to a 2026 calendar: leg unpriced. |
| Transfers between non-consecutive legs | Muni -> BART -> Muni charges the second Muni ride again for cash riders (Clipper riders get the BART -> Muni credit, which makes it 0.00). |
| Transfers across an unpriced leg | Not evaluated; the next leg pays full fare. |
| Golden Gate Transit / Sonoma County Transit bus changes at two different stops | Not joined (not the same station) and no transfer rule exists: two full fares, probably too high. |
| BART/Caltrain change when built without `stops.txt` | Always joined, even after leaving the station. |
| Fare capping, Clipper START, employer programs | Not in the feed. |
| Several currencies, `networks.txt` | Build stops on mixed currencies; `route_networks.txt` is read, `networks.txt` is not needed. |

Feed gaps that are not engine limits but will surprise users: no Clipper
discount for any transfer **to** BART, none between Muni bus and cable car.

## JSON format (`formatVersion` 1, keys sorted, compact)

| Key | Content |
|---|---|
| `currency`, `timezone`, `feed`, `media`, `defaultRiderCategories` | scalars / info |
| `products` | `[id, name, {medium: cents}]`; index used by rules |
| `areas`, `universalAreas` | area ids used by kept rules; indexes of areas holding >= 90 % of stops (`any`) |
| `areaSets`, `stops` | distinct area-index sets; `stop_id -> areaSets index` |
| `stations`, `stationsKnown` | `stop_id -> parent_station`; false when `stops.txt` was absent |
| `routes`, `networkNames` | `route_id -> network_id`; display names for reasons |
| `legGroups`, `legRules` | `network -> [[fromArea, toArea, legGroup, product, fromTimeframe, toTimeframe, priority]]`, -1 = empty area |
| `hasRulePriority`, `listedNetworks`, `listedFromAreas`, `listedToAreas` | for the spec's two "empty value" semantics |
| `joinRules` | `[fromNetwork, toNetwork, fromStop, toStop]` |
| `transferRules`, `transferListedFrom/To` | `{from, to, count, limit, limitType, type, product}` without pass-holder rules |
| `timeframes`, `services`, `calendarKnown` | `group -> [[startSec, endSec, serviceId]]` and the calendars they use |

Stop and route ids are stored without feed prefix; the engine drops everything
up to the first `:` of the router's `gtfsId`.

## Result format

See the docstring of `fares.py`. Amounts are integer `cents` plus a string
`amount`; no floats anywhere. Per-leg entries are `None` for non-transit legs,
`{"priced": false, "reason": ...}` for unknown transit legs.
