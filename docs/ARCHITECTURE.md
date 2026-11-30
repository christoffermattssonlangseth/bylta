# Bylta: architecture

> "Bylta på": to bundle a child up in warm clothes.
> The value is the rule engine for the zone around 0 °C, not the weather display.

## Layers

```
┌───────────────────────── Bylta (iOS app, SwiftUI, iOS 17) ─────────────────────────┐
│ Views: TodayView (today/tomorrow), ChildCard, FeedbackSheet, SettingsView           │
│ Services: WeatherStore (fetch + SwiftData cache + offline), LocationProvider,      │
│           LearningService (SwiftData ⇄ Learner)                                     │
│ Models (SwiftData): ChildRecord, DayRecord, FeedbackRecord, CachedWeather          │
└──────────────┬───────────────────────────────────────────┬─────────────────────────┘
               │                                           │
┌──────────────▼──────────────┐            ┌───────────────▼────────────────────────┐
│ SMHIClient (Swift package)  │──types────▶│ ByltaEngine (Swift package, pure)       │
│ snow1g forecast, metobs     │            │ Signals → Decision → Learning → Reasons │
│ obs; HTTPTransport for tests│            │ Foundation only; no UI, no networking   │
└─────────────────────────────┘            └─────────────────────────────────────────┘
```

Both libraries live in `ByltaKit/`. `swift test` runs them on the Mac in about a second.
The app links them as a local package. There are no third-party dependencies.

## Data (SMHI)

* **The pmp3g API is retired** (HTTP 404). Its replacement is **snow1g v1**:
  `…/api/category/snow1g/version/1/geotype/point/lon/{lon}/lat/{lat}/data.json`.
  Hourly steps for about 2.5 days, then coarser steps (up to 12 h, with `intervalParametersStartTime`).
  The fields we use: `air_temperature`, `relative_humidity`, `wind_speed`, `wind_speed_of_gust`,
  `precipitation_amount_mean/max`, `probability_of_precipitation` (%), `precipitation_frozen_part`
  (%, or −9 when there's no precipitation), and `predominant_precipitation_type_at_surface`.
  The missing value is `9999`.
* **Precipitation-type codes** follow ECMWF `ptype` (1 rain, 3 freezing rain, 5 snow, 6 wet snow,
  7 mixed, 8 ice pellets, 11 drizzle, 12 freezing drizzle). SMHI's documentation pages are rendered
  with JavaScript and couldn't be read, so this mapping was checked against live data: code 6 came with
  a 47 % frozen part, 5 with 88 %, and 1 and 11 with 0 %.
* **The last 24 h**: I found no point-analysis API (the MESAN URLs return 404). We use **metobs**
  station observations instead: parameter 1 (hourly temperature) and 7 (hourly precipitation),
  `period/latest-day`, from the nearest *active* station within 40 km. If no station is close enough,
  the engine runs on the forecast alone and says so in the "why".
* **Caching and offline**: the last forecast and observations are stored as JSON in `CachedWeather`.
  The app always renders from that cache and refreshes when it is older than 3 h, or on pull-to-refresh.
* **Location**: the phone's location (coarse, one shot, 8 s timeout), then the saved preschool location,
  then Stockholm.

## The decision pipeline (ByltaEngine)

1. **Window selection** (`SignalAnalyzer`). Only the outdoor windows count (default 09–11 and 14–16,
   configurable). They are set by local wall-clock time, so they stay right on DST days (there is a test for this).
2. **Per-hour physics**
   * Stull wet-bulb temperature.
   * **P(liquid | precipitation)**: SMHI's frozen part (or the type code) pooled in log-odds with a
     logistic on wet-bulb temperature (centre +0.6 °C). The weights are below 1 because the sources overlap.
   * **P(this hour wets a child)** = P(precip) × intensity × (P(liquid) + P(snow) × snow wetness).
     Intensity uses the *conditional* amount, mean ÷ P(precip), so trace drizzle hardly counts.
     Wet snow above −0.5 °C counts at 60 % of rain.
   * Wind chill at **child height**: the 10 m wind × 0.7.
3. **Per window**: hours are combined into P(wet from above) as *correlated* events. One storm across
   three hours is not three independent risks. The ground gets a log-odds score from the last 24 h of rain,
   snow cover (48 h, or the manual "snow on the ground" setting), frost thawing, puddles and freezing.
   The result is one of **frozen/dry, snow-covered, slushy/wet or muddy**, plus an `icy` flag for refrozen puddles.
4. **Rules first**, as in the spec:
   * rain, sleet or a wet/slushy ground → lined rain gear + wool + fleece (unlined above +6 °C effective);
   * ≤ −2 °C, a dry/frozen ground, and snow or nothing falling → winter overall;
   * anything in between → **minimum expected discomfort**, and the other set always goes in the bag.
5. **The Bayesian part.** 10 scenarios = the child's offset × forecast error (5-point Gauss–Hermite over
   N(μ, √(σ²_child + 1²))) × whether the day turns wet (P(wet day)).
   * The pick is the outerwear with the lowest expected cost. The costs are in `RuleConfig`.
   * The **confidence** is the share of scenarios in which that outerwear is best. It is shown as a bar.
   * **Lunch change**: if winter overall in the morning plus rain gear after lunch saves ≥ 1 cost point,
     we suggest changing (frozen morning → thawing afternoon).
6. **Layers and accessories** come from the coldest effective temperature. Strong wind raises the
   mid layer one step and gives a thick hat.
7. **Owned clothes**: an item the family doesn't own is replaced by the next best one they have, with a reason.
8. **Reasons** are structured (`Reason`). `ReasonFormatter` renders them in Swedish or English, with
   Swedish number formatting ("−0,5 °C", "4,0 mm").

Every threshold and cost is in **`RuleConfig`** (one struct).

## Learning from feedback

* The feedback sources are **parent, teacher and child**. Each has its own reliability: comfort noise
  1.2 / 1.5 / 2.5 °C, weight 1 / 1 / 0.6.
* **Comfort** is an ordinal probit on a grid posterior (−8…+8 °C in 0.25 °C steps) over the child's learned offset θ.
  The latent comfort is u = margin + θ, where the margin is how generous the worn outfit was.
  "Too cold" makes small θ more likely, "too warm" large θ, and "just right" narrows the belief.
  We don't invent "+1.5 °C" observations.
* **Wetness** is a Beta-Binomial count of getting wet in the (non-waterproof) overall. Dry days count too,
  so the rate isn't inflated. The learned rate shifts that child's P(wet ground) in log-odds.
  Getting wet in rain gear twice flags the gear as possibly leaking.
* Several reports about one day are capped at a total weight of 1.5, because they aren't independent.
* **The feedback log is the source of truth.** `Learner.replay` rebuilds the belief from the prior every time,
  so deleting a mistaken report undoes it. The settings show each step: before → after, ± SD.

## Persistence (SwiftData)

| Model | What it holds |
|---|---|
| `ChildRecord` | name, age, the parent's own offset, owned items (JSON) |
| `DayRecord` | that day's `DayExposure` and `DaySignals` snapshot, per child |
| `FeedbackRecord` | child, day, source, answer, optional note |
| `CachedWeather` | the last forecast and observations (JSON) and where they were fetched |

Small settings (outdoor windows, preschool coordinates, snow on the ground) live in `UserDefaults`.

## Tests

`cd ByltaKit && swift test`: 54 tests.
* The spec's scenarios: wet snow at +0.5 °C, a frozen morning turning into a thawing afternoon, dry −1 °C with strong wind, rain at +3 °C after a cold night.
* Codex's review: trace drizzle vs a soaking burst, correlated rain hours, freezing rain, old snow
  with no recent precipitation, refreeze after rain (icy), missing fields, DST, custom windows, coarse 12 h steps.
* Child effects, owned items, borderline honesty, learning (direction, narrowing, source weights,
  daily cap, Beta-Binomial denominator, leak flag, replay/delete), formatter.
* SMHI: recorded snow1g/metobs fixtures (Stockholm, 2026-11-30), missing-value and −9 handling,
  nearest active station, HTTP errors, and the end-to-end fixture → engine path.

## Added after the MVP

* **All seasons.** Softshell, light jacket and no-jacket outerwear; sun hat, thin gloves, trainers and sandals;
  sunscreen and a water bottle. A new `mild` zone (effective temperature ≥ +5 °C) is decided by
  expected discomfort. Wet costs shrink as it gets warmer, and rain gear has a "doesn't breathe" cost.
  Sun = cloud cover ≤ 3 oktas in April–September.
* **Forecast blending** (`ForecastBlender`, `SourceSkill`). SMHI, Yr and Open-Meteo are blended per hour,
  with weights of 1/MSE against station observations, shrunk towards a prior. `temperatureSpread`
  (the SD of the mixture) widens the engine's scenarios.
* **Family sharing** (`FamilySync`). CKSyncEngine syncs a "Family" zone, which the owner shares with a
  zone-wide CKShare. Records: Child, Feedback (immutable), Day, Settings. Conflicts are last-writer-wins.
* **Widgets and Live Activity.** The app writes a pre-formatted `WidgetSnapshot` to the App Group
  `group.se.bylta.app.7R6QL53THM`. Widgets switch to tomorrow at 16:00. The morning Live Activity starts
  when the app is opened between 05:00 and 09:30 and goes stale at 09:30.

## Not built yet

* The morning summary notification (06:45) and the "How was today?" notification at 16:30, with actions per child
  (`UNNotificationCategory`), plus `BGAppRefreshTask` so widgets and notifications get fresh data without opening the app.
  A morning notification could also start the Live Activity.
* A UI for owned clothes (the model and engine already support them).
* A way to tune `RuleConfig` from the app.
