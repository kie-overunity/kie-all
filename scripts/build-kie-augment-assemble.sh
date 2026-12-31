#!/usr/bin/env bash
# Quarkus augmentation + assembly — ONLY modules that need it.
#
# L1 already compiled all 656 modules and installed them to ~/.m2.
# This step runs Quarkus augmentation on the ~60 modules that have
# quarkus-maven-plugin — not the full 730-module reactor.
#
# Without -pl scoping, Maven recompiles all 730 modules (~22 min)
# even though their JARs are already in ~/.m2. With -pl, it only
# compiles and augments the Quarkus modules (~10 min).
set -euo pipefail

REPO_DIR="incubator-kie"

# Discover modules with quarkus-maven-plugin — these need augmentation.
# Everything else is already compiled and installed by L1.
QUARKUS_MODULES=$(python3 -I -c "
import xml.etree.ElementTree as ET
import os, glob
ns = {'m': 'http://maven.apache.org/POM/4.0.0'}
mods = []
for pom in glob.glob(os.path.join('$REPO_DIR', '**', 'pom.xml'), recursive=True):
    if 'target/' in pom:
        continue
    try:
        tree = ET.parse(pom)
        root = tree.getroot()
        if root.findall('m:modules/m:module', ns):
            continue
        for plugin in root.findall('.//m:plugin', ns):
            aid = plugin.find('m:artifactId', ns)
            if aid is not None and 'quarkus-maven-plugin' in (aid.text or ''):
                mods.append(os.path.relpath(os.path.dirname(pom), '$REPO_DIR'))
                break
    except Exception:
        pass
print(','.join(sorted(mods)))
")

MODULE_COUNT=$(echo "$QUARKUS_MODULES" | tr ',' '\n' | wc -l | tr -d ' ')
echo "=== augment-assemble: $MODULE_COUNT Quarkus modules (scoped, not full reactor) ==="

mvn -f "$REPO_DIR/pom.xml" -fae -T 1C \
  -pl "$QUARKUS_MODULES" \
  -DskipTests -DskipITs \
  -Dinvoker.skip=true -Darchetype.test.skip=true -Denforcer.skip=true \
  -Dcheckstyle.skip=true -Dformatter.skip=true -Darchunit.skip=true \
  -Dsurefire.redirectTestOutputToFile=true -Dquarkus.container-image.build=false \
  install
