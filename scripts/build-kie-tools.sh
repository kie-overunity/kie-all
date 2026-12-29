#!/usr/bin/env bash
# Build script for incubator-kie-tools
# Called by overunity pipeline L2 build-cmd.
# Artifact seeding (org/kie, org/drools etc → drools-and-kogito dist) is
# handled by overunity's artifact-install step in pipeline.yaml before this runs.

set -euo pipefail

WORKSPACE_ROOT="$(pwd)"
TOOLS_DIR="$WORKSPACE_ROOT/incubator-kie-tools"

echo "=== kie-tools build: starting ==="
echo "  workspace: $WORKSPACE_ROOT"
echo "  tools dir: $TOOLS_DIR"

# Activate pnpm via Corepack (already enabled by overunity); fall back to npm install
corepack enable pnpm 2>/dev/null && corepack prepare pnpm@10.34.4 --activate 2>/dev/null || npm install -g pnpm@10.34.4 --foreground-scripts
echo "  pnpm: $(pnpm --version)"

# Set global git identity — some packages (e.g. kie-sandbox-accelerator-quarkus)
# run git commit during build:prod. Without it git exits 128: "empty ident name not allowed".
git config --global user.name "overunity"
git config --global user.email "ci@overunity.dev"

# Ensure Maven can access both L0 artifacts (in ~/.m2) and Central (for plugins like maven-help)
# Do NOT set offline=true — maven-base package runs mvn help:evaluate which needs plugin download
mkdir -p "$HOME/.m2"

# git init so kie-tools--bootstrap has a git repo context
git -C "$TOOLS_DIR" init
git -C "$TOOLS_DIR" add .
git -C "$TOOLS_DIR" commit -m "snapshot" || echo "  (nothing to commit)"

DROOLS_DIST="$TOOLS_DIR/packages/drools-and-kogito/dist/1st-party-m2/repository"

# Install BOM/parent POMs before pnpm install.
# Maven's BOM import resolution (<scope>import</scope>) requires the .pom to be in
# local repo. The warm-cache extra-warm-commands may fail silently if the submodule
# isn't checked out at that stage. We also clear .lastUpdated negative cache files so
# Maven doesn't skip resolution due to a cached "not found" from a previous attempt.
echo "=== installing KIE BOM POMs ==="
git -C "$WORKSPACE_ROOT" submodule update --init incubator-kie 2>&1 | tail -3
find "$HOME/.m2/repository/org/drools" -name "*.lastUpdated" -delete 2>/dev/null || true
find "$HOME/.m2/repository/org/kie" -name "*.lastUpdated" -delete 2>/dev/null || true
find "$HOME/.m2/repository/org/jbpm" -name "*.lastUpdated" -delete 2>/dev/null || true
mvn -f "$WORKSPACE_ROOT/incubator-kie/pom.xml" -am \
    -DskipTests -DskipITs -Denforcer.skip=true -Dcheckstyle.skip=true -Dformatter.skip=true \
    -Darchunit.skip=true -ntp -q install \
    -pl bom/kie-core-bom,bom/drools-bom,bom/kie-efesto-bom,bom/kie-dmn-bom,bom/kie-pmml-bom,kie-parent-drools,kogito-runtimes-parent,kogito-build/kogito-build-parent,kogito-build/kogito-kie-bom,kogito-bom,kogito-quarkus/bom,kogito-apps-bom,kogito-apps-build-parent,kogito-apps-parent,kogito-springboot/bom,kogito-apps-quarkus/kogito-apps-quarkus-bom,kogito-apps-springboot/kogito-apps-springboot-bom
echo "  KIE BOM POMs installed"

# Tell jbang where to find KIE runtime JARs — use ~/.m2 since drools-and-kogito
# exits early (non-local version) and L1 installs the JARs there via artifact sweep.
export DROOLS_AND_KOGITO_LOCAL_M2_REPO="$HOME/.m2/repository"

# Skip Quarkus augmentation in compile-only CI — deployment JARs are unavailable.
# Packages read this via $(build-env quarkus.build --not) in their build:prod scripts.
export KIE_TOOLS_BUILD__quarkusBuild=false


# Install all workspace packages.
# drools-and-kogito exits early: KOGITO_RUNTIME_version=10.3.0-SNAPSHOT does not end
# in -local, so install.js fires the skip guard ("Detected a non-local version... Done.").
# No clone, no Maven build, no version transform. KIE artifacts come from L1 via ~/.m2.
echo "=== pnpm install ==="
cd "$TOOLS_DIR"
pnpm install
echo "  node_modules bins: $(ls node_modules/.bin/ 2>/dev/null | wc -l | tr -d ' ')"

# @kie-tools-core/envelope-bus has src-tests/ that import from themselves via
# @kie-tools-core/envelope-bus/dist/api — a self-referential package import.
# In pnpm isolated mode, a package's own node_modules/ doesn't include itself,
# so tsc during build:tests cannot resolve the import (TS2307).
# Fix: compile main sources manually (creates dist/), then exclude from recursive
# build so build:tests is never attempted. We don't run tests anyway.
echo "=== build envelope-bus (main sources only) ==="
cd "$TOOLS_DIR/packages/envelope-bus"
npx rimraf dist
npx tsc -p tsconfig.json
cd "$TOOLS_DIR"

# Build packages (skip examples and container images)
# envelope-bus excluded — built above without the failing build:tests step
#
# In slice mode, build-level.sh passes --filter flags as script arguments ($@).
# --workspace-concurrency=1 is REQUIRED in both modes: without it pnpm starts
# packages concurrently before their dependencies' dist/ exists, causing cascading
# "Cannot find module" errors that look like TypeScript source bugs.
echo "=== pnpm build ==="
if echo "$*" | grep -q -- "--filter"; then
  # Slice mode: use the --filter flags passed by build-level.sh (already includes
  # --workspace-concurrency=1 from provider_slice_flags in overunity)
  KIE_TOOLS_BUILD__runTests=false \
  KIE_TOOLS_BUILD__buildContainerImages=false \
  KIE_TOOLS_BUILD__buildExamples=false \
    pnpm "$@" build:prod
else
  # Full build mode
  KIE_TOOLS_BUILD__runTests=false \
  KIE_TOOLS_BUILD__buildContainerImages=false \
  KIE_TOOLS_BUILD__buildExamples=false \
    pnpm -r --filter './packages/**' --filter '!@kie-tools-core/envelope-bus' --workspace-concurrency=1 build:prod
fi

echo "=== kie-tools build: done ==="
