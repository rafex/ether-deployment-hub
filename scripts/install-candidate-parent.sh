#!/usr/bin/env bash
set -euo pipefail

HUB_ROOT="${1:?Usage: install-candidate-parent.sh <hub-checkout> <work-directory> <workspace-root> <module-pom>}"
WORK_DIRECTORY="${2:?Usage: install-candidate-parent.sh <hub-checkout> <work-directory> <workspace-root> <module-pom>}"
WORKSPACE_ROOT="${3:?Usage: install-candidate-parent.sh <hub-checkout> <work-directory> <workspace-root> <module-pom>}"
MODULE_POM="${4:?Usage: install-candidate-parent.sh <hub-checkout> <work-directory> <workspace-root> <module-pom>}"
SOURCE_POM="$HUB_ROOT/ether-parent/ether-parent/pom.xml"
REGISTRY="$HUB_ROOT/releases/source-candidates.json"
TARGET_POM="$WORK_DIRECTORY/ether-parent/pom.xml"
MODULE_POM_DIRECTORY="$(dirname "$WORKSPACE_ROOT/$MODULE_POM")"
RELATIVE_PARENT_POM="$MODULE_POM_DIRECTORY/../../ether-parent/ether-parent/pom.xml"

[[ -r "$SOURCE_POM" ]] || { echo "ether-parent POM not found: $SOURCE_POM" >&2; exit 1; }
[[ -r "$REGISTRY" ]] || { echo "Source candidate registry not found: $REGISTRY" >&2; exit 1; }
mkdir -p "$(dirname "$TARGET_POM")"

python3 - "$SOURCE_POM" "$REGISTRY" "$TARGET_POM" <<'PY'
import json
import re
import sys
import xml.etree.ElementTree as ET

source_pom, registry_path, target_pom = sys.argv[1:]
tree = ET.parse(source_pom)
root = tree.getroot()
ET.register_namespace("", "http://maven.apache.org/POM/4.0.0")
local = lambda node: node.tag.rsplit("}", 1)[-1]
properties = next((node for node in root if local(node) == "properties"), None)
if properties is None:
    raise SystemExit("ether-parent POM has no properties section.")

with open(registry_path, encoding="utf-8") as registry_file:
    modules = json.load(registry_file)["modules"]
published = {
    module["artifactId"]: module["currentVersion"]
    for module in modules
    if module.get("published") and module.get("artifactId") and module.get("currentVersion")
}

updated = []
for prop in properties:
    name = local(prop)
    artifact_id = name[:-8] if name.endswith(".version") else ""
    stable = published.get(artifact_id)
    if stable and re.fullmatch(r"\d+\.\d+\.\d+-SNAPSHOT", (prop.text or "").strip()):
        previous = prop.text.strip()
        prop.text = stable
        updated.append(f"{artifact_id}: {previous} -> {stable}")

tree.write(target_pom, encoding="UTF-8", xml_declaration=True)
print(f"Prepared ether-parent POM with {len(updated)} published module versions.")
for item in updated:
    print(item)
PY

mkdir -p "$(dirname "$RELATIVE_PARENT_POM")"
cp "$TARGET_POM" "$RELATIVE_PARENT_POM"
echo "Installed the prepared parent POM at the module's declared relativePath."
