#!/usr/bin/env bash
set -euo pipefail

INPUT_BUNDLE="${1:?Usage: verify-central-bundle-signatures.sh <bundle.zip>}"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

python3 - "$INPUT_BUNDLE" "$WORK_DIR/content" <<'PY'
import pathlib
import shutil
import stat
import sys
import zipfile

bundle, destination = map(pathlib.Path, sys.argv[1:])
destination.mkdir(parents=True)
with zipfile.ZipFile(bundle) as archive:
    seen = set()
    for item in archive.infolist():
        name = pathlib.PurePosixPath(item.filename)
        mode = item.external_attr >> 16
        if name.is_absolute() or ".." in name.parts or not name.parts:
            raise SystemExit(f"Unsafe path in Central bundle: {item.filename}")
        if stat.S_ISLNK(mode):
            raise SystemExit(f"Symbolic links are not allowed in Central bundle: {item.filename}")
        if item.filename in seen:
            raise SystemExit(f"Duplicate path in Central bundle: {item.filename}")
        seen.add(item.filename)
        target = destination.joinpath(*name.parts)
        if item.is_dir():
            target.mkdir(parents=True, exist_ok=True)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            with archive.open(item) as source, target.open("wb") as output:
                shutil.copyfileobj(source, output)
PY

mapfile -d '' ARTIFACTS < <(find "$WORK_DIR/content" -type f \
  \( -name '*.pom' -o -name '*.jar' -o -name '*.war' -o -name '*.zip' \) -print0 | sort -z)
(( ${#ARTIFACTS[@]} > 0 )) || { echo "No Maven artifacts found in bundle" >&2; exit 1; }

for artifact in "${ARTIFACTS[@]}"; do
  signature="${artifact}.asc"
  [[ -s "$signature" ]] || { echo "Missing GPG signature: $signature" >&2; exit 1; }
  gpg --batch --no-tty --verify "$signature" "$artifact"
done

echo "Verified GPG signatures for ${#ARTIFACTS[@]} Maven artifacts."
