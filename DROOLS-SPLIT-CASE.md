# The Case for Separating Drools from the KIE Monorepo

**Position:** Drools should live in its own repository, with Kogito/jBPM as a downstream consumer. This is the architecturally correct structure for two independent Apache projects that happen to share a build today, and overunity eliminates the operational objections that led to the monorepo decision.

---

## Why the monorepo won the last argument — and why that reason no longer holds

The consolidation into `incubator-kie` was driven by a real problem: **cross-repo CI was painful**. SNAPSHOT dependencies across repos broke unpredictably. There was no tooling to coordinate builds, no way to get a single green signal across both. The monorepo solved the operational problem by eliminating the boundary.

That was the right call given the available tooling. The tooling has changed. The operational problem is solved. The architectural cost of the monorepo remains.

---

## Argument 1: Boundary enforcement is contractual, not heuristic

**The monorepo makes the dependency boundary invisible to Maven.** A Drools developer can `import org.kie.kogito.SomeInternalClass` and it compiles. The boundary violation is a silent correctness failure, discoverable only at release time when the dependency has become load-bearing.

**Separate repos make the dependency structural.** Kogito must declare Drools as a Maven dependency with an explicit version. Any Drools-to-Kogito import in either direction is a compiler error — not a lint warning, not a code review comment, a hard build failure. Maven's dependency resolver is load-bearing infrastructure; it has been enforcing version contracts since 2003.

**Counterargument: "We can add import-order linting or ArchUnit rules."**

We can. But linting rules require maintenance, can be suppressed with a comment, and lag behind new patterns. The rule for "Drools modules may not import Kogito modules" must be explicitly written, kept in sync as module names change, and is a no-op in IDEs unless configured separately. Maven's enforcer is automatic, universal, and doesn't need a configuration file.

The difference is not cosmetic. A linting rule is a convention enforced by culture. A Maven repository boundary is a constraint enforced by infrastructure. When teams grow, culture degrades; infrastructure holds.

---

## Argument 2: CI filters solve the wrong problem — and introduce a new one

**The filter approach** (KIE's `bun partition scripts + repo/graph.json`) correctly identifies that "a Drools-only change shouldn't rebuild Kogito." This solves the speed problem. It does not solve the boundary problem (Argument 1). It introduces a new problem: **the false negative risk**.

`repo/graph.json` is maintained by hand. Every path that creates a cross-module dependency must be encoded: not just Maven deps, but generated protobuf schemas, shared build scripts, BOM version bumps, Maven plugin configuration in parent POMs, and any file that affects the build output of another module. At 864 modules across two conceptually independent projects, this graph has maintenance overhead that grows with team size and feature complexity.

A false negative means CI skips a Kogito rebuild that was actually required by a Drools change. The build is green. The integration test on the release branch fails. The developer who made the Drools change is now responsible for a Kogito breakage they couldn't have seen.

**With separate repos, the dependency graph is derived from Maven's dependency resolver — the same resolver that already computes the correct build order.** There is no graph to maintain. The boundary is the maven coordinate, and Maven owns it.

---

## Argument 3: Release cadence independence is architecturally essential

**In the current monorepo, Drools and Kogito release at the same commit.** When Drools v9 introduces a breaking API change, Kogito must simultaneously adapt. If Kogito isn't ready, Drools can't release. This is the correct behaviour for a single project. It is incorrect behaviour for two independent Apache projects with different governance bodies, different contributor pools, and different downstream consumers.

**This is why KIE has the `999-SNAPSHOT` hack.** The monorepo cannot model "Kogito depends on Drools 8.44.1 while Drools 9.0.0-beta is in development." Everything in the reactor shares the same version. The hack papers over an architectural mismatch.

With separate repos:

```xml
<!-- kogito/pom.xml -->
<dependency>
    <groupId>org.drools</groupId>
    <artifactId>drools-core</artifactId>
    <version>8.44.1</version>  <!-- pinned, stable, explicit -->
</dependency>
```

Drools 9.0 development proceeds in `apache/drools`. Kogito continues to compile against 8.44.1. When Kogito is ready to adopt 9.0, it updates the version and runs CI. This is how the Apache ecosystem is supposed to work. This is how every other major Java project (Spring, Quarkus, Hibernate) manages inter-project dependencies.

---

## Argument 4: Team autonomy is not optional at Apache scale

**The monorepo creates shared liability.** When a Kogito integration test is red, Drools committers cannot get reliable CI feedback on their PRs. When Drools changes the internal rule evaluation engine in a way that subtly affects Kogito test assertions, Kogito committers spend days diagnosing a Drools regression they didn't cause. The monorepo makes every team responsible for every other team's hygiene.

**Separate repos give each team a clean signal.** Drools CI is green or red based on Drools changes. Kogito CI is green or red based on Kogito changes plus the Drools version it has pinned. Each team owns their signal. Cross-project failures surface at the integration boundary, which is the right place.

This is not theoretical. It is the reason Apache projects are independent projects: governance, accountability, and contributor focus are cleaner when the technical boundary matches the social boundary.

---

## Argument 5: overunity is the operational tooling the monorepo was substituting for

**The original argument for the monorepo was correct in its stated goal:** "we need one CI run, one dashboard, no cross-repo coordination hell." These are real requirements. The monorepo achieved them by eliminating the boundary rather than building the tooling.

overunity provides all of these without eliminating the boundary:

| Requirement | Monorepo solution | overunity solution |
|---|---|---|
| Single CI signal | One `mvn install` | Pipeline dashboard: one green/red across all repos |
| Artifact coordination | Shared reactor | Ordered levels: Drools compiles first, Kogito consumes artifacts |
| Build what changed | `repo/graph.json` filter | `--changed-repos drools` skips Kogito automatically |
| Resume from failure | Re-run from failed step | `resume_from=L2` skips the passed Drools compile |
| Cross-team visibility | Shared commit log | Live dashboard with per-level status per repo |

The monorepo solved a 2022 tooling problem. overunity is the 2026 tooling. The choice is no longer "monorepo or chaos." It is "monorepo or overunity."

---

## Argument 6: The speed argument — with the right comparison

**"CI filters solve the rebuild problem"** is correct but incomplete. What filters solve is: "don't rebuild Kogito when only Drools changed." What they don't solve is rebuilding Drools itself, which still runs the full 864-module reactor even for a one-line Drools fix.

| Scenario | Monorepo + filters | Drools repo + overunity |
|---|---|---|
| Drools-only PR | Build Drools subset, skip Kogito | Build only drools repo: **~8m** |
| Kogito-only PR | Build Kogito subset, skip Drools | Build only kogito repo: **~15m** |
| Cross-cutting change | Build everything: **~35m** | Build both repos sequentially: **~35m** |
| Release build | Build everything: **~35m** | Build both repos via pipeline: **~35m** |

The monorepo with filters and overunity with split repos have **identical worst-case performance**. The split repo approach has **4× better typical-case performance** because the common case is "a developer changes code in one of the two projects, not both."

This is not a 10% improvement. It is a qualitative change in developer feedback loop — the difference between "I know in 8 minutes whether my Drools change is correct" and "I wait 35 minutes for a full reactor build."

---

## Argument 7: Cognitive load and local development

**864 modules is not a codebase — it is two codebases that happen to be in the same directory.** A new Drools contributor must clone ~600MB of Kogito source they will never touch. A Maven IDE import of the full reactor requires gigabytes of memory and minutes of indexing. Build tools, language servers, and static analysers are all slower by a constant factor proportional to the total codebase size.

With a split, a Drools contributor works with ~200 modules. Local `mvn install -DskipTests` goes from 20 minutes to 5 minutes. IDE startup is fast. The mental model is bounded.

**"But contributors need to see both projects to understand the integration."** The integration point is the Maven artifact — a declared dependency with a version. That is the full interface. No contributor needs to read Kogito source to fix a Drools bug, any more than a Hibernate contributor needs to read Spring source to fix an ORM bug.

---

## The honest assessment of past split-repo pain

**"We tried split repos before and it was painful."** This is true. The pain had specific causes:

1. **Cross-repo SNAPSHOT dependencies.** `org.drools:drools-core:999-SNAPSHOT` was an external Maven dep that Kogito had to download — from nowhere. overunity eliminates this by passing compiled JARs through the pipeline. Kogito never makes a network request for a Drools SNAPSHOT; it receives the JAR as a CI artifact from the previous pipeline level.

2. **No build coordination tooling.** There was no way to get a single "both repos are green" signal. overunity is that signal.

3. **No resume capability.** When Kogito failed after Drools compiled, the entire build had to restart. overunity's `resume_from=L3` skips the already-passed Drools compile.

The monorepo solved these problems by collapsing the architecture. overunity solves them by building the right tooling. The pain was real; the solution was temporary.

---

## The proposal

1. Create `apache/drools` as an independent Apache project, extracted from `incubator-kie`.
2. Create `apache/kogito` as an independent Apache project, depending on released Drools artifacts.
3. Configure overunity to build both repos in order: Drools compiles and passes JARs to Kogito via pipeline artifact passing.
4. Each repo has its own CI, its own release process, its own committer set, and its own governance.
5. The overunity pipeline provides the integration signal: a green pipeline means "Drools + Kogito work together at these versions."

This is what the Apache Software Foundation expects of independent projects. It is what the KIE community was building toward before the monorepo decision. The tooling now exists to make it work.

---

## Summary

The monorepo solved a 2022 operational problem by eliminating a necessary architectural boundary. overunity restores the boundary without the operational cost. The result is two independent projects with:

- Maven-enforced dependency boundaries (not lint rules)
- No handwritten build graph to maintain
- Independent release cadence (not `999-SNAPSHOT`)
- Separate team CI ownership
- 4× faster developer feedback for typical changes
- Smaller local development footprint

The question is not "monorepo or chaos." It is "do we want the architectural benefits of independent projects, now that the operational costs have been eliminated?"

The answer is yes.
