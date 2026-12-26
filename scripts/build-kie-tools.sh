#!/usr/bin/env bash
# Build script for incubator-kie-tools
# Called by overunity pipeline L1 build-cmd.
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

# Install all workspace packages.
# DROOLS_AND_KOGITO__skip=true: prevents install.js from cleaning the dist
# folder that overunity's artifact-install step already seeded with L0 Maven
# artifacts. We write buildInfo.json after install when env module is available.
echo "=== pnpm install ==="
cd "$TOOLS_DIR"
# Allow drools-and-kogito to run — it transforms 999-SNAPSHOT artifacts from L0
# into 999-20261203-local versions that maven-base and other packages expect.
# The 1822 jars seeded from L0 via artifact-install are in its -Dmaven.repo.local.tail.
DROOLS_AND_KOGITO__skip=false pnpm install
echo "  node_modules bins: $(ls node_modules/.bin/ 2>/dev/null | wc -l | tr -d ' ')"

# Write drools-and-kogito buildInfo.json now that env module is installed.
# This marks the seeded dist as valid so future builds say "Nothing to do."
DROOLS_PKG="$TOOLS_DIR/packages/drools-and-kogito"
DROOLS_BUILDINFO="$DROOLS_PKG/dist/buildInfo.json"
mkdir -p "$DROOLS_PKG/dist"
KOGITO_VERSION=$(node -e "try{const e=require('$DROOLS_PKG/env/index.js');console.log(e.env.versions.kogito)}catch(e){console.log('')}" 2>/dev/null || echo "")
DROOLS_GITREF=$(node -e "try{const e=require('$DROOLS_PKG/env/index.js');console.log(e.env.droolsAndKogito.repos.drools.gitRef)}catch(e){console.log('')}" 2>/dev/null || echo "")
if [ -n "$KOGITO_VERSION" ] && [ -n "$DROOLS_GITREF" ]; then
  echo "{\"kogitoVersion\":\"$KOGITO_VERSION\",\"droolsRepoGitRef\":\"$DROOLS_GITREF\"}" > "$DROOLS_BUILDINFO"
  echo "  buildInfo.json written (kogitoVersion=$KOGITO_VERSION droolsGitRef=$DROOLS_GITREF)"
else
  echo "  Warning: could not write buildInfo.json — env module unavailable"
fi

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
