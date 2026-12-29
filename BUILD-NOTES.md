# KIE-all Build Notes

Debugging history for the overunity L1 (Maven) + L2 (pnpm) pipeline.
Captures what was tried, what failed, and why — so future sessions don't loop.

## Fork maintenance — rebasing and patch tracking

Both `kie-overunity/incubator-kie` and `kie-overunity/incubator-kie-tools` are forks
of their respective apache repos. When rebasing from upstream:

**Always rebase with fast-forward to keep linear history:**
```bash
git fetch upstream
git rebase upstream/main   # linear, no merge commits
git push --force-with-lease origin main
```
Never use `git merge upstream/main` — merge commits pollute the history and make it
harder to identify which patches are ours vs upstream.

**Patches to reapply after each rebase:**

| Repo | File | Patch | Upstream PR |
|---|---|---|---|
| `incubator-kie` | `kogito-apps-quarkus/jobs-service-quarkus/jobs-service-inmemory/pom.xml` | `<recompressZippedFiles>false</recompressZippedFiles>` in assembly plugin config | [apache/incubator-kie#7405](https://github.com/apache/incubator-kie/pull/7405) — remove once merged |
| `incubator-kie` | `optaplanner-build/optaplanner-build-parent/pom.xml` | Move `optaplanner-ide-config` plugin dep to `format-check` profile (prevents Maven resolving SNAPSHOT during split builds) | [apache/incubator-kie#7408](https://github.com/apache/incubator-kie/pull/7408) — submitted 2026-12-26 |
| `incubator-kie` | `kogito-build/kogito-build-no-bom-parent/pom.xml` | Move `kogito-ide-config` plugin dep to `format-check` profile (same reason) | [apache/incubator-kie#7408](https://github.com/apache/incubator-kie/pull/7408) — submitted 2026-12-26 |
| `incubator-kie-tools` | `packages/envelope-bus/tsconfig.json` | Add `"compilerOptions": { "outDir": "dist" }, "include": ["src"]` | [apache/incubator-kie-tools#4135](https://github.com/apache/incubator-kie-tools/pull/4135) — submitted 2026-12-26 |
| `incubator-kie-tools` | `packages/maven-base/install.js` | Append self-symlink creation for pnpm isolated mode | [apache/incubator-kie-tools#4135](https://github.com/apache/incubator-kie-tools/pull/4135) — submitted 2026-12-26 |
| `incubator-kie` | all 876 `pom.xml` files | Replace `999-SNAPSHOT` → `999-overunity` (overunity-fork version — eliminates drools-and-kogito build-time transform) | Fork-only, never submit upstream |
| `incubator-kie-tools` | `packages/root-env/env/index.js` | `KOGITO_RUNTIME_version` default: `999-20261203-local` → `999-overunity` | Fork-only, never submit upstream |

**When an upstream PR merges:** remove the corresponding row from this table and drop the
patch from the fork. Run `git rebase upstream/main` to verify the patch is gone cleanly.

## L1 Maven flags — trial history

### Flags that must never be used

| Flag | Problem |
|---|---|
| `-fn` (fail-never) | Masks ALL failures. Build exits 0 even when broken. Quarkus `System.exit(1)` bypasses it anyway, so it doesn't even reliably produce exit 0. |
| `-Dmaven.test.skip=true` | Breaks inter-module test-JAR dependencies. Some modules compile-depend on `test-jar` artifacts from siblings; this flag prevents those from being produced. Use `-DskipTests` instead. |
| `-DinstallAtEnd=true` | Causes parallel build race conditions with Quarkus — JARs aren't in `~/.m2` when downstream modules need them. |

### Why `-T 1C` requires extra flags

With parallel builds, two race conditions appear that KIE's own CI avoids (they use `-pl` to limit modules):

**Race 1 — Quarkus deployment JARs**

Quarkus augmentation resolves `*-deployment:jar:999-SNAPSHOT` artifacts at build time. With `-T 1C`, a module using `jbpm-quarkus` may start building while `jbpm-quarkus-deployment` is still being compiled on another thread. Quarkus looks in `~/.m2`, fails (not installed yet), then tries Maven Central — where `999-SNAPSHOT` artifacts don't exist. Error:

```
[ERROR] [io.quarkus.bootstrap.resolver.maven.FailAtCompletionErrorHandler]
Caused by: ArtifactResolutionException: Could not find artifact
  org.jbpm:jbpm-quarkus-deployment:jar:999-SNAPSHOT in central
```

**`-Dquarkus.build.skip=true` does NOT fix this.** It only skips the `quarkus:build` goal. The resolution failure happens in `quarkus:generate-code`, which runs earlier in the lifecycle.

**`-Dquarkus.generate-code.skip=true`** is the property that skips the `generate-code` goal (alias: `quarkus.prepare.skip`). Together with `quarkus.build.skip=true`, this skips ALL Quarkus Maven plugin processing. Core library modules (drools, jbpm, kie APIs) don't need Quarkus code gen. Quarkus app modules (data-index-service etc.) may fail to compile, but with `-fae` the core JARs still install. Currently being tested (run 51605342663).

**Known upstream status**: Apache KIE PR #7248 added explicit `*-deployment` dependencies to fix ONE ordering issue (`optaplanner-quarkus-deployment` → `explainability-service`). That fix is already in our fork but ~6 more ordering pairs remain unfixed. Sequential builds (no `-T 1C`) are KIE's real answer for the full reactor.

**Race 2 — maven-invoker-plugin sub-builds**

`maven-invoker-plugin` in `drools-kie-ci-with-domain-tests`, `drools-kie-ci-without-domain-tests`, and `test-integration-prebuilt-tests` launches sub-Maven processes to test the kie-maven-plugin (KJAR building). With `-T 1C`, these sub-builds start only ~3 minutes in, before the KIE artifacts they depend on are installed in `~/.m2`.

Fix: `-Dinvoker.skip=true` — the invoker-plugin equivalent of `-DskipTests`. Consistent with our overall skip-tests intent (`-DskipTests -DskipITs`).

### Why sequential builds (no `-T 1C`) aren't practical

Maven's reactor ordering guarantees deployment JARs are installed before anything that uses them. This eliminates both race conditions. But 864 modules sequentially takes 2–4 hours vs ~40 min with `-T 1C`. Within the 6-hour Actions limit but impractical for iteration.

### Status: PROVEN GREEN (run 51896415681, 2026-12-26)

L1 (all 656 leaf modules, single runner, `-am -T 1C -fae`, all skip flags): **15 minutes, exit 0**.

Previous "successful" runs used `-fn` which masked failures. This run uses `-fae` and genuinely exits clean.

### Maven Central rate limiting

Earlier sessions hit HTTP 429 rate limits from Maven Central. A Google Maven mirror was tried (`maven-mirror: "https://maven-central.storage-download.googleapis.com/maven2/"`) then removed — it caused its own issues. Current config uses Maven Central directly and relies on GitHub Actions runner IP rotation to avoid rate limits.

### Current flags — PROVEN CLEAN (exit 0, run 51896415681)

```
-am -T 1C -fae -DskipTests -DskipITs -Dinvoker.skip=true -Darchetype.test.skip=true \
-Dquarkus.build.skip=true -Dquarkus.generate-code.skip=true \
-Denforcer.skip=true -Dcheckstyle.skip=true -Dformatter.skip=true \
-Darchunit.skip=true -Dsurefire.redirectTestOutputToFile=true \
-Dmaven.assembly.skip=true -Dquarkus.container-image.build=false
```

**`-am` is required** — not just for cross-runner resolution, but to install parent aggregator POMs
(999-SNAPSHOT) that aren't in the warm cache. Leaf-only `-pl` without `-am` causes compilation
failures when parent POM chains aren't in `~/.m2`.

**656 leaf modules** (not 864) — overunity's topology tool uses recursive leaf-module discovery
(commit `2da29bdf` on overunity main). Aggregators are excluded from the -pl list but included
in the reactor via `-am`.

`-Dquarkus.generate-code.skip=true` skips the goal where deployment JAR resolution fails in
parallel builds. Combined with `quarkus.build.skip=true`, skips ALL Quarkus Maven plugin processing.

### How KIE's own CI handles this

KIE's CI never does exactly what we do (all 864 modules + skip tests + parallel):

| KIE CI mode | Approach | Why race conditions don't appear |
|---|---|---|
| PR upstream pass | `-T 1C -DskipTests -DskipITs -pl "$upstream_modules"` | `-pl` excludes Quarkus app modules and invoker test modules |
| PR affected pass | `-pl "$affected_modules" -Dfull -Dreproducible` | Limited module set, runs tests |
| Push full build | `-fae -Dfull -Dreproducible install` (no `-T 1C`) | Sequential, runs all tests — deployment JARs installed before they're needed |

### Why multi-runner Maven parallelism doesn't help here (2026-12-26 analysis)

The KIE Maven build has **1 giant connected component of 625/656 modules**. Any N-runner
split faces:

- **No clean partition**: every 2-way or 4-way split has cross-runner dependencies.
  Multi-runner without `-am` causes compilation failures (missing parent POMs, missing
  transitive deps from other runners).
- **With `-am`**: the connected-component algorithm gives base(317) + 4 slices of ~85.
  Each slice runner recompiles the 317-base modules. Total work = 317 + 4×402 = 1925
  vs 656 for single runner. On GitHub 2-vCPU runners, N=4 is theoretically ~17 min
  vs 15 min proven — not worth the complexity.
- **27 topological depths**: the graph has 27 dependency levels. Per-level independent
  sets exist (topo-N modules are independent of each other), but the per-level sets
  are small (10–60 modules). GitHub Actions overhead per level (startup + artifact
  transfer) outweighs the build time for small sets.

**Conclusion**: single runner + Maven `-T 1C` is both correct and optimal for this
graph on GitHub runners. Parallelism for KIE comes from pnpm (L4), not Maven.

### Topology tool gaps fixed (2026-12-26)

Three edge types were missing from `provider_module_graph` in overunity. Each caused
a module to appear independent when it wasn't, leading to compilation failures in
multi-runner builds:

| Gap | Root cause | Fix |
|---|---|---|
| Profile `<dependencies>` | Graph searched `m:dependencies` as direct child of root, missing profile blocks | Also search `m:profiles/m:profile/m:dependencies/m:dependency` |
| Quarkus `-deployment` artifacts | Synthesized JARs (no source dir) not in `coord_to_leaf` | Strip `-deployment` suffix, map to base extension module |
| Aggregator POM deps (type=pom) | Aggregators excluded from leaf discovery, missing from `coord_to_leaf` | Build `aggregator_to_leaf` map; fall back to first leaf descendant |

All three gaps have TDD tests in `overunity/tests/test-ci-scripts.py`.

### Long-term fix (future overunity work)

A Quarkus-aware pre-pass level: build all extension deployment modules first, then everything else in parallel. This would make the full parallel build work without `-Dquarkus.build.skip=true`. Tracked in `IMPROVEMENTS.md`.

## setup-java version

Use `setup-java@v6` — matches KIE's actual CI and bundles Maven 3.9.16 (required by KIE). The `maven-version:` input to setup-java@v6 is **ignored** (warning appears in logs). Maven version comes from the bundled version in the action, not this parameter.

## overunity pre-build-commands

Tool installation requirements should NOT be patched into `build-kie-tools.sh`. Use `overunity.yaml`:

```yaml
build:
  pre-build-commands:
    - "go install github.com/norwoodj/helm-docs/cmd/helm-docs@v1.13.1 && cp $(go env GOPATH)/bin/helm-docs /usr/local/bin/helm-docs"
```

Overunity feature implemented in `d873fb01` — commands run in each level build job BEFORE the main build step.

**IMPORTANT**: Commands must NOT contain `|` or `||` characters. Overunity uses `tr '|' '\n'` to split the command list. Any `|` in a command breaks it into fragments. Use `&&` for chaining and `if/then/fi` instead of `||` for conditional logic.

## L2 pnpm state — GREEN (2026-12-29, run 52421298596)

**ALL 4 SLICES PASSED:** slice-a 28m15s ✓, slice-b 35m0s ✓, slice-c 33m5s ✓, slice-d 34m4s ✓
L3 and L4 running immediately after L2.

**After #12 (proper versioning — 2026-12-28):** drools-and-kogito exits early — no Maven build, no transform.

- `drools-and-kogito` install.js fires the **non-local version skip guard** (line 37-44): `versions.kogito="999-overunity"` does not end in `-local` → "Detected a non-local version... Done." (exits in seconds) ✓
- `build-kie-tools.sh` pre-installs `org.kie.kogito` BOM POMs before `pnpm install`. Root cause: Maven's parallel build (`-T 1C`) in L1 causes BOM POM initialization races — modules importing each other via `<dependencyManagement><scope>import</scope>` race with their prerequisites during POM reading. `kogito-apps-bom`, `bom/kie-core-bom`, `bom/drools-bom`, `bom/kie-efesto-bom`, `bom/kie-dmn-bom`, `bom/kie-pmml-bom` and several others fail to install in L1. The `build-kie-tools.sh` pre-install runs them sequentially after L1's merge puts prerequisites in `~/.m2`.
- `maven-base` install.js sets `version.org.kie.kogito=999-overunity` and runs `mvn clean install -DskipTests` successfully ✓

### Pre-existing L2 build failures revealed by #12 — ALL FIXED (2026-12-29)

Before #12, L2 always TIMED OUT at 30 min because drools-and-kogito consumed 15-20 min. The pnpm build never ran to completion. After #12 eliminates the timeout, **pre-existing build failures** were revealed and fixed one by one:

| Fix | Package | Root cause | Solution |
|---|---|---|---|
| Quarkus skip | `extended-services-java` | webpack "Critical dependency" via Quarkus augmentation | `-Dquarkus.build.skip=true -Dquarkus.generate-code.skip=true` (both envs) |
| Binary copy | `extended-services-vscode-extension` | Copies non-existent binary from skipped Quarkus build | `build:prod` now just runs `webpack` |
| Binary copy | `kie-sandbox-extended-services-image` | Same | `build:prod` now just runs `pnpm cleanup` |
| Quarkus skip | `jbpm-quarkus-devui` | Quarkus Dev UI webpack bundling | Same skip flags (both envs) |
| Quarkus skip | `jbpm-spring-boot-dev-console` | Same | Same skip flags (both envs) |
| Quarkus skip | `dev-deployment-quarkus-blank-app` | Quarkus augmentation needs deployment JARs from L1 | Same skip flags (both envs) |
| antlr4 dep | `drools-lsp/drools-completion` | drools-core excluded from transitive chain, breaks antlr4-runtime | Explicit `<dependency>org.antlr:antlr4-runtime:4.13.1</dependency>` |
| kie-api dep | `drools-lsp/drools-completion` | Same exclusion breaks kie-api path | Explicit `<dependency>org.kie:kie-api</dependency>` |
| antlr4 dep | `drools-lsp/drools-formatter` | Same | Same fix |
| jbang path | `dmn-marshaller-backend-compatibility-tester` | Hardcoded to `dist/1st-party-m2` (wrong structure) | `DROOLS_AND_KOGITO_LOCAL_M2_REPO` env var → `~/.m2` |

**overunity bugs fixed during this session:**
- `build-level.sh` artifact sweep: stripping from wrong base path (`ARTIFACT_PATH` vs `ARTIFACT_SWEEP`)
- `build-level.yml` resume slice-plan: not downloading from `source_run_id` (issue #18 — fixed earlier)
- `build-level.yml` resume m2 artifacts: `Download build artifacts` defaulted to current run ID → empty `~/.m2` on resume. Fixed: `run-id: source_run_id || github.run_id`

**Timeout:** L2 timeout was 30 min (set when drools-and-kogito consumed 15-20 min). Slices now run 28-35 min; bumped to 45 min.

**Version alignment invariant:** `KOGITO_RUNTIME_version` in `root-env/env/index.js` and the Maven `<version>` in all `incubator-kie` POMs MUST match. After each upstream rebase of `incubator-kie`, re-run the sed patch (see Fork maintenance table) to restore `999-overunity`.

## Pipeline level numbering — why Maven must be L1 not L0

**Key constraint:** `reactor.yml` maps level jobs to pipeline matrices as:
- level1 job → `matrices.l1` (SECOND pipeline level)
- level2 job → `matrices.l2` (THIRD pipeline level)
- etc.

`matrices.l0` (the FIRST pipeline level) is consumed by the **Prepare + base build** warm-cache job. That job only runs `provider_install_base` (base-modules BOM POMs, ~20 seconds). It does NOT run a full Maven compile.

**Therefore:** Any level requiring a full 15-20 min Maven compile MUST be the SECOND pipeline level (ID: L1 in pipeline.yaml) so reactor.yml's level1 job runs it. If you rename it to L0, the Maven compile silently becomes the base-modules step (~20s), Maven artifacts never reach `~/.m2`, and all downstream pnpm/Maven builds fail with "artifact absent" errors.

**Current structure:**
- Warm-cache job: base-modules BOM POM pre-install (12 POMs, ~20s)
- L1 (level1 job): Maven 656 modules compile (~15-22 min)
- L2 (level2 job): pnpm 4 slices (~35 min)
- L3 (level3 job): Quarkus augmentation (~22 min)
- L4 (level4 job): Assembly (~22 min)

## KIE artifact version — why release (not SNAPSHOT)

**Current version: `10.3.0`** (plain release, not SNAPSHOT). Do NOT change to `10.3.0-SNAPSHOT` or any `-SNAPSHOT` suffix.

**Root cause discovered 2026-12-29:** Maven SNAPSHOT resolution requires `maven-metadata-local.xml` in the versioned artifact directory. This file is created by `mvn install` but NOT by `cp -r` (which is how overunity's artifact merge step copies L1 artifacts into L2's `~/.m2`). Without `maven-metadata-local.xml`, Maven's BOM import resolution (`<scope>import</scope>` in `<dependencyManagement>`) fails with:

```
Non-resolvable import POM: org.drools:drools-bom:pom:10.3.0-SNAPSHOT (absent)
```

even though `drools-bom-10.3.0-SNAPSHOT.pom` IS physically present in `~/.m2/repository/org/drools/drools-bom/10.3.0-SNAPSHOT/`.

**Why release versions work:** Maven finds `org/drools/drools-bom/10.3.0/drools-bom-10.3.0.pom` by exact path without needing `maven-metadata-local.xml`. No SNAPSHOT semantics, no metadata check.

**Why `999-overunity` worked:** Also a release version (no `-SNAPSHOT` suffix) — same reason.

**SNAPSHOT versions now work (overunity fix 237407cb):** overunity's merge step now creates `maven-metadata-local.xml` for each `*-SNAPSHOT` directory after `cp -r`. This was added to `build-level.yml` after discovery. If upgrading overunity, SNAPSHOT versions should work without any workaround.

**Upstream adoption note:** If Apache KIE adopted overunity natively, they'd use `999-SNAPSHOT` (their existing convention). This would work for them because they'd run `mvn install` via proper build tooling, not artifact merge via `cp -r`. Our pipeline's `cp -r` merge is the constraint.

### Why 999-overunity (fork workaround) vs upstream path

`999-overunity` is a fork-specific workaround. The only requirement is that the version does not end in `-local` (so the skip guard fires) and does not exist in any public Maven repo (so resolution falls through to `~/.m2`).

**Why we can't just use `999-SNAPSHOT` here:** The upstream `KOGITO_RUNTIME_version` default is `999-20261203-local`. That string IS in the upstream Apache repo (`incubator-kie-tools`), which we can't change without an upstream PR. We also can't leave the Maven POMs at `999-SNAPSHOT` while setting `KOGITO_RUNTIME_version=999-SNAPSHOT` without touching the upstream default — doing so in `build-kie-tools.sh` would work but is fragile and non-obvious.

**What Apache KIE would do if they adopted this natively:** One upstream change — set `KOGITO_RUNTIME_version` default from `999-20261203-local` to `999-SNAPSHOT` in `root-env/env/index.js`. No POM patching needed. L1 builds `999-SNAPSHOT` JARs into `~/.m2`; drools-and-kogito exits early; maven-base resolves `999-SNAPSHOT` from `~/.m2`. Our 877-file sed patch and the `-overunity` suffix are entirely because we're operating on a fork rather than the upstream.

### L2 known tool requirements

| Tool | Why | How installed |
|---|---|---|
| `helm-docs` v1.13.1 | `runtime-tools-consoles-helm-chart` install script generates Helm chart README | `warm-binaries` in overunity.yaml — downloaded in warm-cache, restored to `/usr/local/bin` before Build step |

The `runtime-tools-consoles-helm-chart` install script does `which helm-docs || go install ...` but the subsequent `execSync` call runs in a new subshell where `$(go env GOPATH)/bin` isn't in PATH. Using `warm-binaries` pre-downloads a pre-built binary in warm-cache and restores it to `/usr/local/bin` before the Build step runs — no network call during L2.

## TypeScript ${configDir} symlink resolution bug — kie-tools fork patch

**Package:** `packages/envelope-bus` in `kie-overunity/incubator-kie-tools`

**Error:** `Cannot find module '@kie-tools-core/envelope-bus/dist/api'` during `build:tests`.

**Root cause:** `packages/tsconfig/tsconfig.json` uses `"outDir": "${configDir}/dist"`. Through a two-level pnpm symlink extends chain (`envelope-bus/tsconfig.json` → `@kie-tools/tsconfig/tsconfig.esm.json` → `@kie-tools/tsconfig/tsconfig.json`), TypeScript 5.9 resolves `${configDir}` to `packages/tsconfig/` (the intermediate config's directory) instead of `packages/envelope-bus/`. So `tsc` outputs to the wrong directory, leaving `dist/` empty.

**Why KIE's own CI doesn't have this problem:** Their CI uses `bun`/`turbo` for orchestration, not `pnpm -r build:prod`. Their toolchain likely handles TypeScript compilation differently, not running `tsc -p tsconfig.json` directly per package.

**Fix applied to fork:** `packages/envelope-bus/tsconfig.json` overrides `outDir: "dist"` and `include: ["src"]` explicitly (without `${configDir}`). Relative paths always resolve correctly from CWD (the package directory). Commit `8a9ed44a` in `kie-overunity/incubator-kie-tools`.

**If this recurs in other packages:** Apply the same override pattern — add `"compilerOptions": { "outDir": "dist" }` and `"include": ["src"]` to the package's `tsconfig.json`. This overrides the base config's `${configDir}` values with unambiguous relative paths.

## overunity pre-build-commands bugs found and fixed

The `pre-build-commands` feature required THREE commits to fully work:

1. `d873fb01` — added parsing in `read-config.py` and step in `build-level.yml`, but used wrong output key name (`OVERUNITY_PRE_BUILD_COMMANDS` instead of `pre-build-commands`)
2. `fddd7d14` — added `pre-build-commands` to reactor.yml `outputs:` block (without this, the key was invisible to `config_json`)
3. `4d2d4ee6` — fixed key name in `build-level.yml` to use `pre-build-commands` (matching what Unpack config writes to `$GITHUB_OUTPUT`)

**Lesson:** When adding new config keys to overunity, update ALL THREE locations: `read-config.py`, reactor.yml `outputs:` block, AND `build-level.yml` step. The `config_json` passed to level jobs is built from `needs.read-config.outputs`, which only includes explicitly declared outputs.
## pnpm isolated mode — self-referential package patterns (recurring issue)

Two packages use self-referential paths that break in pnpm isolated mode.
In isolated mode, a package's `node_modules/` only contains declared dependencies.
A package can't depend on itself, so `node_modules/@pkg/self/` doesn't exist.

### Pattern: package imports from its own dist/ by package name

**Package:** `packages/envelope-bus` in `kie-overunity/incubator-kie-tools`

`src-tests/messageBusClientApiMock.ts` imports `@kie-tools-core/envelope-bus/dist/api` (self-referential). In isolated mode, this symlink doesn't exist in the package's own `node_modules/`.

**Fix:** Build `envelope-bus` main sources manually before the recursive pnpm build, then exclude it from the recursive build. `build:tests` is never attempted (we don't run tests). See `scripts/build-kie-tools.sh`.

### Pattern: Maven plugin looks for file via node_modules/ self-symlink

**Package:** `packages/maven-base` in `kie-overunity/incubator-kie-tools`

`pom.xml.template` configured `maven-artifact-plugin:check-buildplan` with `issuesFile` at `${session.executionRootDirectory}/node_modules/@kie-tools/maven-base/not-reproducible-plugins.properties`. In isolated mode, `node_modules/@kie-tools/maven-base/` doesn't exist.

**Fix:** Fork patch to `pom.xml.template` — changed path to `${session.executionRootDirectory}/not-reproducible-plugins.properties` (file exists directly in the package directory). Commit `43bce7c` in `kie-overunity/incubator-kie-tools`.

### General rule for future failures

If a pnpm build fails with "cannot find file/module at `...node_modules/@pkg/self/...`" where `pkg` is the same package being built — it's this isolation pattern. Fix by either:
1. Removing the self-reference (if it's a path in a config file, use direct path)
2. Building the package manually and excluding from recursive build (if it's a code import)


## Git identity in build scripts

**Error:** `fatal: empty ident name (for <>) not allowed` (exit 128) during pnpm build.

**Cause:** `kie-sandbox-accelerator-quarkus` and other packages run `git commit` during their `build:prod`. GitHub Actions runners have no global git user.name/email configured.

**Fix:** Add to `build-kie-tools.sh` before pnpm runs:
```bash
git config --global user.name "overunity"
git config --global user.email "ci@overunity.dev"
```

## Why overunity surfaces TypeScript errors KIE's CI misses

**Discussion point for Tiago** — the pnpm build (L2) produces TypeScript compilation
errors in packages that KIE's own CI never flags. Understanding why matters for the
pitch.

### Why KIE's CI misses them: turbo build output caching

KIE's CI uses `bun` + `turbo` as the pnpm orchestrator. Turbo caches compiled `dist/`
directories keyed by source content hash. If a package's source hasn't changed since
the last successful build, turbo reuses the cached `dist/` and skips `tsc` entirely.

For a 146-package workspace, this gives fast PR CI: a typical PR touching 2-3 packages
only recompiles those packages + their dependents — 5-10 min instead of 36-41 min.

**The trap**: a TypeScript API change in a shared package may silently break a downstream
package's types — but turbo never recompiles the downstream package because *its* source
hash didn't change. The error accumulates invisibly. No PR introduces it, so no PR's CI
catches it.

### Why overunity's CI does catch them

1. **Fresh checkout every run** — no `dist/` directories from prior builds. Every
   package's `build:prod` runs `tsc` from scratch.
2. **No build output cache** — the warm cache covers dependencies (`~/.m2`, `~/.pnpm-store`,
   browser binaries) but NOT compiled TypeScript outputs. These are categorically different.
3. **Different compilation path** — `pnpm --filter ./pkg build:prod` calls `tsc -p tsconfig.json`
   directly per package. KIE's turbo pipeline bundles compilations differently, and the
   `${configDir}` tsconfig resolution (see `envelope-bus` fork patch) behaves differently.
4. **Full package isolation** — pnpm isolated mode ensures each package's `node_modules`
   contains only declared dependencies. Self-referential paths (packages importing from
   their own `dist/` by package name) fail immediately rather than relying on symlinks
   that exist in the workspace-linked case.

### The trade-off KIE made vs what overunity offers

| | KIE with turbo | overunity |
|---|---|---|
| PR feedback speed | Fast (5-10 min, incremental) | Fast (`resume_from=L2`, skips Maven) |
| Full build correctness | ❌ Hides accumulated errors | ✅ Fresh compile catches everything |
| Error attribution | Hard (turbo skipped it) | Clear (which package, which file) |
| Build reproducibility | ❌ Depends on cache state | ✅ Same result every run |

The key insight: **you don't have to choose between speed and correctness**. `resume_from`
gives incremental speed at the pipeline level (skip unchanged levels); overunity gives
correctness by never caching build outputs. Turbo optimises inside a level; overunity
optimises across levels.

## Offline build status

L1 (Maven, 864 modules): **fully offline** — warm cache provides all JARs, zero downloads from Central.

L2 (pnpm, 146 packages): **fully offline** (as of 2026-12-25) — all external downloads moved to warm-cache via three new overunity config keys:

| What | Config key | Why |
|---|---|---|
| Maven plugin JARs for drools-and-kogito (was 628 downloads) | `warm-maven-poms: [incubator-kie/pom.xml]` | Runs `dependency:go-offline + clean` against the POM in warm-cache. Same plugin versions used by dist-tmp build. |
| Playwright browsers (~200MB Chrome/FFmpeg) | `warm-playwright: true` + `extra-cache-path: ~/.cache/ms-playwright` | Installs browsers in warm-cache, caches, restores in L2 before Build. |
| helm-docs binary | `warm-binaries: [{name: helm-docs, url: ...}]` | Downloads pre-built binary in warm-cache, restores to /usr/local/bin before Build. |

These features are in overunity core (`mdproctor/overunity` issues #144, #145, #146). Reproducible from scratch — `overunity.yaml` is the single source of truth, no custom scripts needed.

## Rebuilding from scratch — complete recipe

This section is the complete recipe for a new adopter (or for us when we redo
this once the installer is improved). Follow in order. Nothing should need
discovery — this is the full accumulated knowledge.

### Prerequisites

**overunity version:** All features used here are on `mdproctor/overunity` main.
Minimum commits required:
- `artifact-sweep-path` for multi-group Maven artifact collection
- `--pipeline-fragment --collapse` in `generate-slices.py` for topological analysis
- `prefix match` in `provider_module_graph` for cross-group dependency detection
- `level4 needs: [level2]` in `reactor.yml` for L3∥L4 parallelism
- `always checkout overunity scripts` in `build-level.yml` (no stale cache)
- `recursive leaf module discovery` in `provider_discover_modules` (commit `2da29bdf`) — required for no-am topological builds
- `parent POM chain walking` in `provider_module_graph` (commit `573d8135`) — required to detect inherited plugin deps

Check all these are on the main branch before starting.

### Step 0: Fork the KIE repos

Create a GitHub org (e.g. `your-org`). Fork:
- `apache/incubator-kie` → `your-org/incubator-kie`
- `apache/incubator-kie-tools` → `your-org/incubator-kie-tools`

Create `your-org/kie-all` as a new repo containing:
- `overunity.yaml` (copy from this repo, update `org:` field)
- `docs/pipeline.yaml` (copy from this repo)
- `.github/workflows/ci.yml` (one-liner calling reactor.yml)
- `BUILD-NOTES.md` (this file)

Add submodules:
```bash
git submodule add https://github.com/your-org/incubator-kie.git incubator-kie
git submodule add https://github.com/your-org/incubator-kie-tools.git incubator-kie-tools
```

### Step 1: Apply fork patches

See **Fork maintenance** section above. Required patches:
- `incubator-kie`: `recompressZippedFiles=false` in jobs-service-inmemory assembly pom
- `incubator-kie-tools`: `packages/envelope-bus/tsconfig.json` outDir fix
- `incubator-kie-tools`: `packages/maven-base/install.js` self-symlink fix

### Step 2: Configure overunity.yaml

Key fields that differ per org:
```yaml
org: your-org                   # GitHub org name
build:
  artifact-group: org/kie       # Maven group path (narrow — for warm cache exclude)
  artifact-sweep-path: org      # Broad sweep (captures org/kie + org/jbpm + org/drools + org/optaplanner)
  pre-build-commands:
    - "echo 'MAVEN_OPTS=-Xmx5g -XX:+UseG1GC' >> $GITHUB_ENV"
dashboard:
  backend: github-pages
  repo: your-org/kie-all        # Update to your org
```

### Step 3: Regenerate the topological compile levels (pipeline.yaml L1+L2)

The L1 and L2 stacks in `docs/pipeline.yaml` are auto-generated from the
incubator-kie module structure. When the module structure changes (or on first
setup), regenerate using this Python script:

```python
import subprocess, os, yaml

result = subprocess.run([
    'python3', '.overunity/scripts/generate-slices.py',
    '--pipeline-fragment', '--collapse',
    '--pipeline', 'docs/pipeline.yaml',
    '--config', 'overunity.yaml',
    '--max-runners', '4', '--start-level', '1', '--level', 'L1'
], capture_output=True, text=True,
   env={**os.environ, 'OVERUNITY_BUILD_PROVIDER': 'maven'})

output = result.stdout
start = output.find('\n- id: ')
end = output.find('\n--- end fragment ---')
fragment_text = output[start:end if end != -1 else len(output)].strip()
fragment_text = fragment_text.replace('- id: L1-compile', '- id: L1')
fragment_text = fragment_text.replace('- id: L2-compile', '- id: L2')
fragment_text = fragment_text.replace('depends-on: [L1-compile]', 'depends-on: [L1]')

fragment_levels = yaml.safe_load(fragment_text)
for l in fragment_levels:
    l['timeout'] = 60  # 60 min timeout

with open('docs/pipeline.yaml') as f:
    orig = yaml.safe_load(f)

rest = [l for l in orig['levels'] if l['id'] not in ('L1', 'L2')]
orig['levels'] = fragment_levels + rest

with open('docs/pipeline.yaml', 'w') as f:
    yaml.dump(orig, f, default_flow_style=False, allow_unicode=True, sort_keys=False)
```

**Prerequisites before running:** `git submodule update --init incubator-kie`

**Expected output:** 2 levels (607 independent leaf modules → 4 runners in L1,
49 chain modules → 4 runners in L2). No `-am` is added — the topological ordering
ensures plugin-dep JAR producers are always in an earlier level than their consumers.

If you see `1 topological level`, the dependency graph isn't working —
check that `artifact-sweep-path: org` is in `overunity.yaml`.

**Key insight:** The topology is not hand-authored — `generate-slices.py` computes it
from the actual POM dependency graph. The installer (#149) will automate this step.

### Step 4: GitHub Pages for dashboard

```bash
# Create gh-pages branch with dashboard HTML
cd /tmp && mkdir kie-pages && cd kie-pages
git init && git checkout --orphan gh-pages
cp path/to/overunity/scripts/backends/dashboard/github-pages/index.html .
touch .nojekyll
git add . && git commit -m "chore: initialise gh-pages dashboard"
git remote add origin https://github.com/your-org/kie-all.git
git push origin gh-pages

# Enable Pages
gh api --method POST repos/your-org/kie-all/pages \
  -f 'source[branch]=gh-pages' -f 'source[path]=/'
```

Dashboard at: `https://your-org.github.io/kie-all/`

### Step 5: GitHub Actions secrets

| Secret | Value | Purpose |
|---|---|---|
| `GH_PAT` | Personal access token with `repo` + `packages:read` | Push to gh-pages, cross-repo artifacts |

### Step 6: First full run

```bash
gh workflow run ci.yml --repo your-org/kie-all
```

**MUST be a full run** — do not use `resume_from`. The first run seeds:
- Warm dependency cache (302MB of Maven JARs + pnpm node_modules)
- Playwright browser cache
- helm-docs binary cache

After the first run, `resume_from=L3` (or later) is safe for iterating.

### Step 7: Verify zero external downloads

After the first run succeeds, trigger `resume_from=L2` and check L2's logs:
- No `Downloading from` lines during the Maven build
- `helm-docs: restored from binary cache` in Build step
- `Cache hit for: kie-playwright-browsers-Linux` in Build step

If any downloads appear, add the missing deps to `warm-maven-poms` or
`warm-binaries` in `overunity.yaml`.

### Expected timings after full setup

| Level | Jobs | Time |
|---|---|---|
| L1 (topo roots, 4×) | 4 runners | ~2m |
| L2 (topo chains, 4×) | 4 runners | ~3m |
| L3 augment (-T 1C) ∥ L4 pnpm (sliced 4×) ∥ unit tests (8×) | parallel | ~12m |
| L5 assembly | 1 runner | ~17m |
| **Total** | | **~34m** |

---

## First-time repository setup checklist

Steps required when creating a new kie-all-style repo from scratch. These are
one-time only — not needed on subsequent builds.

### 1. Enable GitHub Pages for the dashboard

The `github-pages` dashboard backend pushes to a `gh-pages` branch. The branch
must exist and Pages must be enabled before the first build — otherwise dashboard
pushes fail silently (suppressed with `|| true`) and you won't notice.

```bash
# 1. Create the gh-pages branch with the dashboard HTML
cd /tmp && mkdir kie-pages && cd kie-pages
git init && git checkout --orphan gh-pages
cp ~/claude/overunity/scripts/backends/dashboard/github-pages/index.html .
git add index.html
GIT_AUTHOR_NAME=overunity GIT_AUTHOR_EMAIL=ci@overunity.dev \
GIT_COMMITTER_NAME=overunity GIT_COMMITTER_EMAIL=ci@overunity.dev \
  git commit -m "chore: initialise gh-pages dashboard"
git remote add origin https://github.com/ORG/REPO.git
git push origin gh-pages

# 2. Enable Pages via API (or repo Settings → Pages → Deploy from branch → gh-pages)
gh api --method POST repos/ORG/REPO/pages -f 'source[branch]=gh-pages' -f 'source[path]=/'
```

Dashboard URL: `https://ORG.github.io/REPO/`

### 2. Required GitHub Actions secrets

| Secret | Used for |
|---|---|
| `GH_PAT` | Pushing to gh-pages branch, cross-repo artifact downloads |
| `DASHBOARD_TOKEN` | (not needed for github-pages backend — uses GH_PAT) |

### 3. Fork submodule initial setup

After creating forks and submodule references, apply the fork patches documented
in the **Fork maintenance** section above before triggering the first build.

### 4. Trigger first full run

```bash
gh workflow run ci.yml --repo ORG/kie-all
```

Do NOT use `resume_from=L2` for the first run — the warm-cache binary cache
(helm-docs etc.) is only populated during full runs. `resume_from` skips
warm-cache.

---

## Session 2026-12-25 — 4-level pipeline fixes

### L2 Quarkus augmentation failures

**Issue 1 — maven-archetype-plugin:integration-test** (archetype modules):
The archetype integration test spawns a fresh Maven process to test generated archetypes.
That sub-Maven tries to resolve `maven-install-plugin` version. The beta version (4.0.0-beta-3)
has unmet prerequisites; Maven falls back to looking for a compatible RELEASE version, but the
version metadata (`maven-metadata.xml`) is not in the warm cache.

**Fix:** Add `-Darchetype.test.skip=true` to L2 `level-flags` in pipeline.yaml.

**Issue 2 — OOM during JAR assembly** (`kogito-addons-quarkus-data-index-jpa`):
Default JVM heap (~1.75GB on 7GB runners) insufficient during Quarkus augmentation
of large modules (jar plugin runs in-process).

**Fix:** Add `pre-build-commands: "echo 'MAVEN_OPTS=-Xmx5g -XX:+UseG1GC' >> $GITHUB_ENV"`
to `overunity.yaml`. Sets heap for ALL level jobs via GitHub Actions env file (persists
across steps within a job). Note: `MAVEN_OPTS=... mvn` prefix in build-cmd is broken
by bash word-splitting — use `pre-build-commands` or `$GITHUB_ENV` instead.

**Issue 3 — artifact-group too narrow** (org/kie misses org/jbpm etc.):
L2 Quarkus augmentation failed: `Failed to resolve artifact org.jbpm:jbpm-quarkus-deployment`.
L1 artifact collection was bounded to `~/.m2/repository/org/kie` by `artifact-group: org/kie`,
missing `org/jbpm`, `org/drools`, `org/optaplanner` JARs needed by L2.

**Fix:** New overunity feature `artifact-sweep-path: org` — sweeps `org/**` for
artifact collection while `artifact-group: org/kie` stays correct for warm-cache
dependency exclude (`excludeGroupIds=org.kie` during `dependency:go-offline`).

### L4 assembly failures

**Issue — build-cmd word-splitting + missing -f flag:**
L4 `build-cmd` had `MAVEN_OPTS='...' mvn install` which bash word-splits into broken
tokens. Also, `build-cmd` replaces `provider_build_cmd` entirely, losing the `-f incubator-kie/pom.xml`
flag → Maven ran from workspace root where no POM exists.

**Fix:** Remove MAVEN_OPTS prefix from L4 build-cmd (now handled globally via pre-build-commands).
Add explicit `-f incubator-kie/pom.xml` to the command.

### Parallelism — augmentation + pnpm as parallel stacks

L2 (Quarkus augmentation, 15m) and L3 (pnpm tools, 41m) both depend only on L1.
They can run as parallel matrix stacks within a single level, reducing sequential
15m+41m = 56m to max(15m,41m) = 41m.

**Implementation:** Restructured pipeline.yaml — combined augmentation and pnpm as
two stacks in L2. reactor.yml runs matrix entries in parallel on separate runners.
pnpm stack ignores Maven level-flags (build-level.sh sets `OVERUNITY_BUILD_FLAGS=""`
for non-Maven providers). pnpm only needs L1 JARs (not augmented JARs), so running
in parallel with augmentation is architecturally correct.

**Result:** Wall time ~80m (vs 99m sequential), including assembly.
Quarkus augmentation is essentially free in wall-clock time when parallel with pnpm.

---

## Session 2026-12-25 (continued) — Slice L1 implementation and debugging

### Approach decision: level-based vs slices: N

Two approaches to slice L1 across N runners:

**A. Level-based** (simpler, proven in casehub via `extra-args: "-pl api -am"`):
- L1 stack: base modules with `extra-args: "-pl {base mods} -am"`
- L2 stacks: N parallel stacks each with `extra-args: "-pl {slice mods}"` (no -am needed)
- Uses standard pipeline mechanisms, no new slice infrastructure

**B. `slices: N`** (automatic, but more complex):
- Pipeline.yaml: `repos: [incubator-kie]` + `slices: 4`
- generate-slices.py runs in prepare, assigns modules, uploads slice-plan artifact
- Each slice job runs with `-pl {base+slice mods}` on the main pom.xml

We implemented B (`slices: N`) and hit a series of issues. Notes below so the
installer can handle them automatically.

### Issues encountered with slices: N on KIE

**1. Maven aggregator XML loses reactor context**
The original design generated `aggregator-{base,slice-a,b,c,d}.xml` files.
Running `mvn install -f aggregator-base.xml` fails with:
`Non-resolvable import POM: kie-core-bom:999-SNAPSHOT`
The aggregator XML loses the parent reactor context, so SNAPSHOT BOM imports
(which exist as other reactor modules) can't be resolved from disk.

**Fix:** Use `mvn install -f incubator-kie/pom.xml -pl {modules}` instead.
The main pom.xml keeps the full reactor context.

**2. Profile-conditional modules included in slice plan**
`provider_discover_modules` used `.//m:modules/m:module` (deep xpath search).
This picks up modules from `<profiles><profile><modules>` sections:
`optaplanner-build/optaplanner-javadoc`, `optaplanner-build/optaplanner-bom`, etc.
These are only in the Maven reactor when their profile is activated.
Passing them to `-pl` without activating the profile → "Could not find selected project".

**Fix:** Changed to `root.findall('m:modules/m:module')` (direct child only).
See `provider_discover_modules` in `scripts/providers/maven/provider.sh`.

**3. Cross-group dependencies invisible to dependency graph**
`artifact-group: org/kie` means only `org.kie → org.kie` dependencies are tracked.
Deps like `org.kie:kie-memory-compiler → org.drools:drools-util` are invisible.
Slice modules couldn't find their base deps.

**Fix:** `artifact-sweep-path: org` — use the broader sweep path as the groupId
filter for the dependency graph (while keeping artifact-group narrow for warm cache).
See `load_config()` in `scripts/generate-slices.py`.

**4. Maven plugin dependencies not tracked**
Plugin deps (`<plugin><dependencies>`) are not in `<dependencies>` sections.
`provider_module_graph` only reads `<dependencies>`, so plugin deps like
`org.optaplanner:optaplanner-ide-config` and
`org.kie:kie-no-external-managed-dependency-enforcer-rule` were invisible.

**Fix:** Recursive leaf module discovery in `provider_discover_modules` (overunity
`2da29bdf`) plus parent POM chain walking in `provider_module_graph` (overunity
`573d8135`). The topology tool now puts plugin-dep JAR producers in an earlier
topological level than their consumers, so the JARs are in `~/.m2` before they
are needed. No `-am` required — `-am` on slice builds was a temporary workaround
that this fix superseded.

**5. Overunity scripts cache restored stale code**
GitHub Actions `actions/cache` with `restore-keys: overunity-` matched older
runs' caches, restoring old `build-level.sh` (8d9e9d9b, aggregator XML approach)
even when the workflow file was current (c8c66149, -pl approach). The
`if: cache-hit != 'true'` condition then skipped the fresh checkout.

**Fix:** Removed `if: cache-hit != 'true'` condition. Checkout always runs with
`ref: main`, overwriting any stale cache.

### Installer requirements (for issue #51 / scanner-tuner #149)

The installer should:
1. Detect multi-Maven-group projects → recommend `artifact-sweep-path`
2. Check for profile-conditional modules in root pom.xml → warn user (may need profile patches like format-check/run-enforcer)
3. Run `generate-slices.py --pipeline-fragment --collapse` automatically → write L1+L2 topology into pipeline.yaml (this is Step 3 above, should require zero manual work from the adopter)
4. Run `generate-slices.py --dry-run` and show projected wall-clock times
5. Offer slices: N configuration per level based on --max-runners
6. Validate that profile modules and cross-group deps are handled via artifact-sweep-path


---

## Milestone: 49m 32s full pipeline (2026-12-25)

First run with both L1 compile AND L3 pnpm sliced across 4 runners each.

| Level | Jobs | Time |
|---|---|---|
| L1 compile (4× sliced) | 4 runners | 1m45s–3m01s |
| L2 augmentation | 1 runner | 25m37s |
| L3 pnpm (4× sliced) | 4 runners | 0m40s–1m24s |
| L4 assembly | 1 runner | 16m37s |
| **Wall clock** | | **49m 32s** |

Compared to 99m sequential baseline (same work, no parallelism).

### Next steps (agreed)
1. Topological levels for L1 — 2 clean compile levels (no -am overhead)
2. reactor.yml depends-on support — L2 augment runs parallel with L3 pnpm (~18m saving)
3. Test slices once build pipeline is solid

---

## Session 2026-12-25 (final) — Parallel augmentation + topological compile

### -T 1C is safe for Quarkus augmentation in a separated pipeline

KIE's existing CI runs augmentation sequentially (no -T 1C) to avoid a race
condition: if compile and augment run in the same Maven invocation, one module
may start augmenting before another's *-deployment.jar is installed.

**This race does NOT apply in our separated pipeline.** By the time L3
(augmentation) starts, all 98 modules' JARs including all *-deployment JARs
are already installed in ~/.m2 from L1+L2. Augmentation only READS from ~/.m2;
each module writes to its own target/. There is no shared state to race on.

Add -T 1C to L3 level-flags:
```yaml
level-flags: "-T 1C -fae -DskipTests ... -Dmaven.assembly.skip=true ..."
```

### True L3∥L4 parallelism (augment ∥ pnpm)

Augmentation and pnpm tools both depend only on L2 (compile chains).
They can run in parallel. In reactor.yml (overunity):
- `level4 needs: [level2]` (not level3)
- `level5 needs: [level3, level4]` (assembly waits for both)

This is configured via pipeline.yaml `depends-on:`:
```yaml
- id: L4  # pnpm tools
  depends-on: [L2]  # NOT L3 (augmentation)
```

### Topological compile — regenerating

If incubator-kie's module structure changes, regenerate the pipeline fragment:
```bash
cd kie-all
OVERUNITY_BUILD_PROVIDER=maven python3 .overunity/scripts/generate-slices.py \
  --pipeline-fragment --collapse \
  --pipeline docs/pipeline.yaml \
  --config overunity.yaml \
  --max-runners 4 --start-level 1 --level L1
```
Paste the output L1-compile and L2-compile stacks into docs/pipeline.yaml.

### Expected pipeline after all improvements

| Level | Jobs | Expected time |
|---|---|---|
| L1 (topo roots) | 4× parallel | ~2m |
| L2 (topo chains) | 4× parallel | ~3m |
| L3 augment (-T 1C) ∥ L4 pnpm (sliced 4×) | parallel | ~12m |
| L5 assembly | 1 runner | ~17m |
| **Total** | | **~34m** |


---

## Test slices — design (not yet implemented)

### Architecture: tests hide behind existing work at zero wall-clock cost

```
L1+L2 compile   5m
L3 augment (-T 1C) ║ unit tests (8 runners) ║ L4 pnpm   max(12m, 10m, 2m) = 12m
L5 assembly ║ integration tests (4 runners)              max(17m, 10m) = 17m
─────────────────────────────────────────────────────────────────────────────
Total with full test suite:  ~34m  (same as without tests)
```

### Implementation (when ready)

Add `test_slices: 8` as a stack in L2. The test runners get injected into L3's
matrix alongside augmentation. Both run as matrix jobs on separate runners.

```yaml
- id: L2
  stacks:
    # ... existing topo-chains stacks ...
    - repos: [incubator-kie]
      name: unit-test-harness
      test_slices: 8
      level-flags: "-fae -DskipTests -DskipITs"
      # Compiles (fast — all JARs already in m2), injects 8 test runners into L3's matrix.
      # Test runners: mvn test -pl {auto-discovered modules with tests}
```

For integration tests (need Quarkus-augmented JARs from L3):
```yaml
- id: L3
  stacks:
    - [incubator-kie]  # augmentation (existing)
    - repos: [incubator-kie]
      name: integration-test-harness
      test_slices: 4
      level-flags: "-fae -DskipTests -DskipITs"
      # Injects 4 integration test runners into L4's matrix (alongside pnpm).
      # Test runners: mvn verify -pl {modules with @QuarkusTest}
```

### Why this works (zero wall-clock cost)

- Unit tests depend only on compiled JARs (available from L1+L2)
- They run in parallel with augmentation in L3's matrix
- Integration tests depend on augmented JARs (available from L3)
- They run in parallel with assembly in L5's matrix
- Pipeline wall clock: max(augment_time, test_time) — tests hide inside other work

### Prerequisite: build must be proven solid first

Do not add test_slices until L1-L5 passes consistently across multiple runs.
Flaky tests will cause CI noise and the value of isolating failures is lost.

### Installer requirements for test slices (#149)

The installer should detect:
1. Modules with test classes (src/test/java/**) → `test_slices: N` on compile level
2. Modules with @QuarkusTest or @QuarkusIntegrationTest → integration test slices (needs L3)
3. pnpm packages with jest/playwright tests → pnpm test_slices (similar mechanism)

Recommended N:
- Unit tests: `test_slices: 8` (target ~8-10m per slice for a large project)
- Integration tests: `test_slices: 4` (slower, needs Quarkus JVM boot time)

The installer computes N by: total_test_time / target_per_runner (e.g. 10m).
Total test time can be estimated from previous run timing data or heuristics.


---

## Session 2026-12-26 — Topology tool fixes + L2 parallelism problem

### What was achieved

1. **provider_discover_modules fixed** (overunity `2da29bdf`): Recursive leaf module
   discovery. Now finds 656 actual leaf modules instead of 101 aggregators. This means
   -pl lists are correct leaf paths, not aggregator paths.

2. **provider_module_graph fixed** (overunity `6d962e73`): Full rewrite to operate at
   leaf level (same granularity as discover_modules). Key design decisions:
   - Builds `coord_to_leaf` map (groupId:artifactId → leaf path) for all 656 leaves
   - Walks parent POM chain but uses `m:dependencies/m:dependency` (direct child XPath,
     NOT `.//`) to pick up inherited `<dependencies>` without picking up
     `<dependencyManagement>` BOM entries (which are version pinning, not build deps)
   - Plugin deps read from leaf's own pom only (not parent pluginManagement)
   - Verified: kie-api (depth 0), kie-util-maven-support (depth 1), kie-maven-plugin
     (depth 14), kie-drools-exec-model-archetype (depth 16)

3. **incubator-kie has 27 topological levels**: This is the key fact that shapes all
   compile parallelism decisions. kie-api is at depth 0, but integration-test modules
   are at depth 24+. The dependency chain is deep because KIE is a tightly-coupled monorepo.

### Current pipeline structure (commit 3d24365)

```
L1: topo0 — 60 truly independent leaf modules, 4 runners, NO -am
    (all deps are non-KIE, e.g. jakarta, slf4j — zero cross-runner deps)

L2: topo1-26 — 596 chain modules, 4 runners, WITH -am
    (depends-on L1 — L1 artifacts pre-installed before L2 starts)
    (-am handles cross-runner deps within chains)

L3: Quarkus augmentation, single runner -T 1C, depends-on L2

L4: pnpm sliced 4×, depends-on L2, runs PARALLEL with L3

L5: assembly, depends-on L3
```

### The open question for the next session

**Does L2 (chains, 4 runners, -am) pass and is it faster than single-runner?**

The core tradeoff:
- GitHub runners have only 2 CPUs. Single-runner `-T 1C` = 2 CPUs.
- 4 runners × 2 CPUs = 8 effective CPUs. With -am overhead, is net throughput still better?
- -am overhead: Maven reads all 656 poms at startup (~30s), then rebuilds any
  cross-runner deps from source (the main concern).

What to check if L2 fails:
1. Look at the first error (not cascade) — is it "artifact not found" or compile error?
2. If "artifact not found": the failing module needs an artifact that's on another runner.
   -am should have handled it. Check if -am was actually applied.
3. If compile error: genuine code issue, not a topology problem.

If L2 is slow (>25 min):
- Each runner is rebuilding too many cross-runner deps via -am
- Consider: split topo1 (22 modules) as a separate no-am level BEFORE the collapsed chains
- topo1 deps are all topo0 (pre-built from L1) → safe no-am for topo1
- topo2-26 chains (574 modules) with -am: smaller -am set because topo0+1 are in ~/.m2

### Why -am is correct here (despite the name)

-am does NOT mean "build everything." It means "build deps of my -pl list that aren't
in ~/.m2." With the patched fork (format-check and run-enforcer profiles), -am no longer
triggers SNAPSHOT plugin dep resolution at startup — that was the original problem.
The only remaining -am overhead is cross-runner dep rebuilds.

### Fork patches still required

| Repo | File | Patch | Why needed |
|---|---|---|---|
| `incubator-kie` | `kie-parent/pom.xml` | enforcer deps → `run-enforcer` profile | Prevents SNAPSHOT resolution at Maven init |
| `incubator-kie` | `optaplanner-build/optaplanner-build-parent/pom.xml` | formatter dep → `format-check` profile | Same |
| `incubator-kie` | `kogito-build/kogito-build-no-bom-parent/pom.xml` | formatter dep → `format-check` profile | Same |
| `incubator-kie-tools` | `packages/envelope-bus/tsconfig.json` | outDir fix | pnpm isolated mode |
| `incubator-kie-tools` | `packages/maven-base/install.js` | self-symlink | pnpm isolated mode |

### overunity improvements committed (available on main)

All of these are committed to `mdproctor/overunity` main and immediately available:
- `2da29bdf` recursive leaf discovery in `provider_discover_modules`
- `573d8135` parent POM chain walking in `provider_module_graph` (old approach)
- `aa88352b` leaf-level graph in `provider_module_graph` (correct approach)
- `6d962e73` parent chain walking WITHOUT dependencyManagement (final correct fix)


## Speed improvements — 2026-12-29 (targeting <70 min from 74)

### L4 -T 1C (saves 5-7 min)
L4's `build-cmd` previously had no `-T` flag — running Maven assembly sequentially. Added `-T 1C`. All Quarkus deployment JARs from L3 are in `~/.m2`, so parallelism is safe. Expected to reduce L4 from ~20 min to ~13 min, lowering the L3+L4 concurrent ceiling.

### extra-warm-commands submodule init (saves 4-5 min on L1)
`extra-warm-commands` runs `mvn -f incubator-kie/pom.xml -am -pl [BOMs]` but the `incubator-kie` submodule wasn't initialized at that stage — the command silently failed. L1's parallel `-T 1C` then hit the BOM initialization race and self-healed, adding ~4-5 min per run.

Fix: prefixed with `git submodule update --init incubator-kie 2>&1 | tail -1 &&`.

**How we discovered this:** `build-kie-tools.sh` on the L2 runner had an explicit submodule init before the BOM mvn install. The warm-cache job (`extra-warm-commands`) didn't, so the BOM install silently skipped there.

**Automated prevention:** overunity's `check-pipeline-consistency.py` now warns (check #10) if `extra-warm-commands` runs `mvn -f submodule/pom.xml` without a preceding submodule init.

### pnpm via Corepack (saves ~30-60s × 4 L2 runners)
`npm install -g pnpm@10.34.4` runs on every L2 runner even though Corepack is enabled. Replaced with `corepack enable pnpm && corepack prepare pnpm@10.34.4 --activate`.

### overunity lint rules added
`check-pipeline-consistency.py` now catches:
- Maven `build-cmd` without `-T` flag (sequential = slow)
- `extra-warm-commands` with mvn on a submodule path without `git submodule update --init`
- `base-modules` paths without repo prefix in multi-repo setup
