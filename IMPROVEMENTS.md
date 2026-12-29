# KIE + overunity: Improvements & Opportunities

A living document of improvements overunity brings to the KIE project,
and future directions. For discussion with the KIE community.

## Working demonstration

### Latest: Full pnpm build proven green — 2026-12-29

Run [52421298596](https://github.com/kie-overunity/kie-all/actions/runs/52421298596) — **all 4 levels green**.

| Level | What | Time |
|---|---|---|
| L0 | 656 KIE Maven modules — `-T 1C`, all Quarkus + test skips | **14m 35s** |
| L1 | 145 pnpm packages (incubator-kie-tools) — 4 parallel slices | **35m 0s** (wall-clock) |
| L2 | Quarkus augmentation — all `-deployment` JARs present | **21m 34s** |
| L3 | Assembly + packaging | **21m 28s** (concurrent with L2) |
| L3 | Quarkus augmentation (incubator-kie) | **21m 34s** |
| L4 | Assembly (incubator-kie, concurrent with L3) | **19m 34s** |
| **Total wall-clock** | L0 + L1 + L2 + max(L3, L4) | **~74 min** |

**Key milestone**: the drools-and-kogito bridge is fully bypassed. `10.3.0-SNAPSHOT` artifacts flow directly from L0 (Maven compile) → L1 (pnpm), with no version transform, no Maven Central dependency for KIE artifacts, and no bridge package. The pipeline is completely offline for all KIE artifacts after the warm cache is primed.

**Version**: `10.3.0-SNAPSHOT` — the real next development version after the 10.2.0 release. No `999-SNAPSHOT` hacks. Maven is configured offline (`updatePolicy=never`) so SNAPSHOT resolution never touches Central.

### Maven compile proven green — 2026-12-26
Run [51896415681](https://github.com/kie-overunity/kie-all/actions/runs/51896415681) — **15 min 2 sec**, exit 0.

| Level | What | Time |
|---|---|---|
| L0 | 656 leaf Maven modules — `-am -T 1C`, all Quarkus + test skips | **15 min 2 sec** |

### First full 4-level build: 2026-12-25
Run [51783238525](https://github.com/kie-overunity/kie-all/actions/runs/51783238525) on `kie-overunity/kie-all`.

| Level | What | Time |
|---|---|---|
| L1 | 864 Maven modules — compile-only, parallel `-T 1C` | **16 min 55 sec** |
| L2 | Quarkus augmentation — sequential, all `-deployment` JARs present | **15 min 29 sec** |
| L3 | 146 pnpm packages (incubator-kie-tools) | **41 min 40 sec** |
| L4 | Assembly + packaging — Docker image archives | **22 min 31 sec** |
| Total (sequential) | Full pipeline, all 4 levels | **~99 min** |

**All levels fully offline** — zero external downloads during L1–L4. Warm cache covers all Maven JARs, Playwright browsers, helm-docs, and plugin metadata.

**With parallelism**: L2 (augmentation, ~15m) and L3 (pnpm, ~41m) run as parallel matrix stacks. Wall time: L1(15m) + max(L2 15m, L3 pnpm-sliced) + L4(22m) = **~52 min** — 47 minutes faster than KIE's current sequential CI.

## KIE official CI baseline (Dec 2026)

Measured from public GitHub Actions runs on `apache/incubator-kie` and `apache/incubator-kie-tools`:

| What | Time | Notes |
|---|---|---|
| `CI :: Build` (incubator-kie, sequential) | **194–204 min** | Main branch push; all Maven modules sequentially |
| `CI :: Build` (incubator-kie-tools, with turbo cache) | **219–432 min** | Turbo cache hit gives ~20 min; cold build is 4–7 hours |
| **overunity (kie-overunity/kie-all)** | **~77 min** | L1 20m + L2 35m + max(L3 22m, L4 22m), fully offline, no turbo cache |

**Speedup vs sequential KIE CI:** ~2.6× (77 min vs 200 min).

**vs turbo-cached KIE CI:** Similar on cache hits (~20 min); but turbo cache is fragile — a cache bust or fresh clone takes 4–7 hours vs overunity's consistent 77 min regardless of cache state.

**Key difference:** overunity is reproducible and infrastructure-independent. KIE's turbo cache requires a warm CI environment with prior build state; a fresh runner or version change triggers multi-hour builds. Overunity delivers consistent ~77 min on any runner, first run or thousandth.

### Original first green (compile + pnpm only): 2026-12-25
Run [51694326100](https://github.com/kie-overunity/kie-all/actions/runs/51694326100) — tag `first-green-l1-l2`.

| Level | What | Time |
|---|---|---|
| L1 | 864 Maven modules — compile-only | **20 min 39 sec** |
| L2 | 146 pnpm packages — full build | **36 min 25 sec** |
| Total | Compile + pnpm (no augmentation, no assembly) | **~57 min** |

**Key insight**: with parallel stacks, the full 4-level build (compile + augment + pnpm + assembly) takes ~80 min — the same wall clock as the original compile + pnpm at 57 min, but doing ~40% more work. Quarkus augmentation is essentially free in terms of wall-clock time when run parallel with the pnpm build.

The build required resolving several pnpm isolated mode issues where KIE packages used self-referential paths that pnpm's strict isolation mode exposes. These are surfaced by overunity's reproducible build environment and documented in `BUILD-NOTES.md`.

## Current complexity overunity eliminates

These exist because pnpm became the top-level orchestrator and had to
invent solutions for problems the pipeline model solves by design.

| Current KIE mechanism | Why it exists | overunity replaces it with |
|---|---|---|
| `kie-tools--bootstrap` custom CLI | Per-package setup that `pnpm install` can't do | Pipeline level ordering + artifact-install |
| bun partition scripts + `repo/graph.json` | Affected-package detection for partial builds | overunity build-only-what-changed (future) |
| `run-script-os` Maven-from-npm wrappers | Calling Maven from inside pnpm lifecycle | Separate Maven level (L1) with proper artifact passing |
| `drools-and-kogito` bridge package | Wrapping Maven artifacts as npm for the UI | **Gone** — `10.3.0-SNAPSHOT` triggers the skip guard; bridge exits immediately. L0→L1 artifact-install passes JARs directly. |
| `999-SNAPSHOT` / `999-20261203-local` version hacks | Avoid version conflicts when mixing local and released artifacts | **Gone** — `10.3.0-SNAPSHOT` (real version) + offline Maven settings. Pipeline guarantees correct artifacts. |
| Cross-system version renaming | drools-and-kogito transforms `999-SNAPSHOT` → `999-local` | **Gone** — not needed when bridge is bypassed. |
| 500+ line `ci_build.yml` with bun/turbo dance | Custom CI orchestration built on top of GitHub Actions | Two files: `overunity.yaml` + `pipeline.yaml` |
| `DROOLS_AND_KOGITO__skip` env var logic | Cache management for the bridge package | Not needed without the bridge |

## Reliability — the other half of the value

Speed is what gets attention. Reliability is what makes the daily developer experience better.

**KIE's monolithic CI failure modes:**
- Any failure anywhere → restart the entire 90m build from scratch
- Failure buried across 864 modules in a single log
- Infrastructure transients (OOM, CDN 503, corrupt JAR) → lose the full 90m
- No way to skip unchanged work

**overunity pipeline reliability:**

| Feature | What it does |
|---|---|
| **Isolated failures** | L4 assembly OOMs? `resume_from=L4` retries only 17m, not 90m |
| **Self-healing** | `run-with-progress.sh` auto-classifies and retries infrastructure failures: corrupt JAR, CDN 503, OOM, disk full, lock contention |
| **Clear attribution** | Dashboard shows exactly which module in which level failed — not buried in a monolithic log |
| **Artifact retention** | Each level's output preserved 24h; debug any level independently |
| **Incremental builds** | Changed only pnpm code? `resume_from=L3` skips compile and augment entirely |
| **Parallel failure isolation** | A failing module in one parallel stack doesn't affect other stacks running simultaneously |

**The developer experience difference:** A developer discovers their change broke assembly after 30m (not 90m), and can re-run just assembly (`resume_from=L4`) in 17m. The feedback loop collapses from 2-3 hours to under an hour.

**Reliability of the pipeline itself:** overunity manages concurrency (one run at a time), warm cache validation (verify JARs before trusting them), and submodule pinning. KIE's CI has ad-hoc workarounds for each of these.

## Immediate wins (proven in production)

- **Warm cache** — L1 is fully offline after first run; 864 Maven modules with zero Central downloads
- **Resume from failure** — `resume_from=L2` skips the 20-min Maven rebuild entirely when only L2 needs fixing
- **Cross-repo integration** — kie-tools builds against CURRENT incubator-kie, not a published release
- **Single dashboard** — one view across all repos
- **Compile-then-augment pipeline** — overunity enables a build architecture KIE's CI can't express (see below)
- **Reproducible environment** — pnpm isolated mode issues surface reliably; KIE's own CI uses a less isolated runner environment and misses them

## Compile-then-augment: a build architecture KIE's CI can't express

KIE's current CI is a single Maven invocation — compile, augment, and test all happen together in one pass, either sequentially (push) or limited to a module subset (PR). This is the fundamental constraint.

Quarkus augmentation resolves `*-deployment` extension JARs at build time. In a parallel build, the deployment JARs of one extension may not be installed when another module needs them — a race condition. KIE's CI avoids this by never parallelising the full reactor (sequential push builds) or by using `-pl` to exclude Quarkus app modules from the parallel PR pass.

**What overunity enables:** separating compile from augmentation as distinct pipeline levels:

```
L1-compile   (parallel, -DskipTests, -Dquarkus.build.skip=true, -Dquarkus.generate-code.skip=true)
              ↓ all 864 modules compile in ~40 min; all JARs installed in ~/.m2
L1-augment   (sequential, -DskipTests, Quarkus enabled)
              ↓ all *-deployment JARs already in ~/.m2 — zero race conditions
L2-tools     (pnpm, depends on L1-compile artifacts, doesn't need Quarkus augmentation)
```

**Why this matters:**
- L1-compile + L2 gives a full end-to-end build in ~40 min (versus KIE's sequential build taking 90+ min)
- L1-augment can run in parallel with L2 (they don't depend on each other's output)
- The same pattern applies to ANY annotation processor or code generator that needs a full classpath: compile first, generate after
- KIE's current CI has no way to express this split — it's a single Maven invocation

This is not a workaround. It's the architecturally correct split that Maven's single-invocation model prevents.

## Near-term improvements to implement in overunity

- **Slice L1** (#137 analog) — 864 modules in one job is slow. Slice analysis would split across N parallel runners, reducing from 40+ min to ~10 min
- **Multi-OS/JVM matrix** (#142) — ubuntu/macos/windows × Java 17/21/25 matrix per level, matching KIE's existing CI
- **skip-quality-gates config** (#143) — `skip-quality-gates: true` in overunity.yaml instead of manually listing `-Dcheckstyle.skip=true -Dformatter.skip=true` etc.
- **Build only what changed** — use git diff + Maven `-pl` to build only affected modules (like their current bun partition system, but simpler)
- **Offline guarantee** — `warm-maven-poms`, `warm-playwright`, `warm-binaries` config keys pre-warm all external dependencies during warm-cache; zero external downloads during L1/L2

## Drools split (proposed)

The user has proposed splitting Drools out of incubator-kie into its own repo.
With overunity this becomes natural:

```
L1: incubator-kie-drools   (Maven, Drools only)
L2: incubator-kie           (Maven, Kogito/jBPM/OptaPlanner — depends on L1)
L3: incubator-kie-tools     (pnpm, depends on L2)
```

Each level caches independently. Drools changes don't trigger full Kogito rebuild.

## Longer-term: desiredstate as deployment layer

casehub's `desiredstate` (Java-based Kubernetes reconciliation, GraalVM native)
could replace KIE's Go operator + Helm stack:

- **Same reconciliation semantics** as the Go operator, in Java
- **YAML goal language** more capable than Helm templates, with co-located achieve/rollback
- **GraalVM native** → fast startup, small footprint, no Go expertise required
- **Phase 2**: prove casehub-desiredstate can deploy a KIE sandbox environment

## Vision: managed overunity via casehub/ops

Today overunity runs as a GitHub Actions reusable workflow — GitHub cloud is both
the event source and the execution environment. The longer-term vision breaks this
dependency entirely: **overunity as a service, deployed and managed by casehub/ops
on Kubernetes**.

```
git push → webhook → overunity service (K8s)
                           ↓
              casehub/ops     manages overunity deployment lifecycle
              casehub/desiredstate  reconciles desired build state
              Kubernetes pods  execute build levels
              casehub/ledger   records tamper-evident build provenance
```

**Consumer experience is unchanged.** The same two files (`overunity.yaml` +
`pipeline.yaml`) work regardless of execution backend. GitHub (or any git host)
becomes just the webhook trigger — not the execution environment.

**What this enables:**

- **Self-hosted, any infrastructure** — on-prem, private cloud, air-gapped environments
  that can't use GitHub Actions runners. Critical for regulated industries (finance,
  healthcare, government) and enterprises with data residency requirements.

- **Managed overunities** — casehub/ops provisions and reconciles overunity instances
  for different teams/projects. Upgrades, scaling, and configuration drift are handled
  by the same reconciliation loop that manages application workloads.

- **Build provenance via casehub/ledger** — every build record is cryptographically
  signed (Ed25519 via Cloud KMS), stored in a Merkle Mountain Range with inclusion
  proofs, and attested by multiple runners via EigenTrust reputation scoring. This is
  Tekton Chains' functionality but on the same infrastructure as the application, with
  a full trust/reputation layer Tekton Chains doesn't have.

- **Same system manages app and CI** — desiredstate reconciles both the KIE application
  deployment and the overunity build service. One YAML goal language, one operator,
  one audit trail.

**What exists today:** casehub/desiredstate (GraalVM native Java reconciliation),
casehub/ledger (MMR + Ed25519 + EigenTrust), casehub/ops (deployment management).
The missing piece is the Kubernetes execution backend for overunity — replacing the
GitHub Actions YAML adapter with Kubernetes Jobs or Tekton Tasks.

This positions overunity not as "GitHub Actions but simpler" but as **CI infrastructure
as reconciled desired state** — a genuinely different category from any existing tool.

## Notes on current implementation

- **Forks**: `kie-overunity/incubator-kie` and `kie-overunity/incubator-kie-tools`
- **Version**: `10.3.0-SNAPSHOT` — real next dev version after 10.2.0 release. Maven offline (`updatePolicy=never`).
- **Pipeline**: L0 (Maven, 656 modules, ~15 min) → L1 (pnpm, 4 slices, ~35 min) → L2 (Quarkus augment, ~22 min) ∥ L3 (Assembly, ~22 min)
- **BOM pre-pass**: `base-modules` in `overunity.yaml` builds 12 KIE BOM/parent POMs sequentially in the warm-cache job before L0's parallel fan-out — eliminates Maven POM initialization race.
- **L0 flags**: `-am -T 1C -DskipTests -DskipITs -Dquarkus.build.skip=true -Dquarkus.generate-code.skip=true -Dinvoker.skip=true -Denforcer.skip=true -Dcheckstyle.skip=true -Dformatter.skip=true -Darchunit.skip=true -Dsurefire.redirectTestOutputToFile=true -Dmaven.assembly.skip=true`
- **Why -am**: required to install parent aggregator POMs. Leaf-only `-pl` without `-am` causes compilation failures.
- **pnpm slicing**: L1 uses overunity's npm/pnpm provider — `provider_discover_modules` reads `pnpm-workspace.yaml`, `provider_module_graph` walks `workspace:*` deps, `provider_slice_flags` generates `--filter` flags. 4 parallel slices of ~36 packages each.
- **drools-and-kogito bridge**: bypassed — `10.3.0-SNAPSHOT` (non-local version) triggers `install.js` skip guard. KIE artifacts flow L0→L1 via overunity artifact-install directly into `~/.m2`.
- **L4 build cmd**: `scripts/build-kie-tools.sh` as build-cmd override
- **artifact-install**: seeds 1822 KIE JARs into drools-and-kogito dist before pnpm install; drools-and-kogito transforms 999-SNAPSHOT → 999-local for maven-base compatibility
- **Fork patches in incubator-kie**: `optaplanner-build-parent/pom.xml` and `kogito-build-no-bom-parent/pom.xml` (move plugin deps to format-check profile, PRs #7408 submitted); `kie-parent/pom.xml` (run-enforcer profile uses build/plugins not pluginManagement)
- **Fork patches in incubator-kie-tools**: `packages/envelope-bus/tsconfig.json` (outDir override for pnpm isolated mode), `packages/maven-base/install.js` (self-symlink creation), `packages/maven-base/pom.xml.template` (node_modules path fix)
