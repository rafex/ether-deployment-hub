#!/usr/bin/env bash
set -euo pipefail

HUB_ROOT="${1:?Usage: install-candidate-parent.sh <hub-checkout> <work-directory> <workspace-root> <module-pom>}"
WORK_DIRECTORY="${2:?Usage: install-candidate-parent.sh <hub-checkout> <work-directory> <workspace-root> <module-pom>}"
WORKSPACE_ROOT="${3:?Usage: install-candidate-parent.sh <hub-checkout> <work-directory> <workspace-root> <module-pom>}"
MODULE_POM="${4:?Usage: install-candidate-parent.sh <hub-checkout> <work-directory> <workspace-root> <module-pom>}"
SOURCE_POM="$HUB_ROOT/ether-parent/ether-parent/pom.xml"
REGISTRY="$HUB_ROOT/releases/source-candidates.json"
TARGET_POM="$WORK_DIRECTORY/ether-parent/pom.xml"

[[ -r "$SOURCE_POM" ]] || { echo "ether-parent POM not found: $SOURCE_POM" >&2; exit 1; }
[[ -r "$REGISTRY" ]] || { echo "Source candidate registry not found: $REGISTRY" >&2; exit 1; }
mkdir -p "$(dirname "$TARGET_POM")"

python3 - "$SOURCE_POM" "$REGISTRY" "$TARGET_POM" "$WORKSPACE_ROOT" "$MODULE_POM" <<'PY'
import json
import os
import pathlib
import re
import sys
import xml.etree.ElementTree as ET

source_pom, registry_path, target_pom, workspace_root, module_pom = sys.argv[1:]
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

module_tree = ET.parse(pathlib.Path(workspace_root) / module_pom)
module_root = module_tree.getroot()
module_parent = next((node for node in module_root if local(node) == "parent"), None)
if module_parent is None:
    print("The module has no parent POM; no parent adjustment is needed.")
    raise SystemExit(0)
parent_fields = {local(node): (node.text or "").strip() for node in module_parent}
if (parent_fields.get("groupId"), parent_fields.get("artifactId")) != (
    "dev.rafex.ether.parent",
    "ether-parent",
):
    print("The module uses a different parent POM; keeping its declared parent.")
    raise SystemExit(0)
relative_path_node = next(
    (node for node in module_parent if local(node) == "relativePath"), None
)
if relative_path_node is None:
    relative_path_node = ET.SubElement(module_parent, "relativePath")
module_pom_path = (pathlib.Path(workspace_root) / module_pom).resolve()
target_pom_path = pathlib.Path(target_pom).resolve()
relative_path_node.text = os.path.relpath(
    target_pom_path, start=module_pom_path.parent
)
published_by_coordinates = {
    (module["groupId"], module["artifactId"]): module["currentVersion"]
    for module in modules
    if module.get("published")
    and module.get("groupId")
    and module.get("artifactId")
    and module.get("currentVersion")
}
for dependencies in (node for node in module_root if local(node) == "dependencies"):
    for dependency in dependencies:
        if local(dependency) != "dependency":
            continue
        fields = {local(node): node for node in dependency}
        coordinate = (
            (fields.get("groupId").text or "").strip() if fields.get("groupId") is not None else "",
            (fields.get("artifactId").text or "").strip() if fields.get("artifactId") is not None else "",
        )
        stable = published_by_coordinates.get(coordinate)
        if not stable:
            continue
        version_node = fields.get("version")
        if version_node is None:
            namespace = module_root.tag.split("}", 1)[0] + "}" if "}" in module_root.tag else ""
            version_node = ET.SubElement(dependency, f"{namespace}version")
        version_node.text = stable
        print(f"Pinned internal dependency {coordinate[1]} to {stable}.")
ET.register_namespace("", "http://maven.apache.org/POM/4.0.0")
module_tree.write(module_pom_path, encoding="UTF-8", xml_declaration=True)
print(f"Pointed the module POM to the prepared parent at {relative_path_node.text}.")
PY
