# BattMan code review and refinement — 2026-11-05

Reviewed the active `Sources/BattMan.swift` and `scripts/build.sh`, including acquisition/parsing, runtime estimates, history migration/persistence/merging, SQLite fallback, notification crossings, popover lifecycle, accessibility and motion. The older comparison and review working trees are historical snapshots, not the source of this build.

## Findings addressed

- **P2 — Nonfinite battery properties could trap or poison derived data.** Required readings now reject NaN/infinity; optional readings discard invalid values before integer conversion, power calculations or history encoding. Invalid cycle/capacity values are discarded. Actual zero-watt readings remain zero rather than appearing unavailable.
- **P2 — One missing macOS history table discarded the other valid table.** Summary and detailed queries now fail independently. Detailed samples supersede nearby summary samples, while summary points inside detailed-data gaps remain available. The same tested merge function prioritizes local samples. Concurrent history requests are coalesced.
- **P2 — Short screens shrank the whole interface.** The panel now keeps native text sizes and scrolls within the available height. Details retain a separate compact view on short screens. Warnings wrap instead of shrinking to one line.
- **P2 — App-name contrast depended on inherited appearance.** Header and panel foreground colors now explicitly follow the theme. Warning text uses light/dark semantic colors. Separators have a single, quieter stroke.
- **P3 — Node labels implied charging even when idle.** Idle battery nodes now say “Battery”; balance lanes do likewise. Zero-watt adapter/system lanes do not run an animation timeline.
- **P3 — Motion had a recurring dead interval and multiple simultaneous preview loops.** Shared Canvas traces have continuous tapered packets, direction markers and no blur filters. Only the selected preview animates; normal motion is capped at 60 fps, Low Power Mode at 30 fps. Existing hidden-panel and Reduce Motion gates remain active.

Runtime edge handling additionally rejects nonfinite input, avoids rounding a positive estimate to zero, removes samples from the future after a clock correction, and clears derived fields when discharge stops.

## Visual changes

Preserved the five themes and six visualization choices. Refined the charge typography and ring, increased estimate-label readability, reduced header clutter, moved the reading timestamp below the power diagram, improved node-label layout, and kept power amounts available with motion disabled. Ring changes use a bounded 600 ms transition; power traces carry direction continuously.

## Validation

- Optimized Apple-silicon build targeting macOS 13: passed on macOS 26.7.1.
- Ad-hoc signature verification: passed.
- Self-tests: parsing, missing/invalid/nonfinite readings, zero readings, runtime edge cases and reset, history serialization/merge/gap preservation, and actual temporary SQLite databases with summary-only, detailed-only and combined tables: passed.
- Read-only inspection of this Mac's power-log database: successful.
- Native offscreen render fixtures cover all themes, state variants, short layouts, settings and empty history. Light/dark dashboard, warning and compact-detail layouts inspected visually.
- Each of the six animations produces different images at two fixed timestamps. Each produces identical images at those timestamps with reduced motion enabled: passed via `scripts/check-rendered-previews.py`.

## Limits

Live UI automation initially timed out. After installation, the actual updated popover was inspected with live battery readings and Battery details was opened successfully. Menu interaction then timed out again, so full mouse/keyboard navigation, real popover repositioning, VoiceOver and frame-time profiling remain unverified. Native render checks exercise actual AppKit/SwiftUI layout, including menu buttons, segmented controls and scrolling containers. Older supported macOS versions were not available. The macOS power-log schema remains undocumented and may change; local history remains the fallback.

History is still encoded and written atomically on the main actor once per minute. A serial background persistence queue may be useful if profiling a full 30-day history shows a visible hitch; no measured hitch is claimed here.


## Installation

At the user's request, BattMan 1.1 (build 2) was installed at `~/Applications/BattMan.app` and restarted through its existing LaunchAgent. The installed executable matches the validated build, and its new process was verified running. The original app was moved to `Backups/pre-review-polish-2026-11-05/BattMan.app`. Existing preferences, battery history and login configuration were retained.
