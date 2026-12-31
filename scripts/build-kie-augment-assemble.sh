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

# Discover modules with quarkus-maven-plugin that are IN the Maven reactor.
# glob finds all POMs on disk, but some aren't wired into any parent POM
# (orphaned modules). Maven rejects them with "Could not find the selected
# project in the reactor". Filter by walking the <modules> tree from root.
QUARKUS_MODULES=$(python3 -I -c "
import xml.etree.ElementTree as ET
import os, glob
ns = {'m': 'http://maven.apache.org/POM/4.0.0'}

def walk_reactor(root_dir, base):
    pom = os.path.join(root_dir, 'pom.xml')
    if not os.path.isfile(pom):
        return
    tree = ET.parse(pom)
    root = tree.getroot()
    mods = root.findall('m:modules/m:module', ns)
    if not mods:
        yield os.path.relpath(root_dir, base)
    else:
        for m in mods:
            yield from walk_reactor(os.path.join(root_dir, m.text), base)

reactor = set(walk_reactor('$REPO_DIR', '$REPO_DIR'))
quarkus = []
for pom in glob.glob(os.path.join('$REPO_DIR', '**', 'pom.xml'), recursive=True):
    if 'target/' in pom:
        continue
    rel = os.path.relpath(os.path.dirname(pom), '$REPO_DIR')
    if rel not in reactor:
        continue
    try:
        tree = ET.parse(pom)
        root = tree.getroot()
        if root.findall('m:modules/m:module', ns):
            continue
        for plugin in root.findall('.//m:plugin', ns):
            aid = plugin.find('m:artifactId', ns)
            if aid is not None and 'quarkus-maven-plugin' in (aid.text or ''):
                quarkus.append(rel)
                break
    except Exception:
        pass
print(','.join(sorted(quarkus)))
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
