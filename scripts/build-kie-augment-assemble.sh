#!/usr/bin/env bash
# Two-stage Maven build for incubator-kie: compile then augment+assemble.
# Stage 1: multi-threaded compile (-T 1C), Quarkus skipped — fast.
# Stage 2: single-threaded augmentation + assembly — no -T (Quarkus unsafe to parallelize).
# Maven's incremental compiler skips recompilation in Stage 2 (target/classes from Stage 1).
set -euo pipefail

COMMON_FLAGS="-f incubator-kie/pom.xml -fae -DskipTests -DskipITs \
  -Dinvoker.skip=true -Darchetype.test.skip=true -Denforcer.skip=true \
  -Dcheckstyle.skip=true -Dformatter.skip=true -Darchunit.skip=true \
  -Dsurefire.redirectTestOutputToFile=true -Dquarkus.container-image.build=false"

echo "=== Stage 1: multi-threaded compile (Quarkus skipped) ==="
# shellcheck disable=SC2086
mvn $COMMON_FLAGS -T 1C \
  -Dquarkus.build.skip=true \
  -Dquarkus.generate-code.skip=true \
  -Dmaven.assembly.skip=true \
  install

echo "=== Stage 2: single-threaded Quarkus augmentation + assembly ==="
# shellcheck disable=SC2086
mvn $COMMON_FLAGS install
