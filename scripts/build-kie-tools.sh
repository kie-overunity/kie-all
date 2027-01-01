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

# Tell jbang where to find KIE runtime JARs — use ~/.m2 since drools-and-kogito
# exits early (non-local version) and L1 installs the JARs there via artifact sweep.
export DROOLS_AND_KOGITO_LOCAL_M2_REPO="$HOME/.m2/repository"

# Quarkus augmentation enabled — 4 packages (jbpm-quarkus-devui, extended-services-java,
# dev-deployment-quarkus-blank-app, jbpm-spring-boot-dev-console) run standalone mvn builds
# that resolve deps from ~/.m2 (populated by L1). No dependency on augment-assemble.

# Override incubator-kie-tools' hardcoded kogito version (10.3.0 release) to match
# incubator-kie's SNAPSHOT POMs. Without this, maven-base injects 10.3.0 into its
# pom.xml and tries to resolve BOMs from Central where they don't exist.
export KOGITO_RUNTIME_version=10.3.0-SNAPSHOT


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
# envelope-bus excluded via slice-excludes in pipeline.yaml — overunity applies
# the negation filter automatically. The manual tsc build above creates dist/.
#
# --workspace-concurrency=1 is REQUIRED: without it pnpm starts packages
# concurrently before their dependencies' dist/ exists, causing cascading
# "Cannot find module" errors that look like TypeScript source bugs.
# Mode-driven flags: compile skips packaging and tests; full includes everything.
BUILD_MODE="${OVERUNITY_BUILD_MODE:-compile}"
CONTAINER_IMAGES=false
RUN_TESTS=false
if [ "$BUILD_MODE" != "compile" ]; then
  CONTAINER_IMAGES=true
  RUN_TESTS=true
fi

echo "=== pnpm build (mode=$BUILD_MODE, containers=$CONTAINER_IMAGES, tests=$RUN_TESTS) ==="
if [ "${OVERUNITY_SLICE_MODE:-}" = "true" ]; then
  KIE_TOOLS_BUILD__runTests=$RUN_TESTS \
  KIE_TOOLS_BUILD__buildContainerImages=$CONTAINER_IMAGES \
    pnpm $OVERUNITY_SLICE_FILTERS build:prod
else
  KIE_TOOLS_BUILD__runTests=$RUN_TESTS \
  KIE_TOOLS_BUILD__buildContainerImages=$CONTAINER_IMAGES \
    pnpm -r --filter './packages/**' --filter '!@kie-tools-core/envelope-bus' --workspace-concurrency=1 build:prod
fi

echo "=== kie-tools build: done ==="
