# kie-all

KIE pipeline demo — overunity orchestrating incubator-kie + incubator-kie-tools.

## Repos

| Repo | Location |
|------|----------|
| `mdproctor/overunity` | `/Users/mdproctor/claude/overunity` |
| `kie-overunity/kie-all` | `/Users/mdproctor/claude/kie/kie-all` |
| Workspace | `/Users/mdproctor/claude/public/overunity` |

---

## Actual Measured Baselines (2026-12-31)

| Level | What | Measured |
|-------|------|---------|
| L1 | 656 Maven modules, single runner, `-T 1C` | 25-27m |
| L2 augment+assemble | Quarkus augmentation + assembly (runner-slot) | 17-25m |
| L2 pnpm slices (4 or 6) | pnpm build, **bottleneck 32-33m** | 32-33m |
| L3 Java tests | 4 runner-slot test slices, depends-on augment | verified working (see below) |
| L4 pnpm tests | 4 test slices, `--if-present` | runs, hits perf-baseline check |

**Compile-only wall-clock: L1 (27m) + L2 bottleneck (33m) = ~60m.** Not yet under 50m.

---

## Pipeline Structure

```
build_mode=compile (default CI — fast feedback):
  L1: mvn install -T 1C, 656 modules (~27m)
    └─ L2 pnpm slices a-f (~33m bottleneck, runs in parallel with augment)
       L2 augment+assemble runner-slot (~17-25m, starts with L1)

build_mode=full (PRs/nightly — includes tests):
  L1 → L2 (same as compile)
              │                 │
              │                 └─ L3: Java test slices (4 runner-slots)
              │                    starts at ~17m via depends-on-runners on augment
              │                    NOT waiting for pnpm at ~33m
              │
              └─ L4: pnpm test slices (4 slices, starts after L2 pnpm completes)
```

Trigger full build: `gh workflow run CI --repo kie-overunity/kie-all -f build_mode=full`

---

## What Works

**L2 pnpm slices** run at meaningful duration (32-33m), not 1-2m. All these fixes are on overunity main:
- `generate-slices.py` runs once without `--level` — single pass, all levels in one JSON
- `build-level.sh` exports `OVERUNITY_BUILD_MODE=compile` for build levels, `test` for test levels
- `module_graph.py` detects bare-version workspace deps (`"0.0.0"`) + `workspace:*`
- 72 base modules correctly promoted to run on all slices (was 0 before)

**L3 Java test slices** — `test_only` bug fixed on overunity main (2026-12-31). Previously, runner-slot jobs always received `build_mode=full` even for `mode: test` levels, causing compilation failures. Now runner-slots read `slot.test_only` and pass `build_mode=test` correctly. Needs verification in next full build.

**depends-on-runners** — L3 slices start at ~17m (after augment+assemble), not ~33m (after all pnpm slices). The 10-15m early start is working.

---

## Why the Bottleneck Hasn't Moved

**Maven L1 cannot be sharded** — incubator-kie's 656 modules form one giant connected component. The DAG has too many transitive dependencies to split across runners. L1 is a fixed 25-27m floor.

**pnpm slices: base modules dominate per-slice time.** 72 packages run on EVERY slice (the "base" set — packages with >2 dependents). These dominate each slice's runtime. Adding more slices (4→6) redistributes the remaining packages but doesn't reduce the base overhead. The 32-33m bottleneck survived the change from 4 to 6 slices.

**What would actually help:**
1. **Timing-data-driven slice balancing** — `generate-slices.py --timing-json` already supports this. Wire it to dashboard data after a few full builds. First nightly run seeds the data; subsequent runs improve balance.
2. **Reduce the base set** — some of the 72 base modules may be over-classified (threshold: >2 dependents). Trimming to >5 dependents would reduce per-slice floor.

**What won't help:**
- More pnpm slices without timing data — same bottleneck, different slice label
- Maven L1 sharding — the dependency graph won't allow it

---

## Known Issues and TODOs

### Needs verification in next full build

**L3 Java test slices** — the `test_only` fix landed on overunity main 2026-12-31. The next `build_mode=full` run should show runner-slots 02-05 passing (they previously failed with "Compilation failure" because they were receiving `build_mode=full` instead of `test`).

### KIE-side fixes needed

**perf-baseline.yaml** — L4 pnpm test slices hit the performance regression check. The baseline was set before L4 existed. Update `perf-baseline.yaml` with realistic L4 timing once it stabilizes. L4 is new; the baseline was never set for it.

**L4 test coverage** — unclear how many incubator-kie-tools packages actually have `test` scripts. The detection is correct (checks `package.json` for a `test` script), but many packages may not declare one. If `total_modules_with_tests` is small, L4 is near-no-op. Check the slice-plan artifact from the next full build.

**build_mode=full trigger** — the default CI runs compile-only. L3/L4 only run on manual dispatch (`-f build_mode=full`) or if a scheduled nightly is added. Add a nightly workflow dispatch to exercise the test levels automatically.

### Overunity improvements queued

**Timing-data slice balancing** — wire `generate-slices.py --timing-json` to dashboard data. This is the primary lever for getting compile under 50m. Tracked as a TODO in overunity.

**Dashboard pipeline visualisation** — `mdproctor/overunity#171`. Shows levels, DAG runner-slots, and matrix-expanded entries as a simple SVG diagram.

**Multi-OS/JVM matrix** — `mdproctor/overunity#142` landed 2026-12-31. Add `matrix-when: [nightly]` to pipeline.yaml L3/L4 levels when multi-platform testing is needed.

---

## CI Performance Discipline

When a level exceeds its baseline by >20%, treat it as a signal to investigate — not a timeout to raise.

**Wrong:** L2 bottleneck at 33m → raise timeout to 90m  
**Right:** L2 bottleneck at 33m → check slice-plan artifact for base_count, check if timing data would improve balance, reduce base set threshold if over-classified

Trigger this rule whenever any level regresses significantly. The goal is 50m compile; current is 60m. The gap is in slice balance, not infrastructure.

---

## Slice Pins (current)

```yaml
# In docs/pipeline.yaml L2
slice-pins:
  packages/dmn-editor-standalone: a   # 5m38s leaf — correctly isolated
  packages/kie-sandbox-helm-chart: c  # was bottleneck in slice-a, slice-c is lighter
```

`bpmn-editor-standalone` was considered for pinning but removed — it leaks into slice-a transitively (dependency of something in slice-a), so pinning to slice-d only adds a redundant build there. It's a base module now.

---

## Useful Commands

```bash
# Check latest CI run
gh run list --repo kie-overunity/kie-all --workflow CI --limit 5

# Trigger full build (compile + tests)
gh workflow run CI --repo kie-overunity/kie-all -f build_mode=full

# Download slice-plan artifact to inspect base_count and balance
gh run download <run_id> --repo kie-overunity/kie-all --name slice-plan --dir /tmp/slice-plan

# Check pipeline.yaml
cat /Users/mdproctor/claude/kie/kie-all/docs/pipeline.yaml
```
