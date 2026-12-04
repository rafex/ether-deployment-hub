#!/usr/bin/env bash
set -euo pipefail

INPUT_BUNDLE="${1:?Usage: sign-central-bundle.sh <input.zip> <signed-output.zip> <gnupg-home>}"
OUTPUT_BUNDLE="${2:?Signed output bundle path required}"
GNUPGHOME_PATH="${3:?Temporary GnuPG home required}"
: "${MAVEN_GPG_PASSPHRASE:?MAVEN_GPG_PASSPHRASE is required}"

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

mapfile -d '' ARTIFACTS < <(find "$WORK_DIR/content" -type f \( -name '*.pom' -o -name '*.jar' -o -name '*.war' -o -name '*.zip' \) -print0 | sort -z)
(( ${#ARTIFACTS[@]} > 0 )) || { echo "No Maven artifacts found in bundle" >&2; exit 1; }

for artifact in "${ARTIFACTS[@]}"; do
  gpg --batch --yes --no-tty --pinentry-mode loopback \
    --passphrase "$MAVEN_GPG_PASSPHRASE" --armor --detach-sign \
    --output "${artifact}.asc" "$artifact"
  md5sum "$artifact" | awk '{print $1}' > "${artifact}.md5"
  sha1sum "$artifact" | awk '{print $1}' > "${artifact}.sha1"
done

mkdir -p "$(dirname "$OUTPUT_BUNDLE")"
(
  cd "$WORK_DIR/content"
  zip -X -q -r "$OUTPUT_BUNDLE" .
)
unzip -tq "$OUTPUT_BUNDLE" >/dev/null
echo "Created signed Central bundle: $OUTPUT_BUNDLE"
