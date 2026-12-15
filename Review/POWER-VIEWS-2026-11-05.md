# Power views and distribution — 2026-11-05

## Research translated into the implementation

- A time-series line chart answers when a measurement changes. BattMan now plots actual five-second measurements in its five-minute Trend view and longer-term measured power in History. It retains a zero line, shares the watt axis across series, distinguishes series by dashes and color, and does not interpolate across missing readings or sleep. Source: https://www.data-to-viz.com/graph/line.html
- Flow diagrams explain relationships. Sources keeps explicit adapter/battery/Mac nodes and directional movement. It does not claim a mathematically balanced Sankey allocation from independent sensor readings. Source: https://www.data-to-viz.com/graph/sankey.html
- The old six related effects became four task-specific views. Balance is a signed diverging battery meter; Meters compares three instantaneous readings on one scale. These two animate only on data changes, while Sources alone runs a continuous directional timeline. A temporal view does not invent activity from an oscillator.

## Implementation and checks

- Legacy choices migrate: Nodes/Sources → Sources, Ribbons → Meters, Pulse/Balance → Balance, Flow → Trend.
- Live power data remains in memory for five minutes; manual refresh is throttled to prevent sample bursts. Signed battery watts use measured current direction. Unavailable readings remain nil.
- New saved history includes optional measured adapter watts. Legacy JSON decodes without that field; absent historical values do not become fabricated readings.
- Chart reduction preserves first/last points and per-bucket extrema. Missing values and time gaps split paths before reduction.
- Built successfully. Existing self-tests plus signed-power, old-preference migration, live retention/throttling, legacy decoding, missing/sleep gaps and spike-preservation tests passed.
- Native render tests passed: Sources moves at fixed timestamps; Balance/Meters/Trend stay still without new data; all four respond to changed readings; reduced motion stays still. Rendered dashboard variants and settings were inspected visually.
- Tests of static end states are not frame-time profiling or a measurement of real energy cost. Only the current macOS version was available for validation.

## Distribution

The preview DMG is Apple silicon only and requires macOS 13+. No Developer ID signing identity was present. The app is ad-hoc signed; the DMG is not notarized. A normal public release needs Developer ID signing/notarization and a clean-Mac download/install check. No checkout, licensing or updater has been added. The package excludes user data and the local launch-at-login agent.

Apple distribution reference: https://developer.apple.com/macos/distribution


## Delivered

BattMan 1.2 (build 3) is installed and its replacement process was verified running. The build app was moved into Applications, leaving no extra unpacked build copy. A compressed 1.1 rollback is in `Backups/pre-power-views-2026-11-05/BattMan-1.1.zip`. The preview DMG passed `hdiutil verify`, was mounted read-only, and its version, signature, Applications shortcut and installation notes were verified before detaching. Its SHA-256 file passed verification. Live UI automation timed out after installation; native render tests remain the visual validation evidence.
