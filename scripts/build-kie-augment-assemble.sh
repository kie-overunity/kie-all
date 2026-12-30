#!/usr/bin/env bash
# Single-pass Maven build: compile + Quarkus augmentation + assembly at -T 1C.
# Two-stage approach (compile-skip then augment) caused Quarkus bootstrap errors
# when Kogito extension deployment JARs aren't pre-installed in ~/.m2.
# -T 1C with full Quarkus augmentation is proven safe for KIE (old L3 used it).
set -euo pipefail

mvn -f incubator-kie/pom.xml -fae -T 1C \
  -DskipTests -DskipITs \
  -Dinvoker.skip=true -Darchetype.test.skip=true -Denforcer.skip=true \
  -Dcheckstyle.skip=true -Dformatter.skip=true -Darchunit.skip=true \
  -Dsurefire.redirectTestOutputToFile=true -Dquarkus.container-image.build=false \
  install
