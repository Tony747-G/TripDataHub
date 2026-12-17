# Duo inner-calendar Dark Mode boundaries

Baseline: `23436f0c13e905666255ff6233a1a9ebec84d4e6`. Tier 1, styling only.

Only the expanded phone Roster opts into stronger Dark Mode boundaries. The shared iPad and
compact phone retain their prior rendering. Light Mode retains the original Divider and semantic
separator colors on every surface. No geometry, model, persistence or calendar arithmetic changes.

| Boundary | Dark neutral white level | Existing dimensions retained |
|---|---|---|
| Date columns | 0.42 | Native Divider width |
| Week rows / section outer edges | 0.46 | Existing Divider / one-point outer edges |
| Pay Period | 0.58 | Five points in regular Calendar, existing three-point compact path unchanged |
| Bid Period | 0.70 | Four points |

Native Dividers receive noninteractive color overlays; no frame, padding, spacing, row-height,
scroll-measurement or anchor changes are introduced. Period boundaries remain stronger than the
date/week grid and distinguishable from one another. Existing weekend backgrounds and Trip/event
colors are unchanged. Expanded phone split remains 40/60, range BP −3…+2; iPad remains 30/70,
BP −1…+2. Parent selection, semantic scroll restoration, fold and rotation ownership are unchanged.

Verification uses matched full-resolution native-display Before/After images in both inner poses
and appearances, at the same synthetic data/BP/scroll state, together with iPad comparison and
existing adaptive/Calendar continuity regressions. Confirm pixel dimensions and fresh native
geometry for every capture; retain mismatched captures separately as rejected evidence. Simulator
results do not establish physical panel contrast acceptance. Physical installation remains a
separate approval and must preserve existing application data.
