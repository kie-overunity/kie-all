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

# Ensure Maven can access both L0 artifacts (in ~/.m2) and Central (for plugins like maven-help)
# Do NOT set offline=true — maven-base package runs mvn help:evaluate which needs plugin download
mkdir -p "$HOME/.m2"

# git init so kie-tools--bootstrap has a git repo context
git -C "$TOOLS_DIR" init
git -C "$TOOLS_DIR" add .
GIT_AUTHOR_NAME=overunity GIT_AUTHOR_EMAIL=ci@overunity.dev \
GIT_COMMITTER_NAME=overunity GIT_COMMITTER_EMAIL=ci@overunity.dev \
  git -C "$TOOLS_DIR" commit -m "snapshot" || echo "  (nothing to commit)"

# Install all workspace packages.
# DROOLS_AND_KOGITO__skip=true: prevents install.js from cleaning the dist
# folder that overunity's artifact-install step already seeded with L0 Maven
# artifacts. We write buildInfo.json after install when env module is available.
# Pre-install helm-docs so runtime-tools-consoles-helm-chart install script finds it.
# That script does `which helm-docs || go install ...` but the go bin path isn't in
# PATH for the subsequent execSync that actually runs helm-docs. Installing here first
# into /usr/local/bin ensures it's globally accessible.
echo "=== installing helm-docs ==="
if ! command -v helm-docs &>/dev/null; then
  go install github.com/norwoodj/helm-docs/cmd/helm-docs@v1.13.1
  cp "$(go env GOPATH)/bin/helm-docs" /usr/local/bin/helm-docs
  echo "  helm-docs installed: $(helm-docs --version)"
else
  echo "  helm-docs already available: $(helm-docs --version)"
fi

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

# Build packages (skip examples and container images)
echo "=== pnpm build ==="
KIE_TOOLS_BUILD__runTests=false \
KIE_TOOLS_BUILD__buildContainerImages=false \
KIE_TOOLS_BUILD__buildExamples=false \
  pnpm -r --filter './packages/**' --workspace-concurrency=1 build:prod

echo "=== kie-tools build: done ==="
