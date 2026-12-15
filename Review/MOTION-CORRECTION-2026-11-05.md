# Continuous motion correction — BattMan 1.2.1

The user correctly pointed out that 1.2 only looked animated in Sources. Balance/Meters relied on changes in measured values and Trend moved only when a sample arrived. That implementation did not meet the request for visibly distinct animations.

1.2.1 adds:
- Balance: moving chevrons in the signed battery bar, directed left for discharge and right for charging. Bar length and numeric power remain measurement-driven. Zero/unknown flow stops the chevrons.
- Meters: independently phased light sweeps inside the actual measured column heights; battery-out moves downward. Zero/unknown readings do not sweep. No random value changes.
- Trend: continuous horizontal motion tied to elapsed time. Its live window is now 60 seconds so movement is visible; the five-minute in-memory buffer remains. Only measured samples determine vertical values. History remains static between actual data/selection changes.
- Sources retains its curved directional traces.

Verification: optimized build and self-tests passed. Actual native view renders at two timestamps now differ for every active visualization. Identical data remains numerically stable. Each view renders identically at those timestamps when Reduce Motion is enabled, the animation toggle is off, or the popover is closed. Data-change checks passed. 80 native-rendered frames were encoded into `Review/motion-fix/animations.gif` to demonstrate the four views with explicitly illustrative readings. A render frame was visually inspected. This is not frame-time or energy profiling.

The 1.2.1 preview DMG remains ad-hoc signed and not notarized. Public distribution limitations are unchanged.
