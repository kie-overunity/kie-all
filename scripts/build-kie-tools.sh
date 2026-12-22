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
  <servers>
    <server>
      <id>github</id>
      <username>${env.GITHUB_ACTOR}</username>
      <password>${env.GITHUB_TOKEN}</password>
    </server>
    <server>
      <id>central</id>
      <username>${env.GITHUB_ACTOR}</username>
      <password>${env.GITHUB_TOKEN}</password>
    </server>
  </servers>
</settings>
EOF
echo "  Maven settings configured with GITHUB_TOKEN"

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
