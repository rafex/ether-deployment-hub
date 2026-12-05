#!/usr/bin/env bash
set -euo pipefail

FINGERPRINT="${1:?Usage: provision-module-gpg-secrets.sh <GPG-primary-fingerprint>}"
MANIFEST="${2:-releases/source-candidates.json}"

command -v gh >/dev/null || { echo "GitHub CLI (gh) is required." >&2; exit 1; }
command -v gpg >/dev/null || { echo "GnuPG (gpg) is required." >&2; exit 1; }
[[ -r "$MANIFEST" ]] || { echo "Manifest not found: $MANIFEST" >&2; exit 1; }

account="$(gh api user --jq .login)"
[[ "$account" == "rafex" ]] || {
  echo "Expected GitHub account rafex; current account is $account." >&2
  exit 1
}

gpg --batch --list-secret-keys "$FINGERPRINT" >/dev/null 2>&1 || {
  echo "No local private key found for fingerprint $FINGERPRINT." >&2
  exit 1
}

if [[ ! -r /dev/tty ]]; then
  echo "A terminal is required so the signing passphrase is not entered through a command argument or chat." >&2
  exit 1
fi
IFS= read -r -s -p "Signing-key passphrase (hidden): " passphrase </dev/tty
printf '\n' >/dev/tty
[[ -n "$passphrase" ]] || { echo "The passphrase cannot be empty." >&2; exit 1; }

private_key_b64="$(printf '%s' "$passphrase" | gpg --batch --pinentry-mode loopback --passphrase-fd 0 --armor --export-secret-keys "$FINGERPRINT" | base64 | tr -d '\n')"
[[ -n "$private_key_b64" ]] || { echo "Could not export the private key." >&2; exit 1; }

mapfile -t repositories < <(python3 - "$MANIFEST" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as manifest_file:
    manifest = json.load(manifest_file)
for module in manifest["modules"]:
    repository = module.get("repository")
    if repository:
        print(repository)
PY
)

(( ${#repositories[@]} > 0 )) || { echo "No module repositories found in manifest." >&2; exit 1; }
failed=()
for repository in "${repositories[@]}"; do
  if ! printf '%s' "$private_key_b64" | gh secret set GPG_PRIVATE_KEY_B64 --repo "$repository"; then
    failed+=("$repository:GPG_PRIVATE_KEY_B64")
    continue
  fi
  if ! printf '%s' "$passphrase" | gh secret set MAVEN_GPG_PASSPHRASE --repo "$repository"; then
    failed+=("$repository:MAVEN_GPG_PASSPHRASE")
    continue
  fi
  echo "Configured GPG signing secrets for $repository."
done

unset private_key_b64 passphrase
if (( ${#failed[@]} > 0 )); then
  printf 'Failed to configure: %s\n' "${failed[@]}" >&2
  exit 1
fi
echo "Configured both GPG secrets in ${#repositories[@]} module repositories."
