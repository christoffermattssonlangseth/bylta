<p align="center">
  <img src="docs/logo/bylta-logo-light.svg" width="140" alt="Bylta logo: a beanie split between snow and rain">
</p>

<h1 align="center">Bylta</h1>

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

## It learns your kids 🧠

Some kids run warm and some freeze at +5. After pickup, tap one of 🥶 😊 🥵 💧 for each child, and **so can the preschool teachers and the kids themselves**:

- Each answer updates a **Bayesian estimate** of how warm or cold that child runs. A teacher who saw the whole day counts for more than *"I'm not cold!"* from a four-year-old.
- "Got wet" is tracked separately, with honest statistics where dry days count too. If a child keeps getting wet *in* rain gear, Bylta suggests checking the seams.
- Everything is **transparent**: the settings show each adjustment, before → after, with the uncertainty. Delete a mis-tap and the history recomputes.

No black box and no cloud account. It's simple statistics you can read.

## Built right

- **Open weather data**: SMHI `snow1g` and station observations, MET Norway (Yr) and Open-Meteo. All free.
- **Works offline**: the last forecast is cached, so the basement cloakroom with one bar of signal is fine.
- **Private by design**: your kids' profiles and feedback live on your phone (SwiftData), and only sync through your own iCloud if you share with the other parent.
- **Swedish first**, with English localisation.
- **No third-party dependencies**: SwiftUI, SwiftData, CoreLocation and Foundation only.
- **54 unit tests**: the rule engine is a pure Swift package, tested on the tricky cases such as wet snow at +0.5 °C, a frozen morning that thaws by afternoon, dry −1 °C in strong wind, rain at +3 °C after a cold night, refrozen puddles and DST days.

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

Every threshold lives in one struct, [`RuleConfig`](ByltaKit/Sources/ByltaEngine/RuleConfig.swift), for tuning.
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
