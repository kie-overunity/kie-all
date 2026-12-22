#!/usr/bin/env bash
# Build script for incubator-kie-tools
# Called by overunity pipeline L1 build-cmd

set -euo pipefail

WORKSPACE_ROOT="$(pwd)"
TOOLS_DIR="$WORKSPACE_ROOT/incubator-kie-tools"

echo "=== kie-tools build: starting ==="
echo "  workspace: $WORKSPACE_ROOT"
echo "  tools dir: $TOOLS_DIR"
echo "  pnpm: $(pnpm --version 2>/dev/null || echo 'not found')"

# pnpm install with correct version
npm install -g pnpm@10.34.4 --foreground-scripts
echo "  pnpm installed: $(pnpm --version)"

# git init so kie-tools--bootstrap has a git repo to work with
git -C "$TOOLS_DIR" init
git -C "$TOOLS_DIR" add .
GIT_AUTHOR_NAME=overunity GIT_AUTHOR_EMAIL=ci@overunity.dev \
GIT_COMMITTER_NAME=overunity GIT_COMMITTER_EMAIL=ci@overunity.dev \
  git -C "$TOOLS_DIR" commit -m "snapshot" || echo "  (nothing to commit — using existing history)"

# Configure Maven to use GITHUB_TOKEN for GitHub Packages (needed by drools-and-kogito)
mkdir -p "$HOME/.m2"
cat > "$HOME/.m2/settings.xml" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<settings>
  <offline>true</offline>
</settings>
EOF
echo "  Maven settings: offline mode (using L0 artifacts from ~/.m2)"

# Seed drools-and-kogito dist from L0 Maven artifacts
# The package checks dist/1st-party-m2/repository and dist/buildInfo.json
# to decide whether to skip cloning + building Drools from scratch.
DROOLS_PKG="$TOOLS_DIR/packages/drools-and-kogito"
DROOLS_M2="$DROOLS_PKG/dist/1st-party-m2/repository"
DROOLS_BUILDINFO="$DROOLS_PKG/dist/buildInfo.json"
mkdir -p "$DROOLS_M2"

# Copy relevant Maven artifact groups from L0's output in ~/.m2/repository
for group in org/kie org/drools org/jbpm org/optaplanner; do
  if [ -d "$HOME/.m2/repository/$group" ]; then
    mkdir -p "$DROOLS_M2/$group"
    cp -r "$HOME/.m2/repository/$group/." "$DROOLS_M2/$group/"
    echo "  Seeded $group ($(find "$DROOLS_M2/$group" -name "*.jar" | wc -l | tr -d ' ') jars)"
  fi
done

# Read kogito version and drools gitRef from the workspace config
KOGITO_VERSION=$(node -e "try{const e=require('$TOOLS_DIR/packages/drools-and-kogito/env/index.js');console.log(e.env.versions.kogito)}catch(e){console.log('')}" 2>/dev/null || echo "")
DROOLS_GITREF=$(node -e "try{const e=require('$TOOLS_DIR/packages/drools-and-kogito/env/index.js');console.log(e.env.droolsAndKogito.repos.drools.gitRef)}catch(e){console.log('')}" 2>/dev/null || echo "")
echo "  kogitoVersion=$KOGITO_VERSION droolsGitRef=$DROOLS_GITREF"

# Write buildInfo.json so drools-and-kogito detects the dist as valid
if [ -n "$KOGITO_VERSION" ] && [ -n "$DROOLS_GITREF" ]; then
  echo "{\"kogitoVersion\":\"$KOGITO_VERSION\",\"droolsRepoGitRef\":\"$DROOLS_GITREF\"}" > "$DROOLS_BUILDINFO"
  echo "  Wrote buildInfo.json — drools-and-kogito will use L0 artifacts"
else
  echo "  Warning: could not read kogito version/gitRef — drools-and-kogito may rebuild"
fi

# Install all workspace packages
echo "=== pnpm install ==="
cd "$TOOLS_DIR"
pnpm install
echo "  node_modules bins: $(ls node_modules/.bin/ 2>/dev/null | wc -l)"

# Build packages only (skip examples and container images)
echo "=== pnpm build ==="
KIE_TOOLS_BUILD__runTests=false \
KIE_TOOLS_BUILD__buildContainerImages=false \
KIE_TOOLS_BUILD__buildExamples=false \
  pnpm -r --filter './packages/**' --workspace-concurrency=1 build:prod

echo "=== kie-tools build: done ==="
