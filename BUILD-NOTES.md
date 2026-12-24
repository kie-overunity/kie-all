# KIE-all Build Notes

Debugging history for the overunity L1 (Maven) + L2 (pnpm) pipeline.
Captures what was tried, what failed, and why — so future sessions don't loop.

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

Fix: `-Dquarkus.build.skip=true` — skips Quarkus augmentation entirely. Produces valid Maven JARs, not Quarkus-deployable applications, but L2 (pnpm) doesn't need Quarkus augmentation.

**Race 2 — maven-invoker-plugin sub-builds**

`maven-invoker-plugin` in `drools-kie-ci-with-domain-tests`, `drools-kie-ci-without-domain-tests`, and `test-integration-prebuilt-tests` launches sub-Maven processes to test the kie-maven-plugin (KJAR building). With `-T 1C`, these sub-builds start only ~3 minutes in, before the KIE artifacts they depend on are installed in `~/.m2`.

Fix: `-Dinvoker.skip=true` — the invoker-plugin equivalent of `-DskipTests`. Consistent with our overall skip-tests intent (`-DskipTests -DskipITs`).

### Why sequential builds (no `-T 1C`) aren't practical

Maven's reactor ordering guarantees deployment JARs are installed before anything that uses them. This eliminates both race conditions. But 864 modules sequentially takes 2–4 hours vs ~40 min with `-T 1C`. Within the 6-hour Actions limit but impractical for iteration.

### Current working flags

```
-T 1C -DskipTests -DskipITs -Dinvoker.skip=true -Dquarkus.build.skip=true \
-Denforcer.skip=true -Dcheckstyle.skip=true -Dformatter.skip=true \
-Darchunit.skip=true -Dsurefire.redirectTestOutputToFile=true -fae
```

### How KIE's own CI handles this

KIE's CI never does exactly what we do (all 864 modules + skip tests + parallel):

| KIE CI mode | Approach | Why race conditions don't appear |
|---|---|---|
| PR upstream pass | `-T 1C -DskipTests -DskipITs -pl "$upstream_modules"` | `-pl` excludes Quarkus app modules and invoker test modules |
| PR affected pass | `-pl "$affected_modules" -Dfull -Dreproducible` | Limited module set, runs tests |
| Push full build | `-fae -Dfull -Dreproducible install` (no `-T 1C`) | Sequential, runs all tests — deployment JARs installed before they're needed |

### Long-term fix (future overunity work)

A Quarkus-aware pre-pass level: build all extension deployment modules first, then everything else in parallel. This would make the full parallel build work without `-Dquarkus.build.skip=true`. Tracked in `IMPROVEMENTS.md`.

## setup-java version

Use `setup-java@v6` — matches KIE's actual CI and bundles Maven 3.9.16 (required by KIE). The `maven-version:` input to setup-java@v6 is **ignored** (warning appears in logs). Maven version comes from the bundled version in the action, not this parameter.

## L2 pnpm state

- `artifact-install` in `pipeline.yaml` seeds 1822 KIE JARs → `drools-and-kogito/dist/1st-party-m2/repository`
- `drools-and-kogito "Skip is on. Exiting."` in logs = seeding worked correctly (the skip guard fires when dist is already populated)
- `DROOLS_AND_KOGITO__skip=false` in `scripts/build-kie-tools.sh` — drools-and-kogito runs and transforms `999-SNAPSHOT` → `999-20261203-local` versions that `maven-base` and other packages expect
- `maven-base` previously failed needing `kogito-apps-bom:999-20261203-local` — this is what drools-and-kogito produces
- Do NOT set `DROOLS_AND_KOGITO__skip=true` — that skips the version transform and downstream packages fail
- Do NOT set Maven offline mode — `maven-base` runs `mvn help:evaluate` which needs to download the maven-help plugin on first run
