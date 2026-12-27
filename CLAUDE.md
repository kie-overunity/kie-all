# kie-all

KIE pipeline demo — overunity orchestrating incubator-kie + incubator-kie-tools.

## CI Performance Discipline

**Known baseline** — full 4-level pipeline completes in ~50 min:

| Level | What | Baseline |
|-------|------|----------|
| L1 | 656 leaf Maven modules, single runner, `-am -T 1C` | ~15 min |
| L2 | 4 parallel pnpm slices, ~145 packages | <30 min |
| L3 | Quarkus augmentation | ~15 min |
| L4 | Assembly | ~10 min |

**Rule:** When a change causes any level to run significantly longer than its known baseline, treat it as a smell to investigate — not a parameter to tune. Raising a timeout is a patch, not a fix. Find and remove the root cause.

- **Wrong:** L2 times out at 30 min → raise timeout to 90 min
- **Right:** L2 times out at 30 min → investigate why it regressed, remove the cause

Trigger this rule whenever any level exceeds its known baseline by more than 20%.
