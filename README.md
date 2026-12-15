<p align="center"><img src="Assets/BattMan-icon.png" width="128" alt="BattMan icon"></p>

# BattMan

BattMan is a native macOS menu-bar app that shows what your Mac's battery and power supply are doing right now: charge level, where the watts are going (adapter, battery, Mac), battery health, CPU/GPU temperatures, the macOS thermal state and up to 30 days of history. It can also switch the macOS energy mode (Low Power / Automatic / High Power).

BattMan only reads. It never controls charging, and apart from the optional energy-mode switch it changes no system settings.

- Single-file SwiftUI + AppKit app: [`Sources/BattMan.swift`](Sources/BattMan.swift)
- Built with `swiftc` from a shell script. No Xcode project, no third-party dependencies.
- Current version: **1.2.1** (build 4), bundle id `app.battman.mac` (set in [`scripts/build.sh`](scripts/build.sh)).

<p align="center"><img src="docs/screenshots/dashboard.png" width="640" alt="BattMan panel in dark and light appearance"></p>

> **About this README.** Everything below is taken from the source code and scripts on this branch. Statements about real hardware come from measurements recorded during development and are marked with the date and machine. Anything that has not been checked is marked **unverified**.

---

## Contents

- [Screenshots](#screenshots)
- [Requirements](#requirements)
- [Build, install and run](#build-install-and-run)
- [The panel, view by view](#the-panel-view-by-view)
- [Settings](#settings)
- [History](#history)
- [Notifications](#notifications)
- [Energy mode](#energy-mode)
- [Where every number comes from](#where-every-number-comes-from)
- [Command-line options](#command-line-options)
- [Files BattMan reads and writes](#files-battman-reads-and-writes)
- [Known limits](#known-limits)
- [Distribution](#distribution)
- [Uninstall](#uninstall)
- [Repository layout](#repository-layout)
- [Download](#download)
- [License](#license)

---

## Screenshots

All images are rendered from the real SwiftUI views with `--render-previews` (build `6345a22`, 2026-12-15) using **illustrative example readings**, not measurements from a real Mac. Offscreen renders show the glass themes as solid panels, and the liquid battery cell stands still in them. For that reason there is no recording of the cell animation here.

**Power views in motion:** Sources, Streams, Balance and Meters (80 rendered frames, 4 s loop):

<p align="center"><img src="docs/screenshots/power-views.gif" width="740" alt="Animated Sources, Streams, Balance and Meters power views"></p>

**States:** on battery, battery assisting the adapter, thermal warning ("Throttling likely") and battery unavailable:

<p align="center"><img src="docs/screenshots/states.png" alt="Discharging, battery assisting, thermal throttling and unavailable states"></p>

**Trend view:** the last 60 seconds of readings:

<p align="center"><img src="docs/screenshots/trend-view.png" width="320" alt="Dashboard with the Trend power view"></p>

**Themes (dark):** Midnight, Liquid Glass, Clear Glass, Expressive (top row) and Aurora, Ember, Glacier, Forest (bottom row):

<p align="center"><img src="docs/screenshots/themes-dark.png" alt="All eight themes in dark appearance"></p>

**Themes (light):** Midnight, Aurora, Ember, Forest:

<p align="center"><img src="docs/screenshots/themes-light.png" alt="Four themes in light appearance"></p>

**Settings:** Display, Animation and Notifications:

<p align="center"><img src="docs/screenshots/settings.png" alt="Settings pages"></p>

**History and details:** Power · W history, an empty Battery level history, and the compact Battery details page used on short screens:

<p align="center"><img src="docs/screenshots/history-and-details.png" alt="History and battery details"></p>

To render them yourself, see [Command-line options](#command-line-options).

## Requirements

| | |
|---|---|
| Mac | Apple silicon only. The build targets `arm64-apple-macosx13.0`. |
| macOS | 13 or newer (`LSMinimumSystemVersion` 13.0). The see-through Liquid Glass and Clear Glass themes need macOS 26. Older systems get a solid panel. |
| To build | Apple Command Line Tools (`swiftc`, `codesign`). Install with `xcode-select --install`. |
| Battery | A Mac with a built-in battery (`AppleSmartBattery` in the IORegistry). On a desktop Mac the panel shows "Battery unavailable" (**unverified** on real desktop hardware). |

**Tested on:** MacBook Pro Mac16,5 (Apple M4 Max) running macOS 26.7.3 (thermal sensors, 2026-12-01) and macOS 27.2.1 build 26B131 (battery keys and power telemetry, 2026-12-14/15).
macOS 13–25 and other Apple silicon chips are **unverified**. The code still reads the older battery key layout, and the self-test checks that path with fixtures.

## Build, install and run

Clone and build:

```bash
git clone https://github.com/Klowborg/BattMan-macOS.git
cd BattMan-macOS
./scripts/build.sh
```

This compiles `Sources/BattMan.swift`, writes `Info.plist`, copies the icon and ad-hoc signs the result to `build/BattMan.app`.

Check the build:

```bash
build/BattMan.app/Contents/MacOS/BattMan --self-test
```

Run it without installing:

```bash
open build/BattMan.app
```

Build and install into `~/Applications` (this quits a running BattMan, replaces `~/Applications/BattMan.app`, registers it with Launch Services and opens it):

```bash
./scripts/install.sh
```

BattMan has no Dock icon (`LSUIElement`). Click the battery icon in the menu bar to open the panel.

**Open at login.** `install.sh` installs into the path that a LaunchAgent at `~/Library/LaunchAgents/app.battman.launch.plist` opens at login. That plist is **not** in this repository and no script creates it. On the development Mac it already exists. On another Mac, add BattMan in System Settings → General → Login Items, or create your own LaunchAgent.

**Signing.** The app is ad-hoc signed and not notarized. A copy downloaded through a browser may be blocked by Gatekeeper. See [Distribution](#distribution).

## The panel, view by view

The panel opens under the menu-bar icon, with the arrow pointing at it. It is at most 400 pt wide, and its height is capped to the screen. Short screens scroll instead of shrinking the text. The header shows where you are (BattMan / Settings / History), and in Settings and History a **Done** button (or Esc) takes you back.

### Menu-bar icon

- A battery outline whose fill follows the charge level. A bolt appears while charging.
- Text next to it (Settings → Display → Menu bar): **Percent** (`72%`), **Time** (`h:mm`: runtime at current draw on battery, time to full while charging) or **Icon** only.
- **Colour menu-bar icon** (on by default): green while charging, orange on battery, red at or below 20 % on battery, green and orange together when the battery helps the adapter. Off gives a monochrome template icon.

### Battery cell (top of the panel)

- An upright battery cell filled with liquid up to the charge level, with the big percentage, the status and a runtime beside it.
- Status is one of: *Charging*, *Fully charged* (connected at 100 %), *Connected to power*, *On battery*, *Battery unavailable*.
- Runtime: **"at current draw"** is BattMan's own estimate (see [Runtime estimate](#runtime-estimate)). When it is shown, the macOS estimate appears underneath ("macOS: about …"). Otherwise the line shows macOS's own *until full* or *macOS estimate*.
- The liquid turns to the warning colour when the battery is at or below 20 % and unplugged.
- Motion: the liquid pours in and settles when the panel opens, and sloshes when the level changes. Clicking the liquid sends a wave from that spot. Bands of light drift through it. While charging, bubbles rise and the bolt pulses. On battery, specks sink. At rest, slow motes drift.
- If notifications are on, the low-battery and charge-reminder thresholds are marked on the cell.
- All motion stops with macOS Reduce Motion, when the panel is closed, or when **Animate power flow** is off.

### Warnings

A banner appears under the cell when:

- battery readings are unavailable,
- the battery is at or below 20 % and unplugged,
- the battery is discharging (current below −50 mA) while the adapter is connected,
- macOS reports the thermal state *serious* ("macOS may limit performance to cool down") or *critical* ("macOS is limiting performance to cool down").

### Power

Three live readings, refreshed every 5 seconds:

| Reading | Meaning |
|---|---|
| **Adapter** | Watts entering the Mac from the power adapter. The subtitle shows the adapter's *rated* watts, which is a specification and not live output. Shows "Unplugged" without an adapter. |
| **Battery** | Battery power. Labelled *To battery* while charging, *From battery* while discharging, *Battery* when idle. |
| **Mac** | System draw: what the Mac itself is using. |

A **Battery assisting** badge appears when the adapter is connected but the battery is still discharging.

Under the readings is one of five power views. Switch between them with the small icons in the Power header or in Settings → Animation:

| View | Question it answers | What it draws |
|---|---|---|
| **Sources** | Where is the power going? | Adapter, battery and Mac as nodes, with curved routes adapter → Mac, battery → Mac and adapter → battery. Light travels along the active routes, and its intensity scales with watts up to 80 W. |
| **Streams** | How is the power shared out? | A live Sankey diagram. Each route is a ribbon whose width follows its watts. When there is more than one target, each shows its share in percent. "No power is flowing" when nothing moves. |
| **Balance** | Is the battery gaining or supplying power? | A signed bar centred on 0 W: right is *in* (charging), left is *out* (supplying the Mac). The scale rounds up in 20 W steps. Chevrons show direction. |
| **Meters** | How large are the three measured readings? | Three columns (Adapter, Battery, Mac) on one shared scale. Moving light marks active columns without changing their height. |
| **Trend** | When did power use rise or fall? | The last 60 seconds of 5-second readings for Mac, adapter and signed battery power. Lines differ by colour and dash pattern. Hover to inspect a reading. |

Motion respects Reduce Motion, pauses when the panel is closed, and runs at up to 60 fps (30 fps in Low Power Mode). Trend scrolls at up to 30 fps.

### Energy mode switch

A three-way switch: **Low Power / Automatic / High Power**. High Power only appears if the Mac supports it. See [Energy mode](#energy-mode) for how it works.

### Vitals

| Vital | Value | Bar |
|---|---|---|
| **Health · estimated** | Full-charge capacity ÷ design capacity, in % | 0–100 %. Warning colour below 80 %. |
| **Battery temp** | Battery temperature in °C | 15–45 °C. Warning colour above 40 °C. |
| **Cycles** | Cycle count | Against the battery's cycle rating. Warning colour above 80 % of the rating. |

### Thermals

- **CPU** and **GPU**: the average of the readable die sensors from the SMC. Hover the row to see the sensor count and the hottest sensor.
- **Throttling**: the macOS thermal state, shown as *Normal*, *Elevated*, *Throttling likely* or *Throttling*. When macOS reports it, the thermal pressure level (Nominal, Moderate, Heavy, Trapping, Sleeping) is added on hover.
- Temperatures are read every 5 seconds and again whenever macOS changes the thermal state.

### Battery details

Click **Battery details** to expand: Voltage, Current (signed mA), Cycle rating, Remaining, Full capacity, Design capacity (mAh). On screens shorter than 750 pt, details open as their own page with an *Overview* back button.

### Menu (⋯) and keyboard shortcuts

| Menu item | Shortcut |
|---|---|
| History… | ⌘Y |
| Settings… | ⌘, |
| Refresh | ⌘R |
| Copy battery summary | ⇧⌘C |
| Battery settings… (opens System Settings → Battery) | – |
| Remove energy mode helper… (only when installed) | – |
| Quit BattMan | ⌘Q |

**Copy battery summary** puts a plain-text summary on the clipboard: charge and status, both runtime estimates, adapter/battery/Mac watts, health, cycles, battery temperature, capacities, energy mode, CPU/GPU temperatures and thermal state.

## Settings

**Display**
- *Visual theme*: Midnight (default), Liquid Glass, Clear Glass, Expressive, Aurora, Ember, Glacier, Forest. Each has its own colours, corner radius and font design. Liquid Glass and Clear Glass are see-through on macOS 26. They fall back to a solid panel with Reduce Transparency, on older macOS and in preview renders.
- *Appearance*: System / Light / Dark.
- *Animate power flow*: on by default.
- *Menu bar*: Percent / Time / Icon. This replaces the older "Show percentage" switch, and the old value is migrated.
- *Colour menu bar icon*: on by default.

**Animation**: an illustrated chooser for the five power views, drawn with example readings.

**Notifications**: see [Notifications](#notifications).

## History

Open with ⌘Y or the menu. Choose **24 hours / 7 days / 30 days** and **Battery level / Power · W**.

- **Battery level**: the charge line plus an activity strip of 96 time buckets, each coloured by the predominant sampled state (charging, discharging, mixed/unknown). Gaps longer than 150 s (900 s for macOS summary records) are left as gaps, not bridged.
- **Power · W**: adapter, signed battery and Mac watts over the period, with hover inspection. Older records can lack some series.

Data comes from two sources, merged:

1. **BattMan's own samples**: one per minute while BattMan runs, kept for 30 days in `~/Library/Application Support/BattMan/battery-history.json`.
2. **The macOS power log** (read-only): `/var/db/powerlog/Library/BatteryLife/CurrentPowerlog.PLSQL`, tables `PLBatteryAgent_EventBackward_Battery` (detailed) and `PLBatteryAgent_EventBackward_BatteryUI` (summary). The schema is undocumented by Apple. If the database can't be read, BattMan shows only its own samples and says so. Whether a given macOS version lets an unsandboxed app read this file without Full Disk Access is **unverified**.

Values can differ from System Settings, which shows 15-minute averages.

## Notifications

Off by default. Settings → Notifications:

- **Low battery**: when the level drops to or below the threshold while unplugged (5–50 %, default 20 %).
- **Charge reminder**: when the level reaches the threshold while connected (50–100 %, default 80 %). It is only a reminder, and BattMan does not stop charging.
- **Play notification sound** and **Test notification**.
- If macOS blocks BattMan's notifications, a link opens System Settings → Notifications.

Alerts fire only when a threshold is *crossed* between two readings while BattMan is running.

## Energy mode

BattMan reads the energy mode with `pmset` and changes it **for the active power source only** (battery or adapter), the same way System Settings does:

- Reads: `pmset -g`, `pmset -g cap`, `pmset -g ps`.
- Newer macOS uses one key: `pmset -b|-c powermode 0|1|2` (0 Automatic, 1 Low Power, 2 High Power). Older macOS uses `lowpowermode` / `highpowermode`. BattMan handles both.
- Changing it needs root. Without the helper, macOS asks for an administrator password each time.

**Optional helper ("Switch without a password: set up once…").** After one administrator prompt, BattMan writes `/etc/sudoers.d/battman-energy-mode`. The file lets only your user run exactly the 16 `pmset` energy-mode commands BattMan can issue, without a password. Nothing else gains root. The rule is validated with `visudo -cf` before it is installed with mode 0440, owned by root:wheel. Remove it from the ⋯ menu (**Remove energy mode helper…**) or with:

```bash
sudo rm /etc/sudoers.d/battman-energy-mode
```

## Where every number comes from

BattMan polls every **5 seconds**, plus once on wake from sleep and whenever the panel opens.

### Battery: IORegistry `AppleSmartBattery`

BattMan reads the properties of the `AppleSmartBattery` service and, if present, its first `AppleSmartBatteryPack` child (new in macOS 27). For capacities, cycle counts and temperature, the first valid value wins, in this order: top level → `BatteryData` → the pack's `BatteryData`. That way, the same build works on the old and the macOS 27 layout.

| Shown as | Key(s) | Notes |
|---|---|---|
| Charge % | `CurrentCapacity` / `MaxCapacity` | Required. Without these (or with invalid values) the battery shows as unavailable. |
| Connected / charging | `ExternalConnected`, `IsCharging` | Required. |
| Cycles | `CycleCount` | |
| Cycle rating | `DesignCycleCount9C` | |
| Remaining capacity | `AppleRawCurrentCapacity` | macOS 27: only in `BatteryData`. |
| Full capacity | `AppleRawMaxCapacity` | macOS 27: only in `BatteryData`. |
| Design capacity | `DesignCapacity` | macOS 27: only in `BatteryData`. |
| Health | `AppleRawMaxCapacity ÷ DesignCapacity` | Calculated, hence "estimated". |
| Battery temperature | `Temperature` (0.01 °C) | macOS 27: only in `AppleSmartBatteryPack` → `BatteryData`. |
| Voltage | `Voltage` (mV) | Top level only. |
| Current | `Amperage` (mA, signed) | Above +50 mA counts as charging, below −50 mA as discharging. |
| Battery watts | `abs(Amperage × Voltage)` | Shown signed: + into the battery, − out of it. |
| Mac draw | before macOS 27: `BatteryData.SystemPower` (W) · macOS 27: `PowerTelemetryData.SystemLoad` (mW) | See [Known limits](#known-limits). |
| Adapter input | before macOS 27: `BatteryData.AdapterPower` (W) · macOS 27: `PowerTelemetryData.SystemPowerIn` (mW) | Only while connected. |
| Adapter rating | `AdapterDetails.Watts` | A specification, not a measurement. |
| macOS time estimate | `AvgTimeToFull` (charging) / `AvgTimeToEmpty` (unplugged) | Minutes. Ignored if 0 or ≥ 6000, and when connected but not charging. |

`PowerTelemetryData` values that `ioreg` reports as huge unsigned numbers are negative values wrapped to UInt64. BattMan reads them back as signed Int64. Telemetry outside 0–500 W is treated as missing.

To see the raw values yourself:

```bash
ioreg -rn AppleSmartBattery
```

### Runtime estimate

When the battery current is below −50 mA, BattMan averages the discharge current over the last 60 seconds and computes `remaining mAh ÷ average mA × 60` minutes, capped at 7 days. As soon as the battery stops discharging, the estimate clears. macOS's own estimate is shown separately. Both change with workload.

### CPU / GPU temperature: AppleSMC

BattMan opens the `AppleSMC` IOKit user client (read-only, no `sudo` needed on the test Mac). At start it walks every SMC key and keeps the 4-byte `flt ` keys whose names start with:

- `Tp` or `Te` → CPU
- `Tg` → GPU

Values outside 20–125 °C are ignored, because powered-down cores report values such as −4, 0 or 1.9 °C. CPU and GPU are the mean of the remaining sensors, and the hottest sensor is kept for the tooltip.

These key names are **undocumented by Apple**. They were verified on an M4 Max (Mac16,5) on 2026-12-01: a CPU-only load raised the `Tp*`/`Te*` keys, and a GPU-only (Metal) load raised the `Tg*` keys. Other chips may name their sensors differently, in which case BattMan shows "—" instead of guessing.

### Throttling: public macOS APIs only

- `ProcessInfo.thermalState`: nominal → *Normal*, fair → *Elevated*, serious → *Throttling likely*, critical → *Throttling*.
- The `com.apple.system.thermalpressurelevel` notify(3) value: 0 Nominal, 1 Moderate, 2 Heavy, 3 Trapping, 4 Sleeping.

macOS does not give apps a "throttled by N %" figure on Apple silicon, so BattMan shows the state, not a percentage.

## Command-line options

Run them on the binary inside the app bundle:

```bash
build/BattMan.app/Contents/MacOS/BattMan --self-test
```

| Option | What it does |
|---|---|
| `--self-test` | Runs the built-in checks and exits. Covers: battery parsing (valid, missing, invalid, NaN/∞ values, measured zero vs unknown), the pre-27 and macOS 27.2 IORegistry layouts (including wrapped negative telemetry and key priority), the runtime estimate, history JSON round-trip and legacy decoding, the macOS power-log reader against a temporary SQLite fixture, history merging, chart gaps and spike preservation, power-view style migration, energy-mode parsing (modern and legacy `pmset`), the helper command list and sudoers rule, and the thermal sensor families, plausibility filter and averaging. It prints three `… checks passed` lines. Any failure stops with a `fatalError` naming the check. |
| `--inspect-battery` | Reads the live `AppleSmartBattery` (and pack) once and prints what BattMan parses: level, connected, charging, cycles, capacities, health, temperature, voltage, current, battery W, adapter input, adapter rating, Mac draw, minutes. |
| `--inspect-thermal` | Samples the SMC once and prints the CPU/GPU mean, hottest and sensor count, the thermal state and the thermal pressure. |
| `--inspect-system-history` | Read-only check of the macOS power log. Prints only a sample count and a status, never the records. |
| `--render-previews <dir>` | Renders the real SwiftUI views offscreen into PNGs using illustrative readings: dashboard light/dark, settings pages, history, thermal throttling, unavailable/discharging/assisting states, short-screen layouts, all eight themes in light and dark, and several frames of every power view (moving, Reduce Motion, panel hidden, animation off, changed reading). It does not sample the battery, write preferences or history, or ask for notification permission. |
| `--render-previews <dir> --motion-frames` | Renders 80 frames (4 seconds at 20 fps) of a sheet with the Sources, Streams, Balance and Meters views instead. Trend is not on that sheet. |
| `--preview` | Starts normally and opens the panel after one second. |

Check a preview render:

```bash
build/BattMan.app/Contents/MacOS/BattMan --render-previews /tmp/battman-previews
python3 scripts/check-rendered-previews.py /tmp/battman-previews
```

The script checks that each of the five views moves with motion on, stands still with Reduce Motion, with the panel hidden and with animation off, responds to a changed reading, and that all five views render differently. The normal-motion comparison assumes macOS Reduce Motion is off.

## Files BattMan reads and writes

| Path | Access | Purpose |
|---|---|---|
| IORegistry `AppleSmartBattery`, `AppleSmartBatteryPack` | read | Battery and power readings |
| IOKit `AppleSMC` | read | CPU/GPU temperatures |
| `/var/db/powerlog/Library/BatteryLife/CurrentPowerlog.PLSQL` | read-only | macOS battery history |
| `~/Library/Application Support/BattMan/battery-history.json` | read/write | BattMan's own history (30 days). On first launch it is copied from `~/Library/Application Support/BattMan Compare/` if that exists. |
| `~/Library/Preferences/app.battman.mac.plist` (UserDefaults) | read/write | Settings |
| `/etc/sudoers.d/battman-energy-mode` | written only on request | Optional energy-mode helper |
| `/usr/bin/pmset` | run | Read/set energy mode |

BattMan makes no network connections (there is no networking code in the source).

## Known limits

- **Mac draw on macOS 27** comes from `PowerTelemetryData.SystemLoad`. It was measured on macOS 27.2.1 (2026-12-15) to match the Mac's draw **on battery** (= |`BatteryPower`|) and **on the adapter with a full, non-charging battery** (= `SystemPowerIn`). The case **adapter connected while charging** has not been measured yet, so Mac draw (and the Sources/Streams split) may be off while charging. This is **unverified**.
- **Mac draw and adapter input depend on the adapter state.** Adapter input is only shown while connected. On macOS 27, `BatteryData.SystemPower` and `AdapterPower` no longer exist, and BattMan falls back to telemetry.
- **The battery gauge updates slowly.** BattMan polls every 5 s, but on the test Mac the battery's own capacity and current values were observed to change only about once a minute. Readings can therefore lag behind sudden load changes.
- **Health is an estimate**: full-charge ÷ design capacity as reported by the battery. It may differ from the "Maximum Capacity" shown in System Settings (**unverified**).
- **SMC thermal keys are undocumented** and only verified on M4 Max. Other chips may show "—".
- **The macOS power log** uses an undocumented schema that can change or be unreadable. BattMan then falls back to its own samples.
- **History only grows while BattMan runs.** Gaps are shown as gaps.
- **Notifications** fire only while BattMan is running, and only when a threshold is crossed.
- **Not notarized.** The app is ad-hoc signed only (see below).
- **Wording leftovers in the UI**: Settings → Animation is titled "Four ways to understand power", and the Display hint names four views, but there are five (Streams was added later).

## Distribution

```bash
./scripts/build.sh
build/BattMan.app/Contents/MacOS/BattMan --self-test
./scripts/package-dmg.sh
```

`package-dmg.sh` verifies the signature and creates `dist/BattMan-<version>-arm64-preview.dmg` with the app, an Applications shortcut and [`distribution/Read Me.txt`](distribution/Read%20Me.txt), plus a `.sha256` file. It refuses to overwrite an existing DMG and uploads nothing. The DMG contains no personal history, settings or LaunchAgent.

The preview is ad-hoc signed and **not notarized**. The steps for a public release (Developer ID, hardened runtime, notarization, stapling) are in [`distribution/DISTRIBUTION.md`](distribution/DISTRIBUTION.md).

## Uninstall

```bash
osascript -e 'quit app id "app.battman.mac"'
rm -rf ~/Applications/BattMan.app
rm -rf ~/Library/Application\ Support/BattMan
defaults delete app.battman.mac
sudo rm -f /etc/sudoers.d/battman-energy-mode
```

If you created a LaunchAgent for login, delete it too (on the development Mac: `~/Library/LaunchAgents/app.battman.launch.plist`).

## Repository layout

| Path | Contents |
|---|---|
| `Sources/BattMan.swift` | The whole app: readers, model, views, menu-bar item, command-line options, self-test. |
| `scripts/build.sh` | Builds and ad-hoc signs `build/BattMan.app`. |
| `scripts/install.sh` | Builds and installs to `~/Applications/BattMan.app`, then opens it. |
| `scripts/package-dmg.sh` | Packages a preview DMG into `dist/`. |
| `scripts/check-rendered-previews.py` | Checks `--render-previews` output. |
| `Assets/` | App icon (`BattMan-icon.png`, `BattMan.icns`, iconset). |
| `FEATURES.md` | Feature checklist for the redesign. |
| `distribution/` | DMG read-me and the release/notarization notes. |
| `docs/screenshots/` | README screenshots and GIF rendered with `--render-previews` (illustrative readings). |
| `Review/` | Code-review and design notes from 2026-11-05. PNG/GIF files under `Review/` are git-ignored. |
| `Sources-compare/`, `scripts-compare/`, `COMPARISON.md` | An older "BattMan Compare" preview build kept for comparison. Builds `build/BattMan Compare.app`. |

## Download

**[⬇ Download the latest BattMan release](https://github.com/Klowborg/BattMan-macOS/releases/latest)**

Each release has a `BattMan-<version>-arm64-preview.dmg` and a matching `.sha256` file. Both are built with `./scripts/package-dmg.sh` (see [Distribution](#distribution)).

- **Apple silicon and macOS 13 or newer only.**
- The DMG is an ad-hoc signed preview and **not notarized**. macOS will block it the first time you open it. Open it anyway like this ([Apple's guide](https://support.apple.com/en-gb/guide/mac-help/mh40616/mac)):
  1. Try to open BattMan once.
  2. Go to System Settings → Privacy & Security, scroll to Security and click **Open Anyway**. The button only appears for about an hour after the attempt.
  3. Enter your password.

  After that, BattMan opens normally.
- To check the download:

  ```bash
  shasum -a 256 -c BattMan-*-arm64-preview.dmg.sha256
  ```

If no release is listed yet, build from source as described in [Build, install and run](#build-install-and-run).

## License

BattMan is released under the [MIT License](LICENSE).
