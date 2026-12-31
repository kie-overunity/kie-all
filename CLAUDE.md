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
| L1 | 656 Maven modules, single runner, `-T 1C` | 19-27m |
| L2 augment+assemble | Quarkus augmentation, **scoped to 60 modules** | ~10m (projected, was 22m at full reactor) |
| L2 pnpm slices (6) | pnpm build, **working slicing** | 14-18m |
| L3 Java tests | 4 runner-slot test slices, depends-on augment | verified working |
| L4 pnpm tests | 4 test slices, `--if-present` | runs, hits perf-baseline check |

**Compile-only wall-clock (projected): L1 (25m) + L2 (18m) + Finalize (4m) = ~47m.**

---

## Pipeline Structure

```
build_mode=compile (default CI — fast feedback):
  L1: mvn install -T 1C, 656 modules (~25m)
    └─ L2 pnpm slices a-f (14-18m, runs in parallel with augment)
       L2 augment+assemble (~10m, scoped to 60 Quarkus modules)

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

**L2 pnpm slices** — working slicing (14-18m per slice, was 33m when broken). Key fixes:
- overunity #172: `$BUILD_EXTRA` passed to custom build-cmd (filter flags were silently dropped)
- `build-kie-tools.sh` uses `OVERUNITY_SLICE_MODE` env var (not `$*` parsing)
- `slice-excludes: ["@kie-tools-core/envelope-bus"]` in pipeline.yaml — overunity applies exclusion automatically
- 71 base modules correctly promoted to run on all slices (envelope-bus excluded via slice-excludes)
- pnpm slices skip m2 artifact upload (overunity #176 — they don't produce Maven artifacts)

**L2 augment-assemble** — scoped to ~60 modules with `quarkus-maven-plugin` via `-pl`. L1 already compiled all 656 modules; augment only re-builds the ones needing Quarkus augmentation.

**L3 Java test slices** — `test_only` bug fixed on overunity main (2026-12-31). Runner-slots correctly receive `build_mode=test`.

**depends-on-runners** — L3 slices start at ~17m (after augment+assemble), not ~33m (after all pnpm slices). The 10-15m early start is working.

**Finalize** — `snapshot-artifact: false` in overunity.yaml skips the duplicate 4.7GB upload (~5m saved). Warm cache still saves normally.

---

## Performance History

**Previous bottleneck (before 2026-12-31 fixes):** 33m — caused by broken pnpm slicing. All 6 slices built all 145 packages identically. The 23-33m variance was runner speed noise, not workload differences. Root cause: `build-level.sh` custom build-cmd path dropped `$BUILD_EXTRA` (overunity #172).

**Current state:** pnpm slicing works correctly (14-18m). Augment-assemble scoped to 60 Quarkus modules (was 22m at full reactor). Finalize snapshot artifact upload disabled (5m saved).

**Maven L1 cannot be sharded** — incubator-kie's 656 modules form one giant connected component. L1 is a fixed 19-27m floor.

**Future optimization levers:**
1. **Timing-data-driven slice balancing** — `generate-slices.py --timing-json` already supports this. Per-package timing data was extracted during debugging and can seed the balancer.
2. **Per-slice base closure** — analysis showed slices need 37-68 of the 72 base modules, not all 72. Implementing per-slice base filtering could save 2-5m off the pnpm bottleneck.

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
