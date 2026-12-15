# BattMan redesign: feature checklist

Branch `feature/redesign`, built on `feature/premium-popover` (which already contains energy mode and the popover arrow fix).

## Existing features, all kept

- Menu bar battery icon with level fill and charging bolt; percentage text (now one of three menu bar choices).
- Popover opens under the menu bar icon with the arrow pointing at it; height capped to the screen.
- Charge level, charging state ("Charging", "Fully charged", "Connected to power", "On battery").
- Runtime estimate from average battery current (up to 60 s), plus macOS's own estimate / time to full.
- Warnings: battery unavailable, battery low, battery draining while connected.
- Power readings: adapter input (with adapter rating), battery flow in/out, system draw; "Battery assisting" badge.
- Four power views: Sources, Balance, Meters, Trend, with motion that respects Reduce Motion, pauses when the panel is closed, and caps at 30 fps in Low Power Mode.
- Energy mode switch (Low Power / Automatic / High Power when supported) for the active power source.
- One-time energy mode helper ("Switch without a password: set up once…") and "Remove energy mode helper…" in the menu.
- Health, temperature, cycles.
- Battery details: voltage, current, cycle rating, remaining, full and design capacity; compact details page on short displays.
- History: 24 hours / 7 days / 30 days, Battery level and Power · W tabs, activity strip, hover inspection, merges macOS power log with BattMan samples, local storage up to 30 days.
- Settings → Display: five themes (Midnight, Aurora, Ember, Glacier, Forest), System / Light / Dark, animate power flow.
- Settings → Animation: illustrated chooser for the four power views.
- Settings → Notifications: low battery and charge reminder thresholds, sound, test notification, link to macOS notification settings.
- Menu: History, Settings, Refresh, Battery settings, Quit.
- Opens at login (launch agent), self-test, preview rendering, system-history inspection.

## New in the redesign

- New hero: the battery drawn as an upright cell filled with liquid up to the charge, with the level, status and runtime beside it. Low battery turns the liquid to the warning colour.
- Liquid animation in every state: the liquid pours in and sloshes when the panel opens, and sloshes when the level changes. Clicking the liquid sends a wave out from that spot (with rings below the surface) on top of the running motion, and waves bounce off the walls. Light bands drift through it. Charging: faster waves, rising bubbles and a pulsing bolt. On battery: specks sink slowly. Resting: slow drifting motes. All motion stops with Reduce Motion, when the panel closes or when animation is turned off.
- Notification thresholds (low battery and charge reminder) are marked on the cell when notifications are on.
- Power view switcher directly in the Power section (no need to go to Settings).
- Energy mode control with a sliding selection.
- Health, temperature and cycles each get a bar against their scale (design capacity, 15–45 °C, cycle rating).
- Battery details expand with an animation.
- Menu bar text option: Percent, Time (runtime on battery, time to full while charging) or Icon only. Migrates the old "Show percentage" setting.
- "Copy battery summary" in the menu (⇧⌘C) copies a plain-text summary of the current readings.
- Keyboard shortcuts in the panel: ⌘R refresh, ⌘Y history, ⌘, settings, ⌘Q quit, Esc closes Settings/History.
- Header shows where you are (BattMan / Settings / History) and a clear Done button.
- Recessed "well" surfaces instead of stacked raised cards; Settings and History use the same style.
- Coloured menu bar icon (can be turned off in Settings → Display): green while charging, orange on battery, red below 20 %, green and orange together when the battery helps the adapter.
- Two new themes from 2026's leading design languages: Liquid Glass (Apple: translucent glass layers with specular edges) and Expressive (Google's Material 3 Expressive: tonal colour, large rounded shapes). Seven themes in total.
- Fifth power view, Streams: a live Sankey diagram. Each measured route (adapter → battery, adapter → Mac, battery → Mac) is a ribbon whose width follows its watts, with travelling light, streaks and motes whose speed follows the watts; targets show their share in percent.
- Liquid Glass and Clear Glass are see-through: on macOS 26 they show the system glass popover with only a faint tint (none for Clear Glass), so content behind the panel shows through. They fall back to a solid panel with Reduce Transparency, on older macOS and in preview renders. Glass surfaces get a lens-like rim. Eight themes in total.
