#!/usr/bin/env python3
"""Return the oldest registered release candidate not yet present in Central."""

import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from xml.etree import ElementTree


SEMVER = re.compile(r"v(\d+)\.(\d+)\.(\d+)\Z")


def version_tuple(value: str) -> tuple[int, int, int]:
    if not re.fullmatch(r"\d+\.\d+\.\d+", value):
        raise ValueError(f"Not a stable semantic version: {value}")
    return tuple(int(part) for part in value.split("."))


def github_releases(repository: str, token: str) -> list[dict]:
    releases = []
    page = 1
    while True:
        url = f"https://api.github.com/repos/{repository}/releases?per_page=100&page={page}"
        request = urllib.request.Request(
            url,
            headers={
                "Accept": "application/vnd.github+json",
                "Authorization": f"Bearer {token}",
                "X-GitHub-Api-Version": "2022-11-28",
                "User-Agent": "ether-deployment-hub",
            },
        )
        with urllib.request.urlopen(request, timeout=30) as response:
            batch = json.load(response)
        if not batch:
            return releases
        releases.extend(batch)
        if len(batch) < 100:
            return releases
        page += 1


def latest_central_version(module: dict, floor: tuple[int, int, int]) -> tuple[int, int, int]:
    group_path = urllib.parse.quote(module["groupId"].replace(".", "/"), safe="/")
    artifact = urllib.parse.quote(module["artifactId"], safe="")
    url = f"https://repo.maven.apache.org/maven2/{group_path}/{artifact}/maven-metadata.xml"
    request = urllib.request.Request(url, method="HEAD", headers={"User-Agent": "ether-deployment-hub"})
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            if response.status != 200:
                return floor
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return floor
        raise
    request = urllib.request.Request(url, headers={"User-Agent": "ether-deployment-hub"})
    with urllib.request.urlopen(request, timeout=20) as response:
        root = ElementTree.fromstring(response.read())
    versions = []
    for item in root.iter():
        if item.tag.rsplit("}", 1)[-1] == "version" and item.text:
            try:
                versions.append(version_tuple(item.text.strip()))
            except ValueError:
                continue
    return max([floor, *versions])


def main() -> int:
    token = os.environ.get("GH_TOKEN")
    if not token:
        raise SystemExit("GH_TOKEN is required to discover source releases")
    manifest = json.loads(Path("releases/source-candidates.json").read_text(encoding="utf-8"))
    modules = sorted(manifest["modules"], key=lambda item: item["name"])

    for module in modules:
        if not module.get("enabled", True):
            continue
        floor = latest_central_version(module, version_tuple(module["currentVersion"]))
        releases = github_releases(module["repository"], token)
        candidates = []
        for release in releases:
            match = SEMVER.fullmatch(release.get("tag_name", ""))
            if release.get("draft") or not match:
                continue
            version = ".".join(match.groups())
            if version_tuple(version) <= floor:
                continue
            assets = {asset["name"]: asset for asset in release.get("assets", [])}
            if not {"central-bundle.zip", "central-bundle.zip.sha256"}.issubset(assets):
                continue
            candidates.append((version_tuple(version), release, version))

        for _, release, version in sorted(candidates, key=lambda item: item[0]):
            print(json.dumps({
                "repository": module["repository"],
                "module": module["name"],
                "tag": release["tag_name"],
                "version": version,
                "group_id": module["groupId"],
                "artifact_id": module["artifactId"],
                "packaging": module.get("packaging", "jar"),
            }, separators=(",", ":")))
            return 0

    print("null")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (KeyError, ValueError, urllib.error.URLError, json.JSONDecodeError) as error:
        print(f"Candidate discovery failed closed: {error}", file=sys.stderr)
        raise SystemExit(1)
