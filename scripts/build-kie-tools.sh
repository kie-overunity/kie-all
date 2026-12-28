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

# Install correct pnpm version
npm install -g pnpm@10.34.4 --foreground-scripts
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

# Diagnostic: check path state before pnpm install
BOM_PATH="$HOME/.m2/repository/org/kie/kogito/kogito-apps-bom/999-overunity/kogito-apps-bom-999-overunity.pom"
DROOLS_DIST="$TOOLS_DIR/packages/drools-and-kogito/dist/1st-party-m2/repository"
if [ -f "$BOM_PATH" ]; then
  echo "  BOM at correct path: $BOM_PATH"
else
  echo "  BOM NOT at ~/.m2/repository/org/kie/kogito/..."
  echo "  ~/.m2/repository/org/kie contents: $(ls "$HOME/.m2/repository/org/kie" 2>/dev/null | tr '\n' ' ')"
  echo "  drools-and-kogito dist top-level: $(ls "$DROOLS_DIST" 2>/dev/null | tr '\n' ' ')"
  echo "  kogito-apps-bom in dist: $(find "$DROOLS_DIST" -path "*kogito-apps-bom*" -name "*.pom" 2>/dev/null | head -3)"
fi

# Copy L1 KIE JARs from drools-and-kogito/dist to the correct Maven path.
# artifact-install strips the filter prefix (org/kie → kogito/...).
# We need org/kie/kogito/... in ~/.m2 for maven-base's mvn to find kogito-apps-bom.
if [ -d "$DROOLS_DIST" ]; then
  mkdir -p "$HOME/.m2/repository/org/kie"
  cp -rn "$DROOLS_DIST/." "$HOME/.m2/repository/org/kie/"
  echo "  Seeded KIE JARs into ~/.m2/repository/org/kie"
fi

# Install all workspace packages.
# drools-and-kogito exits early: KOGITO_RUNTIME_version=999-overunity does not end
# in -local, so install.js fires the skip guard at line 37-44 ("Detected a non-local
# version... Done."). No clone, no Maven build, no version transform.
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
