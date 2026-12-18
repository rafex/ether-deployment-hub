#!/usr/bin/env bash
set -euo pipefail

BUNDLE="${1:?Usage: publish-central-bundle.sh <bundle.zip> <deployment-name> <group-id> <artifact-id> <expected-version>}"
DEPLOYMENT_NAME="${2:?Deployment name required}"
GROUP_ID="${3:?Group ID required}"
ARTIFACT_ID="${4:?Artifact ID required}"
EXPECTED_VERSION="${5:?Expected version required}"
: "${OSSRH_USERNAME:?OSSRH_USERNAME is required}"
: "${OSSRH_PASSWORD:?OSSRH_PASSWORD is required}"

if [[ ! -s "$BUNDLE" ]] || ! unzip -tq "$BUNDLE" >/dev/null; then
  echo "ERROR: bundle is missing, empty, or not a valid ZIP archive: $BUNDLE" >&2
  exit 1
fi

python3 - "$BUNDLE" "$GROUP_ID" "$ARTIFACT_ID" "$EXPECTED_VERSION" <<'PY'
import sys
import zipfile
from xml.etree import ElementTree

bundle, expected_group, expected_artifact, expected_version = sys.argv[1:]
expected_path = expected_group.replace(".", "/") + f"/{expected_artifact}/{expected_version}/{expected_artifact}-{expected_version}.pom"
with zipfile.ZipFile(bundle) as archive:
    names = set(archive.namelist())
    if expected_path not in names:
        raise SystemExit(f"ERROR: bundle is missing the expected POM: {expected_path}")
    root = ElementTree.fromstring(archive.read(expected_path))
    def child_text(name):
        return next((item.text for item in root if item.tag.rsplit("}", 1)[-1] == name), None)
    actual = (child_text("groupId"), child_text("artifactId"), child_text("version"))
    expected = (expected_group, expected_artifact, expected_version)
    if actual != expected:
        raise SystemExit(f"ERROR: POM coordinates {actual} do not match expected {expected}")
    primary_suffixes = (".pom", ".jar", ".war", ".zip")
    primary_files = [name for name in names if name.endswith(primary_suffixes)]
    if not primary_files:
        raise SystemExit("ERROR: bundle has no publishable Maven artifacts")
    for name in primary_files:
        for suffix in (".asc", ".md5", ".sha1"):
            if name + suffix not in names:
                raise SystemExit(f"ERROR: required signature/checksum is missing: {name}{suffix}")
PY

CENTRAL_POM_URL="https://repo.maven.apache.org/maven2/${GROUP_ID//./\/}/${ARTIFACT_ID}/${EXPECTED_VERSION}/${ARTIFACT_ID}-${EXPECTED_VERSION}.pom"
if curl --fail --silent --show-error --head "$CENTRAL_POM_URL" >/dev/null 2>&1; then
  echo "Already published on Maven Central: $GROUP_ID:$ARTIFACT_ID:$EXPECTED_VERSION"
  exit 0
fi

AUTH="$(printf '%s:%s' "$OSSRH_USERNAME" "$OSSRH_PASSWORD" | base64 | tr -d '\n')"
DEPLOYMENT_NAME_ENCODED="$(jq -nr --arg name "$DEPLOYMENT_NAME" '$name | @uri')"
RESPONSE="$(curl --fail-with-body --silent --show-error \
  -X POST \
  -H "Authorization: Bearer $AUTH" \
  -F "bundle=@${BUNDLE};type=application/octet-stream" \
  "https://central.sonatype.com/api/v1/publisher/upload?name=${DEPLOYMENT_NAME_ENCODED}&publishingType=AUTOMATIC")"

if [[ ! "$RESPONSE" =~ ^[0-9a-fA-F-]{36}$ ]]; then
  echo "ERROR: Central returned an unexpected deployment ID" >&2
  exit 1
fi

DEPLOYMENT_ID="$RESPONSE"
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  printf 'deployment_id=%s\n' "$DEPLOYMENT_ID" >> "$GITHUB_OUTPUT"
fi
echo "Central deployment submitted: $DEPLOYMENT_ID"

for attempt in $(seq 1 120); do
  STATUS="$(curl --fail-with-body --silent --show-error \
    -X POST \
    -H "Authorization: Bearer $AUTH" \
    "https://central.sonatype.com/api/v1/publisher/status?id=$DEPLOYMENT_ID")"
  STATE="$(jq -r '.deploymentState // "UNKNOWN"' <<<"$STATUS")"
  echo "Central deployment state: $STATE"
  case "$STATE" in
    PUBLISHED) exit 0 ;;
    FAILED)
      jq -r '.errors // .' <<<"$STATUS" >&2
      exit 1
      ;;
  esac
  sleep 15
done

echo "ERROR: timed out waiting for Central deployment $DEPLOYMENT_ID" >&2
exit 1
