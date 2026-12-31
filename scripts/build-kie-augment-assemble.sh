#!/usr/bin/env bash
# Quarkus augmentation + assembly — ONLY modules that need it.
#
# L1 already compiled all 656 modules and installed them to ~/.m2.
# This step runs Quarkus augmentation on the ~60 modules that have
# quarkus-maven-plugin — not the full 730-module reactor.
#
# Uses overunity's provider_augment_modules to discover them. The
# provider walks the reactor tree and filters for quarkus-maven-plugin,
# excluding orphaned POMs that exist on disk but aren't in the reactor.
set -euo pipefail

REPO_DIR="incubator-kie"
PROVIDER_SH=".overunity/scripts/providers/maven/provider.sh"

source "$PROVIDER_SH"
QUARKUS_MODULES=$(provider_augment_modules "$REPO_DIR")

MODULE_COUNT=$(echo "$QUARKUS_MODULES" | tr ',' '\n' | wc -l | tr -d ' ')
echo "=== augment-assemble: $MODULE_COUNT Quarkus modules (scoped, not full reactor) ==="

mvn -f "$REPO_DIR/pom.xml" -fae -T 1C \
  -pl "$QUARKUS_MODULES" -am \
  -DskipTests -DskipITs \
  -Dinvoker.skip=true -Darchetype.test.skip=true -Denforcer.skip=true \
  -Dcheckstyle.skip=true -Dformatter.skip=true -Darchunit.skip=true \
  -Dsurefire.redirectTestOutputToFile=true -Dquarkus.container-image.build=false \
  install
