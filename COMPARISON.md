# BattMan comparison

- Original: `~/Applications/BattMan.app`. It remains configured to open at login.
- Comparison: `~/Applications/BattMan Compare.app`. Its menu-bar title includes “Preview”. Its settings are independent and notifications default to off; it is not configured to start at login.
- Backup of the original app and source: `Backups/pre-impeccable/`.

The comparison build clears values when a battery read fails or required fields are missing, shows when the data was read, labels calculated health as estimated, changes its power-flow explanation for battery discharge, restores keyboard focus, and provides more notification feedback. On a shorter display it presents diagnostics separately rather than shrinking the entire overview.

To rebuild the comparison version, run `./scripts-compare/build.sh`; its output is `build/BattMan Compare.app`. Run `build/BattMan Compare.app/Contents/MacOS/BattMan --self-test` to check representative battery-reading cases.

The preview includes three power-flow styles (Ribbons, Nodes, Balance), five visual themes (Midnight, Aurora, Ember, Glacier, Forest), and System/Light/Dark appearance in Settings → Display. The battery ring shows an estimated runtime using up to 60 seconds of battery-current samples while discharging; macOS’s estimate is shown separately when available. The estimate refreshes with the battery readings and is not a guarantee.

History is available in the app menu. It reads up to 30 days of available macOS battery power-log records in read-only mode and combines them with BattMan samples, which are recorded approximately once per minute while the preview is running in `~/Library/Application Support/BattMan Compare/battery-history.json`. The macOS log uses an undocumented schema and may be unavailable or change; BattMan falls back to its own samples. The chart can differ from System Settings, which uses 15-minute averages. It shows gaps when readings were not recorded. The preview is not currently configured to start at login.
