<p align="center">
  <img src="docs/logo/bylta-logo-light.svg" width="140" alt="Bylta logo: a beanie split between snow and rain">
</p>

<h1 align="center">Bylta</h1>

<p align="center"><a href="https://bylta.app">bylta.app</a></p>

<p align="center">
  <b>Galonbyxor eller vinteroverall? Bylta knows.</b><br>
  Know what your preschoolers should wear before you've had your coffee.
</p>

<p align="center">
  <img src="docs/images/today.png" width="320" alt="The Today screen: one card per child with outerwear, layers and pack list">
</p>

---

## The 07:15 problem

It's +1 °C. It snowed yesterday. The forecast says "sleet, maybe". The kids will be outside from nine to eleven and again after lunch. Is it the **lined rain gear** or the **winter overall**? Pick wrong and you get a soaked overall by ten, or a shivering four-year-old at pickup.

Weather apps tell you the temperature. **Bylta tells you what to put on your kids.**

> *"Bylta på"* (Swedish): to bundle someone up in warm clothes.

## What you get

**One card per child, every morning:**

- 🧥 **The outerwear call**: winter overall, lined rain gear or plain rain gear, with a confidence ring that's honest about borderline days.
- 🐑 **Layers and accessories**: wool base layer, fleece, thin or thick hat, the right mittens, the right boots.
- 🎒 **A pack list for the bag**: spare mittens, wool socks, a dry change, and "pack the other set" when the day could go either way.
- 🔁 **"Change after lunch"**: frozen at nine and slushy at two? It tells you to start in the overall and switch to rain gear.
- ✨ **"Why?" in plain Swedish**: *"Räkna med slask och blöt mark efter lunch (+1 °C): 4,0 mm regn senaste dygnet."*
- 🌙 **Tomorrow view**: lay the clothes out the night before.
- 📱 **Widgets** on the home and lock screen, plus a **morning Live Activity** in the Dynamic Island from breakfast to drop-off.
- 👨‍👩‍👧 **Shared family**: invite the other parent over iCloud. Same kids, same settings, one shared feedback log.
- 🌸 **All year round**: winter overalls in January, softshell in April, sun hat and sunscreen in July.

## Why it's smarter than a temperature chart

Bylta was built for the hard zone around 0 °C, where every other app gives up.

| Signal | What it does |
|---|---|
| **Wet-bulb temperature** (Stull 2011) | Tells snow from sleet from rain, because +1 °C in dry air can still be snow. |
| **Ground state** | Works out from the last 24 h of SMHI observations whether the yard is frozen, snow-covered, slushy or muddy. Sandpits included. |
| **Wind chill at child height** | Preschoolers are about a metre tall, not ten, so the 10 m wind is scaled down. |
| **Only the hours that matter** | Just the outdoor windows (09–11 and 14–16 by default, configurable). The night doesn't count. |
| **Three forecasts, blended** | SMHI, Yr (MET Norway) and Open-Meteo are merged hour by hour. The source that has best matched the measurements near you counts most, and when the sources disagree Bylta says so. |
| **Correlated rain hours** | One storm over three hours is one risk, not three, so you don't get rain gear for a passing shower. |

## Bayesian at heart 🧠

Every part of Bylta that learns is a Bayesian model, and every decision weighs all the uncertainty that's left. Nothing is a black box: the app's **Modellen** screen draws every posterior live.

```mermaid
flowchart LR
    subgraph Weather["🌦️ Weather"]
        S[SMHI] --> B
        Y[Yr] --> B
        O[Open-Meteo] --> B
        B["Blend<br/><i>Normal–Inverse-Gamma<br/>skill per source</i>"]
    end
    subgraph Family["👨‍👩‍👧 Your family"]
        D["Family effect δ"] --> T1["Child θ₁"]
        D --> T2["Child θ₂"]
        BO["Outfit limits β"]
        W["Wet calibration<br/>σ(a + b·logit p)"]
    end
    B --> X{{"Expected discomfort<br/>over the posterior"}}
    T1 --> X
    T2 --> X
    BO --> X
    W --> X
    X --> R["👕 Outfit + confidence"]
    F["😊 🥶 🥵 💧<br/>parent · teacher · child"] -.likelihood.-> T1
    F -.-> T2
    F -.-> BO
    F -.-> W
    M["SMHI station<br/>observations"] -.likelihood.-> B
```

| What is learned | Prior | Likelihood | Posterior |
|---|---|---|---|
| **How warm each child runs** | Your slider ± 1.5 °C | Ordered probit on 🥶 😊 🥵, with each reporter's own noise (teacher > parent > child) | Exact grid posterior |
| **The family effect**, shared by siblings | Normal(0, 1 °C) | All children's reports (hierarchical: θ_child = δ_family + ε) | A new sibling starts from what the others have taught the model |
| **Outfit limits**, e.g. "lined rain gear works down to 0 °C" | Normal(0, 1 °C) around the nominal limit | Reports given *while wearing* that outfit | Learned thresholds, with 80 % credible intervals |
| **Getting wet** | "Trust the weather model" (a = 0, b = 1) | 💧 vs dry days in non-waterproof clothes | Bayesian logistic calibration per child, with a credible band |
| **The last 24 hours at your spot** | Station error grows with distance (slowly for temperature, fast for showers) | Station measurements + a model hindcast at your exact coordinates | Precision-weighted fusion, e.g. temperature mostly from a station 15 km away, precipitation mostly from the model |
| **Each weather source's accuracy** | RMSE ≈ 1.3 °C | Hourly errors vs SMHI station measurements | Normal–Inverse-Gamma (conjugate), with forgetting so it tracks the season |

**The decision is Bayesian too.** Each morning Bylta integrates over the child's posterior, the blended forecast's predictive spread and the probability of a wet day. It then picks the outfit with the **lowest expected discomfort**. The confidence ring is the *posterior probability that this outfit is the best choice*, and "Varför?" shows the whole distribution:

```
Probability of being the best choice
Lined rain gear  ████████████░░░░  74 %
Winter overall   ████░░░░░░░░░░░░  24 %
Softshell        ░░░░░░░░░░░░░░░░   2 %
```

So when Yr and SMHI disagree, or you've only given three answers so far, Bylta knows it's less sure and packs the other set.

**What isn't learned (yet):** snow-vs-rain and the ground state are naive-Bayes log-odds models with hand-set likelihood ratios (the ground model is calibrated per child by the wetness layer). The base thresholds are in [`RuleConfig`](ByltaKit/Sources/ByltaEngine/RuleConfig.swift) as prior means.

## Built right

- **Open weather data**: SMHI `snow1g` and station observations, MET Norway (Yr) and Open-Meteo. All free.
- **Works offline**: the last forecast is cached, so the basement cloakroom with one bar of signal is fine.
- **Private by design**: your kids' profiles and feedback live on your phone (SwiftData), and only sync through your own iCloud if you share with the other parent.
- **Swedish first**, with English localisation.
- **No third-party dependencies**: SwiftUI, SwiftData, CoreLocation and Foundation only.
- **90 unit tests**: the rule engine is a pure Swift package, tested on the tricky cases such as wet snow at +0.5 °C, a frozen morning that thaws by afternoon, dry −1 °C in strong wind, rain at +3 °C after a cold night, refrozen puddles and DST days.

## Under the hood

```
Bylta/            SwiftUI app (iOS 17+; Liquid Glass on iOS 26+), family sync (CKSyncEngine)
ByltaWidgets/     Home/lock screen widgets and the morning Live Activity
Shared/           Snapshot model shared by the app and the widgets (App Group)
ByltaKit/
  ByltaEngine/    Rule engine, Bayesian learning, sv/en "why" texts (pure Swift)
  SMHIClient/     SMHI snow1g + metobs, Yr, Open-Meteo clients
docs/             ARCHITECTURE.md: the full design; logo/: editable SVG logos (light + dark)
scripts/          install-device.sh, render-icon.sh
```

Every threshold and prior lives in one struct, [`RuleConfig`](ByltaKit/Sources/ByltaEngine/RuleConfig.swift). The Bayesian learning is in [`FamilyModel`](ByltaKit/Sources/ByltaEngine/FamilyModel.swift), [`WetCalibration`](ByltaKit/Sources/ByltaEngine/Child.swift) and [`SourceSkill`](ByltaKit/Sources/ByltaEngine/Blending.swift).
The full design is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Try it

```bash
# Run the engine tests (about a second)
cd ByltaKit && swift test

# Open in Xcode 16+ and run on a simulator
open Bylta.xcodeproj

# Install on a paired iPhone over Wi-Fi
scripts/install-device.sh <device-udid>
```

---

<p align="center"><i>Made in Sweden, for every parent who has stood in the hallway at 07:15 holding two sets of outerwear.</i></p>
